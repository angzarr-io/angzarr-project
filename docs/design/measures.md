# Measures

What angzarr reports through OpenTelemetry, and how its own program sends it. Rules MANAGE-MEASURE-001 to -008. Names of ours are under `angzarr.`; a name of
OpenTelemetry's [conventions](https://github.com/open-telemetry/semantic-conventions) (1.46.0) is used as it is. No stream, id, root, word of a message, address or login is in any
of them. A series is made only for what the attributes below name.

## 1. All of them

| Name | Kind, unit | Attributes | What it says |
|---|---|---|---|
| `angzarr.event.lag` | histogram, `s` | `angzarr.handler.name` | from an event's recording until the handler had handled it: a slow database shows in it too (§2) |
| `angzarr.event.duration` | histogram, `s` | `angzarr.handler.name`, `angzarr.target`, `angzarr.outcome`: `handled`, `failed`, `away`; `error.type` | how long a handler takes with an event, each try, once for each target (§4) |
| `angzarr.event.duplicates` | counter, `{event}` | `angzarr.handler.name`, `angzarr.outcome`: `skipped`, `discarded` | events that came twice ([readiness-admin.md](readiness-admin.md) §6.1) |
| `angzarr.message.duration` | histogram, `s` | `angzarr.aggregate`, `angzarr.message.type`, `angzarr.outcome`; `error.type` | how long commands and facts take, each once; one that was turned away as busy too (§4) |
| `angzarr.logic.duration` | histogram, `s` | `angzarr.component.name`, `angzarr.aggregate` of an aggregate's; `error.type` | how long the business logic alone takes, each call (§4) |
| `angzarr.event.recorded` | counter, `{event}` | `angzarr.aggregate` | events that were recorded (§2) |
| `angzarr.outbox.entries`, `angzarr.outbox.oldest_age` | gauges, `{entry}`, `s` | `angzarr.handler.name` | what waits, and the oldest (§6 there) |
| `angzarr.dead_letters.entries`, `angzarr.dead_letters.oldest_age` | gauges, `{entry}`, `s` | `angzarr.handler.name` | what has failed, and the oldest (§6 there) |
| `angzarr.handler.suspended` | gauge, 1 or 0 | `angzarr.handler.name` | whether it is suspended |
| `angzarr.runtime.condition` | gauge, 1 or 0 | `angzarr.condition` | whether a condition holds ([health.md](health.md) §3) |
| `angzarr.bus.connected` | gauge, 1 or 0 | `messaging.system.name` | whether the broker is connected |
| `angzarr.bus.disconnects` | counter, `{disconnect}` | `messaging.system.name`, `error.type` | connections to the broker that were lost |
| `angzarr.component.lost` | counter, `{loss}` | `angzarr.component.name`, `angzarr.reason` | how often its business logic in another process ended or went away |
| `angzarr.store.duration` | histogram, `s` | `angzarr.store.operation`: `load`, `write`, `other`; `error.type` | how long the store takes, each call (§4) |
| `angzarr.store.write.wait_time` | histogram, `s` | `error.type` | with SQLite: how long a write waited for its turn (§4) |
| `angzarr.serialization.time` | counter, `s` | `angzarr.serialization.operation`: `encode`, `decode`; `angzarr.serialization.peer`: `store`, `component`, `coordinator`, `broker` | the time that went into encoding and decoding messages (§4) |
| `angzarr.refusals` | counter | `angzarr.message.type`, `error.type` | commands refused |
| `angzarr.relaunch_failed` | counter | `angzarr.component.name`, `error.type` | children launched again that did not come up |

The attributes have the names that logs and traces use: [logging.md](logging.md) §2. Until that is built for measures `[proposed]`, Rust's are the last word of each (`component` for `angzarr.component.name`, `aggregate`, `handler`, `operation`, ...); `error.type`, `messaging.system.name` and
those of `angzarr.serialization.time` are as here. `angzarr.component.name` is `agg-stock` where `angzarr.aggregate` is `stock`, so what is of an aggregate has the latter in every measure, and a panel joins on it.

`error.type` is a failure's code, wherever a measure has it, as in a trace's step; it is there only if something failed. In `angzarr.refusals` it is the refusal's type. So `angzarr.relaunch_failed` has it and no `angzarr.reason`.

## 2. Is it late (MANAGE-MEASURE-005)

