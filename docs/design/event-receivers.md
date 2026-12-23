# The event receiver's coordinator

**Status:** normative (decision 14.168, the owner's rulings of 2026-12-16; builds on decisions 14.123, 14.163, 14.164, 14.165 and 14.166; the start time, one feed for every receiver, decision 14.186; its waiting mark, decision 14.199; the halt read from the park marks, decision 14.176; an event waits until it is handled, decision 14.197; a projector keeping its own position, decision 14.172; a reactor, decision 14.173; what a call hands each kind, one event or a book, decision 14.174; a reactor's kept state, written with its position, decision 14.181; its outputs to its trigger's own stream, decision 14.184). Covers what every event receiver's coordinator does with an event, whatever the receiver's kind: the position store and the park mark, the one delivery path, how "already handled" is known for each kind of delivery, and PARK as state. The kinds' own steps are [projectors.md](projectors.md), [policies.md](policies.md), [process-managers.md](process-managers.md) and [reactors.md](reactors.md); the failure setting is [bus-interface.md](bus-interface.md) §6, the suspension §6.1, and the catch-up [cross-process-delivery.md](cross-process-delivery.md) §4; how a coordinator learns that a business process it drives across a network is gone is [liveness.md](liveness.md) §3.

An event receiver is a projector, a policy, a process manager or a reactor.
Its coordinator is the runtime that hands it events: angzarr-embedded's bus,
or a distributed coordinator. ONE coordinator design serves all four kinds, in
every runtime; the kinds differ only in the step that runs for an event (§6).
Nothing below is a kind's: a rule stated for one kind and not for the others
is a divergence to remove.

## 1. The position store

The coordinator keeps, per (receiver, stream), one RECORD in its position
store, its operational store (decisions 14.164 and 14.165):

```text
  position   the next sequence the receiver is to be handed on the stream
             (a mark: every sequence below it is handled or passed, the
             position itself is not; bus-interface.md §3). Unset: the
             receiver has handled nothing of the stream, and begins at
             its start, or at the start time (§1.1).
  waiting    why the receiver is not moving on the stream, or nothing
  mark       when it is (§1.2).
  park mark  the dead letters that parked the stream at its position,
             each by its id; empty when the stream is not parked (§5).
```

Beside the records it keeps each letter's REPLAY RECORDS (dlq-admin.md
§2): a letter is handled once a replay of it is recorded APPLIED or
DUPLICATE (§4).

A stream is (aggregate, edition, root): a root in two editions is two records.
An edition's stream starts, for every receiver, at its fork point: the pages
below it are its parent's, handed under the parent's cover (decision 14.142;
[queries-and-subscriptions.md](queries-and-subscriptions.md) §6) and never as
the edition's. So a stream handed "from its start" or "from sequence 0", here
or on any page, is an edition's from its fork point. The store is the
receiver's own: a policy's, a process manager's and a reactor's positions are
written in the step's one write (step 7, §2), a projector's after its answer,
in its coordinator's store (decision 14.97). An export carries the records and
an import restores them, both marks included.

**A record is checked against nothing** (decision 14.202). A position, a mark
and a reactor's kept state refer to a stream; the stream may be in another
store. So no store, in any configuration, refuses or changes one because its
own events or editions disagree: not when it is written, not when the store is
opened, and not at an import. One that names a stream the store does not hold
is kept as it is.

A projector that keeps its own position (ProjectorDecl.keeps_position;
[projectors.md](projectors.md) §7; decision 14.172) has no position in the
store: its record holds its marks alone, and its position is what it answers
when asked (ProjectorService.Positions). The coordinator keeps no copy of it.
A position written under its name before it declared keeps_position is deleted
at its first start that declares it, its marks, letters and replay records
kept, so a projector switched back reads no stale position: each stream is
handed from its start.

### 1.1 The start time

A host may give a receiver's coordinator a START TIME (decision 14.186): one
instant, UTC. Events recorded before it (EventMeta.recorded_at,
[identity-and-streams.md](identity-and-streams.md) §5) are never handed to the
receiver. Unset, the default, every stream is handed from its start. It is the
coordinator's, the same for every kind, local or remote
([bus-interface.md](bus-interface.md) §16.10), and no receiver filters for
itself: one code feeds events into components.

