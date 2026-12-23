# The handler contract: the component layer, Handle, Record and their answers

**Status:** normative (decisions 14.37, 14.39, 14.40, 14.42, 14.56, 14.75, 14.101, 14.118, 14.119, 14.121, 14.124, 14.163, 14.168, 14.170, 14.174, 14.179, 14.183, 14.187, 14.193). The service is `io.angzarr.component.v1.CommandHandlerService` (`proto/io/angzarr/component/v1/command_handler.proto`), an aggregate's and a process manager's; the facts a process manager's coordinator wraps are `process_manager.proto`'s ([process-managers.md](process-managers.md)); the other kinds' services and messages sit beside it: `policy.proto` ([policies.md](policies.md)), `projector.proto` ([projectors.md](projectors.md)), `reactor.proto` ([reactors.md](reactors.md)), `ingester.proto` ([ingesters.md](ingesters.md)) and `upcaster.proto` ([upcasting.md](upcasting.md)).

What each kind of business logic takes and returns, and how the coordinator
treats an aggregate's answer. The pipeline, the call modes and the status
codes are [command-handling.md](command-handling.md)'s; this page covers
the boundary between the coordinator and the business logic.

## 1. The component layer

`io.angzarr.component.v1` holds every business-logic service and the
messages it takes and answers, beside each other (decision 14.118). It
imports core (`io.angzarr.v1`, the shared records and envelopes); core
imports nothing of it.

