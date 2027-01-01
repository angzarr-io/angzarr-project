# The handler contract: the component layer, Handle, Record and their answers

**Status:** normative (decisions 14.37, 14.39, 14.40, 14.42, 14.56, 14.75, 14.101, 14.118, 14.119, 14.121, 14.124, 14.163, 14.168, 14.170, 14.174, 14.179, 14.183, 14.187, 14.193). The service is `io.angzarr.component.v1.CommandHandlerService` (`proto/io/angzarr/component/v1/command_handler.proto`), an aggregate's; the other kinds' services and messages sit beside it: `policy.proto` ([policies.md](policies.md)), `projector.proto` ([projectors.md](projectors.md)), `reactor.proto` ([reactors.md](reactors.md)) and `upcaster.proto` ([upcasting.md](upcasting.md)).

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
same whichever coordinator RPC the input came through. An aggregate
answers events or a refusal, never an output: it sends nothing
([integration-aggregates.md](integration-aggregates.md)).

Every event handler (policy, projector, reactor) is
handed its events through one delivery path
([event-receivers.md](event-receivers.md)), and its author's function takes one
event (BUS-ORDER-001). A policy and a projector are given the events of one
delivery in one stream (§9.1); a reactor one event in each, after a
verdict on it ([reactors.md](reactors.md)).
An ingester ([ingesters.md](ingesters.md)) receives no events:
an outside feed's records reach angzarr through it as facts.

## 2. The layer rule

The rule that shapes every message of the component layer, one half per
direction:

```text
  - A request carries the full angzarr context, read-only: the books the
    coordinator built (CommandBook, ReferenceBook, EventBook), with every
    id, cover, sequence, provenance and EventMeta it stamped or loaded.
  - A response carries only what business code decides: payloads, the
    post-decision state, a typed refusal, the program version, and an
    output's destination root. It has no other field the coordinator
    stamps (a sequence, an id, EventMeta), so there is nothing for the
    coordinator to correct, save one: an output names its destination
    stream by a Cover (Output.cover), whose root is
    business code's. The coordinator stamps the aggregate
    the payload type's declaration names, replacing whatever is set; the
    Cover's aggregate is used where no declaration is at hand (decisions
    14.179 and 14.187; §2.1; policies.md §2).
```

Who decides what, concern by concern, is [authority.md](authority.md).

The coordinator alone converts between this layer and core's: it wraps
each payload a response returns in core's EventPage, Snapshot, CommandBook
or ReferenceBook, never transforming the payload.

### 2.1 Where business code's part in a message ends

