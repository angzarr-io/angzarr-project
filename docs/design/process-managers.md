# Process managers

**Status:** normative (decisions 14.118, 14.119, 14.122, 14.126, 14.132,
14.152, 14.166, 14.168, 14.174, 14.179, 14.194, 14.195, 14.196, 14.197). Its
business process serves `io.angzarr.component.v1.CommandHandlerService`
(`proto/io/angzarr/component/v1/command_handler.proto`), called on Record
only, with the facts of `process_manager.proto` (`RecordTrigger`,
`RecordRefusal`).

A PROCESS MANAGER IS AN EVENT HANDLER WITH ITS OWN STATE AND ITS OWN
STREAM, WHICH DECIDES THROUGH THE AGGREGATE PIPELINE (decisions 14.118
and 14.168). Its coordinator receives events only, from one or more
source aggregates, as every event receiver's does
([event-receivers.md](event-receivers.md)); it never takes a command or a
fact from anyone. It wraps each event it receives, with no business
logic, as an always-accepted FACT, and records that fact on the
instance's stream through the aggregate pipeline: the fact path, the
snapshot-plus-tail load, the state cache, deduplication and the conflict
re-run ([pipeline.md](pipeline.md)). The process manager acts (its own
events, and the commands and facts it sends) or does nothing; it never
refuses. It is described by ComponentService with kind PROCESS_MANAGER.

Why a fact: a process manager is not a consistency boundary and holds no
business rule that can refuse (the CQRS Journey's objection). What it
handles already happened, so it cannot refuse it: it reacts and sends
commands, and the rules that can refuse stay in aggregates, which its
commands reach. The same shape is Yves Reynhout's Workflow Pattern,
Emmett's workflows ("the same mental model as command handlers"), Axon
Framework 5's workflows and event-sourced entities, and Wolverine with
Marten's process managers on aggregate handlers: in each, a wrapped input
is never rejected.

Use one only when a policy and queries are not enough:

- the workflow's state is not derivable from aggregates (the PM owns
  unique state);
- you need to query workflow status independently ("show all pending
  fulfillments");
- the workflow gathers what happened in SEVERAL aggregates;
- you must track the replies to the steps you start.

## 1. Inputs: each event, wrapped as a fact

The events a PM handles are those of its source aggregates whose types it
names (its sources are derived from them,
ProcessManagerDescriptor.input_aggregates), and every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2; decision 14.174). Its
coordinator receives them as every receiver's does, one stream's book at a
time, upcast, and runs each event through its delivery path
([event-receivers.md](event-receivers.md) §2): a parked stream's event waits,
an event below the PM's position on its stream is already handled, and one
above it catches the stream up first.

What it records per call is its declaration's (ProcessManagerDecl.per_call;
decision 14.174; [event-receivers.md](event-receivers.md) §2.1): one
event, the default, or a book of one or more. A process manager's book is
one source stream's consecutive events for ONE instance: an instance is
keyed by its trigger's correlation, and one write holds one instance's
stream, so a change of correlation ends a book. Its leading events for a
correlation with no instance, of a type that starts none, are skipped
before the book is formed (§4). Below, the TRIGGER is the book: one
event, or the book's events.

For each book left, the coordinator records one fact on the instance's
stream (§3), mechanically:

```text
  ReferenceBook
    cover      the instance's stream: the PM's aggregate, the trigger's
               edition, the trigger's correlation as root
    page       FactPage
      payload  RecordTrigger { trigger }: the source stream's book, each
               event whole, every part of it when an upcast split it
               (upcasting.md §7)
      produced the book's first event's EventRef, the PM's registered
               name, that event's depth + 1
      fact_id  derived, never recorded (identity-and-streams.md §3.3)
      correlation_id the trigger's
```

Nothing is sent to a PM:

```text
  - a deadline is an event of an aggregate the scheduler fired a fact into;
  - an explicit start or a manual control is a command to an aggregate whose
    events the PM handles;
  - a refusal of a command the PM sent comes back as the fact
    RecordRefusal (§5).
```

A PM's coordinator serves no Handle or Record to any caller
([command-handling.md](command-handling.md) §7): its Record call is to its
own business process.

