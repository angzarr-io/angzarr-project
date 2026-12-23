# The input pipeline: handling, validation, concurrency and outcomes

**Status:** normative (decisions 1.4, 14.36, 14.37, 14.39, 14.40, 14.46,
14.47, 14.69, 14.84, 14.85, 14.101, 14.105, 14.119, 14.120, 14.121, 14.122,
14.124, 14.168, 14.170, 14.183, 14.195, 14.196). Covers how one command or
fact is processed, in every runtime and every mode: the pipeline, what is
malformed, the per-stream optimistic append and race re-runs, the expected
sequence, dispatch by verb and type, and what the runtime answers. The
messages are `types.proto`'s `concurrency`, `handling`, `command_page`,
`fact_page`, `command_book` and `outcome` regions. The call modes and status
codes are [command-handling.md](command-handling.md); identity and
deduplication are [identity-and-streams.md](identity-and-streams.md).

## 1. Two inputs and their provenance

An aggregate takes two kinds of input, each in its own book (decision
14.119):

```text
  CommandBook    one CommandPage: a request the aggregate decides and may
                 refuse. Provenance: client { Handling } | produced.
  ReferenceBook  one FactPage: something that already happened, which the
                 aggregate records and cannot refuse. Provenance:
                 external FactOrigin | produced.
```

`produced` is the same on both: the event that caused the input (an EventRef,
part included), the registered name of the component that sent it, and its
causation depth. Only a client's command carries Handling; an event handler's
command may carry an expected sequence of its own
(CommandPage.expected_sequence; §5; decision 14.196), and a fact none. Who may
claim `produced` is the deployment's to enforce, not the coordinator's: a
forged one reproduces a real handler's derived id and can pre-empt its output
(deduplication answers DUPLICATE to the real one).

Handling is how a client asks for one command to be treated. It is never
persisted; how much of the processing the caller waits for is not
handling but the coordinator RPC it calls
([command-handling.md](command-handling.md) §1).

## 2. The pipeline

The coordinator's order, NORMATIVE in every runtime and every mode:

```text
  1. validate      the malformed list (§3); refuse before anything is
                   minted, looked up or stored;
  2. assign ids    mint or derive command_id or fact_id, and set an
                   absent correlation_id (identity-and-streams.md §6);
  3. load, then    load the stream (snapshot and events, its head)
     deduplicate   FIRST, then look up (stream, id); a hit is answered
                   DUPLICATE with the stored events, and nothing below
                   runs. The loaded pages exclude those the snapshot
                   covers (decision 14.40), and the pages and the input's
                   payload are upcast through the component's upcaster
                   sidecar (decision 14.39; upcasting.md) before anything
                   below judges them;
  4. check         an input of a type marking a (root) field agrees with
                   its stamped Cover: the field, read from the upcast
                   payload, names the Cover's root (INVALID_ARGUMENT
                   ANGZARR_REASON_NOT_ITS_STREAM; decisions 14.150 and
                   14.180;
                   component-options.md §15); then a command's expected
                   sequence, judged against the head step 3 loaded under
                   its conflict mode (§5);
  5. business code CommandHandlerService.Handle for a command, Record for
                   a fact, then the append at the head step 3 loaded, a
                   snapshot that is due in the same write (snapshots.md
                   §2; decision 14.183).
```

A process manager runs the same pipeline on each event it receives,
wrapped by its coordinator as a fact (RecordTrigger, or RecordRefusal for
a refusal of a command it sent; decision 14.168). Its step 3 differs in
the lookup only: the wrapped fact is never stored, so after the load the
process manager's position on the trigger's stream is read, a trigger
below it answered DUPLICATE, and its write lands on condition of that
position as well as the head
([process-managers.md](process-managers.md) §2).

The load comes before the lookup: under READ COMMITTED, a lookup first
could miss an original delivery that commits before the load, and the
retry would append after the original's events with no conflict (applied
twice). Loading first, a commit after the load is either seen by the
lookup or fails this delivery's append on its loaded head.

A HandleAsync command refused by business code has no caller to answer:
it is dead-lettered with its typed refusal (AngzarrDeadLetter's refusal
arm) and alerted (decisions 14.47, 14.101). A command an event handler
sent goes back to that handler's refusal callback instead
([policies.md](policies.md) §3). Deduplication (step 3) comes first, so a
retry of an applied input is answered DUPLICATE whatever its expected
sequence.