Business code (a policy's, a reactor's, an aggregate's) chooses
the aggregate and root each of its messages flows to (decision 14.193):

- **The root**, always explicitly for an output. An aggregate's events
  flow to the stream it was handed.
- **The aggregate**, implicitly by the message's type, whose declaration
  names it, or explicitly in the Cover where no declaration of the type is
  at hand ([policies.md](policies.md) §2).

Its business ends when it has answered. The bus routes it to the appropriate handler. Business code never
learns which handler, process or transport that is, and never tracks the
delivery.

**A refusal comes back as the answer to the command**, by the bus that brought
the command if that can carry an answer, else by gRPC, so its sender handles it as
soon as it is known. What delivered the command hands it to
the sender by its `HandleRefusal` call
([policies.md](policies.md) §3). In one process the same two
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

So what Handle is handed is one CommandBook and the stream it addresses;
what Record is handed is one ReferenceBook and that stream. The history is
the stream as loaded: the starting state (a snapshot that passed the
coordinator's validity checks, [snapshots.md](snapshots.md) §3) and every
page after it. They come over one stream (§9): the snapshot if there is one,
the events in event books (§9), then the command (CommandToDecide) or the
fact (FactToRecord) with the time it was accepted. The head is one past the
last event, or past the snapshot where no event follows it, or 0.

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

The state the handler sees is the starting state (the snapshot's `state`,
when one is offered) decoded, with every delivered page folded in order. The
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

One key is passed on as it was answered: `ANGZARR_REASON_NOT_ITS_STREAM`.
The component library answers it before the author's code is called, for an input
that its sender got wrong ([component-options.md](component-options.md) §15), as it
answers one that does not decode.

INVALID_ARGUMENT from a destination means the sender's malformed output
([command-handling.md](command-handling.md) §3), so a handler answering
it would blame its caller for its own decision; ABORTED means "re-read
and decide again", which only the coordinator knows to say. A command
handler that means "bad input" refuses with a typed refusal its command
declares; a fact, a policy, a reactor or a projector has no
refusal, and its "bad input" is its bug. angzarr-router gives business
code no way to pick either status: a bug is INTERNAL or one of the three
retryable statuses ([diagnostics.md](diagnostics.md) §3).

A refusal is final, never retried. A refusal of a type the command does
not list is a bug in the component: the coordinator answers INTERNAL
ANGZARR_REASON_UNDECLARED_REFUSAL and records nothing; so is an accepted
answer with an event the input's emits does not list, INTERNAL
ANGZARR_REASON_UNDECLARED_EVENT. Both are checked after the answer's
program_version ([component-descriptors.md](component-descriptors.md) §4). Where a refusal
goes:

```text
  - A client's Handle or HandleSync: the coordinator answers OK, refused,
    with the refusal as the handler answered it.
  - A command an event handler sent: back to that handler's one refusal
    callback, HandleRefusal ([policies.md](policies.md) §3).
```

The coordinator counts refusals per command type and refusal type, since
no status shows them.

A status answered to Record is not a refusal: the fact was not recorded. Its
sender retries, and the coordinator logs the failure (decision 14.120). A fact
has the event that led to it dead-lettered only when an event handler sent it: at once for a bug, after
as many crashes as the platform sets, never for what may pass ([command-handling.md](command-handling.md) §3).

## 7. What the coordinator builds from an answer

```text
  - Events. The accepted events are payloads only. The coordinator wraps
    event i as an EventPage under the input's cover, at sequence head + i,
    with one EventMeta for the write: the input's id and provenance as its
    causation (CommandCause or FactCause), correlation_id from the input's
    page, recorded_at, and program_version from this answer. An event of
    type io.angzarr.v1.StreamEnded, the terminal meta-event that ends
    the stream, goes in the page's meta_event arm, and must be the
    answer's last (identity-and-streams.md §9.2; decision 14.177).
  - State. The accepted state is filled by the client library on every
    answer of an aggregate that declares its state, never by business
    code, and on none of one that declares none (decision 14.170). The
    coordinator persists it as a Snapshot (sequence, state, program_version)
    per the aggregate's storage policy, in the write that holds the
    answer's events ([snapshots.md](snapshots.md) §2; decision 14.183);
    business code never decides whether or when.
  - Program version. The full version of the business binary that produced
    the answer, baked in when the binary is built: the same value the
    component registered (ComponentDescriptor.program_version). The client
    library fills it on every answer. The coordinator stamps it onto every
    event (EventMeta.program_version) and any snapshot written from this
    answer.
```

The coordinator persists nothing from an answer it cannot accept: a
program_version other than the registered one (an empty one included) is a
handler bug, ANGZARR_REASON_PROGRAM_VERSION_MISMATCH (decision 14.56), and so
are an undeclared refusal and an event after a terminal meta-event
(ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST). A caller of Handle, HandleSync, Record or
RecordSync is answered INTERNAL, and an alert is raised; for a command an event
handler sent, the event that led to it is dead-lettered as well.

## 8. A refusal as HandleRefusal receives it

The refused event handler's HandleRefusal receives the refusal as the destination answered it, packed
(RefusedCommand.refusal), with the command it refused and the book holding the
event that caused it, or, once that event's stream is deleted, its StreamDeleted. Typed only: every refusal is one of its command's
refuses messages. What the handler does with it is [policies.md](policies.md)
§3.

## 9. One stream for each thing handled

**The form.** Each call to business logic in another process is one gRPC
stream for one thing handled. The coordinator opens it, sends the thing and
closes its side; the logic answers and closes with OK. Nothing is kept open
between two of them, and no stream is held for a component. For a policy and a
projector the thing is one delivery: the events of one stream that are missing, and the
one that came (§9.1).

| Kind | Goes out | Comes back |
|---|---|---|
| Aggregate | the snapshot if one is offered, the history in event books, then the command or fact | one answer |
| Policy, projector | the stream's cover, then each event of one delivery (§9.1) | one answer to each event |
| Policy | a refusal | one answer |
| Reactor | what a verdict is asked of; on a second stream, what is acted on | one answer on each |
| Upcaster | the old events of one load in event books, or one lone payload | for each book one message with each event in its current form |

`ComponentService.Describe` and the health service stay single calls. Logic in
the coordinator's own process is called with the same messages and no gRPC, and
an author's function is the same in both: the generated code reads the stream.

**Why a stream.** A history has no size limit as a whole, since it is cut into
as many books as it takes. A single event may still be larger than gRPC's own limit of 4 MiB,
which angzarr lifts between its processes.

**How many events go in one book.** At most 1,000 events and 2 MiB of them; an event larger
than that goes in a book of its own. The coordinator cuts, by the rule by which
`GetEvents` cuts its answers ([bus-interface.md](bus-interface.md) §16.9), and nobody sets
it. A receiver takes books of any size and counts on none: the component library
puts them together again, and business code folds one event after the other and sees no
book. An event in a message of its own, as a policy and a projector are given it, would
cost a long history dearly: gRPC's work is for each message, and in Python it is many times
that of reading the event. A book's cover is that of the command or
fact; a call with a book of another stream is not whole, and decides nothing.

**Handled, or not.** The answer says that the thing was handled, once it is
there whole: an upcaster's, once each old event it was sent has come back. How the
stream ends after that changes nothing. In a stream of several events, each one's own
answer says it (§9.1). There are three other ends:

- **The logic closes with a status.** That is its answer (§6), a failure like
  any other. It may come before everything was sent, as when a stored event
  cannot be folded: the coordinator then sends no more.
- **The stream ends without a status before the answer**: the process ended, the connection
  broke, or the transport failed. The thing was not handled, and that is a crash
  of the logic: for an event that was the only thing open ONE COUNTED CRASH (BUS-STUCK-002), and
  for one of several none (BUS-STUCK-007, below). After the platform's number
of crashes the event goes on the DLQ, and the crash counts for BUS-STUCK-006. For an
  upcaster it is one try of what needed the old events `[proposed]`
  ([upcasting.md](upcasting.md) §6). A
  command's or a fact's sender is answered UNAVAILABLE
  `ANGZARR_REASON_HANDLER_UNAVAILABLE`, and may send the same again. gRPC
  libraries make up a status for such an end, and
  its code is not always UNAVAILABLE. So the coordinator goes by whether the
  logic sent the status, never by the code alone.
- **The coordinator gives the call up**, at the platform's limit or because its
  own caller has gone: it cancels the stream, and the logic must stop. That the
  limit passed is a failure that may pass, as now (PLATFORM-FAIL-001).

**Not sent is not a crash.** Logic that cannot be reached, so that the thing was
never sent, is away: an event waits, nothing is counted, and no dead letter is
written (BUS-AWAY-001). That holds between two tries as well, so an ordinary
restart costs an event one counted crash at most, and only if it was alone. The coordinator tells the two
apart by its own side: once it has begun to send, the end of the stream is a
crash, whether or not anything arrived.

**A history that breaks off is discarded whole.** The command or fact comes
last, and is what says that the history is complete. Logic that has not been
sent it gives no business answer.

**An event that ends the logic's process each time** (a
[poison message](https://learn.microsoft.com/en-us/dotnet/framework/wcf/feature-details/poison-message-handling))
is given again each time the process is back, and is on the DLQ after as many crashes as the platform sets, 16 unless it says otherwise.

**Several events open when the process ends** (BUS-STUCK-007). Which of them
ended it cannot be seen, so none counts as failed, and an alert names them all. Each is given
again as any other, after a pause of its own (BUS-STUCK-010), and once the logic is back everything else goes on meanwhile:

- **Only an event that was open alone** counts one crash.
- **They do not come back together.** Up to a fifth is taken off each pause at random, and grows with each time. So a slow
  innocent event may be hit again at the first, short pauses, and gets through once the pause of the one that ends the process is longer than it takes.
- **Behind a broker** it is told "again later" for each, as for any event that waits, and may bring it to another copy.
- **A reactor's effect that broke off** keeps its start ([reactors.md](reactors.md) §6), though no crash is counted.
- **What counts as open** is every call that this coordinator had begun on the connection that broke. It cannot see those
  of another coordinator to the same process.
- **An aggregate's commands and facts:** nothing is counted there. Each caller hears
  UNAVAILABLE and may send again. A handler's event whose command was open there counts one crash. An upcaster's calls for events are treated as the handler's own.

The cost: where the handler is always busy, the event that ends its process may never be open alone. It is then tried on
without being counted, about every ten minutes at the longest pause, and ends the process each time; the alert goes on. An event that is alone when the process is ended from outside, by a release or for want of memory,
counts one crash although it did nothing.

**Logic in the application's own process** that ends that process ends the coordinator too, with its pauses and counts. Every
start gives what was open again at once, with no pause of angzarr's, so how fast that goes round is up to whoever starts the
program again (C-1715). An event that takes longer than the program then lives is not handled either. Logic that may end its
process belongs in a process of its own.

**A machine that vanished** closes nothing. gRPC's keepalive finds it: while a
stream is open, the coordinator pings a connection on which nothing has come for
45 seconds, and counts it as broken when no answer comes within 15, so after
about a minute `[proposed]`. The business process has a limit of its own, how often
it permits a ping, 30 seconds here `[proposed]`. **The platform sets both ends together, and
the time permitted stays below the time between pings.** A gRPC server that is pinged
more often than it permits ends the connection with
[`too_many_pings`](https://github.com/grpc/grpc/blob/master/doc/keepalive.md), and
one that was told nothing permits one in five minutes. The
call was sent, so its end is one try. Where the call runs out of its own time
first, 30 seconds unless the platform says otherwise, that is a try too, so a
vanished machine can cost an event more than one before the logic counts as
away; with a much shorter limit, all of them. While nothing is handled no stream is open, and only the
health service shows that the logic is gone ([liveness.md](liveness.md) §3).

**The cost.** The history travels again with each command, and the logic keeps
nothing between two.

Scenarios: C-2360 to C-2364, C-2378, C-2382 and C-2439 to C-2447 (`business_process.feature`).

### 9.1 The events of one delivery in one stream

This is a policy's React and a projector's Project,
in another process; one in the coordinator's own process has the same rules with no gRPC. The author's
function takes one event in both.

```text
  coordinator                       logic
  the stream's cover         ->
  event 5, missed            ->
                             <-     answer to 5
  (5's outputs answered, the position is past 5)
  event 6, missed            ->
                             <-     answer to 6
  event 7, the one that came ->
                             <-     answer to 7
  closes its side            ->
                             <-     closes with OK
```

- **A stream is of one root.** Its cover comes first and once. Events of another root have
  a stream of their own, which may be open at the same time.
- **It is of one delivery.** The missed events come before the one that came, in sequence
  order. No gap, no read: then the cover and that one event are all that is sent, and the event store is not
  asked (BUS-FEED-004). A long gap may be cut into several streams, so that other roots
  get their turn. An event that comes while a stream is open waits with the bus and
  has a stream of its own.
- **One at a time.** The next event is sent only once the last one is handled: it is answered,
  each message of the answer has been answered by its target, and the position is
  recorded. Nothing is sent ahead. The cost: one trip to the logic and back for each event, as with a call for each.
- **An answer names its event** by that event's own sequence. It must be the one sent last. An answer that
  names another is the logic's bug, and the event in hand fails for it.
- **An answer too many**, one that comes while no event waits for one, is the logic's bug too, but no
  event fails for it: an event that is handled cannot fail afterwards. Nothing counts as handled by it. The
  coordinator logs it as a warning and closes the stream, and the next event goes in a new one.
- **Before each event** the coordinator reads the position and the suspension again
  ([event-receivers.md](event-receivers.md) §2). Suspended, or with another copy ahead, it closes its side and sends
  no more. If the stream was deleted, its `StreamDeleted` is the next event, and the last.
- **The time limit** is each event's, from its sending to its answer, never the
  whole stream's.
- **The trace** is that of the event that came (MANAGE-TRACE-002): the call's headers carry it for the
  missed ones too.

**What goes wrong:**

| What happens | The event sent and not answered | Those answered before | Those not yet sent |
|---|---|---|---|
| the logic closes with a status | it fails with that status, as in a call of its own (BUS-STUCK-001, -002) | stand | not sent while it is not handled |
| the logic closes with OK too early | it fails, as the logic's bug | stand | the same |
| the stream breaks: a crash | one try, if nothing else was open at that logic; else none; it is given again after its pause (BUS-STUCK-007) | stand; one whose position was not recorded is given again | no try: they were not sent |
| the stream breaks with every event answered | there is none, so nothing loses a try | the same | the same |
| an answer too many comes | there is none, so nothing fails | stand | the next one is sent, in a new stream |
| the coordinator gives up at the time limit | it fails, as a failure that may pass | stand | not sent while it is not handled |
| an output of the answer fails | the event is answered and not handled: it fails as in [policies.md](policies.md) §5, and the coordinator closes its side | stand | not sent while it is not handled |
| an output goes to a stream that is over | the event is on the DLQ and the position passes it (BUS-STUCK-008) | stand | the next one is sent |

- **After a break** a new stream begins with the cover and goes on after the last event whose position is
  recorded. Nothing answered and recorded is sent twice.
- **A failure of event 6 holds 7 back.** 6 is tried again in a new stream. Once it is on the
  DLQ, 7 stays where it is, and the stream's next event has 6 given first.
- **What counts as open** at a logic, for BUS-STUCK-007, is an event that was sent and is not
  answered, or a refusal of its command. A stream that waits between two events holds nothing open. So at most
  one event of a stream can lose a try.

**Upgrade both sides together.** The coordinator and the business logic beside it are released as one, and before
1.0 neither understands an older form of the other. In a mixed pair the events of policies and projectors turn into
dead letters instead of being handled. Once both are of one release, put these back.
