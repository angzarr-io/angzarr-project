# Command handling: modes, the pipeline's outcomes and status codes

**Status:** normative (decisions 14.37, 14.45 to 14.47, 14.51, 14.64, 14.104 to 14.107, 14.119 to 14.121, 14.124, 14.160, 14.163, 14.194, 14.195, 14.197, 14.220). The services are `io.angzarr.component.v1.CommandHandlerService` ([handler-contract.md](handler-contract.md)) and `io.angzarr.transport.distributed.v1.CommandHandlerCoordinatorService`; the pipeline is [pipeline.md](pipeline.md).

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
  HandleSync   SIMPLE    As Handle, and also waits for the handlers the
                         call names; the result or error of each comes
                         back with it.
  Record       DECISION  Record a fact; answers the persisted events.
  RecordSync   SIMPLE    As Record, and waits for the named handlers.
```

Every caller learns the outcome: there is no call that does not wait for it.

Each RPC has its one response, an OK answer whenever the business
answered (decision 14.124): Handle a CommandResult (accepted: the events
and the delivery, APPLIED or DUPLICATE; or refused: the typed refusal),
HandleSync a CommandSyncResult (the same, the accepted arm with a
result or an error for each named handler), Record an Accepted, RecordSync an AcceptedSync. The sync
forms take the input and the registered names of the handlers to wait
for, of any kind, a call-level choice (no handler carries a synchronous
mode). The list is required: an empty one is INVALID_ARGUMENT
ANGZARR_REASON_SYNC_NO_HANDLERS (a caller that waits for none calls
Handle or Record), and a named handler not subscribed to the input's
aggregate is INVALID_ARGUMENT ANGZARR_REASON_SYNC_HANDLER_NOT_SUBSCRIBED,
both before anything runs. A named handler that fails does not fail the
call: its error stands beside the others' results (BUS-CALL-002). A command
sent again under the same id is answered with the events it recorded,
delivery DUPLICATE. It waits for a named handler still to handle them; of one
that has, the answer says so, without its result (C-0811).

No call waits for a handler it does not name. A call returns with its own
events stored and, where a broker is attached, taken by the broker (BUS-DONE-001;
[cross-process-delivery.md](cross-process-delivery.md) §3); those handlers run after that, on their own time (decision 14.198), and a caller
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
client's command brings its caller's command_id, and is refused without one
([identity-and-streams.md](identity-and-streams.md) §6.1); a command built anew
under the same id is the same command. A fact's fact_id is always derived, so its resend is always deduplicated.

## 3. Status codes

A status means there is no business answer (decision 14.124): a refusal
is never a status. One set of statuses, used by every coordinator and by
every framework retry loop (event-handler outputs, projector retries). The
status alone decides an error's class, one of four (decision 14.37):
```text
  Fatal, the caller's: INVALID_ARGUMENT, FAILED_PRECONDITION, NOT_FOUND,
              ALREADY_EXISTS, OUT_OF_RANGE, PERMISSION_DENIED: a
              malformed request or one the runtime cannot serve as sent.
              Never retried. INVALID_ARGUMENT is the runtime's alone: it means
              the sender's malformed input, so an author's code never
              answers it (below).
  Immediate return: ABORTED, "re-read and re-decide", the
              coordinator's alone: ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH
              or ANGZARR_REASON_RETRY_CAP_EXHAUSTED. A handler never
              answers ABORTED: a handler that wants its caller to
              re-read and decide again refuses with a typed refusal
              its command declares. Returned at once to an outside
              caller, who re-reads and decides again. Only a client's
              command can meet the mismatch; the race cap follows §4.
  Bug, fatal: INTERNAL, UNKNOWN, DATA_LOSS (a handler bug is INTERNAL
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its own key the
              cause; an undeclared event, refusal or output is INTERNAL too,
              decision 14.146; a payload that does not decode is
              DATA_LOSS ANGZARR_REASON_PAYLOAD_UNDECODABLE, decision
              14.160).
              Never retried by the step that met it; alerted, and an
              event handler's dead-lettered, at once. An event that does not
              decode is a handler's failure like any other
              (BUS-STUCK-002).
  Bug, retryable: UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED
              (a handler's retryable bug picks one:
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its own key the
              cause), UNIMPLEMENTED and every other code. Retried, on by
              default, in a short burst with exponential backoff and
              jitter, up to a count of retries (the scale, the jitter
              factor and the count are configuration; a count of 0
              retries nothing). A client's message is not
              retried on its behalf (AGG-FAIL-001). An event handler's own
              step, and a command or fact it sent, are tried a few times,
              and then the event is dead-lettered (below). An event
              handler's event that has to wait for an upcaster or a target
              that is away has not failed, and leaves no dead letter
              (BUS-AWAY-001). Every
              retryable failure carries a key
              ([reason-keys.md](reason-keys.md) §7; decision 14.51), so
              whoever gives up when the retries are spent reports it: the dead
              letter's reason, or a caller's last answer.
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

