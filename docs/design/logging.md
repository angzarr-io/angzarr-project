# Log lines, and the names in logs, traces and measures

Rule MANAGE-LOG-001 (`tracing.feature`, C-2627 to C-2630): every line is a fixed key with named fields, and a thing has one name
in every language, and in logs, traces and measures (ruling 896, 2026-12-31). The names in §2 are `[proposed]`. Not built: the last column of §2 has what Rust writes until it is.

## 1. A line

- **The key** stands where the interface has its message: small letters with `_` between the words (`event_without_handler`), the same each time and in every language `[proposed]`.
  What it means, and what to do about it, stands in the library's own documentation, not in the line.
- **The fields** hold every value, each under its name of §2. A field that does not apply is left out, and never empty `[proposed]`.
- **One interface** in each library, the standard one of its language (§3). The program decides where the lines go, in which form, and from which level on. A library adds no receiver and sets no level.
- **What a line may never hold** is said elsewhere, and holds for every field here: angzarr itself puts in nothing of what a message says ([ingesters.md](ingesters.md) §5 and §7), no secret ([measures.md](measures.md) §6).
- **A line is no part of a trace.** `exception.message` can be another party's text, which may quote a message, so a line goes to the log alone (MANAGE-TRACE-003). The two are joined by the names that both have.

## 2. The names

