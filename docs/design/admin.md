# The admin surface: the admin application and the internal admin API

**Status:** normative (decision 14.167, the owner's rulings, 2026-12-16; a suspended stream named by its Cover, decision 14.180). The admin application's registry is `io.angzarr.transport.distributed.v1.AdminRegistryService` (`transport/distributed/v1/admin_registry.proto`); the suspension RPCs are `SuspensionAdminService` (`suspension_admin.proto`), the end and the delete of a stream ([identity-and-streams.md](identity-and-streams.md) §9) `StreamAdminService` (`meta.proto`), beside `ReadinessAdminService` ([readiness-admin.md](readiness-admin.md)). The suspension resource is core's `Suspension` (`io/angzarr/v1/types.proto`).

What an operator does to a running application, and how the call reaches the
component that does it. The operations are the same in every runtime (§1). A
distributed deployment runs them through an admin application of its own, which
every component registers with and which forwards each operator's call (§2).
angzarr-embedded has no admin application: the operations are an internal API
its host calls directly (§3).

## 1. The admin surface

A component's admin surface is the set of admin operations it provides.
Each operation's semantics, keys and answer are its service's design
doc's; this table names them.

```text
  service                 method
  ReadinessAdminService   ListComponentReadiness
                          GetComponentReadiness
                          GetRuntimeReadiness
                          CatchUp
  SuspensionAdminService  SuspendStream
                          SuspendAggregate
                          ResumeSuspension
  StreamAdminService      EndStream
                          DeleteStream
  grpc.health.v1.Health   Check, Watch
  AdminRegistryService    ListAdminRegistrations
```

- **The DLQ is the bus's own.** angzarr's own bus lists it, puts dead letters
  back and throws one out, `DeadLetterQueueService` ([dead-letters.md](dead-letters.md)); a broker's
  is managed with the broker's tools. The admin application forwards a call of it
  like any other here.
- **To retire a component** that is gone is not built yet.
- **Looking changes nothing** (MANAGE-SEE-002). Every act is answered with what
  it did, and logged; one that is mistaken changes nothing and says why.
- **What each component serves.** Every runtime that reports readiness provides
  the readiness admin (decision 14.162). The suspension admin is
  provided by every runtime that runs an event handler; the end and
  the delete of a stream by the runtime that owns an aggregate's events (a distributed
  aggregate's coordinator; angzarr-embedded for every aggregate it
  registers, and the delete of a stream in its store whose aggregate nobody has
  any more: [bus-interface.md](bus-interface.md) §7).
  A handler's delete from another process is not an operator's call and does not
  come this way (§2.7) `[proposed]`.
- **angzarr does not check who asks.** Whoever runs the application puts that
  check in front (§2.6).
- **Who called** is the host's to log, never in the data
  ([identity-and-streams.md](identity-and-streams.md) §8): not in a
  dead letter, a suspension or a registration.

## 2. Distributed: the admin application

### 2.1 What it is, and where its protos live

The admin application is an application of its own, deployed as its own
container beside the components. It holds each component's admin
registration (§2.2), learns what each serves by reflection (§2.3), keeps
the registrations alive on a lease (§2.4), and forwards an operator's
admin call to the component it names (§2.5). It runs no
component and keeps no event, dead letter or position: what it forwards is
answered by the component, from the component's own state.

Its protos live in the distributed transport's package,
`io.angzarr.transport.distributed.v1` (`admin_registry.proto`), and its
keys in that package's `DistributedReason`, because the admin
application exists only in the distributed transport: angzarr-embedded
has none (§3), so nothing of it belongs in core, and it sits beside the
admin services it forwards. Not a package of its own, because it adds
one service, its registry, and six keys and
imports nothing the transport package does not (decision 14.64: each
transport imports only component and core).

### 2.2 Registration

