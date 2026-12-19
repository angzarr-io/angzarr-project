# Reactors: effects outside angzarr, a verdict before each

**Status:** normative (decision 14.173, the owner's rulings of 2026-12-17 and 2026-12-18); what a call hands it, one event or a book, decision 14.174; its outputs' Covers stamped, decision 14.179. The service is `io.angzarr.component.v1.ReactorService` (`proto/io/angzarr/component/v1/reactor.proto`), its messages beside it; it answers `ReactResponse` and `Output`, a policy's (`policy.proto`). The declaration is `ReactorDecl` (`options.proto`), the descriptor `ReactorDescriptor` (`types.proto`).

A REACTOR POSES COMMANDS AND FACTS TO AGGREGATES; WHETHER ONE IS
ACCEPTED OR REFUSED IS THE AGGREGATE'S DECISION. A reactor holds as
little business logic as it can and is as near a translator as it can
be, but for one thing: it interacts with outside systems and their side
effects, so it is impure, by intent. Everything below follows from that
split: the effect is the reactor's, every decision on what it found is
an aggregate's.

A reactor is an event handler that may do I/O. It is woken by angzarr
events, delivered at least once, and runs an effect outside angzarr:
writing a file, starting a process, calling an outside service, reading a
projection. What the effect learns comes back only as commands and facts,
which its coordinator sends; a reactor never writes state directly.

Beside the other event handlers ([event-receivers.md](event-receivers.md)):

```text
  policy           the pure rule: one stream's events to commands and
                   facts for one aggregate; no I/O (policies.md)
  process manager  keeps event-sourced state on its own stream; no I/O
                   (process-managers.md)
  projector        folds events into outside output; sends nothing
                   (projectors.md)
  reactor          runs an effect, which may do I/O; sends commands and
                   facts
```

Aggregates, policies and projectors may not do I/O (an aggregate may
read an outside system, never write it); a reactor may. "Event handler"
is the umbrella term for every kind events wake; "reactor" names this
kind alone.

An outside feed's records arriving as facts are an ingester's, not a
reactor's: a reactor is woken by angzarr events only
([ingesters.md](ingesters.md)).

## 1. Declaration and descriptor

A reactor is declared on an empty marker message, as a policy is
([component-options.md](component-options.md) §1 and §3):

```text
  option (io.angzarr.v1.component) = {
    component_name: "reactor-order-shipping"
    reactor: { sends: "examples.v1.ShipmentBooked" idempotent: true
               per_call: CALL_SHAPE_EVENT } };
```

Its sources are derived from the events it names, as every event
handler's ([component-options.md](component-options.md) §4). It declares:

```text
  sends       the commands and facts it may send, of any aggregate; the
              coordinator stamps each output's aggregate from its type's
              declaration (§4)
  idempotent  every effect it runs tolerates running again (§3)
  per_call    what a call hands it, one event (the default) or a book
              (component-options.md §16; decision 14.174)
```

Its descriptor (ReactorDescriptor) copies all three, with its input_aggregates
([component-descriptors.md](component-descriptors.md) §3).

## 2. Delivery

A reactor's coordinator is the event receiver's coordinator
([event-receivers.md](event-receivers.md)): its position store, park
marks, one delivery path, the failure setting, the retry policy, and the
transient outbox ([policies.md](policies.md) §5), unchanged. The kind's
step (event-receivers.md §6.4) differs from a policy's in two things:

- **One effect per call, on what the call hands it.** As every event
  handler, a reactor is handed a book per call, one event or one or more
  as it declares (per_call; [event-receivers.md](event-receivers.md)
  §2.1; decision 14.174), as a `ReactorTrigger`: the book, each event
  whole (every part of it when an upcast split it), and each event's key.
  The TRIGGER below is that book; under one event, that event.
- **A verdict before every effect** (§3), one per event of the book.

Delivery is at least once. The coordinator writes nothing before the
effect: no "started" mark, no claim. The one write is the step's write
after it (event-receivers.md §2, step 7): the outputs, into the outbox,
with the position past the trigger's last event. A crash between the
effect and that write hands the trigger's events again, perhaps grouped
otherwise, and the verdict is asked again.

**The keys.** `ReactorTrigger.keys` holds one stable key per event of
the book, in its order: UUIDv5 of the reaction-id name of that event
([identity-and-streams.md](identity-and-streams.md) §3.2) with no index
netstring, so the same for every delivery of the event, however it is
grouped, and never equal to an output's id (a name with one netstring
fewer). The effect may pass an event's key to the outside system as its
idempotency key; the verdict may look it up there.

