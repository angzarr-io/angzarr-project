# Command handling: modes, the pipeline's outcomes and status codes

**Status:** normative (decisions 14.37, 14.45 to 14.47, 14.51, 14.64, 14.104 to 14.107, 14.119 to 14.121, 14.124, 14.160, 14.163, 14.194 to 14.197). The services are `io.angzarr.component.v1.CommandHandlerService` ([handler-contract.md](handler-contract.md)) and `io.angzarr.transport.distributed.v1.CommandHandlerCoordinatorService`; the pipeline is [pipeline.md](pipeline.md).

How every runtime handles a command or a fact: the coordinator's RPCs
(the distributed transport's CommandHandlerCoordinatorService, and the
angzarr-embedded kernel's equivalents) are the entry points into an
aggregate's streams, for clients and event handlers alike. The pipeline,
the modes and the status codes below are every runtime's (decision
14.64).

## 1. Call modes

How much of an input's processing the caller waits for is a call-level
choice, never part of the input: one RPC per mode (decision 14.121).

```text
  Handle       DECISION  Accept or refuse a command synchronously;
                         answers the persisted events or the refusal.
                         Projectors and reactions run asynchronously.
  HandleAsync  ASYNC     Validate a command, assign ids, enqueue and
                         return. Nothing about the decision comes back.
  HandleSync   SIMPLE    As Handle, and also waits for the projectors the
                         call names; their results come back with it.
  Record       DECISION  Record a fact; answers the persisted events.
  RecordSync   SIMPLE    As Record, and waits for the named projectors.
```

A fact has no asynchronous form: its sender retries, so it must learn the
outcome.

Each RPC has its one response, an OK answer whenever the business
answered (decision 14.124): Handle a CommandResult (accepted: the events
and the delivery, APPLIED or DUPLICATE; or refused: the typed refusal),
HandleSync a CommandSyncResult (the same, the accepted arm with the
projections), Record an Accepted, RecordSync an AcceptedSync. The sync
forms take the input and the registered names of the projectors to wait
for, a call-level choice (no projector carries a synchronous mode;
decision 14.107). The list is required: an empty one is INVALID_ARGUMENT
ANGZARR_REASON_SYNC_NO_PROJECTORS (a caller that waits for none calls
Handle or Record), and a named projector not subscribed to the input's
aggregate is INVALID_ARGUMENT ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED,
both before anything runs. There is no partial answer. A named projector
that fails after the decision commits fails the call with UNAVAILABLE
ANGZARR_REASON_SYNC_PROJECTION_FAILED (args stream, projector, cause): the
decision stays committed, and the caller's retry with the same id
deduplicates, answers the same events and waits on the projectors again.

No mode waits for reactions. A call returns with its own events stored; event
handlers run after that, on their own time (decision 14.198), and a caller
that needs a reaction's result follows the correlation (§10) or reads what the
reaction writes; the commands and facts they send are separate inputs with
their own outcomes. Every mode publishes the persisted events downstream:
there is no mode that writes silently.

## 2. The pipeline and deduplication

Every mode follows the one pipeline ([pipeline.md](pipeline.md) §2:
validate, assign ids, load and deduplicate, check the expected sequence,
business code and the append) and refuses a malformed input loudly, with
the codes listed in [pipeline.md](pipeline.md) §3, never ignoring the
offending field.

Deduplication is the same in every mode
([identity-and-streams.md](identity-and-streams.md) §7): it happens before
business code runs; a duplicate is answered from the stored events. A
client's command without a command_id gets a minted UUIDv7, before
enqueueing in the case of HandleAsync, so redelivery from the queue (and
a DLQ replay) is deduplicated; a CALLER's own retry is deduplicated only
when the caller supplied the command_id and reuses it. A fact's fact_id is
always derived, so its resend is always deduplicated.

## 3. Status codes