- **Where it applies.** To a stream the receiver has no position on: the
  coordinator begins it at its first event recorded at or after the start
  time. recorded_at never decreases along a stream, so the events before
  the start time are the stream's first ones and nothing is skipped
  between two events handed. A stream with a position goes on from its
  position; the start time neither moves it nor passes an event of it.
- **What is recorded.** Nothing, for the events before it: the stream
  still has no position, and the first step that lands on it writes one,
  past what it was handed. A projector that keeps its own position is
  first advanced to the first event handed
  ([projectors.md](projectors.md) §7), so its own check finds no gap.
- **A fixed, saved instant.** The host saves it and gives the same one at
  every launch. A host that gives "now" at each launch drops whatever was
  recorded while it was down on every stream it has no position on, and
  an event whose first step failed. angzarr cannot tell the two apart, so
  it checks nothing.
- **Nothing owed.** A stream whose events are all older owes the receiver
  nothing: a catch-up of it hands nothing. ListBehindStreams compares heads
  with positions and reads no event, so it still lists such a stream
  ([readiness-admin.md](readiness-admin.md) §5).
- **A new receiver** gets every stream's whole history, or its history from
  the start time where one is given, a remote receiver included.

### 1.2 The waiting mark

A receiver that stops moving on a stream says so in its record, once (decision
14.199). The mark is the receiver's state on that stream, beside its position,
whatever fed it the event and whatever stopped it; it is not the bus's. It
holds one of two things and nothing else:

```text
  the failure    the stable code of the failure that stopped it. The code
                 alone, never a message or an arg: those can quote an
                 event's content, which a purge must not leave behind. The
                 whole error is in the log, the alert and the letter. Beside
                 it, where a message the receiver sent was not taken, the
                 name of the aggregate it was sent to (decision 14.208).
  unfinished     work is owed on the stream, and nothing of its own is
                 wrong.
```

- **Written** at the first attempt that fails (its short burst of retries used
  up); in the letter's own write, when the failure parks the stream (§5);
  once, for every stream with work owed when the receiver is halted or
  suspended there (queued, or part-way through) and for each that gets an
  event while it is; and at a normal stop, for a stream still waiting its turn
  (bus-interface.md §2.1). On condition that the position is still what was
  read, so a slow copy cannot mark a stream another has moved.
- **No stream slips past a release.** A receiver that finds a stream halted or
  suspended saves the mark, and then reads the halt, from the park marks (§5),
  and the suspensions again, going on with the stream if they are over. What
  ends a halt is the release's own write, the one that takes the letter from a
  park mark; what ends a suspension is its removal. The release reads the halt
  and lists the waiting marks only after that write. So one of the two sees
  the stream, whichever comes first. The halt is never judged from what was
  parked before the write, so of two releases that land together the later
  finds it over.
- **Left as it is** while it stands: a second failure under another code, or
  of another target, writes nothing. Two exceptions: "unfinished" becomes the
  failure's code when an attempt fails, and the write that parks the stream
  sets its own failure's code, each with its target or none, so a parked stream never names a cause that has passed.
- **Removed** only by a step that read to the END of the stream, in the write
  that moves the position. Removed at the first move instead, a crash after it
  would leave nothing to say that the rest is owed. A step that moves without
  reaching the end, a replay, a person moving past the event, a reset, and the
  last letter leaving a parked stream each leave it "unfinished". A letter
  that leaves others behind changes nothing.
- **Normal running writes nothing more**: a receiver that keeps up has no
  mark.

**What it is for.** At a start a coordinator reads each receiver's own marks,
and carries on with those streams from their positions; one that is parked,
halted or suspended goes on waiting for its person. It reads no other stream
and looks for nothing else unhandled (§2; cross-process-delivery.md §4). And
it is what lets a transport be answered "done" for a stream that is not
moving: the bus has taken the event and is responsible for it
(bus-interface.md §2).

