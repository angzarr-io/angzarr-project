# Dead letters: payload, why, and replay

**Status:** normative. Covers what a dead letter holds (its payload and its one
statement of why), which reason each failure records, which keys are never a
dead letter's reason, retry_count, how each payload is replayed, and which
handler each letter is of (§8). When a letter is written, what it stops, and
when it is flagged as processed are the rules `@BUS-STUCK-001` to `-003` and
[bus-interface.md](bus-interface.md) §6. The message is `types.proto`'s
`dead_letter` region (`AngzarrDeadLetter`); the admin RPCs are
`transport/distributed/v1/dlq_admin.proto`'s, and the distributed transport's
envelope is `transport/distributed/v1/dead_letter.proto`'s.

## 1. What a dead letter is

A dead letter is a dead letter queue entry for a failed message requiring
manual intervention. Per-aggregate topics: angzarr.dlq.{aggregate}.

A command or fact an event handler sent, well-formed, that its destination has
not taken after a few tries, or at once for the destination's bug, is kept as
rejected_command or rejected_fact ([command-handling.md](command-handling.md)
§3). A command to a stream that was deleted or ended is kept as rejected_command
at once; a fact to one is logged and skipped. A client's fact is never
dead-lettered: it is answered a status, the client retries, and the coordinator
logs the failure (decision 14.120; [pipeline.md](pipeline.md) §7.2). An event
handler's fact its destination rejects as malformed (INVALID_ARGUMENT) is the handler's bug: its trigger, not the fact, is dead-lettered as
rejected_events.

A dead letter is its payload and why: a reason, or a transport's own why
(decisions 14.78, 14.101 and 14.107). Everything else about why is read from
it: a reason's key, args and the key's declared status (its (reason) option;
[reason-keys.md](reason-keys.md) §5). Stores from before the rewrite
cross it by export and import (decision 14.100).

The stream concerned is the payload's own cover (rejected_command.cover,
rejected_events.cover, rejected_fact.cover, or the stream that rejected_delete
names); the entry does not repeat it.

A payload that does not decode (ANGZARR_REASON_PAYLOAD_UNDECODABLE: a stored event, a command or a fact) is a bug: another try
cannot make bytes decode. With no caller waiting it is dead-lettered at once. A
build that reads the bytes, then the stream's next event or a replay, handles
it.

A letter holds nothing up: what a failure stops is said by the position, which
stays before the failed event. No runtime deletes a letter or decides that one
no longer matters; it only flags the letter as processed. The rest is an
operator's, through the management operations ([dlq-admin.md](dlq-admin.md)).

A transport may wrap the entry with what only it knows: the distributed
transport's DeadLetterEnvelope adds the captured stack trace (decision
14.64; its metadata is dropped; decision 14.107). The
entry itself is whole without it: the angzarr-embedded kernel stores it
bare.

## 2. The payload

```text
  rejected_command        a command an event handler sent, stored with its
                          ids and its provenance as sent. A client's
                          command is never dead-lettered (AGG-FAIL-001).
  rejected_events         the book of events an event handler failed on
                          (a policy's, a reactor's or a projector's), a
                          failure of its refusal callback included
                          (decision 14.204).
  rejected_fact           a fact an event handler sent that was not
                          recorded after the few tries, or at once for the
                          destination's bug: the
                          ReferenceBook as sent, its fact_id and produced
                          provenance kept (decision 14.195). Its
                          source_component is the destination aggregate
                          for the destination's bug, and the sending
                          handler for a transient cause.
  rejected_delete         a delete an event handler sent that its target
                          could not do: the DeleteStreamRequest as sent.
```

## 3. Why

Why it was dead-lettered is exactly one of a reason or a
transport's own why, never text (decision 14.37); the one statement of
why (decisions 14.78, 14.101 and 14.107).

- **reason**: every failure the framework's packages share: a key
  and its args (a Diagnostic; [diagnostics.md](diagnostics.md)).
- **transport**: a transport's own why: a message of the transport's
  package, packed, its key implied by its type
  (decision 14.107). Core cannot name a transport's types, so it
  holds them as an Any. No transport has one today: a payload that cannot be
  retrieved is a failure that may pass, and its letter records that failure's
  key ([distributed-transport.md](distributed-transport.md) §4).