A call cut short, dropped by its caller or past its caller's deadline,
cancels its handler only before its store write (step 5's append)
begins, and then nothing is written. Once the write has begun, the step
completes and its answer is discarded (the owner's ruling Q11,
2026-12-12; decision 14.156): a caller past its deadline is answered
DEADLINE_EXCEEDED ANGZARR_REASON_DEADLINE_PASSED
([reason-keys.md](reason-keys.md) §10.39), and its resend under the same
id is answered DUPLICATE if the write landed.

## 3. Validation

Violations are refused loudly, never silently ignored. Each of these is
malformed, refused at step 1, before deduplication or business code:

- a page with no provenance arm, a command's or a fact's alike
  (INVALID_ARGUMENT; the owner's ruling Q10);
- a command with a client's provenance and CommandPage.expected_sequence set,
  a client's being its Handling's (INVALID_ARGUMENT; decision 14.196);
- an event handler's output with an expected sequence beside a fact (INTERNAL;
  decision 14.196), refused by the handler's coordinator;
- an event handler's output whose Cover lacks a root, whatever its target
  (INTERNAL `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT`, args aggregate and
  command_type; decision 14.36), refused by the handler's coordinator;
- an event handler's output of a type its sends does not list (INTERNAL
  `ANGZARR_REASON_UNDECLARED_OUTPUT`, decision 14.126), refused by the
  handler's coordinator;
- an answered event its input's emits, or a process manager's own events,
  do not list (INTERNAL `ANGZARR_REASON_UNDECLARED_EVENT`, decision
  14.146), refused by the component's coordinator;
- a fact whose external provenance has an empty external_id, or whose
  fact_id is not its derivation
  ([identity-and-streams.md](identity-and-streams.md) §6.5);
- a set UUID that is not 16 bytes, or a set empty Cover.edition;
- a book holding part 0 of a split event without all its parts
  (INVALID_ARGUMENT `ANGZARR_REASON_SPLIT_INCOMPLETE`;
  [upcasting.md](upcasting.md) §7).

A malformed input from a caller is answered INVALID_ARGUMENT by every
coordinator RPC (HandleAsync included: it validates before enqueueing), and an
input in an edition to a stream with no fork there FAILED_PRECONDITION
`ANGZARR_REASON_EDITION_NOT_FORKED`, checked at load, before business code
([edition-meta-events.md](edition-meta-events.md) §2), and an input to a
stream whose edition has ended FAILED_PRECONDITION
`ANGZARR_REASON_EDITION_ENDED`. An input to a purged (spent) root, from the
purge's write on, is refused at load, before business code and before its
conflict mode is judged ([bus-interface.md](bus-interface.md) §7):
FAILED_PRECONDITION `ANGZARR_REASON_STREAM_PURGED`, with an expected sequence
or without, the expected sequence never judged (§5). A purge is neither
refusal's: it purges an ended stream, and finds a spent root done, writing
nothing ([bus-interface.md](bus-interface.md) §7.1). An input of a rooted type
addressed to another stream than its root field names is malformed too,
INVALID_ARGUMENT `ANGZARR_REASON_NOT_ITS_STREAM`, checked at step 4, since
only the upcast payload can be read: a caller is answered it, and a
HandleAsync command is dead-lettered with it and alerted. An event handler's
malformed output is that handler's bug: its trigger is dead-lettered and
alerted, and the output never delivered; a command or fact its destination
rejects as malformed is the same handler's bug
([command-handling.md](command-handling.md) §3).

A command refused at validation never reaches the DLQ with a minted id:
it has none ([dead-letters.md](dead-letters.md) §2).

## 4. Concurrency

The coordinator loads a stream (its snapshot, its pages, its head) and
appends the decision's events AT THE HEAD IT LOADED, through the store's
per-stream optimistic append. A handler cannot see concurrent writers, so
write atomicity cannot be delegated to it. Ordering is per stream: no
other stream's writes matter.