- **`angzarr.event.lag`** is taken once for each event that a handler has handled, as its position is saved: the clock now, less the time at which the event was recorded, and never less than 0.
  The event's time is taken before the logic decides on it and the store writes it, so a slow write or a slow database makes every handler look late: where `angzarr.message.duration` and `angzarr.store.duration` rise with it, it is not the handler.
  Not from the commit on: nobody knows that time as the event is written.
  Not taken: a try that failed, an event skipped as a repeat. One that was caught up or put back is as old as it is, which makes a peak.
- **It errs low for a handler that follows few of its aggregate's types** (C-2502, not built). An event that the handler passes over by its type is counted too, mostly with a time near 0: neither the handler's description nor its answer
  says which types it follows, so the coordinator cannot tell. Where it follows one event in a hundred, each of its own can be ten minutes late while the 95th percentile stays near 0. So an alarm on lateness goes by
  `angzarr.outbox.oldest_age` as well `[proposed]`.
- Two machines' clocks are compared where the handler is in another program.
- An event that waits is in no histogram yet. That one shows in `angzarr.outbox.oldest_age`. Behind a broker this is the age of the oldest event that the copy was brought and has not handled: one that waits for its turn, that the handler is at, or whose stream is held.
  What the broker has yet to bring shows in the broker's own queue, and so does what a stopped or suspended stream gave back to it.
- Buckets reach from 10 ms to a day `[proposed]`: 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30, 60, 300, 900, 3600, 14400, 86400.
- **`angzarr.event.recorded`** (MANAGE-MEASURE-008) counts the events of a step once the store has them, under the aggregate whose they are; a stream's end is one of them, a delete is none. Where the answer to a write was lost, its events are counted as the same call finds them on its next try; if it makes none, they never are. Beside the count of `angzarr.event.lag` it says whether a handler keeps up.
- **What sends to a broker is no handler** `[proposed]`. It is in no `angzarr.event.*`, or it would hide how late the application's own handlers are. How late it is itself shows in
  `angzarr.outbox.*`, where it stands under the name of its entries.
- `angzarr.handler.suspended` is given for every handler from the start, 0 or 1, not only once one is asked for `[proposed]`. Else a suspended handler without events has no series after a restart.

## 3. Is something away (MANAGE-MEASURE-005)

- **`angzarr.runtime.condition`** has one series for each condition of [health.md](health.md) §3, in small letters without the prefix (`unwritable`, `store_damaged`, ...), 1 while it holds for any store or component. Which one it is, the
  alert says. All are there from the start with 0.
- **`angzarr.bus.connected`** is 0 until the first connection stands. In process there is no broker, and no series. Who holds the connection reports it: angzarr's own program, or
  the host for one that it brings.
- **`angzarr.bus.disconnects`** counts a connection that stood and was lost, not each try to make it again. It shows one that comes and goes between two collections. A feed's loss counts here too;
  there is no measure of failed serves beside it.
- **`angzarr.component.lost`** has five reasons:

| `angzarr.reason` | |
|---|---|
| `exited` | the process ended by itself, a crash included |
| `unhealthy` | it was stopped, since its health was failing for the whole grace |
| `disconnected` | the connection to it broke, and the process is not ours to watch |
| `refused` | it came up as something else than before, or is set up wrongly. One loss until one comes up again, however often it is launched; `angzarr.relaunch_failed` counts the launches |
| `given_up` | it is not launched again: a person is needed. Counted beside the loss that led to it |

  A stop that was asked for is no loss.

## 4. Why did it fail (MANAGE-MEASURE-006)

- **`angzarr.outcome` `away`** of an event: what it needs is away, and it has not failed (BUS-AWAY-001). `error.type` says what.
- **`angzarr.target`** is the aggregate that a message of the try went to: a name from the declarations, never an id. A try is counted once for each, with how that one took its message, or, of several messages to it, the one furthest from handled. If the handler's own logic failed, or nothing was sent,
  it is counted once without `angzarr.target`. So the measure counts tries at targets; how many events were handled is the count of `angzarr.event.lag`.
