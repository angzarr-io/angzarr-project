# The event receiver's coordinator

**Status:** normative. Covers what every event receiver's coordinator does with an event, whatever the receiver's kind: its position store, the one delivery path, how "already handled" is known, and what a failure and a stop leave. The rules are the bus's (BUS-ORDER-001 to -003, BUS-FEED-001, BUS-STUCK-001 to -004, BUS-RUN-001). The kinds' own steps are [projectors.md](projectors.md), [policies.md](policies.md), [process-managers.md](process-managers.md) and [reactors.md](reactors.md); how a coordinator learns that a business process it drives across a network is gone is [liveness.md](liveness.md) §3.

An event receiver is a projector, a policy, a process manager or a reactor.
Its coordinator is the runtime that hands it events: angzarr-embedded's bus,
or a distributed coordinator. ONE coordinator design serves all four kinds, in
every runtime; the kinds differ only in the step that runs for an event (§6).
Nothing below is a kind's: a rule stated for one kind and not for the others
is a divergence to remove.

## 1. The position store

The coordinator keeps, per (receiver, stream), a POSITION in its position
store, its operational store (decisions 14.164 and 14.165): the next sequence
the receiver is to be handed on the stream. Every sequence below it is handled
or passed, the position itself is not. Unset: the receiver has handled nothing
of the stream, and begins at its start, or at the start time (§1.1). It says
nothing of a failure: the letter does (§5).

The store is the receiver's own: a policy's, a process manager's and a
reactor's positions are written in the step's one write (step 7, §2), a
projector's after its answer, in its coordinator's store (decision 14.97). An
export carries the positions and an import restores them.

**A record is checked against nothing** (decision 14.202). A position and a
reactor's kept state refer to a stream; the stream may be in another store. So
no store, in any configuration, refuses or changes one because its own events
disagree: not when it is written, not when the store is opened, and not at an
import. One that names a stream the store does not hold is kept as it is.

### 1.1 The start time

A host may give a receiver's coordinator a START TIME (BUS-FEED-001): one
instant, UTC, compared with EventMeta.recorded_at
([identity-and-streams.md](identity-and-streams.md) §5). It is the
coordinator's, the same for every kind, local or remote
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
- **Nothing owed.** A stream whose events are all older owes the receiver
  nothing: a catch-up of it hands nothing. ListBehindStreams compares heads
  with positions and reads no event, so it still lists such a stream
  ([readiness-admin.md](readiness-admin.md) §5).

### 1.2 The unfinished list

For each receiver, the saved names of the streams it still has to look at; it
holds no event. An orderly stop writes it in one write, which also marks it
complete, though it may be empty. A start takes that mark away before any work
and goes on with the streams on the list from their positions, by the one
delivery path. It looks at no other stream. A name leaves the list in the write
that brings the receiver up to date there, or that saves a letter. A receiver
fed by a broker needs no list. A start that finds no mark, though the receiver
has a position, warns (BUS-RUN-001; C-1504, C-1539).

A host may have the list kept at every write, and it is off unless the host
says so: the write that records an event then also puts its stream's name on
the list of each receiver that wants it, so a crash leaves none behind.

## 2. One delivery path

For each event that arrives for the receiver (from the bus, a catch-up or
a replay), in order:

```text
  1. suspended  a suspension covers the stream: nothing is handed, and a
                replay is refused (BUS-STUCK-004). The resume finds the
                stream behind.
  2. read       the receiver's position on the event's stream.
  3. handled    the event's sequence is below the position: already
                handled, DROPPED (§4).
  4. load       a projector's entry for the stream is missing: it is made
                again first (projectors.md §4).
  5. catch up   the sequence is above the position: the stream's events
                from the position up to it (from the start time, where the
                stream has no position, §1.1) are read from the store and go
                through steps 6 and 7 first, in order (decision 14.166). So
                an event the receiver failed on comes first. A deleted stream
                holds none of them: its delete is handed in their
                place (bus-interface.md §7).
  6. step       the kind's step (§6), tried a few times where its failure
                may pass. Its last act is giving its outputs to the bus,
                which takes them or not (policies.md §5): one it does not
                take leaves the event unhandled.
  7. write      the step's one write: its position, and as the kind has
                them its events, its snapshot or a reactor's kept state,
                and the outputs a message outbox saves. All of it lands, or
                none of it.
```

