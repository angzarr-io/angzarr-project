# The input pipeline: handling, validation, concurrency and outcomes

**Status:** normative (decisions 1.4, 14.36, 14.37, 14.39, 14.40, 14.46,
14.47, 14.69, 14.84, 14.85, 14.101, 14.105, 14.119, 14.120, 14.121, 14.122,
14.124, 14.168, 14.170, 14.183, 14.195, 14.220). Covers how one command or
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

`produced` is the same on both: the event that caused the input (an EventRef),
the registered name of the component that sent it, and its
causation depth. Only a client's command carries Handling, and with it an expected sequence
(§5): an event handler's command, and every fact, is decided at the head. Who may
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
                   derived, looked up or stored;
  2. assign ids    derive the id of a fact or of a handler's output,
                   and set an
                   absent correlation_id (identity-and-streams.md §6);
  3. deduplicate,  read the stream's head FIRST, then look up (stream,
     then load     id); a hit is answered DUPLICATE with the stored
                   events, and nothing below runs: neither an event of
                   the stream that cannot be read nor a type no longer
                   taken stops a repeat. Then load the stream (snapshot
                   and events). The loaded pages exclude those the snapshot
                   covers (decision 14.40), and the pages and the input's
                   payload are upcast through the component's upcaster
                   sidecar (decision 14.39; upcasting.md) before anything
                   below judges them;
  4. check         a command's expected
                   sequence, judged against the head step 3 loaded under
                   its conflict mode (§5);
  5. business code CommandHandlerService.Handle for a command, Record for
                   a fact. Before the author's code, the component
                   library checks that an input of a type marking a (root)
                   field agrees with its stamped Cover: the field names
                   the Cover's root (INVALID_ARGUMENT
                   ANGZARR_REASON_NOT_ITS_STREAM; decisions 14.150 and
                   14.180; component-options.md §15). Then the append at the head step 3 loaded, a
                   snapshot that is due in the same write, or left out
                   and logged if it fails (snapshots.md §2).
