# The admin surface: the admin application and the internal admin API

**Status:** normative (decision 14.167, the owner's rulings, 2026-12-16). The admin application's registry is `io.angzarr.transport.distributed.v1.AdminRegistryService` (`transport/distributed/v1/admin_registry.proto`); the suspension RPCs are `SuspensionAdminService` (`suspension_admin.proto`), the republish RPC `StreamAdminService` (`stream_admin.proto`), beside `DlqAdminService` ([dlq-admin.md](dlq-admin.md)), `ReadinessAdminService` ([readiness-admin.md](readiness-admin.md)) and `EditionAdminService` ([edition-meta-events.md](edition-meta-events.md) §5). The suspension resource is core's `Suspension` (`io/angzarr/v1/types.proto`).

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
                          ListBehindStreams          read-readiness
                          CatchUp                    catch-up
  SuspensionAdminService  SuspendStream              suspend-stream
                          SuspendAggregate           suspend-aggregate
                          ResumeSuspension           resume-suspension
  StreamAdminService      Republish                  republish
  EditionAdminService     ForkStream                 fork-stream
                          ListEditions               read-editions
                          EndEdition                 end-edition
  grpc.health.v1.Health   Check, Watch               read-health
  AdminRegistryService    ListAdminRegistrations     read-registrations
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
- **Who called** goes to the security log, never into the data
  ([identity-and-streams.md](identity-and-streams.md) §8): not into a
  dead letter's replay record, a suspension or a registration.

## 2. Distributed: the admin application

### 2.1 What it is, and where its protos live

The admin application is an application of its own, deployed as its own
container beside the components. Each component instance holds a
registration stream open to it (§2.2); it learns what each serves by
reflection (§2.3), records who is connected in its admin registry, an
aggregate of its own (§2.4), and forwards an authorized human's admin
call to the component it names (§2.5). It runs none of the deployment's
components and keeps none of their events, letters or positions: what
it forwards is answered by the component, from the component's own
state. Its own store holds only the registry's events and the
registrations projection.

Its protos live in the distributed transport's package,
`io.angzarr.transport.distributed.v1` (`admin_registry.proto`: the
service, the registry's state, facts and events, and the projection's
anchor), and its keys in that package's `DistributedReason`, because the
admin application exists only in the distributed transport:
angzarr-embedded has none (§3), so nothing of it belongs in core, and it
sits beside the admin services it forwards. Not a package of its own,
because it imports nothing the transport package does not (decision
14.64: each transport imports only component and core).

### 2.2 Registration: a stream held open

At its start, once its admin server serves (§2.7), each instance of a
component opens `AdminRegistryService.RegisterAdmin`, a server-streaming
call, with its registered name, its kind, its admin address (a gRPC
target) and its instance id, a UUIDv7 it mints at its start, and holds
the call open until it stops. **The open stream is the registration.**
The admin application's address is the runtime's configuration, given
by its host; a runtime given none registers nowhere, and its admin
server still serves.

- **The first answer.** The admin application answers the stream's one
  message once the registration is recorded (§2.4): the registration as
  held, its connection id included. After it the stream sends nothing.
- **Reconnecting.** A stream that ends for any reason but the instance's
  own stop (the admin application restarted, a network break, keepalive
  failed) is opened again by the instance with the same request, on
  gRPC's connection backoff (1 s initial, 1.6 multiplier, 0.2 jitter, at
  most 120 s; [health.md](health.md) §4), the delays waited out on the
  host's timer and the call run on the host's executor: the runtime
  starts no timer or task of its own. Each opening is a new connection.
- **Stopping.** An instance that stops cancels its stream once its
  readiness has gone NOT_SERVING ([health.md](health.md) §2, shutdown),
  so it leaves at once.
- **An instance, not a component.** A component may run several
  instances (coordinator replicas); each holds its own stream under its
  own instance id and admin address.
- **Only framework components register.** RegisterAdmin takes a framework
  component's mTLS identity
  ([distributed-transport.md](distributed-transport.md) §1); any other
  caller is PERMISSION_DENIED, the status alone. A deployment that
  issues an identity per component holds the registered name to it.
