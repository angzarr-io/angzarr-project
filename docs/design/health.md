# Health: liveness, readiness and the runtime's conditions

**Status:** normative (decision 14.164, the owner's ruling, 2026-12-15; no BEHIND, decision 14.166; a start that lists no stream, decision 14.199; the oversized write, decision 14.200). The statuses are `grpc.health.v1.Health`'s; the runtime's conditions are core's `RuntimeReadiness` (`io/angzarr/v1/types.proto`, the readiness region), answered by `ReadinessAdminService` ([readiness-admin.md](readiness-admin.md) §4); the two service names are `ChildProtocol.liveness_service` and `readiness_service` (`proto/io/angzarr/transport/embedded/v1/child_protocol.proto`). Scenarios: `features/coordinator-contract/runtime_health.feature` and `parity/host/supervision.feature`.

What a runtime (an angzarr-embedded application, a distributed
coordinator, a child) tells whoever probes it: whether to restart it,
whether to send it calls, and, per component, which failures are open
(whether it is current is asked of its coordinator, never probed: decision
14.166). After Kubernetes' liveness and readiness probes,
each under a name of its own.

## 1. The statuses

```text
  angzarr-liveness    restart me                 grpc.health
  angzarr-readiness   send me nothing for now    grpc.health
  ""                  the overall status:        grpc.health
                      NOT_SERVING when either
                      of the two above is
  ComponentReadiness  per component; read me     readiness admin
                      with care; never drains    (bus-interface.md §2.3)
```

- **Liveness, `angzarr-liveness`.** NOT_SERVING only for a failure a
  restart mends: the store's connection lost for good or needing a
  reopen (`RUNTIME_CONDITION_STORE_LOST`, §5) and a wedged writer of this
  process (`RUNTIME_CONDITION_WRITER_WEDGED`, §4). A wedged server sets
  nothing: its prober sees a call unanswered within its deadline. Never
  for a dependency that is down, a store that is full or locked by
  another process, or any component's condition: a restart mends none of
  those, and a liveness probe failing for them restart-loops the process
  ("Liveness probes must be configured carefully to ensure that they
  truly indicate unrecoverable application failure, for example a
  deadlock"; "Incorrect implementation of liveness probes can lead to
  cascading failures", Kubernetes,
  [Liveness, Readiness, and Startup Probes](https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/)).
- **Readiness, `angzarr-readiness`.** NOT_SERVING only while the runtime can
  serve nothing: it has not started or is stopping, or the business logic of
  none of its components can be reached. A store never changes it: while one
  is full, away or damaged, the calls that need it fail, and whoever sent them
  is told whether trying again helps (STORE-FAIL-001 and -002). Draining would
  free no disk, and nobody but this runtime could answer. The accepted cost: a
  load balancer keeps sending calls that are answered "try again". A runtime
  that is NOT_SERVING is drained, sent no new call, and not restarted ("If the
  readiness probe returns a failed state, the EndpointSlice controller removes
  the Pod's IP address from the EndpointSlices of all Services that match the
  Pod"; "you don't want to kill the application, but you don't want to send it
  requests either", Kubernetes, [Configure Liveness, Readiness and Startup
  Probes](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/)).
  A liveness failure alone leaves readiness as it is.
