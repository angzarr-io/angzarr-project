# The distributed transport: entry points, coordinators, the bus and dead letters

**Status:** normative (decisions 14.37, 14.64, 14.105, 14.107, 14.119, 14.121). The service is `CommandHandlerCoordinatorService`; the messages are `bus.proto`'s (`BusEnvelope`, `ClaimCheck`, `PayloadReference`), all in `io.angzarr.transport.distributed.v1`.

What only the distributed transport adds around the core books: who may
call which coordinator RPC, what the coordinators of policies and projectors do
with an event, how the event bus carries books (and oversized payloads), how a
command bus carries commands and facts, and whose the dead letters behind a broker are. The command RPCs' per-RPC
behaviour is docs/design/command-handling.md §10; queries and
subscriptions are docs/design/queries-and-subscriptions.md; the DLQ of
angzarr's own bus is docs/design/dead-letters.md, the readiness admin service
docs/design/readiness-admin.md, and the admin application, which every
component registers its admin address with and through which a human's
admin call reaches it, docs/design/admin.md; CloudEvents publishing, which is
planned, is docs/design/cloudevents.md.

## 1. Entry points and framework identity

Clients and framework components alike use Handle and HandleSync for
commands and Record and RecordSync for facts (decision 14.121). Each accepts either provenance, a
client's or external one and a produced one; there is no framework-only input
RPC. DeleteStream takes a produced one too, at the address for commands and facts;
one without it is an operator's and goes to the admin address
([admin.md](admin.md) §2.7; decision 14.232). Only a handler's coordinator should
set it; angzarr does not check who did.

Who may claim produced provenance is the deployment's to enforce, not the
coordinator's (decision 14.119). The risk a deployment must close: a
caller that forges a produced provenance reproduces a real event
handler's derived id, and its input then pre-empts that handler's output
(the real one is answered DUPLICATE). One with a depth near the hop limit has the
handlers that answer its events stopped on that stream. A deployment that admits callers it
does not trust restricts produced provenance to framework components,
authenticated by their mTLS identity, at its gateway or in an
interceptor.

A framework component (an event handler's coordinator, a coordinator delivering triggers, the
admin application)
authenticates with its mTLS identity, issued to framework components
only.

Who called, framework or client, goes to the security log, never into
the data ([identity-and-streams.md](identity-and-streams.md) §8).

## 2. A policy's coordinator

Nothing calls it: it is fed by the bus alone. It hands the policy's
PolicyService.React one source stream's book at a time, checks each answer's
outputs (a listed type, a root, a routable destination; [policies.md](policies.md) §2), and addresses and stamps each one:
the Cover's aggregate from its type's declaration, kept where the type has none
in this process (decision 14.187), the derived id
([identity-and-streams.md](identity-and-streams.md) §3.2), the trigger's
correlation_id and produced provenance (the cause, the policy's name, the
depth). It sends each through the destination's coordinator, a command as a
CommandBook through Handle and a fact as a ReferenceBook through Record,
directly ([policies.md](policies.md) §5); what follows when its destination has
not taken one is [command-handling.md](command-handling.md) §3. On a refusal it
calls PolicyService.HandleRefusal, and checks, addresses, stamps and sends the
compensation it answers (the one refusal path, [policies.md](policies.md) §3).

Credit (docs/design/bus-interface.md §2). The coordinator serves each policy
subscription at a credit of its instances: at most that many React calls at
once, and one book of a stream at a time, since its checkpoint moves once
their outputs are taken, in order. A policy scales by streams.

## 3. A projector's coordinator

It is fed by the bus alone, through the one delivery path. A caller that wants
its events handled by the projector before it is answered names the projector in the command coordinator's
HandleSync ([command-handling.md](command-handling.md) §10).

A projector subscription is served at its credit, its runs' positions
recorded only after the affirmative answer (docs/design/projectors.md §4).

## 4. The bus envelope and the claim check