At its start, once its admin server serves (§2.7), each instance of a
component calls `AdminRegistryService.RegisterAdmin` with its registered
name, its kind, its admin address (a gRPC target) and its instance id, a
UUIDv7 it mints at its start. The admin application's address is the
runtime's configuration, given by its host; a runtime given none
registers nowhere, and its admin server still serves.

- **Register is also renew.** The same request renews a live
  registration. One the admin application holds no live lease for (a
  new instance, a restarted one, or any instance after the admin
  application itself restarted) is registered anew, its services read by
  reflection first (§2.3). The answer is the registration as held and
  its lease.
- **An instance, not a component.** A component may run several
  instances (coordinator replicas); each registers under its own
  instance id and admin address. A kind unlike the component's other
  live instances' is refused (§2.8).
- **Only framework components register.** RegisterAdmin and
  DeregisterAdmin take a framework component's mTLS identity
  ([distributed-transport.md](distributed-transport.md) §1); any other
  caller is PERMISSION_DENIED, the status alone. A deployment that
  issues an identity per component holds the registered name to it.
- **Not the coordinator's registration.** "Registered" alone means a
  component's descriptor held by its coordinator
  ([component-registration.md](component-registration.md) §4). This is
  always called the admin registration.

### 2.3 Learning services by reflection

The admin application learns which admin services an instance serves
through gRPC server reflection, `grpc.reflection.v1.ServerReflection`,
the standard way: when an instance registers anew, it calls
`ServerReflectionInfo` at the admin address with `list_services`, and
records every service listed but `grpc.reflection.v1.ServerReflection`
itself. There is no list of services in the registration and none kept
by hand: what the component serves is what reflection answers.

- **Before the answer.** RegisterAdmin answers once reflection has
  answered. An admin address that does not answer reflection fails the
  registration UNAVAILABLE `DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED`:
  nothing is registered, and the instance registers again at its next
  heartbeat ([liveness.md](liveness.md) §2). So
  a registration also proves the admin address reachable from the
  admin application.
- **Read once per instance.** A renewal reads nothing: an instance's
  services are fixed while it runs, and a restarted instance has a new
  id, so a component redeployed with other services is read again.
- **Descriptors for a console.** The admin application serves
  `grpc.reflection.v1.ServerReflection` itself, answering the union of
  the services it forwards, their descriptors fetched from the
  components' reflection (`file_containing_symbol`), so a console or
  `grpcurl` decodes every forwarded answer, the Anys in a dead letter
  included, with no descriptor set shipped by hand.

### 2.4 A component that went away: the lease

Whether an instance is still there is angzarr's one liveness API's outcome
([liveness.md](liveness.md)): each instance is a holder, the admin application
its watcher, and the admin application acts on `alive` and `lost` alone. Its
default mechanism is `heartbeat`, the lease: `RegisterAdmin`, the same request
as the registration, is the renewal, sent every `heartbeat_interval` (10 s by
default) on the host's timer; the admin application's `lease` (30 s by default)
is answered with each. A registration not renewed by its lease's end is shown as
gone `[proposed]`: the instance stays in ListAdminRegistrations, since its
dead letters cannot be read and that must be seen, but is no longer a target, and a
call naming a component with no live instance left is NOT_FOUND
`DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED`. An instance that stops calls
`DeregisterAdmin` once its readiness has gone NOT_SERVING
([health.md](health.md) §2, shutdown), so it leaves at once. The registrations
are the admin application's memory, kept in no store: a restarted admin
application is refilled by the next renewals, each registering anew, and no
longer knows those that had gone, so the admin application is a plain gRPC and
web application that uses no angzarr store, aggregate or event.

The host may select another mechanism (`liveness.mechanism`,
[liveness.md](liveness.md) §1). Under `health` the admin application
watches the instance's liveness at its admin address; under `keepalive`
it holds a channel to the admin address with HTTP/2 keepalive, where no
terminating proxy sits between. Under either, `RegisterAdmin` is sent at
the instance's start and again whenever its channel to the admin
application comes back up, which is what refills a restarted admin
application; `lost` shows the instance as gone, as the lease's expiry does.

