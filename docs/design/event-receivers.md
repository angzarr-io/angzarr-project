# The event receiver's coordinator

**Status:** normative (decision 14.168, the owner's rulings of 2026-12-16; builds on decisions 14.123, 14.163, 14.164, 14.165 and 14.166). Covers what every event receiver's coordinator does with an event, whatever the receiver's kind: the position store and the park mark, the one delivery path, how "already handled" is known for each kind of delivery, and PARK as state. The kinds' own steps are [projectors.md](projectors.md), [policies.md](policies.md) and [process-managers.md](process-managers.md); the failure setting is [bus-interface.md](bus-interface.md) §6, the suspension §6.1, and the catch-up [cross-process-delivery.md](cross-process-delivery.md) §4.

An event receiver is a projector, a policy or a process manager. Its
coordinator is the runtime that hands it events: angzarr-embedded's kernel
for one run inline, its bus for one served, a distributed coordinator. ONE
coordinator design serves all three kinds, in every runtime and mode; the
kinds differ only in the step that runs for an event (§6). Nothing below is
a kind's: a rule stated for one kind and not for the others is a
divergence to remove.

## 1. The position store

The coordinator keeps, per (receiver, stream), one RECORD in its position
store, its operational store (decisions 14.164 and 14.165):

```text
  position   the next sequence the receiver is to be handed on the stream
             (a mark: every sequence below it is handled or passed, the
             position itself is not; bus-interface.md §3). Unset: the
             receiver has handled nothing of the stream.
  park mark  the dead letters that parked the stream at its position,
             each by its id; empty when the stream is not parked (§5).
```

Beside the records it keeps each letter's REPLAY RECORDS (dlq-admin.md
§2): a letter is handled once a replay of it is recorded APPLIED or
DUPLICATE (§4).

A stream is (aggregate, edition, root): a root in two editions is two
records. The store is the receiver's own: a policy's and a process
manager's positions are written in the write that holds their outputs
(and a process manager's events), a projector's after its answer, in its
coordinator's store (decision 14.97). An export carries the records and
an import restores them, park marks included.

## 2. One delivery path

For each event that arrives for the receiver (from the bus, the inline
chain, a catch-up or a replay), in order:

```text
  1. hold       a suspension covering the stream, or a halt of the
                receiver, holds it: not handed, left where it waits
                (bus-interface.md §6 and §6.1). A replay passes a halt and
                is held by a suspension as PENDING.
  2. read       the receiver's record for the event's stream.
  3. parked     the park mark is not empty: the event is DROPPED (§5). A
                replay passes this step.
  4. handled    the event's sequence is below the position: already
                handled, DROPPED (§4). The position is absolute: a replay
                of an event below it is never handed at its sequence; it
                is resequenced instead (§4.1).
  5. catch up   the sequence is above the position: the stream's events
                from the position up to it are read from the store and go
                through steps 3 to 7 first, in order (decision 14.166).
  6. step       the kind's step (§6), with the retry policy around it.
  7. write      the step's one write: its position, and as the kind has
                them its outputs, its events, its letter, its park mark
                and a replay's record. All of it lands, or none of it.
```

A dropped event is logged at debug and nothing else: it is no failure, no
letter and no condition, and it is not lost, since the store holds it
(§5). A framework meta-event is never handed; its sequence counts as
handled (bus-interface.md §4).

Steps 2 to 4 read the store, never the receiver: a receiver is never
handed an event to decide whether it has seen it.

## 3. A failure

A step that fails is retried under the receiver's retry policy; a
retryable failure reaches the failure setting only at the cap, a fatal one
at once (bus-interface.md §6). Then the setting, on_handler_failure, in
the write of step 7:

```text
  SKIP   the letter, and the position past the event.
  PARK   the letter, and the stream's park mark naming it (§5).
  HALT   the letter, the park mark naming it, and the receiver halted
         (in memory; decision 14.165).
```

Bad parsing is never held: a trigger that does not decode is lettered
and passed under every setting, and parks nothing (decision 14.163). A
destination's failure moves the sender past whatever its setting
(bus-interface.md §6).

## 4. Already handled

The coordinator never forwards an event its receiver has already handled.
This is the coordinator's rule, once, for every kind; no receiver
deduplicates what it is handed. How "already handled" is known depends on
how the delivery came:

```text
  an arriving or     handled when its sequence is below the receiver's
  caught-up event    position on its stream (step 4). The position is
                     written in the step's write, on condition that it
                     is still what step 2 read: a redelivery after the
                     write is dropped, and one racing it loses the
                     condition, reads again and is dropped. A
                     projector's write is its own (§6.1).
  a refusal of a     handled when the refused command's outbox entry is
  command sent       cleared: the write that records the refusal clears
                     it, on condition that it is still pending
                     (policies.md §4 and §5).
  a replay of a      handled when a replay of the same letter is recorded
  letter             APPLIED or DUPLICATE. Then the new replay is
                     recorded DUPLICATE and nothing is delivered: a
                     second replay is a no-op with a recorded outcome.
```

A replay of a letter whose event is AT the receiver's position (a stream
parked at the failed event) is handed at its sequence, as the event would
have been. A replay's record is written in the replayed step's own write
(step 7), so a replay lands once even if two are asked for at once: the
second loses the write's condition and, run again, finds the first's
record. A replay never moves a position back.

### 4.1 Resequencing: a replay below the position