A projector that keeps its own position has its mark here, in its
coordinator's record; its commit and the mark's removal are two writes, and a
crash between them leaves a mark whose stream the next start reads once and
finds ended. A receiver whose positions are in memory has its marks there too,
and is rebuilt (bus-interface.md §17). A remote receiver's are in its own
store. Where that store cannot be written the mark cannot be saved: the
attempt is made again at each try, and a transport is told "again later"
meanwhile. A crash then, with the event no longer on its transport, leaves it
unhandled until its stream's next event or an operator's catch-up: the
accepted cost (decision 14.199). A purge event and an `EditionEnded` are the
last events of their streams, so one a crash left with no mark waits for the
operator's catch-up alone ([bus-interface.md](bus-interface.md) §7).

## 2. One delivery path

For each event that arrives for the receiver (from the bus, a catch-up or
a replay), in order:

```text
  1. hold       a suspension covering the stream, or a halt of the
                receiver, holds it: not handed, left where it waits
                (bus-interface.md §6 and §6.1). A replay passes a halt and
                is held by a suspension as PENDING.
  2. read       the receiver's record for the event's stream; for a
                projector that keeps its own position, the park mark
                from the record and the position from the projector,
                asked (projectors.md §7).
  3. parked     the park mark is not empty: the event is DROPPED (§5). A
                replay, and the events it catches up first (step 5), pass
                this step.
  4. handled    the event's sequence is below the position: already
                handled, DROPPED (§4). The position is absolute: a replay
                of an event below it is never handed at its sequence; it
                is resequenced instead (§4.1).
  5. catch up   the sequence is above the position: the stream's events
                from the position up to it (from the start time, where the
                stream has no position, §1.1) are read from the store and go
                through steps 3 to 7 first, in order (decision 14.166).
                A purged stream holds none of them: its purge event is
                handed in their place (bus-interface.md §7).
  6. step       the kind's step (§6), with the retry policy around it. Its
                last act is giving its outputs to the bus, which takes
                them or not (policies.md §5): one it does not take leaves
                the event unhandled, held with its waiting mark (§1.2)
                and tried again after a delay, no write of step 7 made.
  7. write      the step's one write: its position and its waiting mark
                (§1.2), and as the kind has them its events, its snapshot
                or a reactor's kept state, the outputs a message outbox
                saves, its letters, its park mark and a replay's record.
                All of it lands, or none of it. A
                projector that keeps its own position holds that part
                itself: a letter kept for a run it is moved past is kept
                first (projectors.md §7).
```

A held event stays where its stream is: the stream's waiting mark is written
if it has none (§1.2), and an event arriving for a stream so marked is not
queued beside it, the store holding it. A dropped event is logged at debug and
nothing else: it is no failure, no letter and no condition, and it is not
lost, since the store holds it (§5). An edition's fork (EditionCreated) is
never handed; its sequence counts as handled (bus-interface.md §4). Every
meta-event on the list is handed (§2.2).

Steps 2 to 4 read the store, never the receiver: a receiver is never
handed an event to decide whether it has seen it. The one exception is a
projector that keeps its own position, whose position step 2 asks it
for; it is still not handed an event to decide, and it ignores what it
holds besides (projectors.md §7).

### 2.1 What a call hands: a book

Every kind is handed its events the same way (decision 14.174): each
call of its step (§6) hands it one BOOK, consecutive events of one
stream whose types it names or are on the meta-event list (§2.2), in
stream order, upcast, each whole (every
part of a split event). Its declaration (per_call; component-options.md
§16) says how many a book may hold: one event, the default, or one or
more. The steps above run per event; under a book, the consecutive
events of the stream available to hand from step 4's position on reach
step 6 together. Nothing bounds a book: no declared maximum and no
coordinator limit. Business code relies on no grouping: a redelivery may
group the same events otherwise. Under one event every book holds one.

A book never holds an event that does not decode: that event is a failure of
its own (§3), and the events before and after it are books of their own. A
process manager's book never holds two instances' events
([process-managers.md](process-managers.md) §1).

The book is the unit of the step, for every kind:

```text
  call       one call of the kind's step, its answer checked as one;
  write      one write (step 7) for the whole book, its position past its
             last event, made once every output of the book is taken: it
             lands whole or not at all, never in part;
  redelivery a book handed again before its write is handed from the
             position; its outputs' ids derive from each output's cause,
             never from the book, so a re-run sends nothing twice;
  failure    the book fails as one, is retried as one and lettered as
             one (rejected_events, the book); the setting applies to it
             (§3). It is not split to find the event that failed: a
             handler that wants a failure to hold one event declares one
             event;
  replay     a letter's book is handed whole, at the position or
             resequenced (§4.1).
```