Why a lease, not the admin application watching each instance with
`grpc.health.v1.Health/Watch`: a watch lives in the admin application's
memory, so when it restarts it knows no component and none of them knows
to register again, since they register only at their start; a renewal
mends both. And not HTTP/2 keepalive on a held stream, which an
HTTP/2-terminating proxy answers itself ([liveness.md](liveness.md)
§2). Health is still health's: the admin application forwards
`grpc.health.v1.Health` like any admin service (§1), so a console reads
each instance's liveness and readiness there, and a lease's end says
only that the instance stopped renewing.

### 2.5 Forwarding an operator's call

The admin application serves, to operators, every service it learned (§2.3)
and its own `ListAdminRegistrations`, and
forwards each call to a learned service unchanged:
the same method, the same request bytes, the deadline and cancellation,
a streaming call as a stream.

- **The target.** The call names its component in the request metadata
  `angzarr-admin-component`, and may name one instance in
  `angzarr-admin-instance` (its id's canonical text). No component named
  is INVALID_ARGUMENT `DISTRIBUTED_REASON_ADMIN_TARGET_MISSING`; one with
  no live registration (or no live instance of that id), NOT_FOUND
  `DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED`; a service no live
  instance of it serves, UNIMPLEMENTED
  `DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED`. The target is metadata,
  not a request field, so the forwarded message is the component's own
  request, unchanged, whatever service it is.
- **Which instance.** Named, that one. Unnamed, any live instance
  serving the service; one that does not answer (UNAVAILABLE before the
  call was delivered) is passed over for the next, and none answering is
  UNAVAILABLE `DISTRIBUTED_REASON_ADMIN_TARGET_UNREACHABLE`. A call
  delivered is never sent to a second instance: its answer, or its
  failure, is the call's.
- **The answer is the component's.** A forwarded call's status, its
  ErrorInfo key and args, and its messages are passed back unchanged.
  The admin application adds only its own keys (§2.8), raised before
  anything is forwarded.
- **What is not forwarded.** A caller's credentials (the `authorization`
  metadata, a client certificate) never leave the admin application; the call
  reaches the component under the admin application's identity. The two target
  keys are removed too.

### 2.6 Who may ask: the host's

angzarr does not check who asks, in either mode. Whoever runs the application
puts that check in front of the admin application, and must: these calls can
erase data, and an admin application left open lets anyone do so. angzarr's own
identities are between its processes only (§2.7).

### 2.7 The component's admin server

Each component serves its admin surface on an admin address of its own,
apart from the address its callers use for commands, facts and queries:
its admin services (§1), `grpc.health.v1.Health` with the runtime's
statuses ([health.md](health.md) §1), and
`grpc.reflection.v1.ServerReflection`.

- **Reachable from the admin application only.** The admin address need
  not be reachable from anywhere else, and a deployment keeps it so.
- **The admin application is its one caller.** The admin server takes a
  call only under the admin application's identity (mTLS, a framework
  identity, [distributed-transport.md](distributed-transport.md) §1);
  any other caller is PERMISSION_DENIED, the status alone, whatever
  network it calls from. An operator's credential never reaches it.
- **Health is served here too**, so the admin application, and through it
  a console, reads the same `angzarr-liveness` and `angzarr-readiness` a
  probe reads.
- **Not here: a handler's delete** (decision 14.232). A `DeleteStream` that an event
  handler's answer asks for goes where its commands go, to the address for
  callers, and only one that names the handler and the event that led to it
  (`produced`) is taken there. Any other is refused with a reason that names the
  admin address `[proposed]`, and `EndStream` is not taken there at all. So where streams can
  be deleted, whoever may send an aggregate commands can delete them too.

### 2.8 The admin application's failures