- **A crash** is `ANGZARR_REASON_HANDLER_PANICKED`, logic that panicked and was caught, or `broken-off`, a call that had begun and ended with no answer, as when its process ends. Logic that is not there is `away`, with `transport` or `not-running`.
- **A crash of a command's or a fact's logic** is in `angzarr.logic.duration` at every try, though a later try gets through; the message itself is counted once, as it ended. If the program ended at the first try and the message then fails for good, its end has `broken-off`.
- **A call that was turned away** is in `angzarr.message.duration` as `failed`, with `ANGZARR_REASON_COMPONENT_BUSY` or, as the program stops, `ANGZARR_REASON_COMPONENT_STOPPED`. It is quick, so whoever asks how long commands take asks for `accepted` alone.
- **A call that was let in and left without an answer** is there too, once, as `failed`: with `ANGZARR_REASON_COMPONENT_STOPPED` if the program's stop cut it off, and else with `cancelled`, its caller having left. So is the call of the logic that was under way for it.
- **`angzarr.logic.duration`** is one call of an aggregate's or a handler's own code, each try, and for code in another process with the way there and back. Not in it: reading the history, translating old events, the write. A refusal is an answer and no failure. A call that found nobody there counts too, with that cause. One that was not made, since the one before it still runs past its limit, does not.
- **A code that stands for several causes** gives its cause instead: of `ANGZARR_REASON_HANDLER_UNAVAILABLE` a crash, the time limit and a call that broke off are told apart ([reason-keys.md](reason-keys.md) §10.8).
- **`angzarr.store.duration`** is one call of the store, with its wait for a connection and for locks: `load` a stream's history, `write` a step's one write, and `other` the rest. It is not
  `db.client.operation.duration`, which is one operation of the database.
- **`angzarr.store.write.wait_time`** is how long a write waited until it was its turn, a part of that `write`. SQLite takes one write at a time, and its store alone says when that was. A write that never had its turn is there as well, with all the time that it waited and its failure's code.
- **`angzarr.serialization.time`** says how much of the time went into making messages into bytes and back, in seconds since the start: beside the sums of `angzarr.message.duration` and `angzarr.event.duration` it is the part of their time. `angzarr.serialization.peer` is whom they were for or from: the `store`,
  business logic in another process and its upcaster (`component`), the `coordinator` of another component, or the `broker`. It is a counter, as what is told at once is the sum of one turn of a call, of all the events of a history that were read together for one, and no duration of anything.
  - It costs two readings of the clock for each message that goes over gRPC or a broker, and for each read and write of the store, however many events; and one measurement for each turn.
  - Not in it: what a component's own program does with its messages, which is in `angzarr.logic.duration`, in the same process or another; a caller's message as it comes in and its answer; and what gRPC itself does, which also is in the time of the call.
- **The store's own codes** `[proposed]`. A driver's failure without an answer from the server is not one code but told apart: `angzarr-store-postgres-unanswered` (the server is silent past the limit), `angzarr-store-postgres-connect-refused`
  (no connection was made), `angzarr-store-postgres-pool-timed-out` (all connections stayed in use). `angzarr-store-postgres-driver-failed` is what is left.

- **A handler gives its failures codes of its own**, and may give a text for one. What is not shaped as a code (letters, digits, `-`, `_` and `.`, at most 100) is `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR` here `[proposed]`; the
  dead letter and the log have the text.

## 5. There is no measure of failed publishes

A publish that fails is an alert and an error log at each failed try, with the event's code ([bus-interface.md](bus-interface.md) §15.6). As a measure it adds nothing: a broker that is away shows in `angzarr.bus.connected`, and
one that is there and does not take an event in `angzarr.outbox.oldest_age` of what sends to it, which is also right after a restart, as a count of tries is not.

## 6. Sending from angzarr's own program (MANAGE-MEASURE-007)