### 2.2 The meta-event list

Beside the event types it names, every event handler (a policy, a projector, a
process manager, a reactor) is handed every event whose type is on the
META-EVENT LIST below, at its sequence, through this one path, as any event
(decision 14.174, the owner's ruling of 2026-12-18): a call of its own under
one event per call, an event of the book under a book, an ordinary trigger
under a reactor's verdict. Its position moves past it when its step lands. The
list is part of every handler's subscription by default; the spec offers no
way to leave it out. This section is the list's one statement: every other
page names it, never restates it.

```text
  io.angzarr.v1.StreamClosed   TERMINAL. A purge's tombstone: the
                               stream's events below it are deleted
                               (bus-interface.md §7). Every handler holds
                               or acts on what the stream said, so every
                               handler must learn it is gone.
  io.angzarr.v1.EditionEnded   TERMINAL. The stream is over in its
                               edition, main included (edition-meta-events.md
                               §3, §4 and §4.1): how a handler following
                               the stream learns no more of it will come.
```

A TERMINAL meta-event closes the write that appends it: nothing follows
it in that write, so an answer that decides one decides it last, and the
coordinator refuses as malformed an answer with an event after it
(ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST; decision 14.177). Both on the
list are terminal. What follows the write is each one's own: after an
`EditionEnded` every input to the stream is refused before business code
(ANGZARR_REASON_EDITION_ENDED; edition-meta-events.md §2 and §4.1);
a `StreamClosed` is all that is left of its stream, erased in the
purge's one write: it is stored at sequence 0, handed as the purge event at
the EventRef it records, and its root is spent, every input to it refused (ANGZARR_REASON_STREAM_PURGED;
bus-interface.md §7). An `EditionEnded` is the same event whoever
wrote it: EndEdition, an operator's end of one stream, or an aggregate's
or a process manager's own answer, which ends its stream by deciding it
as the answer's last event (edition-meta-events.md §4.1). A
`StreamClosed` is written by a purge alone.

The list is by type, whichever arm of the EventPage carries it
(StreamClosed the event arm, EditionEnded the meta_event arm). Not on it:
`io.angzarr.v1.EditionCreated`, an edition's fork point, which no
business code is handed (edition-meta-events.md §3): the stream reads
its parent's timeline up to it and its own after it, so nothing a
handler holds changes there, and the stores act on it alone.

What a meta-event means is business code's. A projector drops what it
holds of a purged stream; a policy or a process manager that must tell
another aggregate sends it a command or a fact in answer, as to any
event. For each meta-event on the list that a handler's code names no
arm for, the generator emits an arm that answers nothing, so the step
lands with no output and the position moves past: the generator's
default, which business code overrides by naming one, never a filter of
the coordinator's. A meta-event carries the meta of the write that
appended it. A policy, a projector and a reactor are handed a meta-event
once, however far behind on the stream they were: of a purged stream it is
the one event left to hand. A process manager is handed the tombstone once on each of its roots
whose recorded events were caused by an event of the purged stream,
found by a lookup in its own store
([process-managers.md](process-managers.md) §1; decision 14.174 Q-G).
The tombstone's correlation is the purge's, by the rule every input's
follows ([identity-and-streams.md](identity-and-streams.md) §6.2): the
caller's when supplied (an erasure request's id, say), otherwise the
purge's command_id; every output a policy or a reactor sends because of
it carries that correlation, as any output takes its trigger's
(decision 14.174 Q-H). An EditionEnded reaches a process manager by the
same store lookup, on the roots its stream's events caused (decision
14.174 Q-I).

The contract: every runtime hands every meta-event on the list to every
handler of its stream (the bus's conformance suite, bus-interface.md
§13; `per_call_delivery.feature` C-1317 for a policy, a projector and a
reactor; `processed_state.feature` C-1312 for a process manager's
roots).

## 3. A failure

