# Dead-letter administration

**Status:** normative (decisions 14.37, 14.47, 14.64, 14.79; as amended by decisions 14.91, 14.101, 14.106, 14.107, 14.160, 14.162, 14.163, 14.165, 14.167, 14.168, 14.190 and 14.191). Moved from the comments of `proto/io/angzarr/transport/distributed/v1/dlq_admin.proto` (decision 14.109). The service is `io.angzarr.transport.distributed.v1.DlqAdminService`; the messages are `dlq_admin.proto`'s (`StoredDeadLetter` and the requests and responses).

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
```

(io/angzarr/v1/reasons.proto; [reason-keys.md](reason-keys.md)
§10.26 to §10.28; a replay's own failures are §4's.) angzarr does not check who
asks: that is the host's ([admin.md](admin.md) §2.6). A console renders a failed
call as that panel's error. An HTTP gateway may map gRPC statuses to
`application/problem+json` (RFC 9457) at the edge; that is the gateway's
concern, and no proto message carries it.

The HTTP paths (google.api.http) sit under `/v1/admin/`, as every admin
service's do (the readiness
admin's `/v1/admin/readiness`; [readiness-admin.md](readiness-admin.md)
§1): `GET /v1/admin/dead-letters` lists, `GET` and `DELETE
/v1/admin/dead-letters/{id}` get and delete, and `POST
/v1/admin/dead-letters/{id}:replay` replays. Replay is an AIP-136 custom
method, its verb after a colon, as EndStream's `:end` is: it is no
resource of its own, so it is not a path segment.

## 2. Stored entries

A StoredDeadLetter is one row from `dlq_entries`, surfaced via the API.
Its `payload` bytes are the proto-encoded `DeadLetterEnvelope` exactly as
the publisher wrote it; ReplayDeadLetter reuses these bytes. A console
decodes `payload`, and the Anys inside it, with descriptors (decision
14.106: there is no server-rendered view). What kind of failure a
dead letter is, is its reason's key.

Beside the payload, an entry names where its letter is kept: `aggregate`
and `root`, the stream it concerns (`aggregate` empty and `root` unset
for a letter about no stream: an undecodable outbox entry with no trigger on
record, decision 14.160); and `sequence`, the event on that stream it is
about, unset for a letter about an input to the stream, which its
payload's command_id or fact_id places. A letter about a message names its
target too. A console reads where a letter sits, and what it is about,
without decoding the payload. Before an operator has the event or message
skipped, the letter says that a skip is final and which messages would then
never be sent.

`payload` itself never changes. A sensitive value in it is shown closed, and
one of a shredded subject is gone (rule MANAGE-LETTER-001).

**One letter for each failed event or message**, counted (BUS-STUCK-003). A
letter is kept under its key ([dead-letters.md](dead-letters.md) §7). The same
event failing again writes no second letter: this one says how often it failed,
and why the first time and the latest. Once a letter is deleted, the same
failure is kept anew.

**Processed.** Each entry says whether it is dealt with (rule
MANAGE-DELETE-001). For an event's letter each look compares the event with the
handler's position, whichever way that got there: the stream's next event, a
replay, a backfill or a skip. So the flag means "no longer needed", not
"handled". A letter about a message in an outbox is flagged once its target has
taken the message, or the message was skipped. The letter of a command to a
stream that is over is never flagged: it can only be deleted.

There is no history of replays: what was replayed when, and how it went, stands
in the host's log.

## 3. Listing: the filter and pagination

ListDeadLetters lists dead letters matching `filter`, paginated.

The filter is an AIP-160 filter string. Grammar (simple AND-only for v1):

```text
  field "=" string-literal { "AND" field "=" string-literal }
```

Recognised fields: aggregate, correlation_id, reason_code (the reason's key,
StoredDeadLetter.reason.code; for a transport why, its type's implied key; a
refusal entry has none), refusal_type (a refusal entry's type, its Any's
fully-qualified type name), source_component, processed (`"true"` or `"false"`),
occurred_after, occurred_before. The filter is text, so it is an input boundary:
a correlation_id literal is the UUID's canonical text (hyphenated 8-4-4-4-12
hex, either case), parsed by the server; a filter that does not parse is
INVALID_ARGUMENT ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID.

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

Rule MANAGE-REPLAY-001. An operator replays one letter, or all the letters of
one handler or one aggregate that are not processed. Each letter is a replay of
its own: one that fails again does not stop the others.

**An event's letter puts its event back on the bus** that feeds the handler its
source_component names ([dead-letters.md](dead-letters.md) §7;
[bus-interface.md](bus-interface.md) §16.4). It takes the ordinary way: the
handler is given what it missed on that stream, in order, that event first, and
no other handler is given it. A letter about a message sent directly is
replayed so too, since its event is not yet handled.

**A message's letter, through an outbox, has the message sent again**, as the
letter holds it: the same message, never a new command. It keeps its id, its
correlation_id and its provenance, so a target that has it already answers
DUPLICATE, and a replay can never apply a command twice (except one whose
original decision produced no events, which is decided again;
[identity-and-streams.md](identity-and-streams.md) §7 and §7.5). A stale command
is answered the expected-sequence mismatch again, which is correct: no mode
clears its expected sequence. A message its target refuses is taken: the refusal
goes to its sender. The replayer sends as a framework component (mTLS identity;
[distributed-transport.md](distributed-transport.md) §1).

**A refusal's letter** has the callback that failed run again: a policy's
HandleRefusal, a reactor's verdict and then its HandleRefusal, handed the kept
state as it is now ([reactors.md](reactors.md) §7), or a process manager's
RecordRefusal, its instance's stream loaded afresh
([process-managers.md](process-managers.md) §5). Its outputs' ids are derived
from the refused command's, so nothing is sent twice.

**There is no age limit.** Ids are known for as long as the stream has its
history, and a wipe takes the letters about the stream with it, those that hold
a message for another stream included.

**What the operator is told.** A replay is a call that waits for its outcome
`[proposed]`:

```text
  handled          the event was handled, or the message taken. The letter
                   stays, flagged as processed.
  failed again     and why. The same letter counts it, keeps the first cause
                   and the latest, and alerts (BUS-STUCK-003).
  processed        the letter was processed already: nothing runs.
  already
```

A replay that cannot be made runs nothing and leaves the letter as it was:

- **Suspended.** The handler is suspended at the letter's stream, and the
  operator is told so. The resume gives the event
  ([bus-interface.md](bus-interface.md) §6.1).
- **No receiver.** No running component is the letter's source_component, or its
  kind is COMPONENT_KIND_UNSPECIFIED: FAILED_PRECONDITION
  ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN (args `component` and
  `component_kind`, the letter's). The letter stays, for a replay once the
  component runs again, or for a delete.
- **Undecodable** (an outbox entry whose bytes do not decode; decision 14.160).
  There is no message to send: DATA_LOSS ANGZARR_REASON_PAYLOAD_UNDECODABLE,
  with the entry's kind and type_url. The operator reads it, has it skipped, or
  deletes the letter.

## 5. Deleting

Rule MANAGE-DELETE-001. angzarr deletes no letter by itself; a wipe takes those
of its stream. An operator deletes the letters selected, in one act, and one
selection is all that are processed. He is told how many were deleted. Deleting
is idempotent: one that is gone already is a success, and not counted (decision
14.91: no flag).

Deleting a letter deletes only the letter: it skips nothing, and an event that
is still to be handled leaves a new letter if it fails again `[proposed]`. A
skip, which passes an event for good, is an act of its own
([admin.md](admin.md) §1).
