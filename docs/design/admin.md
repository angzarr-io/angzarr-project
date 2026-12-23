# The admin surface: the admin application and the internal admin API

**Status:** normative (decision 14.167, the owner's rulings, 2026-12-16; a suspended stream and a republished one named by its Cover, decision 14.180; what a purge reached, served by the admin application, decision 14.182). The admin application's registry is `io.angzarr.transport.distributed.v1.AdminRegistryService` (`transport/distributed/v1/admin_registry.proto`), and its own query of what a purge reached `PurgeAdminService` (`purge_admin.proto`); the suspension RPCs are `SuspensionAdminService` (`suspension_admin.proto`), the republish RPC `StreamAdminService` (`stream_admin.proto`), beside `DlqAdminService` ([dlq-admin.md](dlq-admin.md)), `ReadinessAdminService` ([readiness-admin.md](readiness-admin.md)) and `EditionAdminService` ([edition-meta-events.md](edition-meta-events.md) §5). The suspension resource is core's `Suspension` (`io/angzarr/v1/types.proto`).

What an operator does to a running application, and how the call reaches
the component that does it. The operations are the same in every runtime
(§1). A distributed deployment runs them through an admin application of
its own, which every component registers with and which authenticates,
authorizes and forwards each human's call (§2). angzarr-embedded has no
admin application: the operations are an internal API its host calls
directly (§3).

## 1. The admin surface

A component's admin surface is the set of admin operations it provides.
Each operation's semantics, keys and answer are its service's design
doc's; this table names them and the permission each needs.

```text
  service                 method                     permission
  DlqAdminService         ListDeadLetters            read-dead-letters
                          GetDeadLetter              read-dead-letters
                          ReplayDeadLetter           replay-dead-letter
                          DeleteDeadLetter           delete-dead-letter
  ReadinessAdminService   ListComponentReadiness     read-readiness
                          GetComponentReadiness      read-readiness
                          WatchComponentReadiness    read-readiness
                          GetRuntimeReadiness        read-readiness
                          WatchRuntimeReadiness      read-readiness
                          ListHeldStreams            read-readiness
                          ListBehindStreams          read-readiness
                          CatchUp                    catch-up
  SuspensionAdminService  SuspendStream              suspend-stream
                          SuspendAggregate           suspend-aggregate
                          ResumeSuspension           resume-suspension
  StreamAdminService      Republish                  republish
  EditionAdminService     ForkStream                 fork-stream
                          ListEditions               read-editions
                          EndEdition                 end-edition
                          EndStream                  end-stream
  grpc.health.v1.Health   Check, Watch               read-health
  AdminRegistryService    ListAdminRegistrations     read-registrations
  PurgeAdminService       GetPurgeReach              read-purge-reach
```

- **What each component serves.** Every runtime that keeps dead letters
  provides the DLQ admin, and every runtime that reports readiness the
  readiness admin (decisions 14.132 and 14.162). The suspension admin is
  provided by every runtime that runs an event handler; the stream admin
  by the runtime that owns an aggregate's events (a distributed
  aggregate's coordinator; angzarr-embedded for every aggregate it
  registers); the edition admin as edition-meta-events.md §5 says.
- **Permissions are open names** (the `AdminOp` ruling of 14.162, made
  normative here): the table's names are angzarr's, and an application
  adds its own for the admin services it adds. A method with no
  permission mapped is denied.
- **What an event reached** (decision 14.174). The admin surface answers
  "everything caused by event E": the process manager events whose EventCause
  names E, and the events, dead letters and, where a message outbox is
  composed, its pending messages, whose input's produced provenance names E,
  each component answering from its own store by its causation index
  ([identity-and-streams.md](identity-and-streams.md) §7). It is how an
  operator learns what a purge reached: no propagation log and no recipient
  list is kept, since causation already holds it. After a purge its reach is a
  cause-linked chain (decision 14.174): the query starts from the EventRef the
  purged stream's sequence-0 `StreamClosed` records (`purge_event`) and is
  followed recursively, each thing found asked in turn. A downstream
  `StreamClosed` it meets is a stream that was purged too, sent the purge
  meta-event by an event handler ([bus-interface.md](bus-interface.md) §7.1),
  its meta's causation naming the upstream purge, and the walk goes on from
  the purge event it records. Pointers run from downstream to upstream, as
  causation does. Accepted cost: answering needs the causation index in every
  store along the chain, and the walk stops at a store that is gone or
  offline. It is served by the admin application,
  `PurgeAdminService.GetPurgeReach` (§6; decision 14.182), not by
  `EventQueryService`, which is a query service, not the admin surface.
