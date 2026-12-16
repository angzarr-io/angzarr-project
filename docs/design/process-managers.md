# Process managers

**Status:** normative (decisions 14.118, 14.119, 14.122, 14.126, 14.132, 14.152, 14.163). The service is `io.angzarr.component.v1.ProcessManagerService` (`proto/io/angzarr/component/v1/process_manager.proto`).

A PROCESS MANAGER IS AN EVENT HANDLER WITH ITS OWN STATE AND ITS OWN
STREAM (decision 14.118). It handles events only, from one or more source
aggregates, and never takes a command or a fact. It answers its own events,
recorded on its own stream, and the commands and facts it sends. It is
described by ComponentService with kind PROCESS_MANAGER.

Use one only when a policy and queries are not enough:

- the workflow's state is not derivable from aggregates (the PM owns
  unique state);
- you need to query workflow status independently ("show all pending
  fulfillments");
- the workflow gathers what happened in SEVERAL aggregates;
- you must track the replies to the steps you start.

## 1. Inputs

A PM is handed one source stream's EventBook of one or more pages, upcast,
like every event handler: the events of that stream whose types it names
(its sources are derived from them, ProcessManagerDescriptor.input_aggregates).
Nothing is sent to a PM:

```text
  - a deadline is an event of an aggregate the scheduler fired a fact into;
  - an explicit start or a manual control is a command to an aggregate whose
    events the PM handles;
  - a refusal of a command the PM sent comes back to its refusal
    callback (§5).
```

## 2. Outputs

ProcessManagerService.React answers, for the book and the instance's
state:

```text
  - its own events, appended to the instance's stream, each one entry
    (ProcessManagerEvent) pairing the payload with its cause: the
    handed event that caused it, by its sequence (and part) in the book,
    as an Output carries its cause (decision 14.141);
  - the state with them folded in (filled by the client library);
  - the commands and facts it sends, each an Output (a root, a payload,
    and the event that caused it), as a policy's are.
```

Its outputs use the transactional outbox (decision 14.118): the
coordinator writes them, addressed and stamped, in the same write as the
PM's own events and the PM's position past the book, then sends them,
then clears them. After a crash the coordinator's start sends the
stored outputs left unsent, reading those entries alone (decision
14.166); it does not decide again. The coordinator stamps each output
as a policy's ([policies.md](policies.md) §2): the destination aggregate
named by its type's declaration, the trigger's edition, a derived id,
the trigger's correlation, and produced provenance (the cause, the PM's
name, the cause's depth + 1). A PM never attaches an expected sequence:
produced provenance has no Handling (decision 14.122). An output whose
type the PM's sends does not list is a bug, INTERNAL
ANGZARR_REASON_UNDECLARED_OUTPUT, and so is an event that is not one of
its own (the events it folds, its descriptor's events), INTERNAL
ANGZARR_REASON_UNDECLARED_EVENT (decision 14.146): nothing is appended,
nothing is sent, and the book is dead-lettered and alerted. An event or an output whose
cause is unset, or names a page the handed book does not hold, is a bug
too, INTERNAL ANGZARR_REASON_CAUSE_NOT_IN_BOOK (args component, stream
and sequence; decision 14.141), handled the same way: nothing appended,
nothing sent, the book dead-lettered and alerted, and the PM's position
following its failure setting, as for any malformed answer of an event
handler (§6). Conflict modes are an
aggregate's only; the generator refuses them on a PM.

Its events are ordinary stored events, published like an aggregate's.
Their cause is an event, never an input (the owner's ruling, 2026-12-10):
for each, the coordinator stamps EventMeta.causation's event arm,
EventCause, with produced provenance (the EventRef of the page the answer
names as its cause, the PM's name, that event's depth + 1), the
correlation and the edition being the trigger's
([identity-and-streams.md](identity-and-streams.md) §5.4). So one book of
several events gives each of the PM's events its own cause. An event
answered from the refusal callback (§5) is caused by the event that
caused the refused command, the one its book holds.

## 3. Stream

A PM instance's stream is (the PM's aggregate, an edition, a root): aggregate
is the one the PM owns (ProcessManagerDecl.aggregate), the edition is the
triggering event's, and the root is the triggering event's correlation_id,
unchanged: a correlation_id is always a 16-byte UUID and so a valid root
as it stands. Its events carry that correlation.

In a named edition the instance's stream must be forked there, as any
stream an event handler reaches ([edition-meta-events.md](edition-meta-events.md)
§2): the PM's step for a trigger in an edition its stream has no
EditionCreated in is refused FAILED_PRECONDITION
ANGZARR_REASON_EDITION_NOT_FORKED before business code runs, and nothing
is appended or sent. The stream may yet be forked, so the cause is
transient, as for a fact (decision 14.148): the step is retried with
backoff, holding the PM's position on the source stream, and at the
longer bound the trigger is dead-lettered as rejected_events with that
reason and alerted, and the position moves past it (decision 14.152).

## 4. Starting an instance

A PM instance exists once its stream holds an event (in the trigger's
edition, as read there). An event for a correlation with no instance
starts one only if the PM declares its type as STARTING
(ProcessManagerDecl.starting_types, event type names;
[component-options.md](component-options.md) §9; advertised to the
coordinator as ProcessManagerDescriptor.starting_types). It is then handed
over with an empty state. An event of another type for a correlation with
no instance is not handed over: the coordinator skips it, logs it at
debug under ANGZARR_REASON_PM_NO_INSTANCE, counts it per (PM, event type)
and moves the PM's position past it. It is never dead-lettered (the
owner's ruling Q2, 2026-12-09; Axon ignores, NServiceBus discards).
The coordinator decides, before the handler, by
the type the upcaster sidecar delivered, matching the fully-qualified name
its type URL ends in. An event for an instance that exists is handed over
whatever its type. A PM should declare as starting every event that can
arrive first: events from different aggregates arrive in no guaranteed
order.

## 5. Refusals

A destination that refuses a PM's command records nothing, and the
refusal comes back to the PM's refusal callback, ReactToRefusal, with a book
holding the event that caused the command, the command as it was sent,
and the refusal, as a policy's does ([policies.md](policies.md) §3): the
core RefusedCommand, its `instance` naming the PM's own stream, inside
ProcessManagerReactToRefusalRequest with the instance's history as loaded
and the time the refusal was accepted. It
answers as React does (ProcessManagerResponse): its own events, its state
and its outputs, written in one outbox write (the owner's ruling Q3,
2026-12-09). Its outputs' ids derive from the refused command's id, not
the trigger ([identity-and-streams.md](identity-and-streams.md) §3.3), so
an undo never shares an id with a React output of the same trigger. It
never writes a fact to its own stream.

There is no compensation or notification channel (the owner's ruling Q6,
2026-12-09). A PM's step completes when the step's destination records the
event that says so, which the PM handles and records as its own event. A
rollback starts from React (an event meaning the work cannot finish) or
from ReactToRefusal (a refusal of a command it sent), and its client library's
compensation tooling builds the answer: the PM's failed event, then one
undo per completed step, newest first, each a FACT output to the step's
destination, in the one outbox write, so an undo is never refused and
compensation cannot loop (decision 14.83). A step that completes after the
rollback is recorded and undone at once by the same tooling.

## 6. Failures

A PM whose handler fails is an event handler that fails, its status
classed as a projector's is ([projectors.md](projectors.md) §6;
[command-handling.md](command-handling.md) §3): a retryable status is retried up to its
cap (an instance stream not forked in the trigger's edition at the
longer, transient bound instead, §3); then, or at once for a fatal bug, the book is dead-lettered as
rejected_events, its reason the failure's key, and alerted, and nothing is
appended. A fact it sent that is not recorded is retried, holding its
position (decision 14.120), within the bound its cause sets, then
dead-lettered as rejected_fact, the position moving on (decisions 14.147
and 14.148); a fact to an ended edition is skipped, and a malformed fact
is its bug ([command-handling.md](command-handling.md) §3). A
ReactToRefusal that fails, or whose answer fails a check, dead-letters
the RefusedCommand it was handed as rejected_refusal, as a policy's does,
and is alerted; the history is not kept, and a redrive loads it afresh
(decision 14.151; [policies.md](policies.md) §4).

What its position does then is its failure setting's, the one every
event handler has (on_handler_failure; decision 14.163;
[bus-interface.md](bus-interface.md) §6): SKIP moves past the trigger;
PARK, the default, holds the trigger's stream until its letter is
replayed or deleted, its other streams flowing; HALT stops the whole PM
until every letter holding it is cleared; past the park bound PARK
halts. The setting governs only the PM's own failures. A trigger that
does not decode moves past under every setting. A command or fact it
sent that its destination fails as its own bug, keeps failing to the
cap, or loses at the race re-run cap is the destination's failure: the
PM reports UNDELIVERED for its letter and moves past, whatever its
setting ([policies.md](policies.md) §4). Its outputs go through the
outbox, so the setting holds only a failure found before the outbox
write ([policies.md](policies.md) §5).

## 7. Deduplication

Deduplication is the coordinator's job, never the handler's: a book
redelivered by the bus is dropped at or below the PM's position on the
source stream, and is never handed over again, so no output is sent
again. The outputs' derived ids are deduplicated at their destinations
like any input ([identity-and-streams.md](identity-and-streams.md) §7).