```text
  INVALID_ARGUMENT   DISTRIBUTED_REASON_ADMIN_TARGET_MISSING
                     a forwarded call naming no component
  NOT_FOUND          DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED
                     no live admin registration of the component named
  UNIMPLEMENTED      DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED
                     no live instance of it serves the service
  UNAVAILABLE        DISTRIBUTED_REASON_ADMIN_TARGET_UNREACHABLE
                     no live instance of it answered; not delivered
  INVALID_ARGUMENT   DISTRIBUTED_REASON_ADMIN_REGISTRATION_INVALID
                     a RegisterAdmin field missing or malformed
  UNAVAILABLE        DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED
                     the admin address did not answer reflection
  PERMISSION_DENIED  a component's own call (RegisterAdmin,
                     DeregisterAdmin) without a framework identity, the
                     status alone
```

([reason-keys.md](reason-keys.md) §12.5 to §12.10.) None of these is
ever a dead letter's reason.

## 3. Embedded: the internal admin API

angzarr-embedded has no admin application, no admin registration and no
forwarding. Its admin surface (§1) is an internal API of the runtime
that the host, the application embedding it, calls directly in process:
the same operations, with the same semantics, answers (core's messages)
and keys as the services' design docs give, for every component the
application runs. The host is the caller: one that exposes an operation to
operators (a console of its own, or the transport's admin services served on a
listener of its own, decisions 14.132 and 14.162) checks who asks (§2.6).

**The DLQ.** The host lists it, puts dead letters back and throws one out with the same three
operations as `DeadLetterQueueService`'s ([dead-letters.md](dead-letters.md)).

## 4. The suspension RPCs

`SuspensionAdminService` carries bus-interface.md §6.1's three
operations, their semantics and keys unchanged:

```text
  SuspendStream(SuspendStreamRequest) -> Suspension
      POST /v1/admin/suspensions:suspend-stream
  SuspendAggregate(SuspendAggregateRequest) -> Suspension
      POST /v1/admin/suspensions:suspend-aggregate
  ResumeSuspension(ResumeSuspensionRequest) -> Empty
      POST /v1/admin/suspensions:resume
```

- **Built now: the resume alone.** SuspendStream and SuspendAggregate are not
  built now. angzarr suspends a whole handler by itself (BUS-STUCK-006), and
  ResumeSuspension ends that.
- **The answer.** SuspendStream and SuspendAggregate answer the
  suspension in place, core's `Suspension` (its component; its stream, a Cover, or, unset, its
  aggregate, suspended whole; and since when), the same whether it was put in place now or was already.
  They answer once no step of the scope is in flight (§6.1). Every
  method answers its plain result (decision 14.106).
- **One handler.** A suspension names one event handler, by its registered
  name. A component the runtime does not run is NOT_FOUND
  `ANGZARR_REASON_COMPONENT_NOT_FOUND`.
- **A malformed request.** A missing aggregate, a SuspendStream with no
  stream or its stream's root unset or not 16 bytes, an empty component: INVALID_ARGUMENT
  `ANGZARR_REASON_SUSPENSION_REQUEST_INVALID` (`field`).
- **Other failures**, as §6.1 has them:
  `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD`,
  `ANGZARR_REASON_SUSPENSION_NOT_FOUND`; the store not answering,
  `ANGZARR_REASON_STORE_UNAVAILABLE`.
- **What is suspended is read in readiness.** A handler's suspensions
  are in its `ComponentReadiness` (`suspensions`), each with since when; there is no list method of its own.

## 5. Looking before a delete

Not built now, and no call of the protos asks for it. A delete waits for
nothing ([bus-interface.md](bus-interface.md)
§7), so an operator looks first at its events' dead letters. Looking changes nothing and holds
nothing: more may be recorded before the delete runs. Whether to go on is the
operator's.

Until then the operator has the handlers caught up on the stream first
([readiness-admin.md](readiness-admin.md) §5), and lists its dead letters
([dead-letters.md](dead-letters.md)).

Nothing follows what a delete caused afterwards. Each event holds its cause
([identity-and-streams.md](identity-and-streams.md) §7).