A stream is loaded when an input for it arrives, never at the
coordinator's start (decision 14.166). A coordinator MAY hold the state
of aggregates and process managers, and a reactor's kept state per
source stream ([snapshots.md](snapshots.md) §6; decision 14.181), never
a projector's (a projector owns its own), in a cache bounded by a byte budget its host gives,
dropping the least recently used. The cached state is in snapshot form:
the same state, sequence and rules version a snapshot stores, subject
to the same validity checks ([snapshots.md](snapshots.md) §2 and §3; a
reactor's, §6),
so a cached entry is a snapshot held in memory, and a component that
declares no state, never snapshotted, is never cached either (decision
14.170). It is filled on demand,
when an input for its stream arrives, and never warmed at a start, and a
step's new state replaces the entry only after the step's write has
committed (decision 14.183). A
cached state is still appended at the head it was folded to, and a lost
race re-runs on the new head as below. The cache is the
implementation's; it is no contract and has no wire.

An input with no expected sequence that loses the race at the append is re-run
on the new head (the kernel owns retries), so its handler decides on current
state. Re-runs are capped by the race re-run cap (a count of runs, the first
included, default 10, at least 1; decision 14.84), with exponential backoff
and jitter between them ([command-handling.md](command-handling.md) §4). At
the cap nothing is persisted; a waiting caller is answered
`ANGZARR_REASON_RETRY_CAP_EXHAUSTED` and nothing is dead-lettered; a
HandleAsync command is dead-lettered and alerted; a fact's sender is answered
and retries, and an event handler's command or fact is sent again after a
delay ([command-handling.md](command-handling.md) §3; decision 14.195).

## 5. The expected sequence

A client's expected sequence (Handling.expected_sequence: "I decided having
seen version N", the stream's next_sequence the client decided against) is
judged by the command's conflict mode, its (command) option's `conflict`,
copied into the aggregate's descriptor (decision 14.122;
[component-options.md](component-options.md) §13). The WINDOW is the stream's
events from the expected sequence to the head. The coordinator never stamps an
expected sequence of its own: an event handler's
(CommandPage.expected_sequence) is copied from the output its business code
set it on ([policies.md](policies.md) §2), and judged by the same rules
(decision 14.196).

```text
  STRICT (unset)     behind the head: ABORTED
                     ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH (expected,
                     actual), before the handler is called. At the head
                     and losing the race at the append: answered the
                     same, never re-run.
  AGGREGATE_HANDLES  Handle is called once at the head, with the head's
                     state and the window (HandleRequest.window; empty at
                     the head); the handler resolves it. Losing the race:
                     re-run with the widened window, under the race
                     re-run cap (§4).
  COMMUTATIVE        Handle is called once at the head, with the head's
                     state. Accepted when every pair of a window event's
                     type and an answered event's type is declared
                     commuting ((commutes_with) on both events); otherwise
                     ABORTED ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE
                     (window_event_types, command_event_types), nothing
                     persisted. Losing the race: re-run at the new head
                     and the pairs checked again, under the race re-run
                     cap. An acceptance is recorded in the coordinator's
                     traces and logs (the mode, the expected sequence,
                     the head, the pairs matched), never on the event.
```

In every mode an expected sequence AHEAD of the head is the mismatch,
and so is a window longer than the window cap, which is configuration,
not wire (default 1000 events). Nothing is folded to the expected
sequence: a handler decides on the head's state.

A mismatch and a non-commuting conflict are statuses, not refusals: there is
no business answer, and the caller's remedy is to re-read and decide again. A
HandleAsync command so answered is dead-lettered with it as
AngzarrDeadLetter's reason. An event handler's command whose expected sequence
is refused is answered the mismatch whatever its mode, a non-commuting
conflict included, with the sequence it expected and the head: that comes back
to the handler, which decides again, and is never dead-lettered
([policies.md](policies.md) §3; decision 14.196). Under AGGREGATE_HANDLES the
handler of the command judges the window, so its answer is an ordinary refusal
or acceptance.

Deduplication comes before the expected sequence (§2), so a second copy of a
command that was applied is DUPLICATE, never a mismatch; a purged root is
judged before it too (§3).

## 6. Dispatch by verb and type