A dropped event is logged at debug and nothing else: it is no failure, no
letter and no condition. Every meta-event on the list is handed (§2.2).

Steps 2 and 3 read the store, never the receiver: a receiver is never
handed an event to decide whether it has seen it.

### 2.1 What a call hands: a book

Each call of a kind's step (§6) hands it a BOOK holding one event
(BUS-ORDER-001), upcast, of a type it
names or on the meta-event list (§2.2).

### 2.2 The meta-event list

Beside the event types it names, every event handler (a policy, a projector, a
process manager, a reactor) is handed every event whose type is on the
META-EVENT LIST below, at its sequence, through this one path, as any event
(decision 14.174, the owner's ruling of 2026-12-18): a call of its own, and an ordinary trigger
under a reactor's verdict. Its position moves past it when its step lands. The
list is part of every handler's subscription by default; the spec offers no
way to leave it out. This section is the list's one statement: every other
page names it, never restates it.

```text
  io.angzarr.v1.StreamClosed   TERMINAL. What a delete leaves: the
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
(ANGZARR_REASON_STREAM_ENDED); a `StreamClosed` is all that is left of its stream, erased in the
delete's one write: it is stored at sequence 0, handed as the delete at the
EventRef it records, and its root is spent, every input to it refused (ANGZARR_REASON_STREAM_PURGED;
bus-interface.md §7). A `StreamEnded` is the same event whoever
wrote it: an operator's end of the stream, or an aggregate's
or a process manager's own answer, which ends its stream by deciding it
as the answer's last event. A `StreamClosed` is written by a delete alone.

The list is by type, whichever arm of the EventPage carries it
(StreamClosed the event arm, StreamEnded the meta_event arm).

**The shred event** (HANDLER-SHRED-001) joins the list with its message, not
yet defined. It is not terminal: it is handed in its turn, after a
`StreamEnded` too. Where the events a handler follows hold a sensitive field
and its code names no arm for a shred, the generated arm fails UNIMPLEMENTED,
a bug (C-1712).

What a meta-event means is business code's. A projector drops what it
holds of a deleted stream; a policy or a process manager that must tell
another aggregate sends it a command or a fact in answer, as to any
event. For a delete or an end that a handler's code names no
arm for, the generator emits an arm that answers nothing, so the step
lands with no output and the position moves past: the generator's
default, which business code overrides by naming one, never a filter of
the coordinator's. A meta-event carries the meta of the write that
appended it. A policy, a projector and a reactor are handed a meta-event
once, however far behind on the stream they were: of a deleted stream it is
the one event left to hand. A process manager is handed the delete once on each of its roots
whose recorded events were caused by an event of the deleted stream,
found by a lookup in its own store
([process-managers.md](process-managers.md) §1; decision 14.174 Q-G).
The delete's correlation is its request's, by the rule every input's
follows ([identity-and-streams.md](identity-and-streams.md) §6.2): the
caller's when supplied, otherwise the request's
command_id; every output a policy or a reactor sends because of
it carries that correlation, as any output takes its trigger's
(decision 14.174 Q-H). A StreamEnded reaches a process manager by the
same store lookup, on the roots its stream's events caused (decision
14.174 Q-I).

The contract: every runtime hands every meta-event on the list to every
handler of its stream (the bus's conformance suite, bus-interface.md
§13; `per_call_delivery.feature` C-1317 for a policy, a projector and a
reactor, C-1312 for a process manager's roots).

## 3. A failure

What a failure does is BUS-STUCK-001's and -002's: a bug leaves a letter at
once, a failure that may pass after a few tries. Nothing of the step is
written, so the position stays at the event (§5).

**An event that does not decode is a failure like any other** (decision
14.197). Where its bytes came with a broker's
message, the store's copy is read first, and the event is handled from it
if that decodes. A build that reads the bytes handles it when the stream is next
looked at, or an operator has it skipped.

**A message its destination has not taken** is sent again a few times, the
receiver asked nothing meanwhile, and then leaves a letter that names the
destination. Sent directly, the event is then unhandled, and is handed again
whole ([policies.md](policies.md) §5). A write the store
refuses for its size is the component's own failure, fatal
([health.md](health.md) §5).

## 4. Already handled

The coordinator never forwards an event its receiver has already handled.
This is the coordinator's rule, once, for every kind; no receiver
deduplicates what it is handed, but a projector with storage of its own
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
  a refusal of a     sent directly, part of the step that sent it, handled
  command sent       with its event. Through a message outbox, handled
                     when the refused command's entry is cleared: the
                     write that records the refusal clears it, on
                     condition that it is still pending (policies.md §4
                     and §5).
  a replay of an     as an arriving event: a replay puts the stream back on
  event's letter     the bus, and gives nothing if the position has passed
                     the event.
  a replay of a      as the message: once it is taken, or the refusal is
  message's letter   handled, its entry in the message outbox is cleared,
                     and a second replay finds nothing to do.
```

A replay is therefore in order, and passing an event over is final.

Commands and facts a receiver sent are deduplicated at their destinations
by their derived ids ([identity-and-streams.md](identity-and-streams.md)
§7), so a re-run of a step whose write did not land sends nothing twice.

## 5. What a failure leaves

- **A letter**, which names the event or holds the message, and the position
  before the event. Nothing else is written, and nothing tries again by
  itself.
- **What brings the event back** is whatever has the stream looked at: its
  next event, a replay, a catch-up or a resume. The failed event is handed
  first, whole, and then the others in order. If it fails again, the same
  letter counts it, and the later events are not handed.
- **A skip** by an operator moves the position past the event, for good.
  Where outputs are sent directly, the event's messages not yet delivered are
  given up with it, and what was delivered stands.
- **The letter is flagged as processed** once the position has passed its
  event, by whatever way. Deleting it changes nothing else (BUS-STUCK-003).
- **Through a message outbox** the position has already passed the event when a
  message, or the callback for its refusal, fails. The letter is then the
  message's: it is flagged once the message is taken or the refusal handled.
  Until then, or until it is skipped, what follows to the same target stream
  is not sent.
- **A refusal callback that fails for a command sent directly** fails the
  event's step, so the letter is the event's (rejected_events), and the whole
  step runs again ([policies.md](policies.md) §5; decision 14.204).

## 6. The kind's step

### 6.1 A projector

ProjectorService.Project with the book (§2.1). Its answer
is "handled" or a failure; its position is recorded after it
([projectors.md](projectors.md) §6).

### 6.2 A policy

PolicyService.React with the book (§2.1); its outputs, checked, addressed and
stamped, are given to the bus, and once it has taken them the write moves its
position past the trigger. A refusal of one of its commands is handed to
HandleRefusal, whose outputs are taken the same way
([policies.md](policies.md) §4 and §5).

### 6.3 A process manager

The aggregate pipeline, on a fact the coordinator wraps
([process-managers.md](process-managers.md) §1 and §2): the book (§2.1; one
instance's events) as `RecordTrigger`, or a refusal of a command the process
manager sent as `RecordRefusal`, recorded through CommandHandlerService.Record
on the instance's stream. Its deduplication is the pipeline's step 3: after
the instance's stream is loaded, the process manager's position on the
trigger's stream is read, and a book below it is answered DUPLICATE without
business code. Its outputs are given to the bus first; its write holds its
events, its snapshot and its position past the book, on condition of the head
it loaded and the position it read; losing either is a lost race, re-run from
the load ([pipeline.md](pipeline.md) §4).

### 6.4 A reactor

The verdict on the event, then on DELIVER ReactorService.React with it and its
key, or on SKIP the outputs the verdict carried. A reactor that declares a state is
handed its kept state for the stream with every call, the verdict's included,
and React returns its new state, as a verdict that SKIPs may, written in the
step's write with the position and the outputs, on condition that the state is
still the version the step was handed ([reactors.md](reactors.md) §6; decision
14.181). The verdict is one step: the coordinator answers it DELIVER itself
in place of ReactorService.Verdict, for a reactor declared
idempotent, and calls Verdict for any other. The outputs are checked,
addressed and stamped as a policy's, but may name the trigger's own stream
(decision 14.184), and given to the bus before the write that moves the
position past the trigger; nothing is written before the effect. A refusal of
one of its commands is handed to ReactorService.HandleRefusal after its own
verdict ([reactors.md](reactors.md) §2 to §5).