A step that fails for a cause that may pass is retried under the receiver's
retry policy: a short burst, then again and again after a delay, the stream
held with its waiting mark (§1.2) and the others going on. There is no limit
by default (decision 14.195); at one the host set, or at once for a fatal
failure (bus-interface.md §6), the setting, on_handler_failure, in the write
of step 7:

```text
  PARK   the letter, and the stream's park mark naming it, at the event
         (a book's first) (§5).
  HALT   the letter, and the park mark naming it, which halts the receiver
         (§5; decision 14.176).
```

Nothing moves the receiver past an event by itself: it waits until it is
handled, or until a person moves past it by deleting its letter (decision
14.197). There is no setting that skips.

**An event that does not decode is a failure like any other** (decision
14.197): fatal, under the setting. Where its bytes came with a broker's
message, the store's copy is read first, and the event is handled from it
if that decodes. A build that reads the bytes and a replay clear it, or a
person moves past it.

**A message its destination has not taken** is not the receiver's failure, so
the setting does not apply and no letter is written for the event: the event
is held and tried again, or the message waits in its outbox
([policies.md](policies.md) §5; bus-interface.md §6). A write the store
refuses for its size is the component's own failure, fatal
([health.md](health.md) §5).

## 4. Already handled

The coordinator never forwards an event its receiver has already handled.
This is the coordinator's rule, once, for every kind; no receiver
deduplicates what it is handed, but a projector that keeps its own
position, which ignores what it holds as well (projectors.md §7). How "already handled" is known depends on
how the delivery came:

```text
  an arriving or     handled when its sequence is below the receiver's
  caught-up event    position on its stream (step 4). The position is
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
  a replay of a      handled when a replay of the same letter is recorded
  letter             APPLIED or DUPLICATE. Then the new replay is
                     recorded DUPLICATE and nothing is delivered: a
                     second replay is a no-op with a recorded outcome.
```

A replay of a letter whose event is AT the receiver's position (a stream
parked at the failed event) is handed at its sequence, as the event would have
been. A replay's record is written in the replayed step's own write (step 7),
so a replay lands once even if two are asked for at once: the second loses the
write's condition and, run again, finds the first's record. A replay never
moves a position back. A projector that keeps its own position records the
replayed event in its own write, apart from the replay's record: a crash
between them is settled by the next management operation on the letter
([projectors.md](projectors.md) §7). A letter of a parked stream whose event
is at or below its answered position has its PENDING replay recorded APPLIED,
or, with none, its delete finished; either way it is released, nothing handed
(projectors.md §7).

### 4.1 Resequencing: a replay below the position