**Meta-events.** Every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2; decision 14.174) is an
ordinary trigger: handed as any event, verdicted as any, its key derived
from its sequence. An effect for one (a record deleted outside for a
purge's tombstone) is the reactor's to run; one whose code names no arm
for it has the generator's, which runs nothing and answers nothing.

## 3. The verdict

Before EVERY effect (React, ReactToRefusal) the coordinator takes a
verdict on the trigger, handing it the trigger and its keys exactly as
the effect would be handed them (`VerdictRequest`), and the verdict
answers one value per event of the book (`VerdictResponse.verdicts`; one
for a refusal). A value has two forms:

```text
  DELIVER   run the effect for the event: React (or ReactToRefusal) is
            called with it, and its outputs sent
  SKIP      the effect for the event is already applied: it is not run;
            the event is handled, and the outputs VerdictResponse carries
            for it are sent with their usual keys (§4)
```

**A book's verdicts.** Any SKIPs come first, then any DELIVERs: a book's
effect is applied in stream order, so the events already applied are a
leading run. The coordinator sends the outputs carried for the skipped
events, hands React the delivered events as its book, and writes both
answers' outputs with the position past the book in the one write. So a
crash part-way through a book's effect resumes where the outside system
says it stopped. All SKIP runs no effect; all DELIVER runs it on the
whole book.

The verdict is no business decision: it says whether the effect is
applied, nothing of whether what it found is to be accepted, which is the
destination aggregate's.

There is no third value. "Cannot tell" is the author's choice: DELIVER
when the effect tolerates running again (an idempotency key passed to
the outside system), SKIP for at most once. Nothing is guessed silently:

- A verdict that FAILS (the outside system is unreachable, an error
  status) is the step's failure, retried and then handled under the
  reactor's failure setting, as any (event-receivers.md §3).
- Outputs travel in VerdictResponse only for skipped events, each caused
  by one. Verdicts not one per event, one left unset
  (`REACTOR_VERDICT_UNSPECIFIED`), a DELIVER before a SKIP, or an output
  caused by an event not skipped, is the reactor's bug: INTERNAL
  ANGZARR_REASON_REACTOR_VERDICT_INVALID, no effect run, the trigger
  dead-lettered under the failure setting.
- SKIP's outputs are checked, addressed and stamped as React's (§4).

**The verdict is one step, whoever answers it.** The delivery path has
one verdict step and one path after it. Which answers the step is the
declaration's:

- **Declared idempotent** (ReactorDecl.idempotent). The coordinator
  answers the verdict itself, in place of ReactorService.Verdict: DELIVER
  for every event, at once, with no call, no round trip and no latency. The reactor
  implements no verdict capability: no Verdict method, trait or
  interface. Every delivery runs the effect, a redelivery included.
- **Not declared idempotent** (the default). The coordinator calls
  ReactorService.Verdict, and the reactor's generated handler requires
  its verdict.

## 4. Outputs

What React, ReactToRefusal and a SKIP verdict answer are `Output`s, as a
policy's ([policies.md](policies.md) §2), the purge meta-event sent to
another stream among them ([bus-interface.md](bus-interface.md) §7.1;
decision 14.174), each a Cover naming its root, a payload in the
arm its type declares, and its cause (an event of the trigger, by its
sequence in the handed book; filled by the client library under one
event). The coordinator addresses and stamps them as a policy's
(decision 14.179): over the Cover's, the aggregate its type's
declaration names (a meta-event payload's, its Cover's) and the cause's
edition; the cause's correlation, and produced provenance naming the
cause and the reactor. The id
is the reaction id: for React's outputs, and a SKIP verdict's on a
trigger, (cause, reactor, index)
([identity-and-streams.md](identity-and-streams.md) §3.2); for
ReactToRefusal's, and a SKIP verdict's on a refusal, (refused command,
reactor, index) (§3.3). So a resend, a
redelivery's SKIP or a second DELIVER of an idempotent effect, sends the
same ids, which their destinations answer DUPLICATE.

**A SKIP's outputs are not a replay.** They are what the verdict finds
when it is asked, which may or may not be what the applied effect fed
back. They are the same where the effect's record is one the verdict
reads back (a row of a database the effect wrote); they differ where the
outside system's answer has changed since (a booking reassigned, a
balance moved). The coordinator sends them under their usual reaction
ids all the same, so whatever was already recorded dedupes: an output at
an index already recorded is answered DUPLICATE and the recorded one
stands, whatever the SKIP carried
([identity-and-streams.md](identity-and-streams.md) §7.5), and an output
at an index nothing was recorded under is a new input, decided as any.
Nothing may assume a SKIP resends the original outputs byte for byte.

