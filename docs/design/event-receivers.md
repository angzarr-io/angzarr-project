# The event receiver's coordinator

**Status:** normative. Covers what every event receiver's coordinator does with an event, whatever the receiver's kind: its position store, the one delivery path, how "already handled" is known, and what a failure and a stop leave. The rules are the bus's (BUS-ORDER-001 to -003, BUS-FEED-001, BUS-STUCK-001 to -004, BUS-RUN-001). The kinds' own steps are [projectors.md](projectors.md), [policies.md](policies.md) and [reactors.md](reactors.md); how a coordinator learns that a business process it drives across a network is gone is [liveness.md](liveness.md) §3.

An event receiver is a projector, a policy or a reactor.
Its coordinator is the runtime that hands it events: angzarr-embedded's bus,
or a distributed coordinator. ONE coordinator design serves all three kinds, in
every runtime; the kinds differ only in the step that runs for an event (§6).
Nothing below but the start time (§1.1) is a kind's: a rule stated for one kind and not for the others
is a divergence to remove.

## 1. The position store

The coordinator keeps, per (receiver, stream), a POSITION in its position
store, its operational store (decisions 14.164 and 14.165): the next sequence
the receiver is to be handed on the stream. Every sequence below it is handled
or passed, the position itself is not. Unset: the receiver has handled nothing
of the stream, and begins at its start, or at a policy's or a reactor's start time (§1.1). It says
nothing of a failure: the dead letter does (§5).

The store is the receiver's own: a policy's and a reactor's positions are written in the step's one write (step 6, §2), a
projector's after its answer, in its coordinator's store (decision 14.97). An
export carries the positions and an import restores them, without a policy's or a
reactor's note that it compensates ([policies.md](policies.md) §5).

**A position is checked against nothing** (decision 14.202). It refers to a
stream; the stream may be in another store. So
no store, in any configuration, refuses or changes one because its own events
disagree: not when it is written, not when the store is opened, and not at an
import. One that names a stream the store does not hold is kept as it is.

### 1.1 The start time

Without one, a receiver is handed the whole history. That is the rule, and what
a projector needs, so a projector has none. A start time is an option for a policy
or a reactor that must not act for old events.

A host may give the coordinator of a policy or a reactor a START TIME
(BUS-FEED-001), to each its own: one
instant, UTC, compared with EventMeta.recorded_at
([identity-and-streams.md](identity-and-streams.md) §5). One given to any other
component is refused at the start, naming it. It is the
coordinator's, the same for a policy and a reactor, local or remote
([bus-interface.md](bus-interface.md) §16.10).

- **Where it applies.** To a stream the receiver has no position on: the
  coordinator begins it at its first event recorded at or after the start
  time. recorded_at never decreases along a stream, so the events before
  the start time are the stream's first ones and nothing is skipped
  between two events handed. A stream with a position goes on from its
  position; the start time neither moves it nor passes an event of it.
- **What is recorded.** Nothing, for the events before it: the stream
  still has no position, and the first step that lands on it writes one,
  past what it was handed.
- **A fixed, saved instant.** The host saves it and gives the same one at
  every launch. A host that gives "now" at each launch drops whatever was
  recorded while it was down on every stream it has no position on, and
  an event whose first step failed. angzarr cannot tell the two apart, so
  it checks nothing.
- **Given before the receiver first runs.** A WARNING, which nothing
  enforces: given later, a stream whose very first event for that receiver
  is on the DLQ, and older than the start time, counts as new, since it has
  no position. That event is passed over, and is never handled. Its dead letter
  disappears once a later event of the stream is handled.
- **Nothing owed.** A stream whose events are all older owes the receiver
  nothing: a catch-up of it hands nothing.

### 1.2 What a stop or a crash cut off

Each event has an entry in the outbox for each receiver in the program, until that one has handled it or has it as a dead letter
([bus-interface.md](bus-interface.md) §2.4). So what a stop or a crash cut off is given again by itself, at the next start, with the stream's next event, or, on a store that other copies use, by one that stands
(BUS-RUN-005), of a deleted or an ended stream too (C-1548). No stream is searched for
it (BUS-RUN-001). A receiver fed by a broker is brought what the broker still holds.

What a receiver missed for another reason has no entry: it was added later, or it is fed by another program with no broker between. That waits for the
stream's next event, or for an operator who has it caught up
([readiness-admin.md](readiness-admin.md) §5). The accepted cost: a stream that
was deleted or has ended has no next event, so there only the operator helps. Until then a
projector's own table may show what was deleted, and nothing says so.