**An event handler's command or fact whose target is away has its event
wait** (BUS-AWAY-001): the target's logic was not given the message, so
nothing has failed. The bus tries again until the target is back, however long that
takes, with alerts ([bus-interface.md](bus-interface.md) §2.2).

**One that its target was given and failed on has its event
dead-lettered.** The bus that carries it sends a message its destination has not
answered, or could not take for a cause that may pass, again under the same id,
a few times with short pauses; then the event that led to it goes on the DLQ,
with an alert (BUS-STUCK-002). The stream's next event, or
an operator, has it sent again, and so does a broker that brings the event again
([bus-interface.md](bus-interface.md) §2). The event that
caused it stays unhandled meanwhile ([policies.md](policies.md) §5).

```text
  Away, so the        the destination cannot be reached, is stopping
  event waits         (ANGZARR_REASON_COMPONENT_STOPPED), has too much to do
                      (ANGZARR_REASON_COMPONENT_BUSY), or cannot reach its
                      business logic (ANGZARR_REASON_HANDLER_UNAVAILABLE by its
                      cause, reason-keys.md §10.8), its store or its
                      upcaster; or it has recorded the message, and its
                      broker is away (ANGZARR_REASON_RECORDED_NOT_SENT): no
                      try is counted, and no dead letter is written.
  May pass, so it     the destination was given it, and crashed, ran out of
  is tried a few      time or answered another retryable status; a lost race
                      at the race re-run cap (§4); then a dead letter.
  The destination's   INTERNAL, UNKNOWN or DATA_LOSS under any key but
  bug                 the message's own badness below: not sent again,
                      but a dead letter at once (BUS-STUCK-002).
  An answer, final    applied or duplicate; refused (policies.md §3).
  The stream is over  FAILED_PRECONDITION ANGZARR_REASON_STREAM_PURGED,
                      checked before any expected sequence, or
                      ANGZARR_REASON_STREAM_ENDED: a fact is logged,
                      a compensation raises an alert too (policies.md
                      §4), and a command raises an alert that names it
                      and the stream. None is sent again nor
                      dead-lettered: the answer is final, the event
                      counts as handled, and the sender goes on.
  The sender's bug    malformed, of a type no handler takes, not
                      decodable, or any other status of the caller's
                      class: never sent again (below).
```

**A message that makes its target write more than its store takes**
(ANGZARR_REASON_WRITE_TOO_LARGE; [health.md](health.md) §5; decision 14.207)
meets a bug of the destination's like any other.

**What angzarr does not mend is operations' to act on.** angzarr heals
what it can: it tries a few times, and catches a stream up at its next event.
A bug, or a destination that stays unreachable, is an error, reported by an
alert, a dead letter, a log and the readiness
([bus-interface.md](bus-interface.md) §2.3). The systems and people who
watch those react, and may take steps angzarr does not (page someone,
restart or replace a service). Monitoring them is part of running
angzarr.

A command or fact its destination rejects because the message itself is bad, as
malformed (INVALID_ARGUMENT), as one no handler takes (INTERNAL
ANGZARR_REASON_UNKNOWN_COMMAND_TYPE or ANGZARR_REASON_NO_FACT_HANDLER, a fact
with no payload included) or as one whose payload does not decode (DATA_LOSS
ANGZARR_REASON_PAYLOAD_UNDECODABLE, decision 14.160), is not tried again: the
same bytes would fail the same way. The handler that sent it produced bad
output: its step fails as the handler's bug, and its trigger is
dead-lettered as rejected_events with the destination's reason (C-0992,
C-1167).

**One exception:** a fact that any aggregate may take
([component-options.md](component-options.md) §7), sent to an aggregate that does
not take it. An alert is raised, there is no dead letter, and the event counts as
handled (HANDLER-SEND-002, SCHED-FIRE-006).

Whose failure an output's is decides what its sender does. The sender's
own failures: a status of the caller's
class (INVALID_ARGUMENT, FAILED_PRECONDITION, NOT_FOUND, ALREADY_EXISTS,
OUT_OF_RANGE, PERMISSION_DENIED) but the three keys above, and
ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, ANGZARR_REASON_NO_FACT_HANDLER,
ANGZARR_REASON_PAYLOAD_UNDECODABLE and ANGZARR_REASON_NOT_ITS_STREAM.
Everything else is the destination's, as above.

None of these statuses reaches an event handler's HandleRefusal, which
receives refusals only.

