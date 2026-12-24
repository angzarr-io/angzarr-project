# Dead letters: payload, why, and replay

**Status:** normative (decisions 14.37, 14.46 to 14.48, 14.51, 14.64, 14.101, 14.105 to 14.107, 14.119, 14.120, 14.124, 14.151; §8 is decision 14.159, the undecodable arm and the decode-failure class decision 14.160, and keep-first and a replay to a receiver not running decision 14.162, the owner's rulings, 2026-12-14; a letter that parks a stream or halts its handler, decision 14.163; an undecodable event held like any failure, decision 14.197; where the runtime's part ends, decision 14.201; the halt read from its park marks, decisions 14.165 and 14.176; a park held in the position store, a second replay not delivered, and a process manager's refusal recorded as a fact, decision 14.168). Covers what a dead letter holds (its payload and its one statement of why), which reason each failure records, which keys are never a dead letter's reason, retry_count, how each payload is replayed, and which component's readiness each letter counts against (§8). The message is `types.proto`'s `dead_letter` region (`AngzarrDeadLetter`); the admin RPCs are `transport/distributed/v1/dlq_admin.proto`'s, and the distributed transport's envelope is `transport/distributed/v1/dead_letter.proto`'s.

## 1. What a dead letter is

A dead letter is a dead letter queue entry for a failed message requiring
manual intervention. Per-aggregate topics: angzarr.dlq.{aggregate}.

A command or fact an event handler sent, well-formed, that its destination has
not taken is sent again until it is answered, and becomes a letter only where
the host set a time limit and it is reached (decision 14.195;
[command-handling.md](command-handling.md) §3). It is then kept as
rejected_command or rejected_fact, alerted, and sent when redriven; the sender
goes on. A command to a stream that was purged or whose edition ended is kept
as rejected_command at once; a fact to one is logged and skipped. A client's
fact is never dead-lettered: it is answered a status, the client retries, and
the coordinator logs the failure (decision 14.120; [pipeline.md](pipeline.md)
§7.2). An event handler's fact its destination rejects as malformed
(INVALID_ARGUMENT) is the handler's bug: its trigger, not the fact, is
dead-lettered as rejected_events, its position following the handler's failure
setting ([command-handling.md](command-handling.md) §3).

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

A payload that does not decode (ANGZARR_REASON_PAYLOAD_UNDECODABLE: a stored
event or snapshot, a command, a fact or an outbox entry) is never retried by
itself: a retry cannot make bytes decode. With no caller waiting it is
dead-lettered at once. An event a handler cannot be handed for it is a failure
of that handler like any other, and holds what its failure setting says
(decision 14.197; [bus-interface.md](bus-interface.md) §6): a build that reads
the bytes, then a replay, handles it.

A letter an event handler's own failure wrote may hold its handler, as its
failure setting says ([bus-interface.md](bus-interface.md) §6; decision
14.163): the coordinator parks the stream of the event it failed on (a refusal
letter's: its trigger's stream) by a park mark in its position store naming
the letter, written with the letter, and under HALT, or past the park bound,
it halts the handler. The mark, never the letter's key or payload, is what
parks the stream ([event-receivers.md](event-receivers.md) §5; decision
14.168). A replay of the letter recorded APPLIED or DUPLICATE, or its
deletion, removes it from the mark and releases what it holds. The halt itself
is kept nowhere: the handler is halted exactly while its park marks call for
it (under HALT any, under PARK more than the park bound), so a release that
brings them within the bound lets it run again (decisions 14.168 and 14.176).

**The runtime's part ends when the letter is kept** (decision 14.201). No
runtime replays a letter, deletes one, moves past one or decides that one no
longer matters: an operator does, through the management operations
([dlq-admin.md](dlq-admin.md)), and what those do is theirs to start and
theirs to finish.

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
                          (a policy's, a process manager's, a
                          reactor's or a projector's).
  rejected_fact           a fact an event handler sent that was not
                          recorded within the time limit its host set: the
                          ReferenceBook as sent, its fact_id and produced
                          provenance kept (decision 14.195). Its
                          source_component is the destination aggregate
                          for the destination's bug, and the sending
                          handler for a transient cause.
  rejected_refusal        a refusal, of a command sent through a message
                          outbox, an event handler's refusal callback
                          failed on (HandleRefusal answered an error
                          status, or an answer that fails the
                          coordinator's checks): the RefusedCommand it was
                          handed, the trigger's book, the refused command
                          as sent and the typed refusal, and for a process
                          manager its instance's stream (decision 14.151).
                          Its source_component is the policy, the
                          process manager or the reactor. For a command
                          sent directly the letter is rejected_events,
                          the trigger's book (decision 14.204).
  undecodable             an entry of a message outbox (a command or fact
                          an event handler produced, saved until sent;
                          policies.md §5) whose bytes do not decode
                          (UndecodablePayload; decision 14.160): its
                          bytes as held, packed under the type URL the
                          outbox recorded; its origin, the stream and
                          sequence of the triggering event it was written
                          past; and the producing handler's registered
                          name. The spec models no outbox entry id. The
                          entry stays in the outbox until the letter is
                          deleted, never sent and never retried, and
                          holds what follows it to its target stream; the
                          producer's position is untouched.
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

- A command with no caller waiting that was given up on after losing write
  races at the race re-run cap (a HandleAsync command; one an event handler
  sent, at its host's time limit) is `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` with
  args attempts and cap, as answered to a waiting caller (decision 14.46);
  that key is for write races only.
- A retryable bug given up on (at the retry count, or at the host's time
  limit) records the bug's own key and args, as last answered, never
  `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` (decision 14.48, amended).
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
- A failed refusal callback's letter (rejected_refusal, or rejected_events for
  a command sent directly) records the callback's failure:
  `ANGZARR_REASON_NO_REFUSAL_HANDLER`, the key of a check its answer failed
  (`ANGZARR_REASON_UNDECLARED_OUTPUT`,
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

The retries after the first attempt (0 when it was tried once): of a retryable
bug, of a race lost at the race re-run cap, or of a message a time limit gave
up on, immediate and delayed retries together (decision 14.195).

## 7. Replay

Replay is the DLQ admin's ([dlq-admin.md](dlq-admin.md) §4). An entry is
immutable once written; replays of it are recorded beside it in the
admin store (StoredDeadLetter.replays).

Keep-first (decision 14.162). A letter is kept under its key: the stream it
concerns (§1), where on that stream (the event it is about, by its sequence,
or the input, by its command_id or fact_id) and its source_component. A letter
raised again under a key already kept leaves the kept letter unchanged,
payload, why, retry_count and occurred_at alike, and adds no entry. The new
failure is recorded only as a replay's why, when a replay caused it (that
replay ends FAILED); a re-raise with no replay behind it, such as a client's
resend of an asynchronous command that failed, changes nothing. An event
already dead-lettered is never handed to its receiver again outside a replay
(its stream is parked), so it raises nothing
([event-receivers.md](event-receivers.md) §2). Once a letter is deleted its
key is free, and the same failure raised again is kept anew. A replay keeps
the original id, correlation_id and provenance: it is a redelivery of the same
message, never a new command, so deduplication answers it DUPLICATE if the
original did apply after all.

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
  rejected_refusal        re-delivered to the one policy, process manager
                          or reactor that failed (source_component) through its
                          HandleRefusal, handed the RefusedCommand as it
                          was (a process manager's recorded again as the
                          fact RecordRefusal, its instance's stream loaded
                          afresh; decision 14.168; a reactor's verdicted
                          first and handed its kept state as it is now;
                          decision 14.190), so the callback that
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


A letter is replayed at most once to a result: once a replay of it is recorded
APPLIED or DUPLICATE, a further ReplayDeadLetter of it delivers nothing and is
recorded DUPLICATE, a no-op with a recorded outcome (decision 14.168). For a
letter an event receiver failed on (rejected_events, rejected_refusal) the
replay's record is written in the write of the step it replays, beside the
receiver's positions ([event-receivers.md](event-receivers.md) §4); a command
or fact letter's destination deduplicates the resend by its id as well. A
letter whose event is below its receiver's position (its failure found while a
message outbox's entry was sent) is never handed back at its sequence: its
replay is RESEQUENCED, validated against the receiver's current state and
reattempted on it, a policy's, a process manager's, a reactor's and a
projector's that declares accepts_resequenced; any other projector's is
recorded FAILED ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE. Each carries the
warning REPLAY_WARNING_RESEQUENCED, and one whose stream another letter parks
is held PENDING until that stream is released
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
recorded APPLIED or DUPLICATE or DeleteDeadLetter removes it
([dlq-admin.md](dlq-admin.md) §4 and §5); a replay PENDING or FAILED
leaves it counting.

```text
  rejected_events         its source_component's, the receiver's: the
                          event handler reports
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
                          message outbox always names the entry's
                          producer (decision 14.160).
```

A letter that parks a stream or halts its handler (§1) stops holding it
when it stops counting: a stream is released once no letter parking it
counts, and a halted handler runs again once its parked streams no longer
call for the halt (decisions 14.163 and 14.176).

An aggregate reports no condition, whatever letters name it.
