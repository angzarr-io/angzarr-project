# Dead-letter administration

**Status:** normative (decisions 14.37, 14.47, 14.64, 14.79; as amended by decisions 14.91, 14.101, 14.106, 14.107, 14.160, 14.162, 14.163, 14.165, 14.167 and 14.168; the delete recorded and driven by the bus, decision 14.175). Moved from the comments of `proto/io/angzarr/transport/distributed/v1/dlq_admin.proto` (decision 14.109). The service is `io.angzarr.transport.distributed.v1.DlqAdminService`; the messages are `dlq_admin.proto`'s (`StoredDeadLetter`, `DeadLetterReplay`, `ReplayOutcome`, `DeadLetterDeleteRequested` and the requests and responses).

The Dead Letter Queue admin service serves an operations console
(`angzarr-status`), which calls it through the admin application in a
distributed deployment; angzarr-embedded provides it as its internal
admin API, which its host calls in process ([admin.md](admin.md); decision
14.167). It reads, replays and deletes the dead letters the
distributed transport's DLQ publishers persist: each a
DeadLetterEnvelope (dead_letter.proto; docs/design/distributed-transport.md
§5) around core's AngzarrDeadLetter (io/angzarr/v1/types.proto;
[dead-letters.md](dead-letters.md), its replay §7).

## 1. The service and its failures

DlqAdminService is defined in the distributed transport's package; its
failure keys are core's, since every runtime that keeps dead letters,
angzarr-embedded included, serves the admin (decision 14.132).

The surface follows Google AIPs for resource naming, pagination and
filtering. Every method returns its plain result (decision 14.106,
ruled 2026-11-02). A failure is a gRPC status with a google.rpc.ErrorInfo key
(decision 14.37):

```text
  UNAVAILABLE       ANGZARR_REASON_DEAD_LETTER_STORE_UNAVAILABLE
                    the admin store unreachable
  NOT_FOUND         ANGZARR_REASON_DEAD_LETTER_NOT_FOUND
                    an id with no entry (GetDeadLetter, ReplayDeadLetter)
  INVALID_ARGUMENT  ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID
                    a filter or page token that does not parse
  FAILED_PRECONDITION
                    ANGZARR_REASON_DEAD_LETTER_DELETE_NOT_CANCELLABLE
                    a replay of a letter whose delete is under way past
                    the point a replay can cancel it (§5)
  PERMISSION_DENIED a caller not allowed the call, on any method, as
                    every denied call is answered (decision 14.143;
                    EndEdition's, edition-meta-events.md §5); its
                    permissions are admin.md §1's
```

(io/angzarr/v1/reasons.proto; [reason-keys.md](reason-keys.md)
§10.26 to §10.28 and §10.78). A console renders a failed
call as that panel's error. An HTTP gateway may map gRPC statuses to
`application/problem+json` (RFC 9457) at the edge; that is the gateway's
concern, and no proto message carries it.

The HTTP paths (google.api.http) sit under `/v1/admin/`, as every admin
service's do (EditionAdminService's `/v1/admin/editions`, the readiness
admin's `/v1/admin/readiness`; [readiness-admin.md](readiness-admin.md)
§1): `GET /v1/admin/dead-letters` lists, `GET` and `DELETE
/v1/admin/dead-letters/{id}` get and delete, and `POST
/v1/admin/dead-letters/{id}:replay` replays. Replay is an AIP-136 custom
method, its verb after a colon, as EndEdition's `:end` is: it is no
resource of its own, so it is not a path segment.

## 2. Stored entries

A StoredDeadLetter is one row from `dlq_entries`, surfaced via the API.
Its `payload` bytes are the proto-encoded `DeadLetterEnvelope` exactly as
the publisher wrote it; ReplayDeadLetter reuses these bytes. A console
decodes `payload`, and the Anys inside it, with descriptors (decision
14.106: there is no server-rendered view). What kind of failure a
dead letter is, is its reason's key.

`payload` itself never changes; replays are recorded beside it, in
StoredDeadLetter.replays: every replay of the entry, oldest first, the
record of when it was replayed and with what result (who replayed it is
in the security log, not here). A DeadLetterReplay is recorded in the
entry when the replay is requested and updated when its result is known;
its outcome is PENDING until the replayed delivery is decided; a record
still PENDING at a crash is recovered at the coordinator's next start,
which reads the PENDING records alone and delivers each again
([dead-letters.md](dead-letters.md) §9). A delete
asked of the entry is recorded in it too (StoredDeadLetter.delete_requested,
§5) until the entry is removed.

Keep-first (decision 14.162). A letter is kept under its key: the stream
it concerns ([dead-letters.md](dead-letters.md) §1), where on that stream
(the event it is about, by its sequence, or the input, by its
command_id or fact_id) and its source_component. A letter raised again
under a key already kept leaves the kept letter unchanged: its payload,
its why, its retry_count and its occurred_at stay as first written, and
no second entry is made. The new failure is recorded only as a replay's
why, when a replay caused it: the replay ends FAILED, the failure its
why. A re-raise with no replay behind it (a broker's redelivery of an
event already dead-lettered, say) changes nothing. A letter deleted is no
longer kept, so the same failure raised after it is kept anew.