```

The head is read before the lookup: under READ COMMITTED, a lookup first
could miss an original delivery that commits before the head is read, and the
retry would append after the original's events with no conflict (applied
twice). With the head read first, a later commit is either seen by the
lookup or fails this delivery's append on that head.

A command an event handler sent that is refused goes back to that handler's
refusal callback ([policies.md](policies.md) §3). Deduplication (step 3) comes
first, so a retry of an applied input is answered DUPLICATE whatever its
expected sequence, though the stream has ended since. A wiped root holds no id
to find.

A call cut short, dropped by its caller or past its caller's deadline,
cancels its handler only before its store write (step 5's append)
begins, and then nothing is written. Once the write has begun, the step
completes and its answer is discarded (the owner's ruling Q11,
2026-12-12; decision 14.156): a caller past its deadline is answered
DEADLINE_EXCEEDED ANGZARR_REASON_DEADLINE_PASSED
([reason-keys.md](reason-keys.md) §10.39), and its resend under the same
id is answered DUPLICATE if the write landed. A write whose outcome the store
does not tell (its connection broke after the commit was sent) is answered
UNAVAILABLE `ANGZARR_REASON_STORE_UNAVAILABLE`, and may have landed: only a
resend under the same id is safe.

## 3. Validation

Violations are refused loudly, never silently ignored. Each of these is
malformed, refused at step 1, before deduplication or business code:

- a page with no provenance arm, a command's or a fact's alike
  (INVALID_ARGUMENT; the owner's ruling Q10);
- a client's command with no command_id;
- an external fact with neither an external_id nor a fact_id ([identity-and-streams.md](identity-and-streams.md) §6.4);
- an event handler's output whose Cover lacks a root, whatever its target
  (INTERNAL `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT`, args aggregate and
  command_type; decision 14.36), refused by the handler's coordinator;
- an event handler's output of a type its sends does not list (INTERNAL
  `ANGZARR_REASON_UNDECLARED_OUTPUT`, decision 14.126), refused by the
  handler's coordinator;
- an event handler's output past the hop limit (INTERNAL
  `ANGZARR_REASON_HOP_COUNT_EXCEEDED`, HANDLER-SEND-003), refused by the
  handler's coordinator;
- an answered event its input's emits does not list (INTERNAL `ANGZARR_REASON_UNDECLARED_EVENT`, decision
  14.146), refused by the component's coordinator;
- a fact with an external_id whose fact_id is set and is not its derivation
  ([identity-and-streams.md](identity-and-streams.md) §6.5);
- a set UUID that is not 16 bytes.

A malformed input from a caller is answered INVALID_ARGUMENT by every
coordinator RPC, and an input to an ended stream FAILED_PRECONDITION
`ANGZARR_REASON_STREAM_ENDED`, checked at load, before business code
([identity-and-streams.md](identity-and-streams.md) §9). An input to a deleted (spent) root, from the
delete's write on, is refused at load, before business code and before its
conflict mode is judged ([bus-interface.md](bus-interface.md) §7):
FAILED_PRECONDITION `ANGZARR_REASON_STREAM_DELETED`, with an expected sequence
or without, the expected sequence never judged (§5). A delete is neither
refusal's: it deletes an ended stream, and finds a spent root done, writing
nothing ([bus-interface.md](bus-interface.md) §7.1). An input of a rooted type
addressed to another stream than its root field names is malformed too,
INVALID_ARGUMENT `ANGZARR_REASON_NOT_ITS_STREAM`, checked at step 5 by the
component library, which reads the upcast payload. An event handler's
malformed output is that handler's bug: its trigger is dead-lettered and
alerted, and the output never delivered; a command or fact its destination
rejects as malformed is the same handler's bug
([command-handling.md](command-handling.md) §3).

## 4. Concurrency

The coordinator loads a stream (its snapshot, its pages, its head) and
appends the decision's events AT THE HEAD IT LOADED, through the store's
per-stream optimistic append. A handler cannot see concurrent writers, so
write atomicity cannot be delegated to it. Ordering is per stream: no
other stream's writes matter.

A stream is loaded when an input for it arrives, never at the
coordinator's start (decision 14.166). A coordinator MAY hold the state of aggregates in a cache bounded by a byte budget its host gives,
dropping the least recently used. The cached state is in snapshot form:
the same state, sequence and program version a snapshot stores, subject
to the same validity checks ([snapshots.md](snapshots.md) §2 and §3),
so a cached entry is a snapshot held in memory, and an aggregate that
declares no state, never snapshotted, is never cached either (decision
14.170). It is filled on demand,
when an input for its stream arrives, and never warmed at a start, and a
step's new state replaces the entry only after the step's write has
committed (decision 14.183). A
cached state is still appended at the head it was folded to, and a lost
race re-runs on the new head as below. The cache is the
implementation's; it is no contract and has no wire.

A deleted stream's state leaves the cache of the program that deletes it with the
delete. Another copy of the program on the same store is told by nobody: its state of
the stream goes when a command, a read or a handler there meets the delete. Until then,
and at the latest until the cache needs the room or the program ends, it stays in that
copy's memory, also where a command of its own landed just before the delete
(`@STORE-DELETE-001`, C-2531).

An input with no expected sequence that loses the race at the append is re-run
on the new head (the kernel owns retries), so its handler decides on current
state. Re-runs are capped by the race re-run cap (a count of runs, the first
included, default 10, at least 1; decision 14.84), with exponential backoff
and jitter between them ([command-handling.md](command-handling.md) §4). At
the cap nothing is persisted; a waiting caller is answered
`ANGZARR_REASON_RETRY_CAP_EXHAUSTED` and nothing is dead-lettered, and an
event handler's command or fact has its event wait and be handed again ([command-handling.md](command-handling.md) §3).

## 5. The expected sequence

A client's expected sequence (Handling.expected_sequence: "I decided having
seen version N", one past the last event that the client saw) is
judged by the command's conflict mode, its (command) option's `conflict`,
copied into the aggregate's descriptor (decision 14.122;
[component-options.md](component-options.md) §13). The WINDOW is the stream's
events from the expected sequence to the head. The coordinator never stamps an
expected sequence of its own, and an event handler states none (decision
14.220).

```text
  STRICT (unset)     behind the head: ABORTED
                     ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH (expected,
                     actual), before the handler is called. At the head
                     and losing the race at the append: answered the
                     same, never re-run, unless the write that won was
                     another copy of it (the id is looked up again, §2):
                     then DUPLICATE.
  AGGREGATE_HANDLES  Handle is called once at the head, with the head's
                     state and the window (HandleRequest.window; none at
                     the head); the handler resolves it. Losing the race:
                     re-run with the widened window, under the race
                     re-run cap (§4).
  COMMUTATIVE        Handle is called once at the head, with the head's
                     state. Accepted when every pair of a window event's
                     type and an answered event's type is declared
                     commuting (CommutesWith, on either event); otherwise
                     answered as STRICT is, nothing persisted. Losing the
                     race: re-run at the new head and the pairs checked
                     again, under the race re-run cap.
```

In every mode an expected sequence AHEAD of the head is the mismatch. Nothing
is folded to the expected sequence: a handler decides on the head's state.

A mismatch is a status, not a refusal: there is no business answer, and the
caller's remedy is to re-read and decide again. Under AGGREGATE_HANDLES the
handler of the command judges the window, so its answer is an ordinary refusal
or acceptance.

Deduplication comes before the expected sequence (§2), so a second copy of a
command that was applied is DUPLICATE, never a mismatch; a deleted root is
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
did not record (decision 14.120). A fact an event handler sent has its
event wait and be handed again until the fact is recorded, and dead-lettered for a bug, or for as many
crashes as the platform sets ([command-handling.md](command-handling.md)
§3). One answered
ANGZARR_REASON_STREAM_ENDED or ANGZARR_REASON_STREAM_DELETED has its event
dead-lettered at once, and the handler goes on; one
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
is the request itself: Handle and Record take it directly,
with no request wrapper.