- **A malformed request** (no component, a kind unspecified or an
  upcaster's, an admin address that is no gRPC target, an instance not
  16 bytes) fails the stream INVALID_ARGUMENT
  `DISTRIBUTED_REASON_ADMIN_REGISTRATION_INVALID`, nothing recorded.
- **Not the coordinator's registration.** "Registered" alone means a
  component's descriptor held by its coordinator
  ([component-registration.md](component-registration.md) §4). This is
  always called the admin registration.

### 2.3 Learning services by reflection

The admin application learns which admin services an instance serves
through gRPC server reflection, `grpc.reflection.v1.ServerReflection`,
the standard way: when a registration stream opens, it calls
`ServerReflectionInfo` at the admin address with `list_services`, and
records every service listed but `grpc.reflection.v1.ServerReflection`
itself. There is no list of services in the registration and none kept
by hand: what the component serves is what reflection answers.

- **Before the registration is recorded.** An admin address that does not
  answer reflection fails the stream UNAVAILABLE
  `DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED`: nothing is recorded, and
  the instance opens it again on its backoff (§2.2). So a registration
  also proves the admin address reachable from the admin application.
- **Read at each connection.** A reconnection reads the services again,
  so a component redeployed with other services is read anew.
- **Descriptors for a console.** The admin application serves
  `grpc.reflection.v1.ServerReflection` itself, answering the union of
  the services it forwards, their descriptors fetched from the
  components' reflection (`file_containing_symbol`), so a console or
  `grpcurl` decodes every forwarded answer, the Anys in a dead letter
  included, with no descriptor set shipped by hand.

### 2.4 The admin registry, keepalive, and a component that went away

**The registration adapter and the registry.** Two parts of the admin
application split the work, so the aggregate stays pure:

- **The admin registry** is an aggregate of the admin application
  (`agg-admin-registry`, aggregate `admin-registry`, one stream per
  component, rooted on its name; `AdminRegistryState`, its connected
  instances). It decides from its state and the input alone: it does no
  I/O and holds no timer or connection. It takes only facts, so it
  refuses nothing: `RecordAdminConnected` records
  `AdminInstanceConnected` (an instance's entry, replacing that
  instance's earlier one), and `RecordAdminDisconnected` records
  `AdminInstanceDisconnected` when the connection named is the
  instance's current one, and nothing otherwise (a late disconnect of a
  connection already replaced). A fact already recorded records nothing
  (decision 14.75). Its events are the record of who registered and when.
- **The registration adapter** is the edge: it holds the registration
  streams, their keepalive and reflection, and turns what it sees into
  those facts, sent through the registry's `Record` as external facts
  (`FactOrigin`, [identity-and-streams.md](identity-and-streams.md) §6.4;
  `external_id` the connection id with `:connected` or
  `:disconnected`, so a resent fact is deduplicated). It is no
  component of the four kinds: an outside source of facts, as a webhook
  is. It checks the request (§2.2) and reads reflection (§2.3) before it
  records the connection, so nothing malformed reaches the registry.
- **The registrations projection** (`projector-admin-registry-registrations`)
  builds the live registrations from the registry's events: what
  `ListAdminRegistrations` answers and what the forwarder routes by
  (§2.5).

**Keepalive finds a component that died.** A component that stops
cancels its stream (`ADMIN_DISCONNECT_CAUSE_CLOSED`); one that dies
cannot, so the stream carries standard HTTP/2 keepalive (gRPC's, gRFC
A8): each side pings the other every `keepalive_time` (20 s by default)
and counts the connection dead when a ping is unanswered for
`keepalive_timeout` (10 s by default); the admin application permits a
client's pings as often as every 10 s (its `min_time`), so the
component's pings are never refused as too many. Every value is a
default the host overrides. An HTTP/2-terminating proxy answers pings
itself, so keepalive would see the proxy, not the component: a
registration stream reaches the admin application with no such proxy
between (a TCP-level balancer passes the pings through). When a stream ends without its instance's
cancel (keepalive failed, the transport broke), the adapter records
`RecordAdminDisconnected` with `ADMIN_DISCONNECT_CAUSE_LOST`. A
component with no live instance left is no target: a call naming it is
NOT_FOUND `DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED`.

