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
RPC. DeleteStream takes a produced one too. Only a handler's coordinator should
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

Claim check. A page whose payload exceeds the bus's size limit travels
with its payload unset and a ClaimCheck naming it in its place; the
receiving side resolves every claim check back into its page's payload
(and checks its content_hash) before anything else sees the book. A
payload that cannot be retrieved is a failure that may pass
(DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE): it is tried a few times, and then
leaves a dead letter (BUS-STUCK-002).

A PayloadReference (the claim check pattern's reference to an externally
stored payload) is carried only by a bus envelope, never by a persisted
page. Its URI's scheme names the storage backend (decision 14.107,
ruled 2026-11-02: there is no separate storage type), for example:

```text
  file:///var/angzarr/payloads/{hash}.bin
  gs://bucket/prefix/{hash}.bin
  s3://bucket/prefix/{hash}.bin
```

### 4.1 The command bus

Not built yet. A command or a fact for an aggregate in another process goes by a
gRPC call, or over a command bus, NATS, as the platform chooses. Business logic
is told no difference (C-2300).

It is request-reply with a queue group. The subject names the stream. One of the
processes that hold the stream takes the message and calls its coordinator's
Handle or Record, and the answer comes back the same way.

- **It keeps nothing.** If nobody listens, the sender is told so at once. The
  sender's tries and the event's dead letter are as for a call.
- **Too large.** A message larger than the bus is set to carry is not sent, and
  is its sender's error. If the answer is too large, the command stands, and the
  sender is told that it was recorded.

The scenarios are C-2300 to C-2304 (`application.feature`).

## 5. Dead letters behind a broker

A broker owns and manages its own DLQ, with its own tools. angzarr puts no
envelope around what is on it, lists none of it and puts none of it back. The
DLQ of angzarr's own bus is [dead-letters.md](dead-letters.md).

## 6. The trace that goes beside a message

Not built yet. One trace follows a request from program to program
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