- **The overall status, `""`.** NOT_SERVING whenever liveness or
  readiness is, SERVING when both are. gRPC defines `""` as "the key for
  server's overall health status" and lets it be unhealthy "because it
  is not ready to take requests, it is shutting down or some other
  reason" (grpc,
  [doc/health-checking.md](https://github.com/grpc/grpc/blob/master/doc/health-checking.md)),
  and every default client reads it: `grpc_health_probe` without
  `-service`, Envoy's gRPC health check with no `service_name`, a
  Kubernetes gRPC probe with no `service` (`+default=""`). So a load
  balancer or client left on its default stops sending to a drained
  runtime.
- **Served on the admin address too.** A distributed component serves
  grpc.health.v1.Health with these statuses on its admin address as
  well, where the admin application forwards a console's Check and Watch
  to it ([admin.md](admin.md) §2.7; decision 14.167). Whether the admin
  application holds a component's admin registration is its lease's,
  never a status (§2.4 there).
- **Per component, `ComponentReadiness`, which never drains.** Whether it is
  suspended or disconnected, and what it failed on, are one component's
  ([bus-interface.md](bus-interface.md) §2.3) and touch no status: one handler's
  failure must not stop the runtime's commands, and a handler that is behind,
  or whose serve is rejoining (§6), makes nothing "not ready". No
  status and no condition says a handler is caught up: a probe is
  constant-cost and never consults the read service, and a host that wants to
  be sure asks for a catch-up ([readiness-admin.md](readiness-admin.md) §5;
  decision 14.166). A
  host or console that wants one of them to page someone reads
  `ComponentReadiness`.

## 2. The names, and the deployer's rules

**The names.** `angzarr-liveness` and `angzarr-readiness`, as Kubernetes
recommends: "You can set `service` to the value `liveness` ... and set
`service` to the value `readiness`", and, sharing a port with other
services, names of the form `myservice-liveness` (Kubernetes, Configure
Liveness, Readiness and Startup Probes). The `angzarr-` prefix keeps them
apart from an application's own services on the same health server.
Neither Kubernetes nor gRPC fixes a name: these are angzarr's, stated once
as `ChildProtocol.liveness_service` and `readiness_service` for every
language's generator to read, and the same in every runtime.

**Registered before serving.** A runtime registers both names on its health
service before its server serves, readiness NOT_SERVING
(`RUNTIME_CONDITION_STARTING`) and liveness SERVING, and `""` follows them: "If
the service name is not registered, the server returns a `NOT_FOUND` GRPC
status" (doc/health-checking.md), and a Kubernetes gRPC probe counts every error
as a failure ("There are no error codes for built-in probes. All errors are
considered as probe failures"). A health library that registers `""` SERVING at
its creation (tonic-health's `health_reporter`) is set explicitly before the
server serves. Readiness becomes SERVING once the runtime is started
(angzarr-embedded's `AppBuilder::start`; a coordinator, once bound to the bus)
and the logic of at least one component is reached (§1). A component that is
missing does not stop the start, and neither does a store whose server is away
or whose disk is full: the runtime starts, is ready, and keeps trying. The
accepted cost: a wrong address looks like a slow server. A store that proves
unfit when it comes back stops the runtime (STORE-OPEN-002). Readiness waits on
no catch-up and no resume: a start lists no stream (BUS-RUN-001), and takes calls
while what a crash cut off is given again (BUS-RUN-006), so its cost does not grow with the store.

**The deployer's rules.**

- A Kubernetes `livenessProbe` MUST name `angzarr-liveness` in its gRPC
  `service`. Left on `""`, it restarts the pod on every drain, a shutdown
  among them.
- A `readinessProbe` names `angzarr-readiness`, or leaves `""`, which
  follows it.
- A gRPC client's health checking (gRFC A17) or a load balancer may stay
  on `""` or name `angzarr-readiness`; never `angzarr-liveness`, which
  stays SERVING through a drain.
- Every probe call has a deadline ("a deadline should be set on the
  rpc", doc/health-checking.md): a Kubernetes probe's
  `timeoutSeconds`, a supervisor's own (§7).
- With no load balancer in front (one local daemon), readiness
  NOT_SERVING is still an outage for its callers; it avoids only the
  restart loop.

**Bind early, bound what comes first.** A runtime binds and registers its names as early as its host lets it,
before its start, which then runs with readiness NOT_SERVING and liveness
SERVING. Whatever a host does before it binds (the store's open, its migration
check, its lock) is each bound by a deadline of the host's, so it fails rather
than hangs. A host that cannot bound it, or that migrates before it binds, gives
its deployer a startup probe ("If a startup probe is configured, Kubernetes does
not execute liveness or readiness probes until the startup probe succeeds"): a
gRPC `startupProbe` on `angzarr-liveness`, its `failureThreshold` times
`periodSeconds` above the longest work before the bind, so liveness is judged
only once the runtime serves. A start lists no stream. What a crash cut off is given again beside
the calls that come in ([bus-interface.md](bus-interface.md) §2.4). That is no runtime
condition, and not what a startup probe waits for.

**Shutdown.** Readiness goes NOT_SERVING first (`RUNTIME_CONDITION_STOPPING`),
and `""` with it, before the runtime refuses a call, so gRPC clients and proxies
that watch health stop routing to it; then what is in flight and queued finishes
within the time the host gives. What is left is given at the next start (bus-interface.md §2.1). Liveness stays SERVING through the drain
(a supervisor ignores it during a stop it started, §7) and goes NOT_SERVING as
the server stops. Kubernetes already counts a terminating pod's endpoints not
ready ("Terminating endpoints always have their `ready` status as `false`", [Pod
Lifecycle:
termination](https://kubernetes.io/docs/concepts/workloads/pods/pod-termination/)),
but the removal reaches every proxy only after a delay, so a deployer behind a
Service gives the pod a `preStop` sleep of a few seconds before SIGTERM, and a
`terminationGracePeriodSeconds` above that delay plus the runtime's grace.

## 3. The runtime's conditions

The runtime's own readiness, `RuntimeReadiness`: the set of `RuntimeCondition`s
that hold, and for each one a failure set, that failure (`RuntimeFailure`: the
condition and the last failure seen that set or kept it, as a Diagnostic, and
for a condition judged per store the store, one failure per store, §4). The
runtime hands its host its `RuntimeReadiness` now and woken at a change, as it
hands each component's `ComponentReadiness`, and ReadinessAdminService gets
it ([readiness-admin.md](readiness-admin.md) §4).

| Condition | Holds while | Restart me | Send me no calls |
|---|---|---|---|
| `STARTING` | registered, not yet started | no | yes |
| `STOPPING` | shutdown has begun | no | yes |
| `UNWRITABLE` | a write failed in the unwritable class (§5), and no write has landed since; per store (§4) | no | no |
| `STORE_UNREADABLE` | a read failed in the unwritable class, and none has succeeded since; per store | no | no |
| `STORE_DAMAGED` | damage was found in the store while running (§5); alerted; per store | no | no |
| `STORE_LOCKED` | another process holds a store's write lock past the wedge bound; per store (§4) | no | no |
| `STORE_LOST` | the store's connection is lost for good or must be reopened (§5); per store | yes | no |
| `WRITER_WEDGED` | a write of this process holds a store's write lock past the wedge bound; per store (§4) | yes | no |
| `UNREGISTERED` | a component's descriptor is not held ([component-registration.md](component-registration.md) §5 to §8), or its business logic cannot be reached; per component | no | if the logic of no component can be reached |
| `UPCASTER_UNAVAILABLE` | a configured upcaster sidecar is unreachable or its descriptor not held ([upcasting.md](upcasting.md) §5 and §8) | no | no |

A condition is what the host and an operator read; what a probe reads follows
from the last two columns. A store on a server that is away is UNWRITABLE as a
full one is.

(Each is `RUNTIME_CONDITION_` and its name.) `STORE_DAMAGED` is alerted
at each call that meets the damage, and clears only when the store is repaired, or restored,
which needs a restart if the file was replaced; every other condition clears by itself, as
the table says. A condition never fails a call by itself: a call that
comes while one holds is attempted, and its own failure is its answer.
An upcaster that is away drains nothing: only what needs it fails, retryably.

## 4. Unwritable, and the wedge bound

**What sets UNWRITABLE: the store's medium, never contention.** A write
that fails in the unwritable class (§5): the medium refused it, full,
an I/O error, read-only, or cannot be opened. Lock contention (the
transient class: busy, locked, no pooled connection within its wait)
never sets it: contention passes, and counting it would raise alerts
under load. A restart frees no disk, so UNWRITABLE never takes liveness
down.

**The waiting work finds that it is over** (STORE-FAIL-001). A write that fails
is answered to its caller, UNAVAILABLE `ANGZARR_REASON_STORE_UNAVAILABLE`
("a write may or may not have landed"), and is neither kept nor retried by
the runtime: the caller sends it again under the same id, and one that had
landed is answered DUPLICATE. What the runtime tries again is the work of its
own that waits, such as an event whose handling could not be saved:

- **When.** On the backoff of bus-interface.md §2.2 (1 s at first,
  multiplied by 1.6, at most 120 s, a fifth taken off at random; the host's
  to override, waited out on the host's timer), with an alert at each try that
  fails. The delays start again from the first only when a write lands.
- **What ends it.** The first write that lands, the waiting work's or a
  caller's. The runtime writes nothing for the sake of finding out.

Each failed transaction is rolled back explicitly before anything else is asked
of the store (SQLite: after SQLITE_FULL or SQLITE_IOERR the transaction "may or
may not" have been rolled back, and the application should respond "by
explicitly issuing a ROLLBACK",
[lang_transaction](https://www.sqlite.org/lang_transaction.html)).

**While it holds, the bus takes nothing new that needs that store.** Every
serve whose handlers keep their records there stops taking deliveries
(bus-interface.md §2.1, step 1, without closing): nothing it took could be
recorded. No event has failed, so no dead letter is written (§2.2 there). When
UNWRITABLE clears, the serves take deliveries again from their positions.

**The wedge bound.** A write holding the store's write lock is in flight
from the moment it holds the lock until it commits or rolls back; waiting
for the lock is contention, never counted. The bound is k times the
store's lock wait (SQLite's `busy_timeout`, by default 5 s), k the
runtime's configuration `wedged_write_factor`, by default 3, at least 2
(below 2 is refused when the configuration is loaded,
`ANGZARR_REASON_CONFIG_INVALID`): past it, every other writer has already
given up on the lock at least twice. Judged on the host's timer.

- A write of this process in flight past the bound sets `WRITER_WEDGED`:
  liveness NOT_SERVING, for one store of several too, on that positive
  in-process signal only, never inferred from a result code. It clears when the
  write ends; a restart mends one that never does.
- This process's writes answered contention without a break for longer
  than the bound, while no write of this process holds the lock, set
  `STORE_LOCKED`: another process holds it, which a restart of this one
  does not mend, so never liveness. It clears when a write commits.

**Per store.** Every condition of a store is judged on that store alone, with
one `RuntimeFailure` for each store it holds for. The runtime watches the wedge
bound per named store, never once for the process: each store it opens gets its
own watch from its first open, a store opened lazily (at its first use)
included, and keeps it until the store is closed. `WRITER_WEDGED` and
`STORE_LOCKED` are each judged on one store's own writes and lock, and
aggregated across the stores: the condition holds while it holds for any store,
appears once in `RuntimeReadiness.conditions`, and has one `RuntimeFailure` per
store it holds for, naming that store (`RuntimeFailure.store`). Each store's
clears by itself as above; the condition clears when it holds for no store. So
the runtime's conditions name the wedged or locked store, and a store opened after the start
is watched as one opened at it.

## 5. The store's failures, by recovery

A store answers `StoreError` (angzarr core's angzarr-ports), its codes
`angzarr-ports-store-...` (key and args, decision 14.37). A failure to
answer is split into classes by what mends it, so that a runtime's
conditions and a coordinator's key follow from the class, whatever the
adapter.

**The classes.**

| Class | What it is | Variant | Recovery | The coordinator answers | The runtime |
|---|---|---|---|---|---|
| transient | contention, a timeout, a request dropped: it passes | `Unavailable { class: transient, cause }` | retry | UNAVAILABLE `ANGZARR_REASON_STORE_UNAVAILABLE` | nothing |
| unwritable | the medium refuses: full, an I/O error, read-only, cannot open | `Unavailable { class: unwritable, cause }` | retry | UNAVAILABLE `ANGZARR_REASON_STORE_UNAVAILABLE` | UNWRITABLE on a write, STORE_UNREADABLE on a read (§4) |
| damaged | the content is not what was written | `Damaged { cause }` | bug | DATA_LOSS `ANGZARR_REASON_STORE_DAMAGED` | at open, the start fails; running, STORE_DAMAGED, alerted |
| lost | the connection is gone, or must be reopened; a later success is not to be trusted | `Lost { cause }` | retry, by the caller, once restarted | UNAVAILABLE `ANGZARR_REASON_STORE_LOST` | STORE_LOST, liveness |
| oversized | the write is larger than the store takes: the component's answer, not the store, is at fault | `TooLarge { cause }` | bug | INTERNAL `ANGZARR_REASON_WRITE_TOO_LARGE` | nothing |
| refused at open | migrations not run; a backup the open must take cannot be created | `MigrationsPending { pending }`, `BackupUncreatable { target, cause }` | invalid | (at open only) | the start fails |

Codes: `...-store-unavailable` (its `class` arg `transient` or
`unwritable`), `...-store-too-large`, `...-store-damaged`, `...-store-lost`,
`...-store-migrations-pending`, `...-store-backup-uncreatable`.

**The reference adapter's table (SQLite), by extended result code**
([rescode](https://www.sqlite.org/rescode.html)). Every other adapter
maps its driver's codes onto the classes the same way, in its own
documentation.

| Extended result code | Class | Why |
|---|---|---|
| SQLITE_BUSY, SQLITE_LOCKED and their extended codes | transient | contention: a COMMIT answered BUSY "remains active and ... can be retried" (lang_transaction) |
| SQLITE_FULL | unwritable | the disk or a quota is full |
| SQLITE_TOOBIG | oversized | a value or a statement past SQLite's length limit: the same bytes are refused every time |
| SQLITE_IOERR and its extended codes, but for the three below | unwritable | the medium failed the call |
| SQLITE_READONLY and its extended codes, but for DBMOVED | unwritable | the file, its filesystem or the database is read-only |
| SQLITE_CANTOPEN, at runtime | unwritable | a file the store needs cannot be opened (a full or read-only directory) |
| SQLITE_READONLY_DBMOVED | lost | "the database file has been moved since it was opened": only a reopen mends it |
| SQLITE_IOERR_FSYNC | lost | after a failed fsync, a later success is not trusted: what the failed sync held may be gone; restart and reopen |
| SQLITE_IOERR_SHORT_READ | damaged | "might be due to a truncated file" |
| SQLITE_IOERR_CORRUPTFS | damaged | the filesystem is corrupt |
| SQLITE_CORRUPT and its extended codes, SQLITE_NOTADB | damaged | the file is not what was written |
| SQLITE_CANTOPEN, at open | refused at open | the store is not there to open (the start fails) |

- **The cause keeps the driver's whole code.** An adapter's `cause`
  carries the driver's full result code, never a part of it: SQLite's
  extended result code (SQLITE_IOERR_SHORT_READ, 522), not only its
  primary code (its low byte, SQLITE_IOERR, 10). The class is read from
  the whole code, as the table shows; an operator needs all of it.
- **Transient and unwritable.** The store may answer later; a write may
  or may not have landed. Retried as every retryable store failure is
  (reason-keys.md §10.9; bus-interface.md §2.2), the transaction redone
  whole (§4).
- **Oversized, the component's bug** (decisions 14.189 and 14.200). The same
  write is refused for its size every time, so it is never retried: the step
  fails, fatal, and lands nothing. An event handler's leaves a dead letter at once; an aggregate's is
  answered to its caller as the handler's bug; where an event handler sent the message, the
  event that led to it is dead-lettered at once, its sender's
  ([command-handling.md](command-handling.md) §3; decision 14.207). Never the store's failure: it sets no condition of the runtime, and
  stops no other write. Every store tells it apart from its other failures;
  the key names the component, the stream and the store's own cause.
- **Damaged, a bug's class.** Never retried in hope: an operator repairs or
  restores the store. Found at open, the open refuses it and the runtime
  does not start. Found while running, a call that met it is answered DATA_LOSS
  `ANGZARR_REASON_STORE_DAMAGED`; a delivery that met it ends there, never
  dead-lettered for it (the damage is the store's, not the handler's); and the
  runtime sets STORE_DAMAGED and alerts. Never liveness: a restart mends no
  damage. One event that does not decode is not damage: it stays `Unreadable`,
  that event's bug (decision 14.160).
- **Lost, liveness.** A store's pool never reconnects by design, and a moved
  file or a failed fsync needs a fresh open, so every later call on this
  connection would fail or could not be trusted. The runtime never retries it
  in place and never dead-letters for it (no dead letter could be written): a call
  is answered UNAVAILABLE `ANGZARR_REASON_STORE_LOST`, which its caller
  resends to the restarted runtime; a delivery is left unsettled, as a crash
  leaves it (bus-interface.md §2.1); and the runtime sets STORE_LOST, taking
  liveness down.
- **Refused at open.** The configuration or the machine is the operator's to
  fix, and the runtime does not start. What the host is told says what to do:
  `ANGZARR_REASON_STORE_UPDATE_NEEDED` for an update that the platform keeps for
  a step of its own, `ANGZARR_REASON_STORE_CONTENT_UNPLACED` and
  `ANGZARR_REASON_STORE_BEFORE_FIRST_RELEASE` for a store that this release
  cannot take over (reason-keys.md §10.87 to §10.89). A backup that cannot be
  made keeps its implementation's code (reason-keys.md §2).
- **Changed while running.** Another release has brought the store to its own
  format: nothing is written, the runtime stops, and its host is told that it
  must be restarted, `ANGZARR_REASON_STORE_FORMAT_CHANGED` (STORE-FORMAT-001).

## 6. A dead bus serve rejoins

A serve that ends on a failure (a transport that fails, a subscription
that cannot be reopened; bus-interface.md §2.1's crash) is started again
by the runtime that started it (angzarr-embedded's App, the distributed
coordinator), never by the host's code and never by a restart of the
process. It rejoins on gRPC's connection backoff (1 s initial, 1.6
multiplier, 0.2 jitter, at most 120 s, the host's to override, waited
out on the host's timer), and the backoff resets once the rejoined serve
receives its first message, as gRFC A17 resets its own
([A17](https://github.com/grpc/proposal/blob/master/A17-client-side-health-checking.md)).
Meanwhile:

- every handler the serve served reports DISCONNECTED
  (bus-interface.md §2.3; C-1523): what it is owed
  waits in the transport or the store, and the rejoined serve goes on with the
  events that the bus still holds; any other stream is caught up when an event
  of it arrives (bus-interface.md §2.1 and §16.4);
- the runtime's readiness is unchanged: commands, queries and every
  other serve go on, and the broker coming back, not a drain or a
  restart, is what mends it;
- each failure is reported, never discarded: to the host's report
  callback and as an error log; the loss of a broker's connection is counted in
  `angzarr.bus.disconnects` ([measures.md](measures.md) §3).

## 7. Children

A host supervises a child by its named statuses, never by `""`
([child-protocol.md](child-protocol.md) §2 and §8): the child's
readiness NOT_SERVING withdraws its calls; only its liveness failing, past
the failure threshold and for the whole grace, restarts it, with an
exponential backoff between restarts.

A child launched again that does not come up (it is not SERVING within
its start limit, it exits first, or its description is refused) is
stopped, and another is launched after the restart backoff's delay,
the component's calls failing retryably meanwhile. Each such failure is
logged and counted in the metric `angzarr.relaunch_failed` (attributes
`angzarr.component.name` and `error.type`, the failure's code), for an alert rule to fire
on a child that keeps failing to come back.

Each end of a child and each new launch is logged. After as many restarts as the host allows, or where a
child is set up wrongly ([child-protocol.md](child-protocol.md) §2), none is launched again: that is alerted once, with the component and why (C-2501), since it does not come
back without a person.

## 8. A process that something else runs `[proposed]`

A coordinator in a pod attaches to its business logic, and to its upcaster, which
Kubernetes starts, stops and restarts. It asks each the question that a host asks
its child, with the same interval, deadline and failure threshold
([child-protocol.md](child-protocol.md) §8), and nothing else says that a
process hangs: one call that takes long does not (C-2562).

- **While it hangs, it is given no work** (C-2560). The coordinator holds
  `UNREGISTERED` for the business logic, so it is not ready, or
  `UPCASTER_UNAVAILABLE` for the upcaster, which drains nothing (C-2563), and alerts
  once. At the first check that the process answers, all is as before.
- **The restart is the platform's** (C-2561). The coordinator says which process
  hangs, by two more names on the health service of its management port:
  `angzarr-component-liveness` and `angzarr-upcaster-liveness`. Each is NOT_SERVING
  while that process hangs and SERVING otherwise, so also before it has come up and
  once it has ended: whoever runs it sees that by itself. The two are no part of `""`.
- **The deployer's rule.** The `livenessProbe` of the business logic's container
  names `angzarr-component-liveness` at the coordinator's management port, which all
  containers of a pod share; the upcaster's names `angzarr-upcaster-liveness`. A
  developer who holds the process with a debugger takes the probe off.
- **The cost.** The answer is as good as the coordinator that gives it: one that is
  gone for longer than the probe waits has Kubernetes restart the business logic
  too, which had no work meanwhile.

Not chosen: that the process answers a probe itself. It listens on a Unix socket,
which Kubernetes cannot ask; a port of its own, or a command in its image, would be
one more thing that every author, in every language, has to get right.