CommandHandlerService is an aggregate's business logic: the one service
its business process serves for it, however the runtime reaches it (in
process, a local child's socket, or the network). It is implemented in a
client library and called by the coordinator. Business code behaves the
same whichever coordinator RPC the input came through. A process
manager's business process serves it too, called on Record only, with
each event its coordinator receives wrapped as a fact (RecordTrigger,
RecordRefusal; decision 14.168): it answers Accepted, its outputs
(Accepted.outputs) among it, and never refuses.

Every event handler (policy, process manager, projector, reactor) is
handed its events through one delivery path
([event-receivers.md](event-receivers.md)), every call one book: one
stream's EventBook of consecutive events (decision 14.118). Each declares
how many a book may hold, one event or one or more (per_call, decision
14.174; [component-options.md](component-options.md) §16), and the
generator emits its handler to match. A policy's and a projector's
business code is handed the book as its request; a reactor's after a
verdict per event of it ([reactors.md](reactors.md)); a process
manager's wrapped in one recorded fact, its book one instance's events
([process-managers.md](process-managers.md)).
An ingester, on hold ([ingesters.md](ingesters.md)), receives no events:
an outside feed's records reach angzarr through it as facts.

## 2. The layer rule

The rule that shapes every message of the component layer, one half per
direction:

```text
  - A request carries the full angzarr context, read-only: the books the
    coordinator built (CommandBook, ReferenceBook, EventBook), with every
    id, cover, sequence, provenance and EventMeta it stamped or loaded.
  - A response carries only what business code decides: payloads, the
    post-decision state, a typed refusal, the rules version, and an
    output's destination root. It has no other field the coordinator
    stamps (a sequence, an id, EventMeta), so there is nothing for the
    coordinator to correct, save one: an output names its destination
    stream by a Cover (Output.cover, IngestedFact.cover), whose root is
    business code's. The coordinator stamps the edition, and the aggregate
    the payload type's declaration names, replacing whatever is set; the
    Cover's aggregate is used where no declaration is at hand (decisions
    14.179 and 14.187; §2.1; policies.md §2).
```

Who decides what, concern by concern, is [authority.md](authority.md).

The coordinator alone converts between this layer and core's: it wraps
each payload a response returns in core's EventPage, Snapshot, CommandBook
or ReferenceBook, never transforming the payload.

### 2.1 Where business code's part in a message ends

Business code (a policy's, a process manager's, an aggregate's) chooses
the aggregate and root each of its messages flows to (decision 14.193):

- **The root**, always explicitly for an output. An aggregate's events
  flow to the stream it was handed.
- **The aggregate**, implicitly by the message's type, whose declaration
  names it, or explicitly in the Cover where no declaration of the type is
  at hand ([policies.md](policies.md) §2).

Its business ends when the bus takes the message. The bus, whichever the
host composed, routes it to the appropriate handler. Business code never
learns which handler, process or transport that is, and never tracks the
delivery.

**A refusal comes straight back, never through the bus** (decision
14.193), so its sender handles it as soon as it is known. It is the answer
to the destination's `Handle`, and what delivered the command hands it to
the sender by its `HandleRefusal` call, or, for a process manager, as the
fact its coordinator records ([policies.md](policies.md) §3;
[process-managers.md](process-managers.md) §5). In one process the same two
calls are made without gRPC. It is no event: nothing subscribes to it, and
it has no position.

## 3. Two verbs

An aggregate has two calls, one per input kind (decision 14.121):

```text
  - Handle(command): answers accepted (events, state) or refused (one
    typed refusal the command lists in its refuses).
  - Record(fact): answers accepted only. A fact cannot be refused: its
    answer has no refused arm, so a refused fact is unrepresentable.
```

A command and a fact are different things (a command asks, a fact tells),
each declared by its own option ((command), (fact)); turning one into the
other is a change of meaning, not of syntax. In code they are two handler
kinds: `#[handles_cmd]` on a handler returning accepted or one of its
refusals, `#[handles_fact]` on one returning accepted or a bug.

## 4. Before Handle or Record

Before calling the coordinator has run pipeline steps 1-4
([pipeline.md](pipeline.md) §2): validated the input, assigned its id and
correlation_id, loaded and deduplicated it, and judged a command's
expected sequence against the head under its conflict mode
([pipeline.md](pipeline.md) §5). Which coordinator RPC the caller used is
not passed on. It has upcast every payload through the component's
upcaster sidecar (decision 14.39) and dropped the pages the snapshot
covers (decision 14.40). Every delivery is well formed (the coordinator
builds it): the client library guards no envelope (decision 14.42).

So what Handle is handed (HandleRequest) is one CommandBook and the stream
it addresses; what Record is handed (RecordRequest) is one ReferenceBook
and that stream. The history is the stream as loaded: the starting state
(a snapshot that passed the coordinator's validity checks,
[snapshots.md](snapshots.md) §3) and every page after it.

The handler always decides at the head the coordinator loaded; a lost race
at the append is [pipeline.md](pipeline.md) §4's.

## 5. In the client library

The type URL picks the handler. A type URL no registered handler claims is
a bug (decision 14.37), a status: INTERNAL ANGZARR_REASON_UNKNOWN_COMMAND_TYPE
through Handle, ANGZARR_REASON_NO_FACT_HANDLER through Record, its arg
`type_url` the type URL the library was given. A fact sent to Handle, or a
command to Record, is claimed by no handler of that verb and answers the
same keys. The coordinator answers its caller with "type_url" as sent and
"upcast_type_url" as delivered ([upcasting.md](upcasting.md) §3).

The state the handler sees is the starting state (history.snapshot.state,
when present) decoded, with every delivered page folded in order. The
client library folds what it is given, in order, never checking the
snapshot or comparing sequences with it.

## 6. What Handle and Record answer

A business answer is an OK answer; a status means there is no business
answer (decision 14.124):

```text
  - accepted: the events (payloads, in order: empty, one or many;
    decision 14.75) and the state with them folded in;
  - refused, a COMMAND's only: one typed refusal, packed, of a type the
    command lists in its refuses. The refusing aggregate records nothing;
  - every other outcome is a status, its key and args (decision 14.37): a
    bug (ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and the router's other bug
    keys; [command-handling.md](command-handling.md) §3). A handler never
    answers ABORTED, which is the coordinator's alone; "re-read and
    decide again" is a typed refusal. Nor INVALID_ARGUMENT, which is the
    runtime's alone; "bad input" is a typed refusal too.
```

Only the runtime answers INVALID_ARGUMENT and ABORTED (decision 14.163).
A component's own INVALID_ARGUMENT or ABORTED, from a hand-written
server or a binding that passes a status through, is remapped by the
runtime that receives it to INTERNAL
ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, a bug like any other handler
bug, never answered as sent:

```text
  cause         the component's key, as its ErrorInfo reason carried it;
                the status's name when it carried none
  cause.<arg>   each of the key's args (diagnostics.md §5)
  cause.status  the original status's name: INVALID_ARGUMENT or ABORTED
```

INVALID_ARGUMENT from a destination means the sender's malformed output
([command-handling.md](command-handling.md) §3), so a handler answering
it would blame its caller for its own decision; ABORTED means "re-read
and decide again", which only the coordinator knows to say. A command
handler that means "bad input" refuses with a typed refusal its command
declares; a fact, a policy, a process manager or a projector has no
refusal, and its "bad input" is its bug. angzarr-router gives business
code no way to pick either status: a bug is INTERNAL or one of the three
retryable statuses ([diagnostics.md](diagnostics.md) §3).

A refusal is final, never retried. A refusal of a type the command does
not list is a bug in the component: the coordinator answers INTERNAL
ANGZARR_REASON_UNDECLARED_REFUSAL and records nothing; so is an accepted
answer with an event the input's emits does not list, INTERNAL
ANGZARR_REASON_UNDECLARED_EVENT. Both are checked after the answer's
rules_version ([component-descriptors.md](component-descriptors.md) §4). Where a refusal
goes:

```text
  - A client's Handle or HandleSync: the coordinator answers OK, refused,
    with the refusal as the handler answered it.
  - A HandleAsync command: dead-lettered with its refusal
    (AngzarrDeadLetter's refusal arm, decision 14.101).
  - A command an event handler sent: back to that handler's one refusal
    callback, HandleRefusal, or a process manager's RecordRefusal
    ([policies.md](policies.md) §3).
```

The coordinator counts refusals per command type and refusal type, since
no status shows them.

A status answered to Record is not a refusal: the fact was not recorded. Its
sender retries, and the coordinator logs the failure (decision 14.120). A fact
is dead-lettered only when an event handler sent it and it was not recorded
within a time limit its host set; with none, the default, it is sent until it
is recorded ([command-handling.md](command-handling.md) §3; decision 14.195).

## 7. What the coordinator builds from an answer

```text
  - Events. The accepted events are payloads only. The coordinator wraps
    event i as an EventPage under the input's cover, at sequence head + i,
    with one EventMeta for the write: the input's id and provenance as its
    causation (CommandCause or FactCause), correlation_id from the input's
    page, recorded_at, and rules_version from this answer. An event of
    type io.angzarr.v1.EditionEnded, the terminal meta-event that ends
    the stream, goes in the page's meta_event arm, and must be the
    answer's last (edition-meta-events.md §4.1; decision 14.177).
  - State. The accepted state is filled by the client library on every
    answer of an aggregate that declares its state, never by business
    code, and on none of one that declares none (decision 14.170). The
    coordinator persists it as a Snapshot (sequence, state, rules_version)
    per the aggregate's storage policy, in the write that holds the
    answer's events ([snapshots.md](snapshots.md) §2; decision 14.183);
    business code never decides whether or when.
  - Rules version. The full version of the business binary that produced
    the answer, baked in when the binary is built: the same value the
    component registered (ComponentDescriptor.rules_version). The client
    library fills it on every answer. The coordinator stamps it onto every
    event (EventMeta.rules_version) and any snapshot written from this
    answer.
```

The coordinator persists nothing from an answer it cannot accept: a
rules_version other than the registered one (an empty one included) is a
handler bug, ANGZARR_REASON_RULES_VERSION_MISMATCH (decision 14.56), and so
are an undeclared refusal and an event after a terminal meta-event
(ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST). A caller of Handle, HandleSync, Record or
RecordSync is answered INTERNAL; a HandleAsync command or one an event
handler sent is dead-lettered and alerted.

## 8. A refusal as HandleRefusal receives it

The refused event handler's HandleRefusal (a process manager's RecordRefusal)
receives the refusal as the destination answered it, packed
(RefusedCommand.refusal), with the command it refused and the book holding the
event that caused it. Typed only: every refusal is one of its command's
refuses messages. What the handler does with it is [policies.md](policies.md)
§3.