The position wins (the owner's ruling, 2026-12-16): an event below the
receiver's position is handled, and is never handed again at its
original position. A letter whose event lies below it (one written under
SKIP, or one whose failure was found after an outbox write, the position
already past the trigger) is RESEQUENCED when it is replayed: its event is
validated against the receiver's current state and then reattempted as a
new input on that state, the position left where it is.

Validation, before anything runs, in order; the first that fails records
the replay FAILED with its key as the why, delivers nothing, and leaves
the letter as it was:

```text
  receiver   the letter's component runs, with its kind
             (ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN, §7 of
             dead-letters.md);
  kind       the receiver is a policy or a process manager: a projector's
             letter is never resequenced
             (ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE, check
             "projector");
  stream     the stream is not parked by another letter, since the
             reattempt would run ahead of the event that parks it (the
             same key, check "parked"); it was not purged past the event
             (check "purged"); its edition has not ended
             (ANGZARR_REASON_EDITION_ENDED);
  payload    the event decodes and upcasts under the receiver's current
             upcaster (ANGZARR_REASON_PAYLOAD_UNDECODABLE);
  state      a process manager's start rule on the instance as it is now
             (process-managers.md §4): a non-starting event for no
             instance is ANGZARR_REASON_PM_NO_INSTANCE.
```

The reattempt, per kind:

```text
  process    a RecordTrigger wrapping the letter's event, decided by the
  manager    pipeline on the instance's current state (its head, its
             newest snapshot, or the cached state), the deduplication by
             position skipped since the replay's record does it; its
             write holds its events (EventCause naming the letter's
             event), its outputs and the replay's record, on condition
             of the head it loaded. The position is not written.
  policy     its React, handed a book of the letter's event alone, now;
             its outputs' ids derive from (the event, the policy, index)
             as the first attempt's would have, so a destination that
             already holds one answers it DUPLICATE. Its outputs and the
             replay's record are one outbox write; the position is not
             written.
  projector  never: a projector owns its read model and its state, which
             the coordinator cannot see or validate, and a projector
             already past the event applies a result only if its sequence
             is newer than the one it holds (decision 14.138, P1), so
             handing it back would be ignored or would overwrite newer
             state. Its letter is cleared by deleting it, or by rebuilding
             the projection.
```

A reattempt that fails is recorded FAILED with its failure as the why,
the letter kept unchanged (keep-first, dead-letters.md §7); it parks
nothing and halts nothing, since the position was never at it. A second
replay after one recorded APPLIED or DUPLICATE is recorded DUPLICATE (§4).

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

- **Where it parks.** At the stream's position as the failure finds it.
  A failure before an outbox write leaves the position at the failed
  event, and the stream is parked there. A failure found after it (a
  refusal callback's failure, an output its destination rejects as the
  sender's own, found while the outbox is relayed) finds the position
  past the trigger, already moved by the write that stored the outputs,
  and the stream is parked there.
- **What it does.** An event of a parked stream is dropped at step 3,
  not queued: the store holds it.
- **What releases it.** A replay of a letter the mark names, recorded
  APPLIED or DUPLICATE, removes the letter from the mark in its own write
  (and moves the position past the replayed event if it was at it), and
  so does deleting the letter (the position moving past the event it
  holds, if at it). A replay PENDING or FAILED leaves the mark. When the
  mark is empty the stream is released: the coordinator catches it up at
  once from its position, that one stream (decision 14.166's catch-up), so
  the events dropped while it was parked are read again from the store
  and handed in order. A suspension of the stream holds that catch-up
  until its resume.
- **Two letters, one stream.** A stream can be parked by more than one
  letter (a refusal callback failing for a command of an earlier trigger
  while the stream is parked); it stays parked until the mark is empty.
- **The park bound** counts parked streams: a failure that would park
  one more than `park_bound` halts the receiver instead (bus-interface.md
  §6).
- **A restart** keeps every park mark, since the store does. The halt,
  held in memory, is re-derived from the marks: under PARK the receiver
  is halted again if more streams are parked than its bound; under HALT,
  if any is (decision 14.165, the marks taking the letters' place).
- **Readiness.** A parked stream is a held stream: the receiver reports
  DEGRADED and names it in `held_streams` (readiness-admin.md).

## 6. The kind's step

### 6.1 A projector

ProjectorService.Project with a book of the stream's events. Its answer
is "handled" or a failure; its position is recorded after it
([projectors.md](projectors.md) §6).

### 6.2 A policy

PolicyService.React with a book of the stream's events; its outputs,
checked, addressed and stamped, are written to the outbox in the write
that moves its position past the trigger, then sent. A refusal of one of
its commands is handed to ReactToRefusal, whose outputs are written in
the write that clears the refused command's entry
([policies.md](policies.md) §4 and §5).

### 6.3 A process manager

The aggregate pipeline, on a fact the coordinator wraps
([process-managers.md](process-managers.md) §1 and §2): one stored event
of the source stream as `RecordTrigger`, or a refusal of a command the
process manager sent as `RecordRefusal`, recorded through
CommandHandlerService.Record on the instance's stream. Its deduplication
is the pipeline's step 3: after the instance's stream is loaded, the
process manager's position on the trigger's stream is read, and a trigger
below it is answered DUPLICATE without business code. Its write holds its
events, its snapshot, its outputs and its position past the trigger, on
condition of the head it loaded and the position it read; losing either
is a lost race, re-run from the load ([pipeline.md](pipeline.md) §4).