The verb picks the pipeline: Handle and its modes take a CommandBook and
call the aggregate's Handle, which may refuse; Record and RecordSync take
a ReferenceBook and call its Record, which cannot (decision 14.121).
Within it the payload's type URL picks the handler, after the coordinator,
through the component's upcaster sidecar, has brought an old payload type
up to the current one (decision 14.39; [upcasting.md](upcasting.md));
command and fact payloads alike are upcast, and the client library never
sees an old type. A payload whose type URL reaches no handler of the verb
is a bug, INTERNAL `ANGZARR_REASON_UNKNOWN_COMMAND_TYPE`
(`ANGZARR_REASON_NO_FACT_HANDLER` for Record), arg "type_url". The
coordinator answers its caller with that status, "type_url" holding the
type URL as sent and "upcast_type_url" the type URL the sidecar returned
(the sent one when no rule applies).

In code, two handler attributes (#[handles_cmd], #[handles_fact]) follow
the message's option, (command) or (fact), which is the declaration.

An event handler sends what its destination declares (decision 14.69),
and only what its own sends lists (decision 14.126): a command for a
declared command type in a CommandBook, a fact for a declared fact type in
a ReferenceBook, the kind chosen by its generated code from the
destination's declaration. Its coordinator sends each through the
destination's Handle or Record, with produced provenance: the output's
cause, the handler's name, and the cause's depth + 1.

## 7. Commands and facts

### 7.1 Commands

A command is a request for the aggregate to decide: Handle may accept it
(its events) or refuse it (one of its typed refusals). A refused command
writes nothing, so the same command_id may be retried.

Commands may be upcast: the coordinator runs the payload through the same
upcaster chain as for events, by type URL, in the component's upcaster
sidecar, before dispatch (decision 14.39; [upcasting.md](upcasting.md),
which also explains why that is discouraged).

### 7.2 Facts

A fact is something that already happened: outside the system (a webhook,
an integration; external provenance) or in another aggregate (an event
handler's; produced provenance). It is recorded through Record or
RecordSync; there is no asynchronous form, since its sender must learn
the outcome to retry (decision 14.121).

Facts are upcast like commands (decision 14.39).

Fact handlers cannot refuse: they record the fact (possibly together with
events that flag it, e.g. a payment received for an unknown order). A fact
that is not recorded (its handler failed, or the store or the handler was
unavailable, or the race re-run cap was reached) is answered a status: its
sender SHOULD retry, and the coordinator logs enough to diagnose each failure.
Angzarr dead-letters no fact a caller sends and keeps no state about one it
did not record (decision 14.120). A fact an event handler sent is sent again
until it is answered, or until a time limit its host set
([command-handling.md](command-handling.md) §3; decision 14.195). One answered
ANGZARR_REASON_EDITION_ENDED or ANGZARR_REASON_STREAM_PURGED is skipped; one
rejected as malformed is the handler's bug. The framework deduplicates on the
fact_id, per addressed stream, before the handler runs, so a resent fact is
recorded once.

A fact expects no sequence: it is appended at the head the coordinator loaded,
like any input with no expected sequence (§4). An aggregate that records facts
must not assume they arrive in the order they happened
([policies.md](policies.md) §7).

## 8. The delivery outcome

DeliveryOutcome is what the runtime did with one delivery of an accepted
input: NEVER persisted. Nothing of it is written to any stream, and
replaying a stream cannot reproduce it. The input's business result is its
events. A distributed coordinator answers it beside the events (the
accepted arm of io.angzarr.transport.distributed.v1.CommandResult and
CommandSyncResult, and Accepted and AcceptedSync for Record and
RecordSync; decision 14.105), and the angzarr-embedded kernel answers the
same. Deduplication is [identity-and-streams.md](identity-and-streams.md)
§7.

```text
  APPLIED    business code ran and the result committed: the events are
             new (possibly none; a zero-event decision leaves nothing to
             deduplicate against, so a redelivery is APPLIED again).
  DUPLICATE  the addressed stream already held events with this id:
             business code did not run, and the events are those, re-read
             from the stream.
```

A refusal is not a delivery outcome: it is the refused arm of the answer,
and it writes nothing. A status is no answer at all.

## 9. One input per book

A CommandBook carries exactly one command and a ReferenceBook exactly one
fact, each addressed to one stream (decision 1.4). More than one is
unsupported: deduplication, the expected-sequence check, refusals and the
outcome are all per input. A caller with several sends several books (a
client library may batch such calls on its side). (EventBooks, by
contrast, group the pages of one stream under a shared Cover.) The book
is the request itself: Handle, HandleAsync and Record take it directly,
with no request wrapper.