- **Who called** goes to the security log, never into the data
  ([identity-and-streams.md](identity-and-streams.md) §8): not into a
  dead letter's replay record, a suspension or a registration.

## 2. Distributed: the admin application

### 2.1 What it is, and where its protos live

The admin application is an application of its own, deployed as its own
container beside the components. It holds each component's admin
registration (§2.2), learns what each serves by reflection (§2.3), keeps
the registrations alive on a lease (§2.4), and forwards an authorized
human's admin call to the component it names (§2.5). It runs no
component and keeps no event, letter or position: what it forwards is
answered by the component, from the component's own state.

Its protos live in the distributed transport's package,
`io.angzarr.transport.distributed.v1` (`admin_registry.proto`), and its
keys in that package's `DistributedReason`, because the admin
application exists only in the distributed transport: angzarr-embedded
has none (§3), so nothing of it belongs in core, and it sits beside the
admin services it forwards. Not a package of its own, because it adds
two services (its registry and its purge query, §6) and six keys and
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

Whether an instance is still there is angzarr's one liveness API's
outcome ([liveness.md](liveness.md)): each instance is a holder, the
admin application its watcher, and the admin application acts on
`alive` and `lost` alone. Its default mechanism is `heartbeat`, the
lease: `RegisterAdmin`, the same request as the
registration, is the renewal, sent every `heartbeat_interval` (10 s by
default) on the host's timer; the admin application's `lease` (30 s by
default) is answered with each. A registration not renewed by its
lease's end is dropped: the instance is no longer a target, and a call
naming a component with no live instance left is NOT_FOUND
`DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED`. An instance that stops
calls `DeregisterAdmin` once its readiness has gone NOT_SERVING
([health.md](health.md) §2, shutdown), so it leaves at once. The
registrations are the admin application's memory, kept in no store: a
restarted admin application is refilled by the next renewals, each
registering anew, so the admin application is a plain gRPC and web
application that uses no angzarr store, aggregate or event.

The host may select another mechanism (`liveness.mechanism`,
[liveness.md](liveness.md) §1). Under `health` the admin application
watches the instance's liveness at its admin address; under `keepalive`
it holds a channel to the admin address with HTTP/2 keepalive, where no
terminating proxy sits between. Under either, `RegisterAdmin` is sent at
the instance's start and again whenever its channel to the admin
application comes back up, which is what refills a restarted admin
application; `lost` drops the instance as the lease's expiry does.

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

### 2.5 Forwarding a human's call

The admin application serves, to humans, every service it learned (§2.3)
and its own `ListAdminRegistrations` and `GetPurgeReach` (§6), and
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
- **What is not forwarded.** The human's credentials (the
  `authorization` metadata, a client certificate) never leave the admin
  application; the call reaches the component under the admin
  application's identity. The two target keys are removed too.

### 2.6 Authentication and authorization

Every human call is authenticated and authorized at the admin
application, before anything is forwarded:

- **Authenticated** by the deployment's identity provider: a bearer token
  (RFC 6750) in the `authorization` metadata, validated against the
  provider's issuer and keys, or a client certificate. A call with no
  credential, or one that does not validate, is UNAUTHENTICATED, the
  status alone, and nothing is forwarded.
- **Authorized** per method, by its permission (§1), against the
  deployment's grant of permissions to the caller (the admin
  application's configuration). A caller not allowed the method is
  PERMISSION_DENIED, the status alone, as every denied call is answered
  (decisions 14.143 and 14.162, A3), and nothing is forwarded.
- **Logged.** Each call, allowed or denied, goes to the security log
  with who called, the method and the target.
