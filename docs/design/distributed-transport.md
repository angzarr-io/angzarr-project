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
admin call reaches it, docs/design/admin.md; CloudEvents publishing is
docs/design/cloudevents.md.

## 1. Entry points and framework identity

Clients and framework components alike use Handle and HandleSync for
commands and Record and RecordSync for facts (decision 14.121). Each accepts either provenance, a
client's or external one and a produced one; there is no framework-only input
RPC.

Who may claim produced provenance is the deployment's to enforce, not the
coordinator's (decision 14.119). The risk a deployment must close: a
caller that forges a produced provenance reproduces a real event
handler's derived id, and its input then pre-empts that handler's output
(the real one is answered DUPLICATE). A deployment that admits callers it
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

**Serialization.** Turning a business message (an event's payload) into bytes
and back is a part of its own, the serializer, which the platform hands in.
Protobuf is the default. What stands around the business message (sequence,
cause, time, and the envelope with its claim checks) each driver, of a bus or of
a store, writes for itself.

- **Once.** A business message is turned into bytes once. The store writes those
  bytes, the bus sends the same ones, and every further try sends them again.
- **Around the serializer.** A driver wraps it: it takes the bytes, checks them,
  and may change what it writes, as for a claim check (the
  [decorator pattern](https://en.wikipedia.org/wiki/Decorator_pattern)).
- **The format's name goes with the bytes.** Each bus message has a header that
  names the content type of its business message, `application/protobuf` for
  protobuf `[proposed]`: what CloudEvents calls
  [`datacontenttype`](https://github.com/cloudevents/spec/blob/main/cloudevents/spec.md#datacontenttype).
  Each stored event, too, names its format, and one that names none is protobuf.
- **A receiver that does not have the format** treats the message as one it cannot
  read: its handler is given nothing, the broker is asked for it again later
  (BUS-FEED-003), and an alert is raised `[proposed]`.
- **A stored event whose format a process does not have** `[proposed]` is like something that
  is away (BUS-AWAY-001). Whatever needs the event waits, with an alert and no
  dead letter, until a process that has the format runs. The sender of a command
  whose decision needs it is told to send the same again.

**Formats other than protobuf** `[open]`. How such a format is named on a gRPC
link, in the answer of `GetEvents`, and beside a `google.protobuf.Any`, which is
defined to hold protobuf, is not settled. A coordinator in a process of its own
knows no business types, so it can only pass the bytes on: it can never convert
them from one format to another.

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
says so. That event and the later ones of its stream wait. The limit is what the platform
gave at the start, so a larger one takes a new start. After that they go
out, in order, with their stream's next event, or at an operator's request, as
whatever a stop left unsent ([bus-interface.md](bus-interface.md) §8).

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

Scenarios: C-2370 to C-2373, C-2375 to C-2377, C-2379 and
C-2380 (`delivery_configurations.feature`).

### 4.1 The command bus

Not built yet. A command or a fact for an aggregate in another process goes by a
gRPC call, or over a command bus, NATS, as the platform chooses. Business logic
is told no difference (C-2300).

It is request-reply with a queue group. The subject names the stream. One of the
processes that hold the stream takes the message and calls its coordinator's
Handle or Record, and the answer comes back the same way.

- **It keeps nothing.** If nobody listens, the sender is told so at once. The
  sender's tries and the event's dead letter are as for a call.
- **Too large.** There is no claim check here, since a command is stored nowhere
  that a reference could name. A message larger than the bus is set to carry is not sent, and
  is its sender's error. If the answer is too large, the command stands, and the
  sender is told that it was recorded.

The scenarios are C-2300 to C-2304 (`application.feature`).

## 5. Dead letters behind a broker

A broker owns and manages its own DLQ, with its own tools. angzarr puts no
envelope around what is on it, lists none of it and puts none of it back. The
DLQ of angzarr's own bus is [dead-letters.md](dead-letters.md).