## 3. Listing: the filter and pagination

ListDeadLetters lists dead letters matching `filter`, paginated.

The filter is an AIP-160 filter string. Grammar (simple AND-only for v1):

```text
  field "=" string-literal { "AND" field "=" string-literal }
```

Recognised fields: aggregate, correlation_id, reason_code (the reason's
key, StoredDeadLetter.reason.code; for a transport why, its type's
implied key; a refusal entry has none), refusal_type (a refusal entry's type, its Any's fully-qualified
type name), source_component, occurred_after, occurred_before. The
filter is text, so it is an input boundary: a correlation_id literal is
the UUID's canonical text (hyphenated 8-4-4-4-12 hex, either case),
parsed by the server; a filter that does not parse is INVALID_ARGUMENT
ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID.

Example:

```text
  aggregate = "player" AND reason_code = "ANGZARR_REASON_RETRY_CAP_EXHAUSTED"
```

Pagination is AIP-158. `page_size = 0` means the server picks the
default; values above the server cap are silently clamped (no error).
`next_page_token` is empty on the last page.

GetDeadLetter fetches a single entry by primary key (AIP-131: the
resource itself).

## 4. Replay semantics

Same message, same ids. A replay is a redelivery, never a new command: it
keeps the original id, correlation_id and provenance (the dead letter
stores the command with its ids assigned). If
the original did apply after all, deduplication answers the replay
DUPLICATE, so a replay can never apply a command twice (except one whose
original decision produced no events, which is decided again;
[identity-and-streams.md](identity-and-streams.md) §7 and §7.5). The replayer
sends as a framework component (mTLS identity;
[distributed-transport.md](distributed-transport.md) §1), so a command an
event handler sent keeps its produced provenance. The replay itself (time,
outcome) is recorded in the entry (StoredDeadLetter.replays), not on the
replayed message; who asked for it goes to the security log.

One replay, as-is (decision 14.101): the entry is re-sent exactly
as it was dead-lettered, Handling included. A replayed stale command is
answered the expected-sequence mismatch again, which is correct; there is
no mode that clears its expected sequence: resubmit it instead.

