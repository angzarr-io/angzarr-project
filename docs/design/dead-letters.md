# Dead letters: payload, why, and replay

**Status:** normative (decisions 14.37, 14.46 to 14.48, 14.51, 14.64, 14.101, 14.105 to 14.107, 14.119, 14.120, 14.124, 14.151; §8 is decision 14.159, the undecodable arm and the decode-failure class decision 14.160, and keep-first and a replay to a receiver not running decision 14.162, the owner's rulings, 2026-12-14; a letter that parks a stream or halts its handler, and bad parsing never held, decision 14.163; the halt re-derived from its letters, decision 14.165; a park held in the position store, a second replay not delivered, and a process manager's refusal recorded as a fact, decision 14.168; §9's delete, recorded and driven by the bus, decision 14.174, draft). Covers what a dead letter holds (its payload and its one statement of why), which reason each failure records, which keys are never a dead letter's reason, retry_count, how each payload is replayed, which component's readiness each letter counts against (§8), and how a delete is completed (§9). The message is `types.proto`'s `dead_letter` region (`AngzarrDeadLetter`); the admin RPCs are `transport/distributed/v1/dlq_admin.proto`'s, and the distributed transport's envelope is `transport/distributed/v1/dead_letter.proto`'s.

## 1. What a dead letter is

A dead letter is a dead letter queue entry for a failed message requiring
manual intervention. Per-aggregate topics: angzarr.dlq.{aggregate}.

A fact an event handler sent, well-formed, that could not be recorded
within its bound is dead-lettered (decisions 14.147 and 14.148): the
retry cap for the destination's bug, a longer window with backoff (by
default 24 hours, delays of up to 15 minutes) for a transient cause (an unreachable destination, a lost race, an unforked
stream; [command-handling.md](command-handling.md) §3). It is parked as
rejected_fact, alerted, and recorded when redriven; the sender's position
moves on. A client's fact is never dead-lettered: it is answered a
status, the client retries, and the coordinator logs the failure
(decision 14.120; [pipeline.md](pipeline.md) §7.2). An event handler's fact its destination
rejects as malformed (INVALID_ARGUMENT) is the handler's bug: its trigger,
not the fact, is dead-lettered as rejected_events, its position following
the handler's failure setting
([command-handling.md](command-handling.md) §3).

A dead letter is its payload and why: a typed refusal, a reason, or a
transport's own why (decisions 14.78, 14.101 and 14.107). Everything else about why is read
from it: a refusal's type and fields, or a reason's key, args and the
key's declared status (its (reason) option;
[reason-keys.md](reason-keys.md) §5). Stores from before the rewrite
cross it by export and import (decision 14.100).

