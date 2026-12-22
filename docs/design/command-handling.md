# Command handling: modes, the pipeline's outcomes and status codes

**Status:** normative (decisions 14.37, 14.45 to 14.47, 14.51, 14.64, 14.104 to 14.107, 14.119 to 14.121, 14.124, 14.160, 14.163). The services are `io.angzarr.component.v1.CommandHandlerService` ([handler-contract.md](handler-contract.md)) and `io.angzarr.transport.distributed.v1.CommandHandlerCoordinatorService`; the pipeline is [pipeline.md](pipeline.md).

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

No mode waits for reactions. Event handlers always run asynchronously,
after the input's events are persisted; the commands and facts they send
are separate inputs with their own outcomes. Every mode publishes the
persisted events downstream: there is no mode that writes silently.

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
              handler's output carries no expected sequence, so only
              the race cap reaches it, and it follows §4.
  Bug, fatal: INTERNAL, UNKNOWN, DATA_LOSS (a handler bug is INTERNAL
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its own key the
              cause; an undeclared event, refusal or output is INTERNAL too,
              decision 14.146; a payload that does not decode is
              DATA_LOSS ANGZARR_REASON_PAYLOAD_UNDECODABLE, decision
              14.160).
              Never retried; alerted and dead-lettered at once. A
              payload that does not decode is never retried, and never
              held: under every failure setting (on_handler_failure's
              SKIP, PARK and HALT) and every retry policy, a cap or
              none, it is dead-lettered and the position moves past it
              (decision 14.163).
  Bug, retryable: UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED
              (a handler's retryable bug picks one:
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its own key the
              cause), UNIMPLEMENTED and every other code. Retried, on by
              default, with exponential backoff and jitter up to a cap
              (the scale, the jitter factor and the cap are
              configuration), then dead-lettered and alerted. Every
              retryable failure carries a key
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
client's to hold: the coordinator logs the failure and keeps nothing. A
fact an event handler sent is retried by that handler's coordinator,
holding the handler's position while it retries, but never for ever
(decisions 14.147 and 14.148): a well-formed fact that cannot be
recorded is retried within a bound set by its cause, then parked as a
dead letter, and the handler's position moves on.

```text
  Destination's bug   answered a fatal bug status (INTERNAL, UNKNOWN,
                      DATA_LOSS) under any key but the fact's own badness
                      below, such as ANGZARR_REASON_UNDECLARED_EVENT,
                      ANGZARR_REASON_FOLD_FAILED_EMITTED or
                      ANGZARR_REASON_UNHANDLED_HANDLER_ERROR. The SHORT
                      bound: the retry policy's cap (backoff and jitter,
                      as for a retryable bug above). source_component of
                      its dead letter is the destination aggregate, whose
                      bug it is.
  Transient cause     an unreachable destination (UNAVAILABLE,
                      DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED and the other
                      retryable statuses), a lost race at the race re-run
                      cap (§4), or a stream not forked in the edition
                      (ANGZARR_REASON_EDITION_NOT_FORKED). The LONGER
                      bound: delayed retries, the delay growing with
                      backoff and jitter up to a maximum delay (default
                      15 minutes), until the transient window has passed
                      (default 24 hours), as NServiceBus's
                      delayed retries follow its immediate ones. Nothing
                      in the destination needs a redeploy, so the fact
                      is given time for the outage to end or the stream
                      to be forked. source_component of its dead letter
                      is the sending handler.
  Purged root         answered FAILED_PRECONDITION
                      ANGZARR_REASON_STREAM_PURGED (decision 14.174),
                      checked before any expected sequence: logged and
                      skipped at once, neither retried nor
                      dead-lettered, since the root is spent. A client
                      is answered it whether its input carries an
                      expected sequence or not.
  Ended edition       answered FAILED_PRECONDITION
                      ANGZARR_REASON_EDITION_ENDED (the owner's ruling Q4,
                      2026-12-09): logged and skipped at once, neither
                      retried nor dead-lettered, since the edition is
                      over.
```

At its bound the fact is dead-lettered to angzarr.dlq.{the destination's
aggregate}: payload rejected_fact, the fact as sent, its fact_id and
provenance kept; reason the key as last answered; retry_count the retries
made. An alert is raised, and the handler's position moves past the
trigger: the trigger is not dead-lettered and the failure setting does not
apply, since the sender did nothing wrong. The fact is parked, not lost:
redriven ([dead-letters.md](dead-letters.md) §7), it is recorded, as any
fact is. An outage that ends within the bound costs only the delay: the
fact is recorded once, and nothing is dead-lettered.