Command entries. Published to the command bus and processed as an ASYNC
command (the coordinator's HandleAsync): the call returns once the
command is enqueued, not when it is decided; the recorded replay's
outcome is PENDING until then. There is no hardcoded or per-replay sync
mode. A replayed command that fails again is retried or dead-lettered
like any asynchronous command, and its letter, raised again under the key
already kept, leaves the entry as it was and ends the replay FAILED, the
failure its why (§2); one refused ends the replay FAILED, the refusal its
why.

There is no age limit: deduplication by command_id is permanent, so an
entry of any age replays safely.

Event entries (rejected_events). Re-delivered to the one component that
failed (AngzarrDeadLetter.source_component), never re-published to every
subscriber. In angzarr-embedded that component is reached whether the
runtime runs it inline or a bus subscription of the application serves
it: a bus-served handler's replay is handed through the subscription
serving it, as that serve hands an event (decision 14.167;
[admin.md](admin.md) §3). An event entry whose event is below the
component's position (written under SKIP, or after an outbox write) is
never handed back at its sequence: the replay is resequenced, validated
against the component's current state and reattempted on it, the
position untouched: a policy's and a process manager's, and a
projector's that declares accepts_resequenced; one that does not is
recorded FAILED ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE, the entry kept.
Every resequenced replay is recorded, and answered, with the warning
REPLAY_WARNING_RESEQUENCED: the operator who asks for it is responsible
for its outcome. A projector's may carry its preview of the change
(DeadLetterReplay.preview), in the projector's own form. One whose stream
another letter parks is held, recorded PENDING with held_by naming that
letter, and runs once the stream is released and caught up, held
replays oldest first (decision 14.168;
[event-receivers.md](event-receivers.md) §4.1 and §4.2).

A letter that holds its handler (decision 14.163;
[bus-interface.md](bus-interface.md) §6): an event or refusal entry
whose failure parked its stream, or halted its handler, is replayed to
it all the same, since the replay is the operator acting. A replay
recorded APPLIED or DUPLICATE releases what the letter holds: it is
removed from the stream's park mark, in the write of the step it
replayed, and with no letter left in the mark the stream is released and
caught up at once from its position, the events dropped while it was
parked read again in order ([event-receivers.md](event-receivers.md) §5;
decision 14.168); a halted handler runs again once no letter holding it
is left: a halt clears itself, and has no resume of its own (decision
14.165). A replay FAILED or PENDING releases nothing.

A letter already replayed (decision 14.168). Once a replay of an entry
is recorded APPLIED or DUPLICATE, ReplayDeadLetter of it again delivers
nothing: the new replay is recorded DUPLICATE, at once, and answered. The
coordinator never forwards what its receiver has already handled
([event-receivers.md](event-receivers.md) §4).

A letter in a suspended scope (decision 14.163;
[bus-interface.md](bus-interface.md) §6.1): a replay of an event or
refusal entry whose stream an operator suspended for its
source_component is taken and recorded PENDING, delivered when that
suspension is resumed, ahead of the stream's waiting events, and its
outcome recorded then. A delete of it is not held by the suspension
(§5).

Refusal entries (rejected_refusal; decision 14.151). Re-delivered to the
one policy or process manager that failed
(AngzarrDeadLetter.source_component), a policy's through its
ReactToRefusal, handed the RefusedCommand as it was, and a process
manager's recorded again as the fact RecordRefusal, its instance's stream
loaded afresh by the aggregate pipeline (decision 14.168;
[process-managers.md](process-managers.md) §5): the callback that failed
runs again, and its answer, its outputs' ids derived from the refused
command's, is checked and written as any refusal's answer is.

Fact entries (rejected_fact; decisions 14.147 and 14.148). Re-sent to the
destination's coordinator through Record, as it was, its fact_id and
provenance kept, and the replay's outcome is Record's answer: APPLIED
once recorded, DUPLICATE if the fact was recorded already (deduplication
by fact_id is permanent, so an entry of any age replays safely), or
FAILED with the key as answered, the entry kept for another replay.

A receiver that is not running (decision 14.162). An event or refusal
entry whose source_component (with its source_component_kind) no
running component is, inline or served by a bus subscription, a component removed or renamed since the letter
was kept, or whose kind is COMPONENT_KIND_UNSPECIFIED, which no running
component has, has nowhere to go: nothing is delivered, and the replay is
recorded FAILED with ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN as its
why (args `component` and `component_kind`, the letter's). The call
itself succeeds, answering that replay: the request was taken, and its
outcome is the record. The entry stays, for a replay once the component
runs again, or for a Delete.

Undecodable entries (undecodable; decision 14.160). Never replayed: an
outbox entry whose bytes do not decode has no message to send.
ReplayDeadLetter of one fails DATA_LOSS
ANGZARR_REASON_PAYLOAD_UNDECODABLE, with the entry's kind and type_url;
nothing is replayed and no replay is recorded. Get, List and Delete take
it as any entry: inspecting and deleting it are its only operations.

What ReplayDeadLetter answers: a replay was requested. The dead-letter
row stays in `dlq_entries` (the operator can `Delete` it explicitly once
the outcome is confirmed; operators delete explicitly after confirming
the outcome), and the replay is recorded in it
(StoredDeadLetter.replays). The replayed message keeps its original
correlation_id; follow that, or re-read the entry, for the outcome. The
response's replay is the replay as recorded in the entry (outcome
PENDING for a command); its replayed_at is when the replay was
published.

## 5. Deleting

DeleteDeadLetter records a delete of a single entry, and the bus
completes it (decision 14.175; [dead-letters.md](dead-letters.md)
§9). The call writes DeadLetterDeleteRequested on the entry
(StoredDeadLetter.delete_requested: the entry's id and when it was asked)
in one write, on condition that the entry is kept; the bus delivers it to
the entry's source_component's coordinator, in the lane of the entry's
stream, which does what the component's kind needs (a receiver that
keeps its own position advanced past the letter's event first, the
Advance marked on the entry before it is called) and then removes the
entry, its park mark entry and its held replay, re-reading the entry
before each step and settling the delivery only once every step is done.
A crash between the steps is completed by the redelivery, each step
idempotent, and a delete still requested at a crash is recovered at the
coordinator's next start from the pending records alone. A dead letter
is operational and terminal state, never an event in any stream, and its
delete is recorded on it.

It is idempotent, and its answer's arm says what is so when it answers
(decision 14.91: no flag):

```text
  requested   the delete is recorded and not yet completed: the record,
              as written. A delete asked again while one is pending
              answers the same record and records nothing new.
  removed     the entry is gone by the answer: the call drove a sync
              inline hub until it was quiet and every step ran, or the
              entry's component is not running (dead-letters.md §9), so
              the admin removed it in the request's write.
  no_entry    no entry has the id: none was kept, or a delete already
              completed.
```

Completion is read from the listing (the entry gone; while pending, its
delete_requested set) and from readiness (the entry stops counting once
it is removed; [dead-letters.md](dead-letters.md) §8). A step that cannot
run yet (the receiver not answering, the store unavailable) is retried
after the retry policy's delay, never dead-lettered and never given up.

Deleting a letter that holds its handler releases what it holds, as a
replay that lands does (§4), once the delete completes: a parked stream
moves past the event without it (decision 14.163). A delete passes a
halt and a suspension: it completes without waiting for a resume, and
the stream it releases is caught up at the resume.

A replay cancels a delete not yet under way: ReplayDeadLetter of an
entry whose delete is requested and whose Advance is not marked clears
delete_requested and records the replay PENDING in one write on the
entry, and the coordinator driving the delete stops at its next re-read.
Once the Advance is marked (only a receiver that keeps its own position
has one) the delete can no longer be cancelled: the replay delivers
nothing and records nothing, FAILED_PRECONDITION
ANGZARR_REASON_DEAD_LETTER_DELETE_NOT_CANCELLABLE (`id`), and the delete
completes. A delete asked while a replay of the entry is held drops the
held replay.