A program that embeds angzarr hands in its meter and its listener, and sends where it likes, unless angzarr's ready-made start starts it, which heeds the same settings as follow here. The coordinator's own program is a host itself, so it reads OpenTelemetry's
[standard variables](https://opentelemetry.io/docs/specs/otel/protocol/exporter/), under their names and with their meaning:

| Variable | Here |
|---|---|
| `OTEL_EXPORTER_OTLP_ENDPOINT`, and the one for `_TRACES_` or `_METRICS_` alone | where measures and traces go. **Where neither is set nothing is sent**, no connection is made and nothing is looked up. The standard would try `localhost:4317`; in most pods nobody is there |
| `OTEL_EXPORTER_OTLP_HEADERS` and the ones for one signal | sent along; often a password |
| `OTEL_EXPORTER_OTLP_PROTOCOL`, `_TIMEOUT`, `_CERTIFICATE` | as the standard says; the protocol is `grpc` unless set |
| `OTEL_EXPORTER_OTLP_COMPRESSION` | nothing is compressed `[proposed]`: whoever asks for it is sent all the same, uncompressed, which every receiver takes, and one warning says so |
| `OTEL_TRACES_EXPORTER`, `OTEL_METRICS_EXPORTER` | `none`: that one is not sent |
| `OTEL_BSP_SCHEDULE_DELAY` | how long a step waits at most for others to be sent with it: 5 seconds unless set. The other `OTEL_BSP_` variables are not heeded `[proposed]` |
| `OTEL_METRIC_EXPORT_INTERVAL` | how often measures are collected: a minute unless set |
| `OTEL_TRACES_SAMPLER`, `OTEL_TRACES_SAMPLER_ARG` | which traces are recorded: all, or as the sender decided, unless set |
| `OTEL_SERVICE_NAME`, `OTEL_RESOURCE_ATTRIBUTES` | override what follows |
| `OTEL_SDK_DISABLED` | `true`: nothing is sent |

- An empty variable counts as not set, as the standard says. There are no variables of angzarr's own for this.
- **`service.name`** is the component's name (`agg-order`, `policy-order-inventory`), `service.version` angzarr's release, `service.instance.id` new at each start `[proposed]`.
- **The program's log is not sent this way**, nor as part of a step. It goes to its standard output, as always.
- **A program that sends says so** in its log as it starts, with the scheme, host and port that it sends to, and no more of the address `[proposed]`.
- **Nothing waits for the collector.** Sending is on a task of its own, with the standard's limits on time and on what is held back; what does not fit is dropped. While the collector is away a
  warning is logged at the first failed try and once when it is back `[proposed]`, no alert, and readiness and liveness do not change. At a stop what is left is sent within the time that
  the stop has, and not longer.
- **A value that cannot be used** keeps no program from starting `[proposed]`: that signal is not sent, and an error in the log names the variable, not its value.
- **Secrets.** No header's value, and no address with a login, is in a log, an error or a measure.

## 7. Alerts beside them

A measure does not replace an alert. The measures show since when, and how often; the alert says which, and why.

- **A broker's connection that stays down** is alerted at every failed try after the few quick ones, for every broker, and also where nothing is being recorded (C-1523, C-2500).
  Quick goes by time: a try is quick for 5 seconds from the loss `[proposed]`, as long as the three tries on the curve of [bus-interface.md](bus-interface.md) §2.2 take. A broker that was started again is back by then, however often its client tried.
  A client that its host lets give up is alerted once as it does, however soon, and the alert says that it is tried no more `[proposed]`.
- **A database that is away at the start** likewise, for as long as it lasts (C-2107).
- **Business logic that is not launched again** is alerted once, with the component and why (C-2501; [health.md](health.md) §7).
- **Prometheus' alert rules** (MANAGE-ALERT-001) are a chart of their own, `angzarr-alerts-prometheus` `[proposed]`, installed once for each Prometheus. Its thresholds and the labels of its `PrometheusRule` are values.

| Alert `[proposed]` | Fires | Threshold |
|---|---|---|
| `AngzarrHandlerFallsBehind` | the oldest event that waits is older | 300 seconds |
| `AngzarrTargetKeepsFailing` | a handler tries, and nothing gets through to a target, or through its own logic | 5 minutes |
| `AngzarrDeadLetters` | a handler has more dead letters | 0 |
| `AngzarrHandlerSuspended` | a handler is suspended | |
| `AngzarrBrokerDisconnected` | an application has no connection to its broker | 2 minutes |
| `AngzarrLogicCrashes` | the logic of a handler or an aggregate crashes, from the first time on and until 15 minutes after the last | |

  A crash that was caught is read from `angzarr.logic.duration`. A program that ended, and a crash of an upcaster, are read from the ends of events and messages instead: so the alert leaves out one that ended under a command which then got through `[proposed]`, for whoever restarts the program counts that.
  It names an aggregate by its own name (`stock`) and a handler by its component's (`policy-order-stock`), each once.

  Tries of one event can lie 10 minutes and more apart, so what looks for failed tries looks back 15 minutes, and as long for a success. So `AngzarrTargetKeepsFailing` fires 5 minutes after the first failure at a handler
  that had little to do, and up to 20 after the last success at a busy one.

  An alert names the application by the resource attribute `service.namespace`, which the application's chart sets, and which Prometheus puts before `service.name` in `job`. Two applications without it are one to the rules where their components have the same names.
  The alerts fall silent with the application or its collector; that these have ended is for Kubernetes' own alerts.