## 2. One delivery path

For each event that arrives for the receiver (from the bus, a catch-up or
a replay), in order:

```text
  1. suspended  a suspension covers the stream: nothing is handed, and a
                replay waits (BUS-STUCK-004). After the resume the
                stream's next event, the program's next start, or an
                operator, goes on.
  2. read       the receiver's position on the event's stream.
  3. handled    the event's sequence is below the position: already
                handled, DROPPED (§4), and answered as handled.
  4. gap        the sequence is above the position: the stream's events
                from the position up to it (from a policy's or a reactor's
                start time, where the stream has no position, §1.1) are read from the store and go
                through steps 5 and 6 first, in order (decision 14.166). So
                an event the receiver failed on comes first. A deleted stream
                holds none of them: its delete is handed in their
                place (bus-interface.md §7).
  5. step       the kind's step (§6), once. Its last act is giving its outputs to the bus,
                which takes them or not (policies.md §5): one it does not
                take leaves the event unhandled.
  6. write      the step's one write: the receiver's position moves on.
```

A dropped event is logged at debug and nothing else: it is no failure, no
dead letter and no condition. Every meta-event on the list is handed (§2.2).

Steps 1 to 3 read the coordinator's own local store, every time: not the event
store, and never the receiver, which is never
handed an event to decide whether it has seen it.

The event that arrived is handed as its message brought it. The event store is
read only for a gap (decision 14.221). While a step runs, the stream's later events stay with the bus,
and whatever carried an event is told that it is done only once it is handled
([bus-interface.md](bus-interface.md) §2).

### 2.1 What a call hands

A kind's step (§6) is of one event (BUS-ORDER-001), upcast, and so is a call of the author's
function. To business logic in another process a policy and a projector are given all events of one
delivery in one gRPC stream, the missed ones first, each once the one before it is handled
([handler-contract.md](handler-contract.md) §9.1); a reactor has a stream for each event, as its verdict is asked
of each. A stream that breaks is a crash of the logic, one
try of the event that was sent and not answered ([handler-contract.md](handler-contract.md) §9). One of a type that the
handler does not name, and that is not on the meta-event list (§2.2), is answered
by the generated code: the author's functions are not called
([component-options.md](component-options.md) §4).

### 2.2 The meta-event list

Beside the event types it names, every event handler (a policy, a projector, a
reactor) is handed every event whose type is on the
META-EVENT LIST below, at its sequence, through this one path, as any event
(decision 14.174, the owner's ruling of 2026-12-18): a call of its own, and an ordinary trigger
under a reactor's verdict. Its position moves past it when its step lands. The
list is part of every handler's subscription by default; the spec offers no
way to leave it out. This section is the list's one statement: every other
page names it, never restates it.

```text
  io.angzarr.v1.StreamDeleted  TERMINAL. What a delete leaves: the
                               stream's events below it are deleted
                               (bus-interface.md §7). Every handler holds
                               or acts on what the stream said, so every
                               handler must learn it is gone.
  io.angzarr.v1.StreamEnded    TERMINAL. The stream is over (rule
                               AGG-OVER-001): how a handler following
                               the stream learns no more of it will come.
```

A TERMINAL meta-event closes the write that appends it: nothing follows
it in that write, so an answer that decides one decides it last, and the
coordinator refuses as malformed an answer with an event after it
(ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST; decision 14.177). Both above
are terminal. What follows the write is each one's own: after a
`StreamEnded` every input to the stream is refused before business code
(ANGZARR_REASON_STREAM_ENDED); a `StreamDeleted` is all that is left of its
stream, erased in the delete's one write: it stands at the sequence that the
stream's next event would have had, and its root is spent, every input to it refused (ANGZARR_REASON_STREAM_DELETED;
bus-interface.md §7). A `StreamEnded` is the same event whoever
wrote it: an operator's end of the stream, or an aggregate's own answer, which ends its stream by deciding it
as the answer's last event. A `StreamDeleted` is written by a delete alone.

The list is by type, whichever arm of the EventPage carries it
(StreamDeleted the event arm, StreamEnded the meta_event arm).