## 4. The reason, by failure

- A command an event handler sent that lost its write races at every one of the
  few tries is `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` with args attempts and cap,
  as answered to a waiting caller (decision 14.46); that key is for write races
  only.
- A transient, once its few tries are spent, records its own key and args, as
  last answered, never `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` (decision 14.48,
  amended).
- An event handler's book (rejected_events) records the handler's bug's
  key: `ANGZARR_REASON_UNDECLARED_OUTPUT`,
  `ANGZARR_REASON_UNDECLARED_EVENT`,
  `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT`,
  `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE` or
  a handler's bug.
- A payload that does not decode records
  `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, its `kind` what the payload is
  (`event`, `command` or `fact`), at once, retry_count 0:
  rejected_events for an event handler's input or a stored event it loads. A fact its destination cannot decode is its
  sender's bad output: the sender's trigger is dead-lettered as
  rejected_events under this key, never the fact as rejected_fact (decision
  14.160).
- A failed refusal callback's letter (rejected_events) records the callback's failure:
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
- `ANGZARR_REASON_SYNC_HANDLER_FAILED`, whose decision committed and
  whose caller retries (decision 14.105);
- the dead-letter admin's own keys (`ANGZARR_REASON_DEAD_LETTER_*`;
  decision 14.106), `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN`
  included, which is a replay's answer, never a letter's reason (decision
  14.162), and `ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE`, a replay's answer
  too (decision 14.168);
- the readiness admin's keys, `ANGZARR_REASON_COMPONENT_NOT_FOUND` and
  `ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID` (decision 14.162);
- the admin operations' keys, `ANGZARR_REASON_SUSPENSION_NOT_FOUND`
  and `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD` (decision 14.163): a
  suspension keeps no letter at all.

## 6. retry_count

The tries after the first (0 when it was tried once), before the letter was
written: of a transient, or of a race lost at the race re-run cap. How often
the event has failed since is the letter's own count (BUS-STUCK-003).

## 7. Replay

Replay is the DLQ admin's ([dlq-admin.md](dlq-admin.md) §4).

**One letter for each failed event** `[proposed]`. A letter is kept under its
key: the stream it concerns (§1), where on that stream (the event it is about,
by its sequence, or the input, by its command_id or fact_id) and its
source_component. The same event failing again counts on that letter, keeps the
first cause and the latest, and alerts again (BUS-STUCK-003). Once a letter is
deleted its key is free, and the same failure is kept anew.

**A replay of an event's letter puts its event back on the bus**
([bus-interface.md](bus-interface.md) §16.4). It takes the ordinary way: below
the position it gives nothing, and otherwise the handler is given what it
missed, in order. That holds for a letter about a
message too, since its event is not yet handled: the handler is asked again,
and what was delivered before is known by its id. A letter whose event the
position has passed is about a message, and its replay sends that message
again:

```text
  rejected_command        re-sent to the coordinator through Handle, as it
                          was, its ids and provenance kept: a stale
                          command is answered the mismatch again (decision
                          14.101).
  rejected_fact           re-sent to the destination's coordinator through
                          Record, as it was, its fact_id and provenance
                          kept (decision 14.147). A fact is never refused, so
                          once the destination is fixed or reachable, it is
                          recorded, or answered DUPLICATE if it already was.
  rejected_delete         the delete is sent again, as it was.
```


The original id, correlation_id and provenance are kept: it is the same message
again, never a new command, so deduplication answers it DUPLICATE if the
original did apply after all. One that fails again counts on the same letter.
A command to a stream that is over can only be deleted `[proposed]`.

A letter whose source_component no running component is, or whose
source_component_kind is COMPONENT_KIND_UNSPECIFIED, finds no receiver: its
replay is answered ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN and changes
nothing (decisions 14.162 and 14.168).

## 8. Whose a letter is

A handler reports how many letters it has that are not yet processed
([bus-interface.md](bus-interface.md) §2.3). A letter counts from the moment it
is kept until it is flagged as processed or deleted. A letter makes no handler
and no process "not ready" `[proposed]`.

```text
  rejected_events         its source_component's.
  
  rejected_command        the sender's, Produced.component, whatever the
  rejected_fact           letter's source_component.
  rejected_delete         its source_component's.
```

An aggregate has none, whatever letters name it.