- **No trusted network.** No caller is admitted for where it calls from
  (14.162's token-gate ruling, made normative here): a listener declared
  loopback ([reason-keys.md](reason-keys.md) §10.51) admits no admin call
  without its credential.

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
  network it calls from. It does not authorize the human again: the
  admin application did, and the human's credential never reaches it.
- **Health is served here too**, so the admin application, and through it
  a console, reads the same `angzarr-liveness` and `angzarr-readiness` a
  probe reads.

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
  UNAUTHENTICATED    a human call with no valid credential, the status
                     alone
  PERMISSION_DENIED  a caller not allowed the call, the status alone
```

([reason-keys.md](reason-keys.md) §12.5 to §12.10.) None of these is
ever a dead letter's reason.

## 3. Embedded: the internal admin API

angzarr-embedded has no admin application, no admin registration and no
forwarding. Its admin surface (§1) is an internal API of the runtime
that the host, the application embedding it, calls directly in process:
the same operations, with the same semantics, answers (core's messages)
and keys as the services' design docs give, for every component the
application runs. The host is the caller, so the runtime authorizes no
one: a host that exposes an operation to people (a console of its own,
or the transport's admin services served on a listener of its own,
decisions 14.132 and 14.162) authenticates and authorizes them itself.

**An event handler's dead letters.** The replay of a letter is handed to the
handler its `source_component` names by the bus that feeds it, as an event is,
under the same failure setting and the same park, halt and suspension rules
([dlq-admin.md](dlq-admin.md) §4). A replay is recorded FAILED
`ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN` only when the application runs
no component of that name and kind. (Whether a replay of an event the handler
already handled is delivered again is the coordinator's rule for every event
handler, a decision of its own.)

## 4. The suspension RPCs

`SuspensionAdminService` carries bus-interface.md §6.1's three
operations, their semantics, permissions and keys unchanged:

```text
  SuspendStream(SuspendStreamRequest) -> Suspension
      POST /v1/admin/suspensions:suspend-stream      suspend-stream
  SuspendAggregate(SuspendAggregateRequest) -> Suspension
      POST /v1/admin/suspensions:suspend-aggregate   suspend-aggregate
  ResumeSuspension(ResumeSuspensionRequest) -> Empty
      POST /v1/admin/suspensions:resume              resume-suspension
```

- **The answer.** SuspendStream and SuspendAggregate answer the
  suspension in place, core's `Suspension` (its component, empty for
  every handler; its stream, a Cover in its edition, or, unset, its
  aggregate, suspended whole), the same whether it was put in place now or was already.
  They answer once no step of the scope is in flight (§6.1). Every
  method answers its plain result (decision 14.106).
- **An unset component.** In angzarr-embedded, every event handler the
  application runs that reads the aggregate. A distributed coordinator
  runs one component, so an unset component is its own, and a
  suspension of every handler in a distributed deployment is one call
  per handler, each forwarded to that handler's coordinator. A set
  component the runtime does not run is NOT_FOUND
  `ANGZARR_REASON_COMPONENT_NOT_FOUND`.
- **A malformed request.** A missing aggregate, a SuspendStream with no
  stream or its stream's root unset or not 16 bytes, a component set but
  empty: INVALID_ARGUMENT
  `ANGZARR_REASON_SUSPENSION_REQUEST_INVALID` (`field`).
- **Other failures**, as §6.1 has them:
  `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD`,
  `ANGZARR_REASON_SUSPENSION_NOT_FOUND` and PERMISSION_DENIED; the store not answering,
  `ANGZARR_REASON_STORE_UNAVAILABLE`.
- **What is suspended is read in readiness.** A handler's suspensions
  are in its `ComponentReadiness` (`suspended_streams`,
  `suspended_aggregates`); there is no list method of its own.

## 5. Republish

`StreamAdminService.Republish` is bus-interface.md §16.10's republish
from a point (2), decided on the aggregate's coordinator: it republishes
an aggregate's stored events onto the bus, so every subscription
receives them again as ordinary deliveries. Its permission is
`republish`; its path `POST /v1/admin/streams:republish`.

- **What.** Its scope is a oneof (decision 14.180): one stream, named by
  its Cover (`stream`), in its edition, or every stream of an aggregate
  in one edition (`filter`, an `AggregateFilter` of aggregate and
  edition; unset edition: main), from `from_sequence` to before `to_sequence`
  (unset: each stream's head, read when that stream's republish starts).
  A stream at or past its end publishes nothing and is answered with
  `published` 0.
- **How.** A stream at a time, its events read through the reads engine
  and published within the bus's publish credit, each as the
  aggregate's post-persist publish would publish it. One
  `StreamRepublish` is streamed as each stream ends: its cover, the
  first sequence published, the sequence after the last
  (`next_sequence`, where a cancelled republish starts again), the count
  published, and the progress, `done` of `total`.
- **Safe by construction.** Each subscription settles what is below its
  mark without its handler and fills what it was missing; a republish
  hands no handler an event it already handled.
- **Cancelling** ends the call after the event in hand; the answers
  already streamed say where each stream stopped.
- **Failures.** A missing or malformed field (no scope, no aggregate, no
  `from_sequence`, a stream's root unset or not 16 bytes, an edition set
  but empty, a
  `to_sequence` below `from_sequence`): INVALID_ARGUMENT
  `ANGZARR_REASON_REPUBLISH_REQUEST_INVALID` (`field`). An aggregate
  whose events the runtime does not own: FAILED_PRECONDITION
  `ANGZARR_REASON_REPUBLISH_AGGREGATE_NOT_OWNED` (`aggregate`). The read
  service or the store not answering: UNAVAILABLE
  `ANGZARR_REASON_STORE_UNAVAILABLE`. A caller not allowed it:
  PERMISSION_DENIED.
- **In angzarr-embedded** it is the internal API's `republish` (§3), as §16.10
  describes its twin: each subscription is told of the scope's stored events
  again from `from_sequence`, and drops what is below its mark.

## 6. What a purge reached

`PurgeAdminService.GetPurgeReach` answers what a purge reached, or, asked
before the purge, what it would leave undelivered (§1;
decisions 14.174 and 14.191), as the admin application's own RPC (decision 14.182):
it is served by the admin application, never forwarded to one
component, because its answer runs through many components' stores.
Its permission is `read-purge-reach`; its path
`POST /v1/admin/purges:reach`.

- **Before a purge.** A purge waits for nothing and erases what is not yet
  sent ([bus-interface.md](bus-interface.md) §7), so an operator can look
  first. Asked of a stream not purged, the answer leaves `purge_event` unset
  and lists in `reached` what the stream's events caused that is still
  undelivered: each message pending in a message outbox, which the purge would
  erase, and each kept dead letter. Where a handler sends directly there is no
  such list ([policies.md](policies.md) §5): an output not yet taken is made
  again from its event, which its handler is behind on. Asking changes nothing
  and holds nothing: more may be recorded before the purge runs. Whether to go
  on, and asking the operator to confirm, is the operator's tool's. Handlers
  merely behind on the stream are ListBehindStreams' answer
  ([readiness-admin.md](readiness-admin.md) §5).
- **After it: what.** The request names the purged stream by its Cover, in its
  edition (unset: main). The answer (`PurgeReach`) is the chain as found: the
  purge event the stream's sequence-0 `StreamClosed` records (`purge_event`),
  and each thing found (`PurgeReached`): its cause, the component whose store
  answered it, and what it is, a stored event, a message pending in a message
  outbox by its id, or a kept dead letter by its id in that component's store.
  The order is the order found, each after its cause.
- **How.** From the purge event, each store is asked by its causation
  index what it holds caused by the event in hand
  ([identity-and-streams.md](identity-and-streams.md) §7), and every
  event found is asked in turn. A downstream `StreamClosed` found is a
  stream purged too: it is reported as the EventRef its purge event has
  (`purge_event`), never as sequence 0, and the walk goes on from that
  EventRef, which is what its own effects name as their cause.
  Which call the admin application makes of another process's store is
  OPEN until the distributed runtime resumes (decisions 14.182 and
  14.191): no admin service of a component answers by causation yet. Until
  one does, every such component is listed in `unanswered`.
- **Where it stops.** A component whose store does not answer is listed
  in `unanswered`, and nothing beyond it is followed: the accepted cost
  of keeping no propagation log (§1).
- **What it proves.** It answers what is still linked, not that nothing
  else exists: a thing whose record of its cause was itself erased, a
  component in `unanswered`, and an effect outside angzarr are not in it.
  It is no proof that an erasure is complete.
- **A stream not purged with nothing undelivered** answers nothing, and
  that is an answer, not an error, so a mistyped root looks the same.
- **Failures.** UNAUTHENTICATED and PERMISSION_DENIED as every human call
  (§2.6). A malformed request (a stream with no aggregate, or a root unset or
  not 16 bytes): INVALID_ARGUMENT `ANGZARR_REASON_PURGE_REACH_REQUEST_INVALID`
  (`field`; decision 14.200).
- **In angzarr-embedded** it is an operation of the internal admin API
  (§3), walking the runtime's own stores, with the same answer.