The position wins (the owner's ruling, 2026-12-16): an event below the
receiver's position is handled, and is never handed again at its original
position. A letter whose event lies below it (one whose failure was found
while a message outbox's entry was sent, the position already past the
trigger) is RESEQUENCED when it is replayed: its event is validated against
the receiver's current state and then reattempted as a new input on that
state, the position left where it is.

**The warning.** Every resequenced replay, of any kind, is recorded with
REPLAY_WARNING_RESEQUENCED (DeadLetterReplay.warnings), set when it is
requested, so it is in the replay's answer (ReplayDeadLetterResponse) and
in the letter's record: its event is handled out of order, on state that
has moved since, and the operator who asks for it is responsible for what
it does. A replay at the position carries no warning.

Validation, before anything runs, in order; the first check that fails
records the replay FAILED with its key as the why, delivers nothing, and
leaves the letter as it was:

```text
  receiver   the letter's component runs, with its kind
             (ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN, §7 of
             dead-letters.md);
  kind       the receiver is a policy, a process manager or a reactor,
             or a projector
             whose descriptor declares accepts_resequenced
             (ProjectorDecl.accepts_resequenced, copied into
             ProjectorDescriptor); a projector that does not is
             ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE, check "projector";
  stream     its edition has not ended
             (ANGZARR_REASON_EDITION_ENDED); and it is not parked by
             another letter, which does not fail the replay but HOLDS it
             (§4.2);
  payload    the event decodes and upcasts under the receiver's current
             upcaster (ANGZARR_REASON_PAYLOAD_UNDECODABLE);
  state      a process manager's start rule on the instance as it is now
             (process-managers.md §4): a non-starting event for no
             instance is ANGZARR_REASON_PM_NO_INSTANCE.
```

**The reattempt is the pipeline's own path for input that was decided
against no particular head.** No new mechanism: a resequenced event is
an input with no expected sequence, and the pipeline already decides
such an input on current state and re-runs it on the new head when it
loses the race at the append (pipeline.md §4; the race re-run cap,
decision 14.84). The conflict modes (STRICT, AGGREGATE_HANDLES,
COMMUTATIVE; pipeline.md §5, decision 14.122) are not that path and do
not apply: they judge a client's expected sequence ("I decided having
seen version N") against the head, and a resequenced event carries none,
since its receiver never decided on any version of its own stream; a
process manager's input is a fact, which has no Handling and no conflict
mode, and the generator refuses a mode on a process manager (decision
14.122). Per kind:

```text
  process    a RecordTrigger wrapping the letter's event, recorded as any
  manager    fact is (pipeline.md §4, §7): decided on the instance's
             current state (its head, its newest snapshot, or the cached
             state), appended at the head it loaded, a lost race re-run
             on the new head under the race re-run cap. Only the
             deduplication by position is skipped, since the replay's
             record does it. Its write holds its events (EventCause
             naming the letter's event), its outputs and the replay's
             record; the position is not written.
  policy     stateless, so there is no head to decide on: its React,
             handed a book of the letter's event alone, now. Its outputs'
             ids derive from (the event, the policy, index) as the first
             attempt's would have, so a destination that already holds
             one answers it DUPLICATE; each is sent as any policy output
             is, and taken by the bus the same way; a command that carries no
             expected sequence is decided on its destination's current
             state. The replay's record is the step's one write, with
             the outputs a message outbox saves; the position is not
             written.
  reactor    its verdict first, on the letter's event (or, for a
             rejected_refusal, on the refusal), then on DELIVER its React
             (or HandleRefusal), each handed the kept state as it is now
             (reactors.md §6 and §7). The state it returns, its outputs,
             their ids as the first attempt's, and the replay's record
             are one write, landing only if the state is still the one it
             was handed, and otherwise done again on the new one, verdict
             first; the position is not written.
  projector  declaring accepts_resequenced: Project, handed a book of the
             letter's event alone with ProjectRequest.resequenced set.
             The projector owns its read model and its state, which the
             coordinator cannot see or validate; by declaring, it
             undertakes to apply an event older than those it has
             projected (it otherwise applies a result only if it is newer
             than what it holds, decision 14.138, P1). Its answer may
             carry a preview (ProjectResponse.preview), its own account
             of the change in its own form, opaque to angzarr, kept in
             the replay's record (DeadLetterReplay.preview) for the
             operator. The replay's record is written when the projector
             answers; the position is not written. Not declaring: the
             letter is cleared by deleting it, or by rebuilding the
             projection.
```

A reattempt that fails is recorded FAILED with its failure as the why,
the letter kept unchanged (keep-first, dead-letters.md §7); it parks
nothing and halts nothing, since the position was never at it. A process
manager's reattempt at the race re-run cap is recorded FAILED
ANGZARR_REASON_RETRY_CAP_EXHAUSTED. A second replay after one recorded
APPLIED or DUPLICATE is recorded DUPLICATE (§4).

### 4.2 A resequenced replay held by a park

A resequenced replay of a stream another letter parks would run ahead of
the event that parks it, so it is HELD, as a suspension holds a replay
(§2, step 1), never failed:

- **Recorded.** The replay is recorded PENDING when it is asked for, its
  warning set and DeadLetterReplay.held_by naming a letter that parks the
  stream (the oldest in the mark); the admin answer is that record. The
  record is in the store, so a hold survives a restart.
- **Released.** When the stream's park mark becomes empty (§5), the
  stream is caught up from its position first, so the events dropped
  while it was parked are handled in order, and then the held replays
  run, oldest request first (replayed_at, then letter id), each
  validated again (§4.1) on the state the catch-up left and recorded
  then; held_by is cleared as each runs. A catch-up that parks the
  stream again holds them still, held_by naming the new letter.
- **One per letter.** A letter has at most one held replay: asking again
  while one is held answers that record and records nothing new.
  Deleting a letter drops its held replay. A held replay is not a letter
  in the park mark and releases nothing.
- **Suspended as well.** A suspension of the stream holds the release's
  catch-up and the held replays alike until its resume (§5).

Commands and facts a receiver sent are deduplicated at their destinations
by their derived ids ([identity-and-streams.md](identity-and-streams.md)
§7), so a re-run of a step whose write did not land sends nothing twice.

## 5. PARK is state

A stream is parked exactly when its park mark names a letter. The mark is
written in the write that keeps the letter, by the coordinator, from the
failure itself; it is never inferred from a letter, from how a letter is
keyed, or from what a letter holds. A refusal callback's letter is keyed
by the refused command's id ([dead-letters.md](dead-letters.md) §7), and
it parks the trigger's stream (RefusedCommand.trigger's cover) like any
other.