The event bus's envelope (BusEnvelope), and its claim check (decision
14.64), are what the distributed transport carries between its
coordinators, wrapping a book of events unchanged: commands and facts do not
travel by the event bus (§4.1). Nothing here is ever
part of a persisted page: EventPage, CommandPage and FactPage payloads are always a
plain google.protobuf.Any, and the event store records the resolved
payload. The angzarr-embedded kernel never sees an envelope: it hosts a
bus (the same `Bus` trait as the distributed one, bus-interface.md §12),
but its bus hands the events of each commit to the handlers, with
no BusEnvelope and no claim check.

**Serialization.** Turning a business message into bytes and back is a part of
its own, the serializer, which the platform hands in. Protobuf is the default.
The component library uses it, since it has the business types. A
coordinator and a driver have none of them: they pass the bytes and the name of
their format on, and never convert. What stands around the business message
(sequence, cause, time, and the envelope with its claim checks) each driver, of a
bus or of a store, writes for itself, in protobuf.

- **Once.** A business message is turned into bytes once. The store writes those
  bytes, the bus sends the same ones, and every further try sends them again.
- **Drivers get ready bytes.** A driver checks them, and may change what it writes
  around them, as for a claim check.
- **The format's name goes with the bytes**, over gRPC, over the bus and into the
  store: an `io.angzarr.v1.Serialization` beside each business message
  ([identity-and-streams.md](identity-and-streams.md) §1). What names none is
  protobuf. Each message of the event bus has the same name in a header too, `angzarr-format` `[proposed]`,
  the same on every broker, so that it can be seen without reading the body. angzarr
  always writes it, `protobuf` too; a message without it, or with an empty one, is protobuf.
  - **If the header and the event disagree**, the message is damaged: nobody is handed it, and
    the broker is asked for it again (C-1483, C-2503).
  - **An event sent without its content** names the format that the content has where
    it is kept `[proposed]`. A receiver reads that next, and with no name it would be told protobuf.
  - **A deleted stream's last event** is angzarr's own message, so it is `protobuf`.
- **Logic that does not have the format** of an event is like something that is
  away (BUS-AWAY-001) `[proposed]`. Its component library answers
  `ANGZARR_REASON_FORMAT_UNSUPPORTED` ([reason-keys.md](reason-keys.md) §10.94).
  Whatever needs the event waits, with an alert
  and no dead letter, until logic that has the format runs, and a broker is asked for
  the event again later. The sender of a command whose decision needs it is told to
  send the same again.

**The formats** `[proposed]`. These are their names, and this is the one place that lists them:

| Name | What it is |
|---|---|
| `protobuf`, or none | Protobuf's binary form. What is written if the platform says nothing. |
| `json` | [ProtoJSON](https://protobuf.dev/programming-guides/json/), Protobuf's own JSON form, in UTF-8. The Protobuf libraries of most languages write and read it. |
| any other | A serializer of the platform's own, under a name that it chooses. |

- **What is read.** Every component library reads both `protobuf` and `json`, so a
  sender need not know its receiver, and a component declares nothing. A format of the
  platform's own has to be handed to each process that reads it.
- **What is written** the platform chooses, once for each process, where it starts
  the component library there. Two processes may write differently. There is no
  choice for a single message or type.
- **A field that the reader does not know is passed over in `json` too**, as in
  protobuf, since an older release may be handed what a newer one wrote. ProtoJSON
  refuses one by default, and lets a reader ignore it. An enum value that the reader
  does not know then reads as if the field were not set.
- **`json` is always ProtoJSON's own mapping.** Options by which generated code
  writes a type's JSON differently (another key, a flattened field) do not apply to
  it, since other languages would not read the result.
- **The cost of `json`: names are kept.** ProtoJSON writes the names of fields and of
  enum values, protobuf their numbers. So once a message was kept in `json`, renaming
  a field makes its old value unreadable, and with it passed over in silence. The rules
  `WIRE_JSON` of [buf's breaking-change check](https://buf.build/docs/breaking/rules/)
  find such a rename.

**The coordinator reads no business message**, without exception. Whoever has the types reads
it, and hands over the value or makes the check:

| What is needed | Who sees to it |
|---|---|
| The stream that a marked root field names | The sender's component library fills the Cover from it, the receiver's checks it ([component-options.md](component-options.md) §15) |
| The id of a fact, from its marked parts | The sender's component library ([identity-and-streams.md](identity-and-streams.md) §3.3) |
| An export as text | The export, which is given the types for `protobuf`; `json` is text already ([wire-versioning.md](wire-versioning.md) §7) |
| That a field marked as sensitive is empty in the message, its value beside it (planned) | The component library, in every format. **Nothing stands behind it**: a faulty library, or logic written without ours, can store a sensitive value in the open. |

The in-process bus carries objects. It has no serializer and no limit.

**The claim check** (the
[claim check pattern](https://www.enterpriseintegrationpatterns.com/patterns/messaging/StoreInLibrary.html)).
Every driver of a broker tells the largest message that its bus carries. The
order is the same for all of them, and is written once, not in each driver:

1. **To send:** take the bytes, and compare the size of the message with the
   limit. Within it, send. Over it, leave the page's payload unset and put a
   ClaimCheck in its place, then send that. The business message is not
   serialized again.
2. **On receipt:** resolve every claim check back into its page's payload before
   anything else sees the event.

**Too large even so** `[proposed]`. A message that is over the limit with the reference in the
payload's place means that the limit is set too low. It is not sent, and an alert
says so. That event waits; a later one of its stream that fits goes out, and a handler reads the missing one
from the source (C-2479). The limit is what the platform
gave at the start, so a larger one takes a new start. After that they go
out by themselves, as
whatever a stop left unsent ([bus-interface.md](bus-interface.md) §2.4).

An event is sent only after it was saved, and the store always has its whole
payload. So a reference names something that is there, unless its stream was
deleted since.

**While it cannot be read** the event waits. The place that the reference names is
away, as an aggregate whose coordinator is: the handler is given nothing, no
dead letter is written, the broker is asked for the event again later, and an
alert is raised with `DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE` (BUS-AWAY-001). A
payload whose `content_hash` does not fit is one that cannot be read. If the
stream was deleted meanwhile, the handler is given the delete, as whenever the
event store no longer has an event.

**Where the payload lies.** A PayloadReference is carried only by a bus
envelope, never by a persisted page. Its URI's scheme names the place (decision
14.107, ruled 2026-11-02: there is no separate storage type).

The first scheme names the event itself in the event store `[proposed]`, by its
stream and sequence:

```text
  event:order/0192a6b0-0000-7000-8000-000000000090#17
```

It is read through the coordinator of its aggregate, as a missing event is, so
no further storage is needed. It leaves `content_hash` and `stored_at` unset: the
stream and sequence say which event it is, and the event may come back in a newer
form. The cost is a call to that coordinator for each handler that is sent the
event. File and object storage follow as further schemes, for example:

```text
  file:///var/angzarr/payloads/{hash}.bin
  gs://bucket/prefix/{hash}.bin
  s3://bucket/prefix/{hash}.bin
```

Scenarios: C-2370 to C-2373, C-2375 to C-2377, C-2379, C-2380 and C-2383 to
C-2389 (`delivery_configurations.feature`); C-2390 (`concurrency.feature`),
C-2391 (`fact_flow.feature`) and C-2392 (`store_transfer.feature`).

### 4.1 The command bus

A command or a fact for an aggregate in another process goes by a gRPC call. There is
also a command bus, over NATS. Build nothing new on it: it is removed once its last user
has left it. Until then it works as follows, and business logic is told no difference
(C-2300).

It is request-reply with a queue group. The subject names the stream. One of the
processes that hold the stream takes the message and calls its coordinator's
Handle or Record, and the answer comes back the same way.

- **It keeps nothing.** If nobody listens, the sender is told so at once, and the target
  is away: the event that led to the message waits, as for a call
  ([bus-interface.md](bus-interface.md) §2.2).
- **Too large.** There is no claim check here, since a command is stored nowhere
  that a reference could name. A message larger than the bus is set to carry is not sent, and
  is its sender's error. If the answer is too large, the command stands, and the
  sender is told that it was recorded.

The scenarios are C-2300 to C-2304 (`application.feature`).

## 5. Dead letters behind a broker

**An event that a handler fails on** is a dead letter of angzarr's own, with the
reason, in the handler's store, whatever carries the events
([dead-letters.md](dead-letters.md)). The broker is told "again later", and
keeps the event. It does not go on the broker's DLQ for that.

**A failure that can pass makes no dead letter anywhere**, neither angzarr's nor the broker's: the event waits, however often it is brought, as long as nobody
gives the broker a limit that "again later" counts towards (the table below).

**The broker's own DLQ** has only what its readers died on too often: events brought
to copies that ended, or lost their connection, without an answer. Everything that such a copy held
counts, up to its prefetch, so there may be events there that nothing is wrong with.

| | RabbitMQ | NATS |
|---|---|---|
| The limit | the queue's [delivery limit](https://www.rabbitmq.com/docs/quorum-queues#poison-message-handling), 20 unless set. "Again later" does not count | none, unless the host sets [`MaxDeliver`](https://docs.nats.io/learn/jetstream/acknowledgment). Then "again later" counts too, so an event that only waits would be given up: leave it unset |
| Past it | the event goes to the handler's dead letter queue, `<exchange>.<handler>.dead-letters` | there is no DLQ: the event is not brought to that handler any more |
| How an operator sees it | the length of that queue, in the broker's own monitoring. It is to be watched with an alarm: angzarr is not told, and shows none of it | the advisory of the most deliveries that the server sends (the same page) |

It is managed with the broker's own tools: angzarr lists none of it and puts none of it
back. An operator moves the events back into the handler's queue with them. Nothing is lost
meanwhile: each event is in its store, and the handler takes it up as a gap at the
stream's next event, or at a backfill.

## 6. The trace that goes beside a message

One trace follows a request from program to program
(MANAGE-TRACE-001, `tracing.feature`, C-2400 to C-2413). What an operator sees of it is
Management's, in angzarr's design pages. Here stands what goes over the wire.

**The headers** are those of [W3C Trace Context](https://www.w3.org/TR/trace-context/)
(a Recommendation of 23 November 2021), under their own lowercase names:

| Header | Holds |
|---|---|
| `traceparent` | which trace, which step led to this message, and whether the sender records it |
| `tracestate` | what tracing systems add for themselves; passed on unread, as the standard demands `[proposed]` |

**Where they stand.** Beside the message, never in a business message, a page or a
cover:

| Way | Place |
|---|---|
| a gRPC call: a command, a fact, a delete, or a call to business logic in another process | the call's metadata |
| a NATS message, of the command bus or the event bus | the message's headers |
| events sent over a subscription | beside each book in the answer, since one long call carries the events of many traces: `SubscribeResponse.trace`, a `TraceContext` with the same two values |
| in process | no header: the trace is handed on with the object |

The standard is written for HTTP. That the same two names are used in gRPC's metadata
and in NATS's headers is ours.

- **A commit is of one command or fact**, so a book sent live or by a bus is of one trace: each
  commit goes out as a book of its own.
- **None, or one not valid**, begins a new trace; a message is never refused for it.
  The standard asks for that (C-2403).
- **Nothing is stored.** A `traceparent` is in no `EventPage`, `EventMeta`, snapshot or
  dead letter. An event read from the store is handled in the trace of what caused it to be
  read, or in a new one where nothing with a trace did, and `EventMeta.correlation_id`
  joins it to its own request (MANAGE-TRACE-002). The call that reads it carries that same trace.
- **What an operator searches by**, and the names of it, stand on Management's page, under *Traces*.
- **What a broker gives again** has its headers still, and stays in its trace
  `[proposed]` (C-2406).
- **A platform that supplies nothing for traces** has angzarr read no such header and send
  none `[proposed]`. angzarr's core does not know the format: the port that the
  platform fills does (MANAGE-TRACE-004).
- **Same trace, not a link.** OpenTelemetry's
  [conventions for messaging](https://opentelemetry.io/docs/specs/semconv/messaging/messaging-spans/)
  (version 1.46.0, status Development) join the sender's step and the
  receiver's by a link as a rule, and allow the sender's as the parent where
  messages are processed one by one. angzarr hands over one event at a time, and uses the parent.