The two bounds are the sending event handler's configuration in its
coordinator, beside its failure setting (on_handler_failure), never a wire field:
the short bound is the retry policy's (the scale, the jitter factor and
the cap above); the longer one is the fact retry window (the window's
length, default 24 hours, and the maximum delay between attempts,
default 15 minutes; decision 14.149). A transient window no longer than
the time the short bound takes is a configuration error, refused when
the coordinator starts.

A fact Record rejects because the fact itself is bad, as malformed
(INVALID_ARGUMENT), as one no handler takes (INTERNAL
ANGZARR_REASON_NO_FACT_HANDLER, a fact with no payload included) or as
one whose payload does not decode (DATA_LOSS
ANGZARR_REASON_PAYLOAD_UNDECODABLE, decision 14.160), is never
dead-lettered either, and never retried under the short bound. When an event handler sent it, the handler
produced bad output: its step fails as the handler's bug, and its trigger
is dead-lettered as rejected_events with the destination's reason and
alerted, as for any output its destination refuses as a bug (the owner's
ruling Q9, reframed; C-0978, C-1068, C-1076). The position then follows
the handler's failure setting (on_handler_failure), except for a fact
that does not decode: bad parsing always moves past, so its sender's
position moves past the trigger under every setting (decision 14.163;
C-1145).

Whose failure an output's is decides what its sender's position does
(decision 14.163). The sender's own failures, which follow its failure
setting: a status of the caller's class (INVALID_ARGUMENT,
FAILED_PRECONDITION, NOT_FOUND, ALREADY_EXISTS, OUT_OF_RANGE,
PERMISSION_DENIED), ANGZARR_REASON_UNKNOWN_COMMAND_TYPE,
ANGZARR_REASON_NO_FACT_HANDLER and ANGZARR_REASON_NOT_ITS_STREAM.
Everything else at the cap or fatal (the destination's own bug, a
retryable failure at the retry cap, the race re-run cap) is the
destination's: its letter is for the destination's operators, the sender
reports UNDELIVERED for it, and the sender's position moves past the
trigger whatever its setting, as for a fact parked at its bound.

None of these statuses reaches an event handler's ReactToRefusal, which
receives refusals only.

The retryable statuses are not interchangeable: UNAVAILABLE means resend;
DEADLINE_EXCEEDED means resend only if the call is idempotent (an input
is, by its id); RESOURCE_EXHAUSTED means wait longer before resending;
and ABORTED, the coordinator's, means re-read and re-decide. An event
handler's own step that reaches the cap, or fails as a fatal bug, is
dead-lettered, and the handler's failure setting (on_handler_failure:
SKIP, PARK by default, or HALT) says what its position does
([bus-interface.md](bus-interface.md) §6); an output its destination
fails on is the destination's, and moves the sender past (above).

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
  - a command no caller waits for (HandleAsync, or one an event handler
    sent) is dead-lettered and alerted, its reason this key; an event
    handler that sent it reports it UNDELIVERED, and its position moves
    past the trigger whatever its failure setting: the lost race is the
    destination's (§3; decision 14.163);
  - a fact an event handler sent is retried again by that handler's
    coordinator, a transient cause under the longer bound of §3, and
    dead-lettered when that bound is reached.
```

There is no opt-out: the coordinator owns race re-runs (decision 14.84).
A command WITH an expected sequence is never re-run: a lost race goes
back to its caller ([pipeline.md](pipeline.md) §5).

## 5. The expected sequence

A client's expected sequence (Handling.expected_sequence) is judged by
the command's conflict mode before business code
([pipeline.md](pipeline.md) §5): a mismatch is ABORTED
ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH (args expected, actual), never a
refusal.

## 6. Event handlers' outputs

An event handler's commands and facts go through these same RPCs, Handle
and Record, with produced provenance (decision 14.119); there is no
framework-only RPC. Who may claim `produced` is the deployment's to
enforce ([pipeline.md](pipeline.md) §1). The handler's coordinator sends
a command through Handle, since it needs the decision, a refusal
included, for ReactToRefusal.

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
CorrelationFrom; [queries-and-subscriptions.md](queries-and-subscriptions.md)
§5).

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