- **Where it parks.** At the stream's position as the failure finds it. A
  failure before the step's write leaves the position at the failed event, and
  the stream is parked there: so is every failure where outputs are sent
  directly. A failure found while a message outbox's entry is sent (a refusal
  callback's failure, an output its destination rejects as the sender's own)
  finds the position past the trigger, already moved by the write that saved
  the outputs, and the stream is parked there.
- **A refusal callback that fails for a command sent directly** parks the
  stream at the trigger, none of whose step is written. Its letter is the
  trigger's (rejected_events), and its replay runs the whole step again, as
  any failed step's does ([policies.md](policies.md) §5; decision 14.204).
- **What it does.** An event of a parked stream is dropped at step 3,
  not queued: the store holds it.
- **What releases it.** A replay of a letter the mark names, recorded APPLIED
  or DUPLICATE, removes the letter from the mark in its own write (and moves
  the position past the replayed event if it was at it), and so does deleting
  the letter (the position moving past the event it holds, if at it). A replay
  PENDING or FAILED leaves the mark. When the mark is empty the stream is
  released, its waiting mark "unfinished" in that same write (§1.2), so a
  crash straight after loses nothing: the coordinator catches it up at once
  from its position, that one stream (decision 14.166's catch-up), so the
  events dropped while it was parked are read again from the store and handed
  in order, and then the resequenced replays it held run (§4.2). A suspension
  of the stream holds that catch-up until its resume.
- **Two letters, one stream.** A stream can be parked by more than one
  letter (a refusal callback failing for a command of an earlier trigger
  while the stream is parked); it stays parked until the mark is empty.
- **The park bound** counts parked streams: the receiver is halted while
  more than `park_bound` of its streams are parked, and runs again as
  soon as a release brings them back to the bound (bus-interface.md §6;
  decision 14.176).
- **A restart** keeps every park mark, since the store does, and so
  every halt: the halt is read from the park marks, under PARK while more
  streams are parked than the bound, under HALT while any is, never kept
  in memory (decisions 14.165 and 14.176).
- **Seen from both sides.** A stored letter names the stream it parks
  (StoredDeadLetter.parks, [dlq-admin.md](dlq-admin.md) §2) exactly while the
  stream's park mark names the letter, and that stream's HeldStream says
  `parked` exactly while the mark names any.
- **Readiness.** A parked stream carries its waiting mark (§1.2) beside its
  park mark, so it is a held stream: the receiver reports DEGRADED and names
  it, with the failure's code, in ComponentReadiness's `held`
  (bus-interface.md §2.3).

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

The verdict on the book (§2.1), one per event of it, then ReactorService.React
with the events it DELIVERs as its book, with their keys, and the outputs the
verdict carried for the events it SKIPs. A reactor that declares a state is
handed its kept state for the stream with every call, the verdict's included,
and React returns its new state, as a verdict that SKIPs may, written in the
step's write with the position and the outputs, on condition that the state is
still the version the step was handed ([reactors.md](reactors.md) §6; decision
14.181). The verdict is one step: the coordinator answers it DELIVER itself,
for every event, in place of ReactorService.Verdict, for a reactor declared
idempotent, and calls Verdict for any other. The outputs are checked,
addressed and stamped as a policy's, but may name the trigger's own stream
(decision 14.184), and given to the bus before the write that moves the
position past the trigger; nothing is written before the effect. A refusal of
one of its commands is handed to ReactorService.HandleRefusal after its own
verdict ([reactors.md](reactors.md) §2 to §5).