A name of OpenTelemetry's [conventions](https://github.com/open-telemetry/semantic-conventions/tree/v1.46.0) (1.46.0) is used where there is one for the same thing; all others are ours, under `angzarr.`, as they
[advise](https://opentelemetry.io/docs/specs/semconv/general/naming/). A new name is added here before it is used. **L** is a log line, **T** a step of a trace, **M** an attribute of a measure.

| Name | What it holds | Where | Rust until built |
|---|---|---|---|
| `messaging.message.conversation_id` | the correlation id | T | |
| `messaging.message.id` | the id of a command or fact | L T | L `command_id`, `fact_id` |
| `angzarr.event.cause.id` | the id of the command or fact that recorded the event | T | |
| `angzarr.message.type` | the full type name of a command, fact or event; in a trace or a measure `_OTHER` for one that its aggregate does not declare | L T M | L `command_type`, `fact_type`, `type_url`; M `message_type`, `command_type` |
| `angzarr.aggregate` | the aggregate | L T M | L `aggregate`, the first half of `stream`, `component` where it is one; M `aggregate` |
| `angzarr.root` | the root, as text | L T | L the second half of `stream` |
| `angzarr.event.sequence` | the event's sequence; of several, the first | L T | L `sequence`, `first` |
| `angzarr.event.last_sequence` | of several, the last | L T | L `last` |
| `angzarr.event.count` | how many events were loaded or written | T | |
| `angzarr.event.expected_sequence` | the sequence that a command or a write expected | L | `expected` |
| `angzarr.event.actual_sequence` | the one that was there | L | `actual`, `head` |
| `angzarr.target` | the aggregate that a message of an event's try went to | M | M `target` |
| `angzarr.trigger` | the event that a message was sent for, where the line is about the message: `aggregate/root#sequence` | L | `event` |
| `angzarr.streams` | several streams, each `aggregate/root` | L | `stream` |
| `angzarr.stream.count` | how many streams | L | `streams` |
| `angzarr.handler.name` | the event handler, or whatever else has entries in the outbox: an ingester, what sends to a broker | L T M | L `subscription`, `handler`, `projector`, `component` where it is one; M `handler` |
| `angzarr.handler.kind` | its kind | T | |
| `angzarr.handlers` | several of them | L | `handlers` |
| `angzarr.component.name` | the component whose business logic or process it is, of any kind | L M | L, M `component` |
| `angzarr.component.kind` | its kind | L | `kind` |
| `angzarr.upcaster.name` | the upcaster, as its coordinator's settings name it | L | `sidecar` |
| `angzarr.attempt` | which run or try, from 1 | T | |
| `angzarr.failed_in_a_row` | how many tries failed one after the other | L | `failed_in_a_row` |
| `angzarr.outcome` | how it ended | L T M | L, M `outcome` |
| `error.type` | the code of a failure, its cause's where it stands for several, or the type of a refusal | L T M | L `reason`, `code`; M `refusal_type` |
| `exception.message` | the failure's own text: its code and args, or another party's words. In Python the exception that is given with the line | L | `error`, `why`, `escaped`, `ext_err_txt` |
| `exception.type`, `exception.stacktrace` | the exception, where the language's interface takes one with the line | L | |
| `angzarr.reason` | why something ended that did not fail with a code: `exited`, `unhealthy`, ... ([measures.md](measures.md) §3) | L M | L, M `reason` |
| `angzarr.act` | what an operator, or a timer in his place, had done | L T | L `act` |
| `angzarr.asked` | what the act was asked for | L | `asked` |
| `angzarr.conflict_mode`, `angzarr.conflict_pairs` | a stale command's conflict mode, and the pairs of types that commuted | L | `mode`, `pairs` |
| `angzarr.store.name` | the store, by the platform's name for it | L | `store` |
| `angzarr.store.operation` | what the store was asked | M | `operation` |
| `angzarr.serialization.operation`, `angzarr.serialization.peer` | whether messages were encoded or decoded, and for whom ([measures.md](measures.md) §4) | M | M as here |
| `angzarr.migration.count` | how many migrations were applied | L | `applied` |
| `angzarr.condition` | a condition of the runtime | M | `condition` |
| `angzarr.feed` | an ingester's feed | L | `feed` |
| `angzarr.fact.count` | how many facts wait | L | `waiting` |
| `messaging.system.name` | the broker | M | |
| `messaging.destination.name` | the broker's queue or subject | L | `queue`, `subject` |
| `angzarr.nats.stream` | the stream of NATS's JetStream | L | `stream` |
| `angzarr.bus.unanswered`, `angzarr.bus.window` | how many messages a handler has not answered yet, and how many it may have | L | `unanswered`, `window` |
| `url.full` | where another program is reached, without a login | L | `process`, `to` |
| `rpc.method` | the call made of it | L | `call` |
| `angzarr.listener`, `angzarr.early` | a listener that ended, and whether the program was still to run | L | `listener`, `early` |
| `angzarr.listen`, `angzarr.management_listen` | the addresses that the program answers on | L | `listen`, `management_listen` |
| `angzarr.services` | the services that it answers | L | |
| `angzarr.variables` | the names of environment variables, never what they hold | L | `variables`; or inside the text |
| `angzarr.signal` | what is sent to a collector: `measures` or `traces` | L | inside the text |
| `log.iostream` | a child's `stdout` or `stderr` | L | `output` |
| `angzarr.probe` | a readiness probe | L | |
| `angzarr.field`, `angzarr.predicate`, `rpc.status_code` | of a value that a check refused: its field, the check, and the status answered | L | |

- **A stream is two fields**, as in a trace, so that one search finds a line and a step.
- **`error.type` in place of `reason`**, for it is what traces and measures already have. `angzarr.reason` is left for what is no failure's code.
- **Whether a message is a command or a fact** is in the line's key, so its id and its type have one name.
- **`angzarr.outcome` of an event** says more in a line than in a trace or a measure: a try that failed is `tried` or `dead_lettered` there, for the line tells what comes next.
- **A measure's attributes** have the names of a trace's fields. Whoever draws charts or alarms from the measures changes them once.
- **Not in the table:** the measures' own names ([measures.md](measures.md) §1), what names the program that sends (§6 there), and `otel.status_code`, which only the bridge to OpenTelemetry reads.

## 3. In each language

| Language | Interface | Key | Fields | The program has set nothing up |
|---|---|---|---|---|
| Rust | `tracing` | the message | the event's fields | nothing is written |
| Python | `logging`, under the module's name | the message | `extra` | from warning on, Python writes the bare key to stderr |
| Go | `log/slog` | the message | attributes | not tried |
| .NET | `ILogger` | the message | the state's key-value pairs | not tried |
| Java | SLF4J 2 | the message | `addKeyValue` | not tried |

Names with dots, tried 2026-12-31:

- **Rust** (`tracing` 0.1.45): they arrive as they are, in JSON too. A macro's fields named by constants stand in braces of their own, `{ {HANDLER} = name, {ERROR_TYPE} = code }, "key"`; written bare, `error.type` does not compile, since
  `type` is a keyword.
- **Python** (3.13): `extra={"angzarr.handler.name": ...}` works, and so do JSON and a format of the `%` style, `%(angzarr.handler.name)s`. A format of the `{` style cannot name such a field. None of the names is one that a log record has itself.
- **Go, .NET and Java** are not tried yet.

Python's `configure_logging()` is for the program to call, not the library: it writes each line as one JSON object, the fields under their names.