**Meta-events.** Every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2) reaches a PM through
this path. The tombstone of a purged source stream is routed by a STORE
LOOKUP (decision 14.174 Q-G): the coordinator asks its own store for
the PM's roots holding an event whose EventCause names an event of the
purged stream (EventCause.produced.causation, an EventRef naming the
causing stream and sequence), and hands the tombstone to each of those
roots once, as a RecordTrigger through the recast of §1, as any
trigger: every workflow holding state the stream caused learns it is
gone. The lookup needs no bound: a purged root is spent and purged once
([bus-interface.md](bus-interface.md) §7), so no lookup finds roots an
earlier one told. No root is started for it. A root that was handed the stream's
events but decided nothing holds no trace of them (inputs are never
stored) and is not told: it holds nothing derived from the stream. Each
delivery is a book of its own, one write per root, in the lookup's
order; the PM's position moves past the tombstone in the write of the
last, or with no call when the lookup finds none. A delivery handed
again after its root's write is answered DUPLICATE by the root's stream
holding an event caused by the tombstone; one that decided nothing is
decided again, as any zero-event decision. Each delivery's outputs take
ids whose name holds the root beside the tombstone
([identity-and-streams.md](identity-and-streams.md) §3.2): the tombstone
and the EditionEnded are the only events handed to more than one root,
and an output's id
otherwise names only its cause, the PM and its index, so two roots'
outputs for it would deduplicate as each other's. The root's own events
keep its correlation (§3); its outputs take the trigger's, the purge's,
as every output does (§2).

**An EditionEnded** reaches a PM by the same store lookup (decision
14.174 Q-I): the roots holding an event caused by an event of the ended
stream, in its edition, main included (edition-meta-events.md §4.1),
each handed the EditionEnded once, as a book of its own, no root started,
with the same DUPLICATE, position and output-id rules as the tombstone's.

**A root that has ended** (§3) takes nothing more. One the lookup finds is
logged and skipped, not dead-lettered and parking nothing, the other
roots handed theirs (decision 14.191): the process manager ended it, so
there is no one left to tell. The same holds of an EditionEnded.

**A meta-event the lookup could not see.** When a PM writes an event
whose cause is an event of a purged (spent) or an ended stream (for a
purged stream, a step in flight when it was purged; for an ended one, also
a refusal arriving after the lookup, its event caused by the event that
caused the refused command, §5), the coordinator hands that root the
stream's terminal meta-event in the same step, and both answers land in
the step's one write, or neither does: a purged
stream's `StreamClosed`, the one left at sequence 0, handed as the purge event
at the EventRef it records (`StreamClosed.purge_event`), or an ended
stream's `EditionEnded`. It is answered DUPLICATE if the root already holds an
event caused by that stream's terminal meta-event of that type, at
whatever sequence. No sequence is compared: the check keys on the
stream being spent or ended, each of which happens once. So a root that
comes to hold state the stream caused is told, however late (decision
14.174).

## 2. The pipeline, and what it answers

The fact goes through the aggregate pipeline's steps
([pipeline.md](pipeline.md) §2) on the instance's stream, with one rule
for its deduplication:

```text
  1. validate      as any fact.
  2. assign ids    the fact's produced provenance, correlation and id (§1).
  3. load, then    the instance's stream: its newest valid snapshot and
     deduplicate   the events after it, or the cached state
                   (pipeline.md §4; snapshots.md). Then the PM's position
                   on the trigger's stream, read after the load: the
                   trigger below it is DUPLICATE, and nothing below runs.
                   The start rule (§4) is judged here.
  4. check         an instance stream not forked in the trigger's edition
                   (§3).
  5. business code CommandHandlerService.Record(RecordRequest), then the
                   write at the head step 3 loaded.
```

Record answers accepted only (RecordResponse.accepted, an Accepted): the
PM's own events, each with its cause in Accepted.causes (an event of the
book, by its sequence; one per event, in order), its state with them
folded in (filled by the client library), and its outputs, the commands
and facts it sends, each an Output (a Cover naming its root, a payload in its kind's arm,
and its cause, an event of the book). Under one event the client library
fills every cause with that event; under a book business code names
them. An Accepted with no event and
no output is the PM doing nothing: its position still moves past the
trigger.