**A restarted admin application.** The registry's events survive a
restart; the streams do not. Every instance's stream broke when the
admin application stopped, and each opens it again on its backoff, each
a new connection recorded connected (C-1230). But an instance that died
while the admin application was down never reconnects, and no one
recorded it disconnected. So, after the start:

- the adapter waits the reconnect grace (`reconnect_grace`, the host's,
  120 s by default, the longest backoff delay, so every live instance
  has had a try), recording each connection as it opens;
- then it reads the registrations projection once and records
  `RecordAdminDisconnected` with `ADMIN_DISCONNECT_CAUSE_NOT_RECONNECTED`
  for each registration whose connection was opened before this start.

That read is the live registrations, one row per connected instance, so
its cost is the deployment's size, never the store's history: no event
is read and no stream listed, as decision 14.166 requires of a start. It
runs once, after the grace, never at the start itself, and the start
waits on none of it. Until the grace ends a registration whose instance
died meanwhile is still listed, and a call to it answers
`DISTRIBUTED_REASON_ADMIN_TARGET_UNREACHABLE`.

**Why a stream, not a lease or a health watch.** The connection is the
registration, so there is nothing to renew and no timer in the
component but its reconnect backoff; keepalive is the transport's own,
standard, liveness check. Health is still health's: the admin
application forwards `grpc.health.v1.Health` like any admin service
(§1), so a console reads each instance's liveness and readiness there,
and a connection's end says only that the stream ended.

### 2.5 Forwarding a human's call

The admin application serves, to humans, every service it learned (§2.3)
and its own `ListAdminRegistrations`, and forwards each call unchanged:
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
- **Which instance.** The live instances are the registrations
  projection's (§2.4). Named, that one. Unnamed, any live instance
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

**A bus-served handler's dead letters.** An event handler's letter is
replayed to it whether the runtime runs it inline or a bus subscription
of the application serves it: the replay of a letter whose
`source_component` the application serves on its bus is handed to that
handler through the subscription serving it, as that serve hands an
event, under the same failure setting and the same park, halt and
suspension rules, and its outcome is recorded as for an inline handler's
([dlq-admin.md](dlq-admin.md) §4). A replay is recorded FAILED
`ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN` only when the application
runs no component of that name and kind in either mode. (Whether a
replay of an event the handler already handled is delivered again is the
coordinator's rule for every event handler, a decision of its own.)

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
  every handler; its aggregate; its root, unset for the whole
  aggregate), the same whether it was put in place now or was already.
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
  root, a root not 16 bytes, a component set but empty: INVALID_ARGUMENT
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
`republish`; its path `POST /v1/admin/streams/{aggregate}:republish`.

- **What.** One stream (`root`), or every stream of the aggregate, in one
  edition (unset: main), from `from_sequence` to before `to_sequence`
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
- **Failures.** A missing or malformed field (no aggregate, no
  `from_sequence`, a root not 16 bytes, an edition set but empty, a
  `to_sequence` below `from_sequence`): INVALID_ARGUMENT
  `ANGZARR_REASON_REPUBLISH_REQUEST_INVALID` (`field`). An aggregate
  whose events the runtime does not own: FAILED_PRECONDITION
  `ANGZARR_REASON_REPUBLISH_AGGREGATE_NOT_OWNED` (`aggregate`). The read
  service or the store not answering: UNAVAILABLE
  `ANGZARR_REASON_STORE_UNAVAILABLE`. A caller not allowed it:
  PERMISSION_DENIED.
- **In angzarr-embedded** it is the internal API's `republish` (§3), as
  §16.10 describes its twin: each subscription's store transport
  delivers the scope's streams again from `from_sequence`, settling what
  is below its mark.