A status means there is no business answer (decision 14.124): a refusal
is never a status. One set of statuses, used by every coordinator and by
every framework retry loop (event-handler outputs, asynchronous commands,
projector retries). The status alone decides an error's class, one of
four (decision 14.37):
```text
  Fatal, the caller's: INVALID_ARGUMENT, FAILED_PRECONDITION, NOT_FOUND,
              ALREADY_EXISTS, OUT_OF_RANGE, PERMISSION_DENIED: a
              malformed request or one the runtime cannot serve as sent.
              Never retried; with no caller to answer, dead-lettered and
              alerted. INVALID_ARGUMENT is the runtime's alone: it means
              the sender's malformed input, so a component never answers
              it (below).
  Immediate return: ABORTED, "re-read and re-decide", the
              coordinator's alone: ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH,
              ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE or
              ANGZARR_REASON_RETRY_CAP_EXHAUSTED. A handler never
              answers ABORTED: a handler that wants its caller to
              re-read and decide again refuses with a typed refusal
              its command declares. Returned at once to an outside
              caller, who re-reads and decides again. An event
              handler's command that expected a sequence comes back to
              its refusal callback as "the target has moved"
              (policies.md §3; decision 14.196); the race cap follows
              §4.
  Bug, fatal: INTERNAL, UNKNOWN, DATA_LOSS (a handler bug is INTERNAL
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its own key the
              cause; an undeclared event, refusal or output is INTERNAL too,
              decision 14.146; a payload that does not decode is
              DATA_LOSS ANGZARR_REASON_PAYLOAD_UNDECODABLE, decision
              14.160).
              Never retried by the step that met it; alerted and
              dead-lettered at once. An event that does not decode is a
              handler's failure like any other, held under its failure
              setting (decision 14.197). A destination's fatal bug,
              answered to an event handler's command or fact, is
              different: the message waits for it to be mended (below).
  Bug, retryable: UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED
              (a handler's retryable bug picks one:
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its own key the
              cause), UNIMPLEMENTED and every other code. Retried, on by
              default, in a short burst with exponential backoff and
              jitter, up to a count of retries (the scale, the jitter
              factor and the count are configuration; a count of 0
              retries nothing). After it a HandleAsync command is
              dead-lettered and alerted; an event handler's own step, and
              a command or fact it sent, are tried again after a longer
              delay, for as long as the host lets them (below).
              Every retryable failure carries a key
              ([reason-keys.md](reason-keys.md) §7; decision 14.51), so
              whoever gives up when the retries are spent reports it: the
              dead letter's reason, or a caller's last answer.
```

Only the runtime answers INVALID_ARGUMENT and ABORTED (decision 14.163).
A component's own INVALID_ARGUMENT or ABORTED is remapped by the runtime
that receives it to INTERNAL ANGZARR_REASON_UNHANDLED_HANDLER_ERROR: its
`cause` the component's key (the status's name when it carries none),
its args under `cause.<arg>` ([diagnostics.md](diagnostics.md) §5), and
the cause arg `status` the original status's name. It is the component's
bug, fatal. From a destination INVALID_ARGUMENT means the sender's
malformed output, so a handler answering it would blame its caller; a
handler that means "bad input" refuses with a typed refusal its command
declares ([handler-contract.md](handler-contract.md) §6).
A fact is not dropped (decision 14.120): whatever the status, the fact
was not recorded, and its sender retries. A client's fact is the
client's to hold: the coordinator logs the failure and keeps nothing.

**An event handler's commands and facts are sent until they are answered**
(decision 14.195). The bus that carries them never gives up by itself: a
message its destination has not answered, or could not take for a cause
that may pass, is sent again under the same id, after a delay that grows
with exponential backoff and jitter to at most 120 seconds, the one
backoff curve of [bus-interface.md](bus-interface.md) §2.2. What waits
meanwhile is the composition's: sent directly, the event that caused it;
through a message outbox, the later messages to the same destination
stream ([policies.md](policies.md) §5). An alert is raised once, when the
wait begins, and the handler is DEGRADED until it ends
([bus-interface.md](bus-interface.md) §2.3).