The bus takes the outputs, checked, addressed and stamped, BEFORE that
write ([policies.md](policies.md) §5; decision 14.194): sent directly, the
default, each is answered by its destination first; through a message
outbox, each is a row of the write itself. The write is ONE write
(decision 14.168):

```text
  - the PM's events, appended at the loaded head;
  - its snapshot, by its storage policy (snapshots.md §2);
  - its outputs, where a message outbox takes them, as its entries, and
    the letter of any given up at the host's time limit;
  - its position on the trigger's stream, past the book's last event;
  - for a replay, the replay's record (event-receivers.md §4); a replay
    whose event is below the position is resequenced: decided on the
    instance's current state, the position left as it is
    (event-receivers.md §4.1).
```

It lands on condition of the head step 3 loaded and the position it read.
Losing either is a lost race: the coordinator runs again from step 3 on the
new head, under the race re-run cap ([pipeline.md](pipeline.md) §4). So two
deliveries of one trigger decide once (the second finds the first's position,
DUPLICATE), and two triggers for one instance, from two source streams, each
decide on the state the other left. At the cap the event is held and the step
tried again later (§6).

**Sending directly, a PM's outputs are delivered before its events exist.**
The other order would lose them: a crash after the write would find the
position past the trigger and nothing saved to send. So:

- **One turn at a time.** A PM's coordinator runs one step per instance at a
  time, every source stream's triggers and every refusal included, so no step
  of its own process takes the instance's head from under another whose
  outputs are already out (decision 14.194).
- **A crash, or a destination that cannot answer yet, runs the step again.**
  Delivered outputs are dropped by their ids; the PM decides on the state it
  had. What an interrupted step delivered and what the PM's stream then
  records can differ, if it decides differently the second time or its events
  come out in another order with another source's: the accepted residue of
  sending without saving.
- **Two processes that run one PM over one store use a message outbox**,
  whichever they are: one turn per instance is one process's promise. The
  loser of the head has saved nothing and sent nothing, and decides again.

Through a message outbox the outputs are sent after the write and cleared as
they are answered; what a crash left unsent the next start sends, and the PM
does not decide again.