What a meta-event means is business code's. A projector drops what it
holds of a deleted stream; a policy that must tell
another aggregate sends it a command or a fact in answer, as to any
event. The generated interface has a function for a delete and one for an end,
whose default fails UNIMPLEMENTED (GEN-ANSWER-003). So one that the author wrote
nothing for leaves a dead letter and an alert, and holds that stream, until it is
written; an author with nothing to do says so in one line. A meta-event carries the meta of the write that
appended it. A policy, a projector and a reactor are handed a meta-event
once, however far behind on the stream they were: of a deleted stream it is
the one event left to hand. An aggregate that
joins the deleted stream with others is told by the policy that feeds it, if
that policy can work out its root
([integration-aggregates.md](integration-aggregates.md) §3). The delete's correlation is its request's, by the rule every input's
follows ([identity-and-streams.md](identity-and-streams.md) §6.2): the
caller's when supplied, otherwise the request's
command_id; every output a policy or a reactor sends because of
it carries that correlation, as any output takes its trigger's
(decision 14.174 Q-H).

The contract: every runtime hands every meta-event on the list to every
handler of its stream (the bus's conformance suite, bus-interface.md
§13; `per_call_delivery.feature` C-1317).

## 3. A failure

What a failure does is BUS-STUCK-001's and -002's: a bug leaves a dead letter at once, a crash after as many as the platform sets, and a failure that may pass
none: its event waits. Nothing of the step is
written, so the position stays at the event (§5).

**An event that does not decode is a failure like any other** (decision
14.197). A build that reads the bytes handles it when it is next handed the event.

**A message whose destination is away** has the event wait, with no dead letter
([bus-interface.md](bus-interface.md) §2.2).

**A message to a stream that is over** has the event dead-lettered at once, and the
position passes it in the same write: the receiver goes on with the stream's next
event (BUS-STUCK-008).

**A message its destination failed on** has the event handed again
whole, after a pause. Where the destination failed for good, or crashed as often as the platform sets, the event is
dead-lettered, its reason what the destination answered ([policies.md](policies.md) §5). A write the store
refuses for its size is the component's own failure, fatal
([health.md](health.md) §5).

## 4. Already handled

The coordinator never forwards an event its receiver has already handled.
This is the coordinator's rule, once, for every kind; no receiver
deduplicates what it is handed, but a projector that keeps a read model
([projectors.md](projectors.md) §4). How "already handled" is known depends on
how the delivery came:

```text
  an arriving or     handled when its sequence is below the receiver's
  caught-up event    position on its stream (step 3). The position is
                     written in the step's write, on condition that it
                     is still what step 2 read: a redelivery after the
                     write is dropped, and one racing it loses the
                     condition, reads again and is dropped. A
                     projector's write is its own (§6.1).
  a refusal of a     part of the step that sent it, handled with its
  command sent       event (policies.md §4 and §5).
  a replay of an     as an arriving event: a replay hands over that
  event's dead       event; below the position it hands only one that
  letter             the handler went on past (BUS-STUCK-008).
  a delete sent      its target knows one that it has done by its id.
  again
```

Commands and facts a receiver sent are deduplicated at their destinations
by their derived ids ([identity-and-streams.md](identity-and-streams.md)
§7), so a re-run of a step whose write did not land sends nothing twice.

### 4.1 Several copies of one receiver