```text
  May pass, so it     the destination cannot be reached (UNAVAILABLE,
  is sent again       DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED and the
                      other retryable statuses); the destination's own
                      bug (INTERNAL,
                      UNKNOWN or DATA_LOSS under any key but the
                      message's own badness below), which a new build of
                      it may mend; a lost race at the race re-run cap
                      (§4); a stream not forked in the edition
                      (ANGZARR_REASON_EDITION_NOT_FORKED), which may yet
                      be.
  An answer, final    applied or duplicate; refused, or the target moved
                      (policies.md §3).
  The stream is over  FAILED_PRECONDITION ANGZARR_REASON_STREAM_PURGED,
                      checked before any expected sequence, or
                      ANGZARR_REASON_EDITION_ENDED: a fact is logged and
                      skipped, neither sent again nor dead-lettered; a
                      command is dead-lettered with that key
                      (rejected_command) and alerted. It holds nothing
                      up: the sender goes on, whatever its failure
                      setting.
  The sender's bug    malformed, of a type no handler takes, not
                      decodable, or any other status of the caller's
                      class: never sent again (below).
```

**A message that makes its target write more than its store takes**
(ANGZARR_REASON_WRITE_TOO_LARGE; [health.md](health.md) §5; decision 14.207)
meets a bug of the destination's like any other: the target does not retry the
write by itself, the message is sent again, and the sender's stream waits
until a new build of the target mends it. The cost: the target decides again,
for nothing, at each attempt.