The retryable statuses are not interchangeable: UNAVAILABLE means resend;
DEADLINE_EXCEEDED means resend only if the call is idempotent (an input is, by
its id); RESOURCE_EXHAUSTED means wait longer before resending; and ABORTED,
the coordinator's, means re-read and re-decide. An event handler's own step
that fails as a bug is dead-lettered, and the handler is given no later event of
that stream first (BUS-STUCK-001).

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
  - a command or fact an event handler sent has met a cause that may
    pass: it is sent again a few times, and then its event is
    dead-lettered (§3).
```

The cap is for an aggregate's own re-runs only.

There is no opt-out: the coordinator owns race re-runs (decision 14.84).
A STRICT command with an expected sequence is never re-run: a lost race goes
back to its caller, unless its own other copy won ([pipeline.md](pipeline.md)
§5).

## 5. The expected sequence

A client's expected sequence (Handling.expected_sequence) is judged by
the command's conflict mode before business code
([pipeline.md](pipeline.md) §5): a mismatch is ABORTED
ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH (args expected, actual), never a
refusal. An event handler's command carries none (decision 14.220).

## 6. Event handlers' outputs

An event handler's commands and facts go through these same RPCs, Handle
and Record, with produced provenance (decision 14.119); there is no
framework-only RPC. Who may claim `produced` is the deployment's to
enforce ([pipeline.md](pipeline.md) §1). The handler's coordinator sends
a command through Handle, since it needs the decision, a refusal
included, for HandleRefusal.

## 7. Integration aggregates

An aggregate that joins others takes commands and facts through these RPCs like
any aggregate, and sends nothing: policies feed it and follow it
([integration-aggregates.md](integration-aggregates.md)).

## 8. API sugar

Client libraries may expose a single handle(book, mode) call as API sugar
over the command RPCs; the mode still selects the RPC, and is never sent
on the wire.

## 9. What a handler returns

A command handler returns a list of events, applied in order, or a typed
refusal. A fact handler returns events, and fails only with a bug (decision
14.110). What is returned is one decision
(io.angzarr.component.v1.Accepted.events).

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

HandleSync (SIMPLE). As Handle, and also waits for the handlers the request
names, of any kind, to handle the persisted events. The accepted arm holds
one result or one error for each. A refused command waits for nothing. A name
listed twice is waited for once. What each kind answers (C-1534):

- a projector: only that it is done;
- a policy: the messages it decided to send;
- a reactor: whether it acted or found it already done, and the messages it
  decided to send.

Each message is answered with the events its target recorded, if they are known
(`SentMessage.recorded`), or with the refusal it gave (`SentMessage.refused`). The
list has no order. A handler with nothing to do answers an empty result: it has heard.

The wait does not leave the stream (C-1535). A message to another stream is
answered as decided; whether it arrives, or is refused there, the caller is
not told. A message back to the same stream is waited for: its events or its
refusal, and the named handlers of those events. Whoever asks
for an end may name handlers in the same way (C-1537).

The events reach a named handler through the one delivery path
([event-receivers.md](event-receivers.md) §2; decision 14.188), never
beside it: from the handler's position, what it had not yet handled of
the stream handed first, in order, then the call's events, each handed
once. A handler whose position is already past them was handed them by
another delivery: it is handed nothing, and what it answered for them then
is its result (C-1531). A command sent again finds a handler that handled the
events for an earlier call: the answer says that it had, without its result,
which is not kept. One that cannot be handed them now, suspended there or
away, is not waited for: its error is given at once, nothing handed (C-1458).

A synchronous call goes before the handler's waiting streams (decision
14.205). It takes the handler's next free instance, whatever other streams
wait for one, and its own stream is read from the handler's position and
caught up there and then, the call's events last. That does whatever was
waiting for the stream, so nothing of it is left in the line. Two bounds are
unchanged: a stream is in the handler's hands once at a time, so a step
already running on it finishes first, and no running step of another stream is
cut short. The cost: calls that never stop coming keep the waiting streams
waiting.

Record. Record one fact and answer its events and delivery, APPLIED or
DUPLICATE. Any status means that the fact is not known to be recorded, but for
ANGZARR_REASON_RECORDED_NOT_SENT, which says that it is and that its events are not with the
broker yet: its sender retries, and the coordinator logs the failure; nothing is dead-lettered
(decision 14.120).

RecordSync. As Record, and waits for the named handlers as HandleSync
does.

A named handler that fails, on an earlier event of the stream too, or takes too
long gives its error, beside
the results of the others, and what was recorded stands (BUS-CALL-002). The
caller waits one time for the whole call. That time also ends the wait on an
exchange with the same stream that is still going on; the exchange itself goes on
(C-1536), to its hop limit at the most (C-2314).