The coordinator stamps each output as a policy's ([policies.md](policies.md)
§2; decision 14.179): over the Cover's, the destination aggregate named by its
type's declaration (its Cover's, where this process has no declaration of the
type, a meta-event's among them; decision 14.187) and the trigger's edition; a
derived id (cause, the PM's name, index), the trigger's correlation, and
produced provenance (the trigger, the PM's name, the trigger's depth + 1). A
PM may set an expected sequence beside a command to its trigger's own stream,
which it may command as a reactor may and a policy may not
([policies.md](policies.md) §2; decision 14.196).

Its outputs may include the purge meta-event, sent to another stream as a
policy's may, or to its trigger's own as a reactor's may
([bus-interface.md](bus-interface.md) §7.1; decisions 14.174 and 14.191).

What the coordinator checks of the answer, each the PM's bug (§6): an output
whose type the PM's sends does not list, INTERNAL
ANGZARR_REASON_UNDECLARED_OUTPUT; an event that is not one of its own (the
events it folds, its descriptor's events), INTERNAL
ANGZARR_REASON_UNDECLARED_EVENT (decision 14.146); an output or an event whose
cause is unset or is not a page (sequence and part) of the book the PM was
handed, or an answer whose causes are not one per event, INTERNAL
ANGZARR_REASON_CAUSE_NOT_IN_BOOK (args component, stream and sequence;
decisions 14.141 and 14.174); an event after a terminal meta-event, INTERNAL
ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST (decision 14.177); an output's Cover
lacking a root, its destination or target, as a policy's (policies.md §2). Any
failed check refuses the whole answer: nothing is appended, nothing is sent.
An expected sequence beside a fact is malformed output, its bug too. Conflict
modes are an aggregate's only; the generator refuses them on a PM.

Its events are ordinary stored events, published like an aggregate's.
The fact is never stored: the stream holds only the events the PM decided.
Each event's cause is an event of the trigger, never an input (the
owner's ruling, 2026-12-10): the coordinator stamps EventMeta.causation's
event arm, EventCause, with produced provenance (the EventRef of the
event its Accepted.causes entry names, the PM's name, that event's depth
+ 1), the correlation and the edition being the trigger's
([identity-and-streams.md](identity-and-streams.md) §5.4). Under one
event every event of one write shares its cause; under a book each names
its own. An event recorded for a refusal (§5) is caused by the event that
caused the refused command.

## 3. Stream

A PM instance's stream is (the PM's aggregate, an edition, a root): aggregate
is the one the PM owns (ProcessManagerDecl.aggregate), the edition is the
triggering event's, and the root is the triggering event's correlation_id,
unchanged: a correlation_id is always a 16-byte UUID and so a valid root
as it stands. Its events carry that correlation.

In a named edition the instance's stream must be forked there, as any stream
an event handler reaches ([edition-meta-events.md](edition-meta-events.md)
§2): the PM's step for a trigger in an edition its stream has no
EditionCreated in is refused FAILED_PRECONDITION
ANGZARR_REASON_EDITION_NOT_FORKED before business code runs, and nothing is
appended or sent. The stream may yet be forked, so the cause may pass
(decision 14.195): the trigger waits and the step is tried again after a
delay, for as long as the host lets it, an alert raised once; at a time limit
the host set, the trigger is dead-lettered as rejected_events with that
reason, and the PM's failure setting applies (§6).

A PM may END its own root, as an aggregate ends its stream: its answer's
last event is the terminal meta-event `EditionEnded`
([edition-meta-events.md](edition-meta-events.md) §4.1; decision
14.177), written with its other events and outputs in the one write, and
handed to the event handlers of the PM's stream as any EditionEnded.
Every later trigger of that correlation is then refused
FAILED_PRECONDITION ANGZARR_REASON_EDITION_ENDED before business code,
and nothing is appended or sent. The root will not reopen, so the cause
is permanent: the trigger is dead-lettered at once as rejected_events
with that reason, and the PM's failure setting applies (§6), PARK by
default parking the trigger's source stream. A consequence of
the ruling: a PM that ends a root has said no event of that correlation
should follow, so one that does is a letter for an operator.

## 4. Starting an instance

A PM instance exists once its stream holds an event (in the trigger's
edition, as read there). An event for a correlation with no instance
starts one only if the PM declares its type as STARTING
(ProcessManagerDecl.starting_types, event type names;
[component-options.md](component-options.md) §9; advertised to the
coordinator as ProcessManagerDescriptor.starting_types). It is then
recorded with an empty state. An event of another type for a correlation
with no instance is not recorded: the coordinator skips it, before a
book is formed (a book starts at an event that starts an instance or
finds one), logs it at
debug under ANGZARR_REASON_PM_NO_INSTANCE, counts it per (PM, event type)
and moves the PM's position past it. It is never dead-lettered (the
owner's ruling Q2, 2026-12-09; Axon ignores, NServiceBus discards).
The coordinator decides at pipeline step 3, before business code, by
the type the upcaster sidecar delivered, matching the fully-qualified name
its type URL ends in. An event for an instance that exists is recorded
whatever its type. A PM should declare as starting every event that can
arrive first: events from different aggregates arrive in no guaranteed
order.

## 5. Refusals

A destination that refuses a PM's command records nothing, and the refusal
comes back to the PM, which asked; so does a destination that has moved past
the sequence the command expected (RefusedCommand's answer `moved`;
[policies.md](policies.md) §3; decision 14.196). Its coordinator records it as
the fact RecordRefusal { refused }, the core RefusedCommand (the book of the
event that caused the command, the command as it was sent and the answer, its
`instance` naming the PM's own stream), on the instance's stream, through the
same pipeline (§2): its business process's one refusal callback (decision
14.126) answers as for a trigger, an Accepted of its events, its state and its
outputs (the owner's ruling Q3, 2026-12-09).

Sent directly, the refusal comes back inside the step that sent the command,
before that step's write. RecordRefusal is then decided on the instance's
history with the step's own events, not yet written, after it, and what it
answers is appended in the same one write: the trigger's events first, then
the refusal's. Through a message outbox the refusal is a step of its own, on
the instance's state as it then is; the write that records it also clears the
refused command's entry, on condition that the entry is still pending: that is
its deduplication ([event-receivers.md](event-receivers.md) §4). A callback
that fails for a command sent directly fails the trigger's whole step, its
events unwritten: the letter is the trigger's ([policies.md](policies.md) §5;
decision 14.204). Its outputs' ids derive from the refused command's id, not
the trigger ([identity-and-streams.md](identity-and-streams.md) §3.3), so an
undo never shares an id with an output of the same trigger. It never writes a
fact to its own stream.

A command replayed from its dead letter after a purge of the stream
whose event caused it, and refused, is not recorded on the instance, though
the instance's own stream lives: the refusal is the replay's outcome, for
the operator ([dlq-admin.md](dlq-admin.md) §4; decision 14.191). The purge
handed an instance holding an event the stream caused its tombstone (§1),
its occasion to act.

There is no compensation or notification channel (the owner's ruling Q6,
2026-12-09). A PM's step completes when the step's destination records the
event that says so, which the PM handles and records as its own event. A
rollback starts from a trigger (an event meaning the work cannot finish) or
from a refusal of a command it sent, and its client library's compensation
tooling builds the answer: the PM's failed event, then one undo per completed
step, newest first, each a FACT output to the step's destination, in the one
step, so an undo is never refused and compensation cannot loop (decision
14.83). A step that completes after the rollback is recorded and undone at
once by the same tooling.

## 6. Failures

A PM whose handler fails is an event handler that fails, its status classed as
a projector's is ([projectors.md](projectors.md) §6;
[command-handling.md](command-handling.md) §3): a retryable status, an
instance stream not forked in the trigger's edition (§3) and a write lost at
the race re-run cap may pass: the event is held and the step tried again, for
as long as the host lets it; then, or at once for a fatal bug, a trigger that
does not decode or an answer a check of §2 refuses, the trigger's book is
dead-lettered as rejected_events, its reason the failure's key, and alerted,
and nothing is appended. The wrapped fact is never itself a letter: the letter
is the event the PM received. A refusal the PM fails to record, or whose
answer fails a check, is dead-lettered as a policy's is
([policies.md](policies.md) §4) and alerted: sent directly, the trigger's book
as rejected_events, a replay running the whole step again (decision 14.204);
through a message outbox, the RefusedCommand it wrapped as rejected_refusal, a
replay recording it again, the instance's stream loaded afresh (decision
14.151).