**A host may set a time limit** for what its handlers retry, their own steps
and their messages alike, in seconds, beside the retry policy, never a wire
field: -1, the default, is no limit; any other negative is refused when the
configuration is loaded; 0 gives up at the first failure. The clock starts at
the first failed attempt in this run of the process, so a restart starts it
again and errs towards waiting. At the limit a handler's own step is a failure
under its failure setting; a message is dead-lettered to angzarr.dlq.{the
destination's aggregate}: payload rejected_command or rejected_fact, the
message as sent, its id and provenance kept; reason the key as last answered;
retry_count the retries made; source_component the destination aggregate where
the failure was its bug, else the sending handler. An alert is raised, the
sender reports UNDELIVERED, and later messages go on, nothing standing in the
given-up one's place: the letter and the end of the wait are one write, so a
crash leaves both or neither. The trigger is not dead-lettered and the failure
setting does not apply, since the sender did nothing wrong.

The cost of a limit, for whoever sets one: a message given up because no
answer came may still be on its way, and be applied after later ones
([policies.md](policies.md) §7). Without a limit a later message to the
stream is not sent until this one is answered, and a late copy of it is
dropped by its id. The letter is parked, not lost: redriven
([dead-letters.md](dead-letters.md) §7), it is applied then, or answered
DUPLICATE if it had arrived after all.

**What angzarr does not mend is operations' to act on.** angzarr heals
what it can: it sends again, waits, catches up and carries on. A bug, a
destination that stays unreachable, or anything past a retry or time limit
is an error, reported by an alert, a letter, a log and the readiness
([bus-interface.md](bus-interface.md) §2.3). The systems and people who
watch those react, and may take steps angzarr does not (page someone,
restart or replace a service). Monitoring them is part of running
angzarr: with no time limit a waiting message says so once, and waits.

A command or fact its destination rejects because the message itself is bad,
as malformed (INVALID_ARGUMENT), as one no handler takes (INTERNAL
ANGZARR_REASON_UNKNOWN_COMMAND_TYPE or ANGZARR_REASON_NO_FACT_HANDLER, a fact
with no payload included) or as one whose payload does not decode (DATA_LOSS
ANGZARR_REASON_PAYLOAD_UNDECODABLE, decision 14.160), is never dead-lettered
itself, and never sent again: the same bytes would fail the same way. The
handler that sent it produced bad output: its step fails as the handler's bug,
and its trigger is dead-lettered as rejected_events with the destination's
reason and alerted, and held under the handler's failure setting
(on_handler_failure; the owner's ruling Q9, reframed; decision 14.197; C-0978,
C-1068, C-1076, C-1145).

Whose failure an output's is decides what its sender does. The sender's
own failures, which follow its failure setting: a status of the caller's
class (INVALID_ARGUMENT, FAILED_PRECONDITION, NOT_FOUND, ALREADY_EXISTS,
OUT_OF_RANGE, PERMISSION_DENIED) but the three keys above, and
ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, ANGZARR_REASON_NO_FACT_HANDLER,
ANGZARR_REASON_PAYLOAD_UNDECODABLE and ANGZARR_REASON_NOT_ITS_STREAM.
Everything else is the destination's, and waits or is given up as above.

None of these statuses reaches an event handler's HandleRefusal, which
receives refusals, and the one status that says the target has moved.

The retryable statuses are not interchangeable: UNAVAILABLE means resend;
DEADLINE_EXCEEDED means resend only if the call is idempotent (an input is, by
its id); RESOURCE_EXHAUSTED means wait longer before resending; and ABORTED,
the coordinator's, means re-read and re-decide. An event handler's own step
that fails as a fatal bug, or still fails for a retryable cause at the time
limit its host set, is dead-lettered, and the handler's failure setting
(on_handler_failure: PARK by default, or HALT) says what waits
([bus-interface.md](bus-interface.md) §6); an output its destination fails on
is the destination's, and is sent again (above).

## 4. The race re-run cap

One cap bounds the coordinator's own re-runs of an input with no expected
sequence that loses a race at its write to another write to the same
stream: the race re-run cap, configuration, a count of runs (the first
included, default 10; at least 1, and a configuration of 0 is refused
when it is loaded: decision 14.84). The input is re-run on the new head,
waiting with the exponential backoff and jitter above, never re-running
at once. At the cap nothing is persisted, and the outcome depends on the
delivery mode (decision 14.120):

```text
  - a caller waiting (Handle, HandleSync, Record, RecordSync) is answered
    ABORTED ANGZARR_REASON_RETRY_CAP_EXHAUSTED (args stream, attempts,
    cap), a transient race the caller re-reads and resends; its input
    is not dead-lettered: the caller holds it;
  - a HandleAsync command is dead-lettered and alerted, its reason this
    key;
  - a command or fact an event handler sent is sent again after a delay,
    a cause that may pass (§3; decision 14.195).
```

There is no opt-out: the coordinator owns race re-runs (decision 14.84).
A command WITH an expected sequence is never re-run: a lost race goes
back to its caller ([pipeline.md](pipeline.md) §5).

## 5. The expected sequence

A client's expected sequence (Handling.expected_sequence) is judged by
the command's conflict mode before business code
([pipeline.md](pipeline.md) §5): a mismatch is ABORTED
ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH (args expected, actual), never a
refusal. So is the one an event handler set beside a command it sends
(CommandPage.expected_sequence; decision 14.196), whose mismatch comes
back to the handler ([policies.md](policies.md) §3).

## 6. Event handlers' outputs

An event handler's commands and facts go through these same RPCs, Handle
and Record, with produced provenance (decision 14.119); there is no
framework-only RPC. Who may claim `produced` is the deployment's to
enforce ([pipeline.md](pipeline.md) §1). The handler's coordinator sends
a command through Handle, since it needs the decision, a refusal
included, for HandleRefusal.

## 7. Process managers

A process manager is an event handler with its own stream (decision
14.118): its coordinator takes events, never commands or facts, so it
serves none of these RPCs to any caller. It records each event it
receives on its own stream as a fact through its business process's
Record (decision 14.168), and its outputs reach other aggregates through
these RPCs like any event handler's
([process-managers.md](process-managers.md)).

## 8. API sugar and what-if execution

Client libraries may expose a single handle(book, mode) call as API sugar
over the command RPCs; the mode still selects the RPC, and is never sent
on the wire.

What-if execution is an ordinary command whose cover names an edition
([edition-meta-events.md](edition-meta-events.md) §8), in any mode; there
is no speculative RPC.

## 9. What a handler returns: Emit

Every command handler returns an `Emit`, in every client library
(decision 14.104); a fact handler returns a `FactEmit`, which carries
events and steps the same way and fails only with a `Bug`: a classified bug (code, args, retryable status) with no
refusal and no re-run, `Bug::from_error` or `.bug()` being the explicit
conversion from an ordinary error, a refusal passed through it demoted to
a bug whose cause is the refusal's key (decision 14.110). `Emit::of(events)` is a
list of events, applied in order; `.then(step)` optionally adds a
continuation, run on the state with those events folded in, which returns
an `Emit` of its own, and so on. A handler that needs no continuation
returns `Emit::of(events)` and nothing more.

All of it is one decision: a refusal or a bug from the handler or from any
step refuses or fails it all, and what is answered is every step's events,
in order, as one list. The wire stays that one list
(io.angzarr.component.v1.Accepted.events): a continuation is the
client library's, never the coordinator's, and the coordinator cannot tell
an answer built with steps from one built without.

A step, of an `Emit` or a `FactEmit`, must be idempotent on its own result: run again on the state its
own events produce, it emits nothing and continues nowhere. Each client
library gives a test helper that checks it.

There is no step cap, and no key for one. The accepted cost: a step that
always continues never terminates, so its decision never answers. That is
a handler bug, with no framework guard; the idempotence rule and its test
helper are the defence.

## 10. The distributed coordinator's RPCs

The per-RPC behaviour of CommandHandlerCoordinatorService. Each accepts
either provenance; who may call which RPC is
[distributed-transport.md](distributed-transport.md) §1.

Handle (DECISION). Process one command and answer the business's answer:

```text
  Accepted:  the persisted events, with delivery APPLIED. A command whose
             command_id the addressed stream already holds is not handed
             to business code again; the answer carries those events,
             re-read from the stream, with delivery DUPLICATE.
  Refused:   the typed refusal, and nothing is written.
  A status:  no business answer (§3): a malformed command, an expected
             sequence mismatch, a bug, the race re-run cap (§4), or
             infrastructure trouble.
```

HandleAsync (ASYNC). Validate the command, assign its ids (pipeline steps
1-2), enqueue it durably and return. The OK response says only that the
command was accepted for processing: no decision has been made, and
deduplication happens when it is processed, so there are no events and no
delivery outcome to report.

Asynchronous delivery is at least once; the command_id assigned before
enqueueing makes redelivery from the queue safe. A caller that may itself
retry the call should supply the command_id, as for Handle.

Validation happens before enqueueing: a malformed command
([pipeline.md](pipeline.md) §3) is answered here, never enqueued. Later
failures have no caller to answer: a retryable bug is retried up to its
cap, and any other failure is dead-lettered and alerted (§3); a refusal is
dead-lettered as its typed refusal (AngzarrDeadLetter's refusal arm;
decisions 14.47 and 14.101). A caller that needs the outcome uses Handle,
or follows the command's correlation_id (EventStreamService.Subscribe,
CorrelationFrom), subscribing before it sends the command, since a
subscription is sent nothing from before it opened
([queries-and-subscriptions.md](queries-and-subscriptions.md) §5).