The coordinator checks every answer as a policy's (policies.md §2), each
failed check the reactor's bug under its failure setting: an output its
sends does not list (ANGZARR_REASON_UNDECLARED_OUTPUT), a cause not in
the handed book (ANGZARR_REASON_CAUSE_NOT_IN_BOOK), a Cover lacking a
root (ANGZARR_REASON_POLICY_COMMAND_NO_ROOT), an output to the
trigger's own stream (ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER).

A fact it sends is always accepted; a command may be refused (§5). Use a
fact where the destination must record what the effect found, a command
only where it must be able to refuse: the decision is the destination's,
never the reactor's.

The coordinator stamps each output's aggregate from its type's
declaration, any aggregate its sends lists, as a process manager's: a
reactor has no output_aggregate.

## 5. Refusals

A refusal of a command a reactor sent comes back to it as a policy's
does ([policies.md](policies.md) §3 and §4), through
ReactorService.ReactToRefusal, handed the refusal and its key
(`ReactorRefusal`; the key is §3.3's refusal form with no index
netstring). It is an effect: the verdict is taken first, as for React.
The refusal is the aggregate's decision; the reactor's part is what
follows it outside (a refund for a refused booking, say), which is why
the callback may do I/O and is verdicted.
A reactor that sends no command that can refuse is never called on it.

## 6. Private state

A reactor may keep private in-memory state (a cache, a connection's
session). It is its own: never declared, never snapshotted, never handed
to another component, and rebuildable. Rebuilding it NEVER re-runs I/O:
the coordinator hands a reactor only triggers its position has not
passed (event-receivers.md §4), so a restart, a rebuild of its state or
a catch-up of another component hands it nothing it has handled. Only a
new or redelivered trigger runs an effect, and a redelivered one is
verdicted first. A catch-up from the start (`CatchUpRequest.from_start`)
is refused for a reactor, as for every receiver but a projector that
keeps its own position ([readiness-admin.md](readiness-admin.md) §6).

## 7. Failures

A reactor's failures are an event handler's (event-receivers.md §3;
[bus-interface.md](bus-interface.md) §6): its Verdict's, its React's,
its ReactToRefusal's and its answer's checks, classed by status,
retried under its retry policy and then handled by on_handler_failure:
SKIP letters the trigger and moves past; PARK, the default, parks the
trigger's stream; HALT stops the reactor. A trigger that does not decode
moves past under every setting. A destination's failure moves it past
whatever its setting, as for a policy (policies.md §4).

Aligns with: Spatie's and Cratis Chronicle's reactors (side effects, no
state of their own) and Propulsion's reactor; Temporal's activity for
the effect's role. Chronicle's reactors are re-run and must be
idempotent; Spatie's are never replayed. angzarr hands a reactor only
what it has not handled, and asks before every effect.