A platform may run several copies of one policy, projector or reactor. They
share one name and one position store, and compete for its events (the
[competing consumers](https://www.enterpriseintegrationpatterns.com/patterns/messaging/CompetingConsumers.html)
pattern). No stream belongs to a copy, and no copy knows of another. Nothing is
locked, but that a reactor's copy records its start before it acts. The condition above, the position still what the copy read, decides
between them (BUS-ORDER-004).

That needs one position store that all of them reach. Behind a broker, that gives each event to one of
them. Beside the aggregate, on a shared database, the copy that saved the event handles it, and
another only what that one left ([bus-interface.md](bus-interface.md) §2.4). A SQLite file is shared by processes of one machine at most,
never between pods. Copies cannot share events over another coordinator's gRPC
stream: every subscriber there is sent all of them.

- **Two copies on one event.** The first to write moves the position. The other's
  write is refused, whether it holds an answer or a dead letter. That
  copy drops its work, reads the position again and goes on from there. The event
  is then one already handled, and its broker is told "done".
- **One copy gets event 6 while another still handles 5.** It finds a gap,
  reads 5 from the event store and handles 5, then 6, so it may work on 5 beside
  the other copy, unless it is a reactor. Whichever finishes 5 first saves it. What is saved stays whole
  and in order; what the slower copy still does for 5 may happen after
  the other has done 6.
- **A copy that ends** leaves the events that it had not finished to the others: the
  broker brings them again, and where there is none, their second look finds them.

What can happen twice, or late, and what an author does about it:

| Kind | What a second copy may do | The author |
|---|---|---|
| Projector with a read model | write the rows of an event again, even after those of a later one | writes the rows on condition that the sequence it saved for the stream is lower than the event's, and saves the new one, in one transaction ([projectors.md](projectors.md) §4) |
| Projector that publishes | publish a message again, or after a later one | nothing: a receiver knows a repeat by its id |
| Policy | send a message again, or after those of a later event | nothing: the target knows a repeat by its id |
| Reactor | nothing while the first is at work: it finds the other's start ([reactors.md](reactors.md) §6, HANDLER-ACT-002). The rare cases that stay are listed there | passes on the key that it is given ([reactors.md](reactors.md) §2) |
| Reactor declared idempotent | act again outside, beside the first | said that this does no harm; passes on the key |

**A refused command** leaves no trace at its target, and a copy cannot know that
another was handed the event before. So a handler fed by a broker, or whose store other copies use, notes in its own store
that it compensates, before it sends the compensation, on condition that its position still
stands at the event. Just before each try of a command, the coordinator reads that
note and the position together. If the position has moved, another copy is done with the event, and
this one drops the rest of it. Where there is a note, or where the event was read at its aggregate, it looks in the
event's stream for the compensation, and does not send a command that was compensated
(HANDLER-REFUSED-002; [policies.md](policies.md) §5; decision 14.233). An event that came
with its message, for the first time, costs no call to its aggregate.

**Known limits.**

- **Two copies on one event.** The command of the second may be on its way while the first is
  refused and compensates, or be accepted between the first's refusal and its note. If the
  target has come to accept what it refused, both stand, as with a late copy of a command
  ([policies.md](policies.md) §5, which names the other gaps; C-1492).
- **Tries are counted in each copy.** Two copies may so try a failing event more
  often between them than one would.

Scenarios: C-2365 to C-2369 (`event_receiver.feature`), C-2381
(`policy_refusal.feature`), C-2420 to C-2429, C-2437 and C-2438 (`reactor_delivery.feature`).

## 5. What a failure leaves

- **A dead letter**, which holds the event, and the position
  before the event. Nothing else is written, and nothing tries again by
  itself but a broker, which is asked to bring the event again (BUS-FEED-003).
- **What brings the event back** is the stream's
  next event, a replay, a catch-up or a broker's redelivery. The failed event is
  handed first, whole, and once it is handled the later ones follow (C-1159). If it
  fails for good again, that is a new dead letter, and the later events are not handed.
- **The dead letter leaves the DLQ** as its event is given again, by whatever way that came about, in one write
  that makes the event's entry in the outbox again (BUS-STUCK-003; [dead-letters.md](dead-letters.md) §5). An operator can throw it out; nobody can have the
  receiver skip the event.
- **A refusal callback that fails** fails the
  event's step, so the dead letter is the event's (rejected_events), and the whole
  step runs again ([policies.md](policies.md) §5; decision 14.204).

**A stream deleted while the step runs**: the step's answer is still sent, but for
a delete that it asks for, and nothing of the step is written
([bus-interface.md](bus-interface.md) §7; C-1464).

## 6. The kind's step

### 6.1 A projector

ProjectorService.Project with the event (§2.1). Its answer
is "handled" or a failure; its position is recorded after it
([projectors.md](projectors.md) §6).

### 6.2 A policy

PolicyService.React with the event (§2.1); its outputs, checked, addressed and
stamped, are sent, and once each is answered the write moves its
position past the trigger. A refusal of one of its commands is handed to
HandleRefusal, whose compensation is recorded in the trigger's stream
([policies.md](policies.md) §4 and §5).

### 6.3 A reactor

The verdict on the event, then on DELIVER ReactorService.React with it and its
key, or on SKIP the outputs the verdict carried. The verdict is one step: the coordinator answers it DELIVER itself
in place of ReactorService.Verdict, for a reactor declared
idempotent, and calls Verdict for any other. The outputs are checked,
addressed and stamped as a policy's, and sent before the write that moves the
position past the trigger. Before the effect only a start is written, where a broker feeds the reactor ([reactors.md](reactors.md) §6). A refusal of
one of its commands is handed to ReactorService.HandleRefusal after its own
verdict ([reactors.md](reactors.md) §2 to §5).