HandleSync (SIMPLE). As Handle, and also waits for the projectors the
request names (each through its ProjectorCoordinatorService HandleSync) to
project the persisted events; their results come back in the accepted
arm's projections, one per named projector. A refused command waits for
nothing. A name listed twice is waited for once.

The events reach a named projector through the one delivery path
([event-receivers.md](event-receivers.md) §2; decision 14.188), never
beside it: from the projector's position, what it had not yet handled of
the stream handed first, in order, then the call's events, each handed
once. A projector whose position is already past them was handed them by
another delivery, or an earlier try of the same call: it is handed
nothing, and its Projection is answered with its next_sequence and no
projection. One that cannot be handed them now, its stream parked or
suspended, or itself halted, fails the call as one that failed does
(below), nothing handed; the command stands.

A synchronous call goes before the projector's waiting streams (decision
14.205). It takes the projector's next free instance, whatever other streams
wait for one, and its own stream is read from the projector's position and
caught up there and then, the call's events last. That does whatever was
waiting for the stream, so nothing of it is left in the line. Two bounds are
unchanged: a stream is in the projector's hands once at a time, so a step
already running on it finishes first, and no running step of another stream is
cut short. The cost: calls that never stop coming keep the waiting streams
waiting.

Record. Record one fact and answer its events and delivery, APPLIED or
DUPLICATE. Any status means the fact was not recorded: its sender
retries, and the coordinator logs the failure; nothing is dead-lettered
(decision 14.120).

RecordSync. As Record, and waits for the named projectors as HandleSync
does.

A named projector that fails after the decision committed fails a sync
call with a RETRYABLE status: UNAVAILABLE
ANGZARR_REASON_SYNC_PROJECTION_FAILED, naming the projector, its failure
the cause (decision 14.105). The decision stays committed; nothing is
undone. There is no partial answer: the call either answers every
projection or fails. The caller retries with the same id: the retry
deduplicates (delivery DUPLICATE), answers the same events, and waits on
the named projectors again.