What follows is its failure setting's, the one every event handler has
(on_handler_failure; decision 14.163; [event-receivers.md](event-receivers.md)
§3 and §5; decision 14.197): PARK, the default, parks the trigger's stream in
its position store, its other streams flowing, and the stream's later events
wait until the letter is replayed or deleted, when the stream is caught up
from its position; HALT stops the whole PM until every letter holding it is
cleared; PARK halts it while more streams are parked than the park bound
(decision 14.176). A refusal's failure parks the stream of the event that
caused the refused command, at the position it finds. The setting governs only
the PM's own failures. A command or fact it sent that its destination has not
taken, for a cause that may pass, is the destination's failure: it is sent
again for as long as the host lets it, and at a time limit it is dead-lettered
and the PM reports UNDELIVERED for the letter, whatever its setting
([policies.md](policies.md) §4 and §5;
[command-handling.md](command-handling.md) §3).

## 7. Deduplication

Deduplication is the coordinator's job, never the handler's
([event-receivers.md](event-receivers.md) §4): an event the bus delivers again
is dropped below the PM's position on its source stream before the pipeline
runs, and one that races the first delivery is answered DUPLICATE at pipeline
step 3 when it runs again after losing the write's condition, so no event is
recorded twice and no output is sent again. A refusal is recorded once, in the
one write of the step that sent the command, or by the clearing of the
command's entry in a message outbox; a letter's replay once, by its replay
record. The outputs' derived ids are deduplicated at their destinations like
any input ([identity-and-streams.md](identity-and-streams.md) §7).