The stream concerned is the payload's own cover (rejected_command.cover,
rejected_events.cover, rejected_fact.cover, or rejected_refusal's
trigger.cover); the entry does not repeat it. An undecodable outbox entry
has no typed book and so no cover: its stream is its origin's
(undecodable.origin.stream, the triggering event's; decision 14.160).

A payload that does not decode (ANGZARR_REASON_PAYLOAD_UNDECODABLE: a
stored event or snapshot, a command, a fact or an outbox entry) is never
retried: a retry cannot make bytes decode. With no caller waiting it is
dead-lettered at once, and it is never held: under every failure setting
(on_handler_failure's SKIP, PARK and HALT) and every retry policy, with a
cap or none, the position moves past it, and it parks no stream and
halts no handler, since a held input is handed again and fails again for
ever ([command-handling.md](command-handling.md) §3; decisions 14.160 and
14.163).

A letter an event handler's own failure wrote may hold its handler, as
its failure setting says ([bus-interface.md](bus-interface.md) §6;
decision 14.163): under PARK or HALT the coordinator parks the stream of
the event it failed on (a refusal letter's: its trigger's stream) by a
park mark in its position store naming the letter, written with the
letter, and under HALT, or past the park bound, it halts the handler. The
mark, never the letter's key or payload, is what parks the stream
([event-receivers.md](event-receivers.md) §5; decision 14.168). A replay
of the letter recorded APPLIED or DUPLICATE, or its delete once its
component's coordinator completes it (§9), removes it from the mark and
releases what it holds. The halt itself is held in the
runtime's memory and re-derived from the park marks at a restart
(decisions 14.165 and 14.168).

A transport may wrap the entry with what only it knows: the distributed
transport's DeadLetterEnvelope adds the captured stack trace (decision
14.64; its metadata is dropped, and a claim-checked payload's retrieval
failure is the entry's own transport why, §3; decision 14.107). The
entry itself is whole without it: the angzarr-embedded kernel stores it
bare.

## 2. The payload

```text
  rejected_command        a command that failed with no caller waiting (a
                          HandleAsync command, or one an event handler
                          sent), stored with its ids assigned (pipeline
                          step 2) and its provenance as sent, a client's
                          Handling included.
  rejected_events         the book of events an event handler failed on
                          (a policy's, a process manager's or a
                          projector's).
  rejected_fact           a fact an event handler sent that could not be
                          recorded within its bound: the ReferenceBook as
                          sent, its fact_id and produced provenance kept
                          (decisions 14.147 and 14.148). Its
                          source_component is the destination aggregate
                          for the destination's bug, and the sending
                          handler for a transient cause.
  rejected_refusal        a refusal an event handler's refusal callback
                          failed on (ReactToRefusal answered an error
                          status, or an answer that fails the
                          coordinator's checks): the RefusedCommand it was
                          handed, the trigger's book, the refused command
                          as sent and the typed refusal, and for a process
                          manager its instance's stream (decision 14.151).
                          Its source_component is the policy or the
                          process manager.
  undecodable             an outbox entry (a command or fact a policy or
                          process manager produced, held until relayed;
                          policies.md §5) whose bytes do not decode
                          (UndecodablePayload; decision 14.160): its
                          bytes as held, packed under the type URL the
                          outbox recorded; its origin, the stream and
                          sequence of the triggering event it was written
                          past; and the producing handler's registered
                          name. The spec models no outbox entry id. The
                          entry is cleared from the outbox in the write
                          that keeps the letter, never relayed and never
                          retried; the producer's position is untouched.
                          Its source_component is the producing handler.
```

A command refused at validation never reaches the DLQ with a minted id:
it has none.

## 3. Why

Why it was dead-lettered is exactly one of a typed refusal, a reason or a
transport's own why, never text (decision 14.37); the one statement of
why (decisions 14.78, 14.101 and 14.107).

- **refusal**: a typed refusal of an asynchronous command, as its
  aggregate answered it (decision 14.124): the refusal object, packed.
  Its type is the Any's own type URL, and its args are its fields.
- **reason**: every other failure the framework's packages share: a key
  and its args (a Diagnostic; [diagnostics.md](diagnostics.md)).
- **transport**: a transport's own why: a message of the transport's
  package, packed, its key implied by its type, as a refusal's is
  (decision 14.107). Core cannot name a transport's types, so it
  holds them as an Any. Today the one such type is the distributed
  transport's PayloadRetrievalFailed
  (transport/distributed/v1/dead_letter.proto), key
  `DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE`. The angzarr-embedded kernel
  never sets it.

## 4. The reason, by failure

- A command with no caller waiting (HandleAsync, or one an event handler
  sent) the coordinator gave up on after losing write races at the race
  re-run cap is `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` with args attempts and cap,
  as answered to a waiting caller (decision 14.46); that key is for write
  races only.
- A retryable bug dead-lettered at its cap records the bug's own key and
  args, as last answered, never `ANGZARR_REASON_RETRY_CAP_EXHAUSTED`
  (decision 14.48, amended).
- An asynchronous command (HandleAsync) whose expected sequence did not
  match records `ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH`, and one in
  conflict `ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE`; one refused is the
  refusal arm.
- An event handler's book (rejected_events) records the handler's bug's
  key: `ANGZARR_REASON_UNDECLARED_OUTPUT`,
  `ANGZARR_REASON_UNDECLARED_EVENT`,
  `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT`,
  `ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER`,
  `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE` or
  a handler's bug.
- A payload that does not decode records
  `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, its `kind` what the payload is
  (`event`, `snapshot`, `command` or `fact`), at once, retry_count 0,
  whatever the payload arm: rejected_events for an event handler's
  input or the state it loads, rejected_command for a command no caller
  waits for, and undecodable for an outbox entry (`kind` the entry's,
  `command` or `fact`). A fact its destination cannot decode is its
  sender's bad output: the sender's trigger is dead-lettered as
  rejected_events under this key, never the fact as rejected_fact
  (decision 14.160).
- An event handler's refusal (rejected_refusal) records its refusal callback's
  failure: `ANGZARR_REASON_NO_REFUSAL_HANDLER`, the key of a check its
  answer failed (`ANGZARR_REASON_UNDECLARED_OUTPUT`,
  `ANGZARR_REASON_CAUSE_NOT_IN_BOOK` and the others above), or a
  handler's bug (decision 14.151).

Whether the failure was transient is the key's declared status
(ReasonOptions' grpc_status): UNAVAILABLE and the other retryable
statuses are transient, every other status is not.

## 5. Never a dead letter's reason

- the readiness keys, the component host's keys,
  `ANGZARR_REASON_NO_HANDLERS_REGISTERED`,
  `ANGZARR_REASON_DUPLICATE_COMPONENT` and
  `ANGZARR_REASON_HANDLER_PANICKED` (only ever a cause);
- the retryable keys the coordinator only answers, never dead-letters:
  `ANGZARR_REASON_UPCASTER_UNAVAILABLE` and the distributed transport's
  `DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED` (queued work waits) and
  `DISTRIBUTED_REASON_COMMANDS_NOT_SERVED` (decision 14.51);
- `ANGZARR_REASON_SYNC_PROJECTION_FAILED`, whose decision committed and
  whose caller retries (decision 14.105);
- the dead-letter admin's own keys (`ANGZARR_REASON_DEAD_LETTER_*`;
  decision 14.106), `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN`
  included, which is a replay's why, never a letter's (decision 14.162),
  and `ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE`, a replay's why too
  (decision 14.168);
- the readiness admin's keys, `ANGZARR_REASON_COMPONENT_NOT_FOUND` and
  `ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID` (decision 14.162);
- the admin operations' keys, `ANGZARR_REASON_SUSPENSION_NOT_FOUND`
  and `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD` (decision 14.163): a
  suspension keeps no letter at all.

## 6. retry_count

The retries after the first attempt (0 when it was tried once): of a
retryable bug, of a race lost at the race re-run cap, or of a stalled
fact, immediate and delayed retries together (decisions 14.147 and
14.148).

## 7. Replay

Replay is the DLQ admin's ([dlq-admin.md](dlq-admin.md) §4). An entry is
immutable once written; replays of it are recorded beside it in the
admin store (StoredDeadLetter.replays).

Keep-first (decision 14.162). A letter is kept under its key: the stream
it concerns (§1), where on that stream (the event it is about, by its
sequence, or the input, by its command_id or fact_id) and its
source_component. A letter raised again under a key already kept leaves
the kept letter unchanged, payload, why, retry_count and occurred_at
alike, and adds no entry. The new failure is recorded only as a replay's
why, when a replay caused it (that replay ends FAILED); a re-raise with
no replay behind it, such as a client's resend of an asynchronous
command that failed, changes nothing. An event already dead-lettered is
never handed to its receiver again outside a replay (its stream parked,
or its position past it), so it raises nothing
([event-receivers.md](event-receivers.md) §2). Once a letter is deleted its key
is free, and the same failure raised again is kept anew. A replay keeps the original
id, correlation_id and provenance: it is a redelivery of the same
message, never a new command, so deduplication answers it DUPLICATE if
the original did apply after all.

```text
  rejected_command        re-sent to the coordinator as an asynchronous
                          command (HandleAsync), carrying its original
                          ids and provenance. It is re-sent as it was,
                          Handling included: a stale command is answered
                          the mismatch again (decision 14.101).
  rejected_events         re-delivered to the one component that failed
                          (source_component), never re-published to every
                          subscriber. A source_component no running
                          component is gets nothing: the replay is
                          recorded FAILED,
                          ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN its
                          why (decision 14.162).
  rejected_fact           re-sent to the destination's coordinator through
                          Record, as it was, its fact_id and provenance
                          kept. A fact is never refused, so once the
                          destination is fixed, reachable or forked, it
                          is recorded (APPLIED),
                          or answered DUPLICATE if it already was; one
                          that fails again ends the replay FAILED, its
                          key the why, and the entry stays (decision
                          14.147).
  rejected_refusal        re-delivered to the one policy or process manager
                          that failed (source_component) through its
                          ReactToRefusal, handed the RefusedCommand as it
                          was (a process manager's recorded again as the
                          fact RecordRefusal, its instance's stream loaded
                          afresh; decision 14.168), so the callback that
                          failed runs again (decision 14.151). Its
                          outputs' ids derive from the refused command's,
                          so a replay sends nothing twice. One whose
                          source_component is not running is recorded
                          FAILED as rejected_events' is.
  undecodable             never replayed: there is no message to send.
                          ReplayDeadLetter of it fails DATA_LOSS
                          ANGZARR_REASON_PAYLOAD_UNDECODABLE (its kind
                          and type_url), and no replay is recorded. It is
                          read and deleted as any entry is; deleting it
                          is the only way to clear it (decision 14.160).
```


A letter is replayed at most once to a result: once a replay of it is
recorded APPLIED or DUPLICATE, a further ReplayDeadLetter of it delivers
nothing and is recorded DUPLICATE, a no-op with a recorded outcome
(decision 14.168). For a letter an event receiver failed on
(rejected_events, rejected_refusal) the replay's record is written in the
write of the step it replays, beside the receiver's positions
([event-receivers.md](event-receivers.md) §4); a command or fact letter's
destination deduplicates the resend by its id as well. A letter whose
event is below its receiver's position (written under SKIP, or after an
outbox write) is never handed back at its sequence: its replay is
RESEQUENCED, validated against the receiver's current state and
reattempted on it, a policy's, a process manager's and a projector's
that declares accepts_resequenced; any other projector's is recorded
FAILED ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE. Each carries the warning
REPLAY_WARNING_RESEQUENCED, and one whose stream another letter parks is
held PENDING until that stream is released
([event-receivers.md](event-receivers.md) §4.1 and §4.2).

A letter whose source_component_kind is COMPONENT_KIND_UNSPECIFIED names
no kind any running component has, so its replay finds no receiver: it is
recorded FAILED, ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN its why, as
for a component no longer running (decision 14.168, reading 14.167
literally).

## 8. What a letter counts against: readiness

Every unreplayed letter shows in a component's second status,
`ComponentReadiness`, beside its health ([bus-interface.md](bus-interface.md)
§2.3; decision 14.159). A letter counts from the moment it is kept, while
its handler is still catching up included, until a replay of it is
recorded APPLIED or DUPLICATE or its delete is completed (§9;
[dlq-admin.md](dlq-admin.md) §4 and §5); a replay PENDING or FAILED, or
a delete requested and not yet completed, leaves it counting.

```text
  rejected_events         its source_component's, the receiver's: the
                          projector, policy or process manager reports
                          DEGRADED while one is unreplayed, whatever else
                          it reports.
  rejected_refusal        its source_component's, the receiver's, as
                          rejected_events.
  rejected_command        with produced provenance, the sender's: it
  rejected_fact           counts against Produced.component, whatever the
                          letter's source_component, as an undelivered
                          output: the sender reports UNDELIVERED while one
                          is unreplayed. With client provenance, no
                          component's.
  undecodable             its sender's, the producing handler named by
                          undecodable.component, as an undelivered
                          output, until it is deleted (its replay is
                          refused, §7). A letter whose origin names no
                          component counts against no component; the
                          coordinator relaying the outbox always names
                          the entry's producer (decision 14.160).
```

A letter that parks a stream or halts its handler (§1) stops holding it
when it stops counting: a stream is released, and a halted handler runs
again once no letter holding it counts (decision 14.163).

An aggregate reports no condition, whatever letters name it.

## 9. Deleting: recorded, then driven by the bus

Decision 14.174 (draft). DeleteDeadLetter ([dlq-admin.md](dlq-admin.md)
§5) records the delete and the bus completes it: the delete is the
operator's act, written to the store first, then delivered to the
letter's component's coordinator, which does what its kind needs and
settles the delivery only once every step is done.

**The record.** `DeadLetterDeleteRequested` (the letter's id and when it
was asked), written on the letter (`StoredDeadLetter.delete_requested`)
in one write of the store that keeps the letter, on condition that the
letter is kept. It is operational state, beside the letter's replay
records, never an event in a stream ([bus-interface.md](bus-interface.md)
§6.1), and it goes with the letter. It is declarative, a thing that has
happened: the coordinator cannot refuse a delete, only complete it. No
record is kept of the completion: the letter's absence is it, and its key
is free again (keep-first, §7).

**The delivery.** The bus delivers the request to the letter's
source_component, of its source_component_kind, in the lane of what the
letter concerns: its stream (§1: the payload's cover, an undecodable
letter's origin stream), or for an ingester's letter its feed. It is
serialized with that stream's deliveries and replays, one in flight per
stream as every delivery is.

```text
  in process     the request's write wakes the hub as a commit does; the
                 hub takes its components' pending deletes from the
                 store. Driven (sync inline), the admin call drives the
                 hub until it is quiet, as any committing call does, so
                 the delete is done, or owed, when the call answers.
  over a broker  published after the write commits, through the publish
                 seam (cross-process-delivery.md §3), keyed by its lane;
                 the lane's owner takes it. A distributed admin call may
                 reach any live instance (admin.md §2.5): it records and
                 publishes.
  after a crash  the coordinator reads its pending deletes at its start,
  or a lost      before its first delivery, as it reads the outbox
  publish        entries a crash left unsent, and delivers each; and
                 wherever the delivery path reads a park mark
                 (event-receivers.md §2, step 2), a letter it names whose
                 delete is requested is completed there.
```

The store is the record under every transport, the bus the wake: the
in-process bus keeps nothing and reads the store at stored positions
([bus-interface.md](bus-interface.md) §4 and §15.6), and a broker holds
only what was published, a publish that follows its commit and may be
lost ([cross-process-delivery.md](cross-process-delivery.md) §3).

**The kind's steps,** each idempotent, in this order:

```text
  projector keeping    ProjectorService.Advance past the letter's event,
  its own position     from the position it answers (projectors.md §7);
                       then remove
  ingester             IngesterService.Advance of its feed past the
                       failing record's `after` (ingesters.md §4); then
                       remove
  projector, policy,   remove
  process manager,
  reactor
  aggregate            remove: it parks nothing; the sender that counted
                       the letter as undelivered (§8) stops counting it
```

*Remove* is one write: the letter's id out of the park mark of its
stream (the position moved past the letter's event if it is at it, for a
receiver whose position the coordinator keeps), its held replay dropped
([event-receivers.md](event-receivers.md) §4.2), and the letter itself.
Where the letters and the positions are two stores (a distributed
coordinator's DeadLetterStore beside its position store), the park mark
is written first and the letter last, so a redelivery always finds the
letter and its request. A letter that parks nothing (SKIP's, bad
parsing's, an undecodable entry, a sender's undelivered output) has only
itself to remove. With the mark empty the stream is released and caught
up from its position ([event-receivers.md](event-receivers.md) §5).

**Idempotent.** An Advance at or past where it moves to changes nothing,
and ANGZARR_REASON_POSITION_MOVED at or past it is covered; an id already
out of the mark, a held replay already dropped and a letter already
removed each change nothing; a delivery that finds no letter is settled
handled. So a redelivery after a crash between two steps completes the
delete from where it stopped.

**Settled only when done.** A step that fails (a receiver that does not
answer, a sequencing fault, the store unavailable) settles the delivery
held, handed again after the retry policy's delay, with no cap: a delete
is never dead-lettered and never given up. Until it completes the letter
counts as before (§8), its request shown in the listing. A driven hub
does not retry within its call: the delete stays owed, run at the next
start or where step 2 next reads the mark.

**Settled at the next ask.** A self-positioned receiver's parked stream
whose letter's event is at or below its answered position is settled by
the letter's state: a letter whose delete is requested is deleted
(removed, no replay recorded), never recorded APPLIED; any other is
recorded APPLIED ([projectors.md](projectors.md) §7).

**A replay of a letter whose delete is requested** delivers nothing and
records nothing: FAILED_PRECONDITION
ANGZARR_REASON_DEAD_LETTER_DELETE_REQUESTED (`id`). A delete asked while
a replay is held drops the held replay; a replay in flight in the lane
runs first, or finds its letter gone.

**Halts, suspensions and a component not running.** A delete passes a
halt and a suspension: it is completed without waiting for a resume, and
the stream it releases is caught up at the resume
([bus-interface.md](bus-interface.md) §6.1). A letter whose
source_component no running component is, or whose kind is
COMPONENT_KIND_UNSPECIFIED (as a replay reads it, §7), has no coordinator
to take it: the DLQ admin removes it in the request's write, its park
mark entry with it, nothing advanced, since there is no receiver to tell.
