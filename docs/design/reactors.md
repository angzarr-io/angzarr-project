# Reactors: effects outside angzarr, a verdict before each

**Status:** normative (decision 14.173, the owner's rulings of 2026-12-17 and 2026-12-18); its outputs' Covers stamped, decision 14.179; its outputs to its trigger's own stream, decision 14.184; several copies compete, one acts, §6; a reactor that must have one live copy, the host's to ensure, decision 14.190; its answer to an event of a stream deleted meanwhile still sent, decision 14.221. The service is `io.angzarr.component.v1.ReactorService` (`proto/io/angzarr/component/v1/reactor.proto`), its messages beside it; it answers `ReactorResponse`, its outputs a policy's `Output` (`policy.proto`). The declaration is `ReactorDecl` (`options.proto`), the descriptor `ReactorDescriptor` (`types.proto`).

A REACTOR POSES COMMANDS AND FACTS TO AGGREGATES; WHETHER ONE IS
ACCEPTED OR REFUSED IS THE AGGREGATE'S DECISION. A reactor holds as
little business logic as it can and is as near a translator as it can
be, but for one thing: it interacts with outside systems and their side
effects, so it is impure, by intent. The rule is HANDLER-ACT-001
(`reactor_delivery.feature`).
Everything below follows from that split: the effect is the reactor's, every decision on what it found is
an aggregate's.

A reactor is an event handler that may do I/O. It is woken by angzarr
events, delivered at least once, and runs an effect outside angzarr:
writing a file, starting a process, calling an outside service, reading a
projection. What the effect learns comes back only as commands and facts,
which its coordinator sends; a reactor never writes state directly.

Beside the other event handlers ([event-receivers.md](event-receivers.md)):

```text
  policy           the pure rule: one stream's events to commands and
                   facts; no I/O (policies.md)
  projector        folds events into outside output; sends nothing
                   (projectors.md)
  reactor          runs an effect, which may do I/O; sends commands and
                   facts
```

Aggregates and policies do no I/O; a projector writes its projection and nothing
else; a reactor may do any. "Event handler"
is the umbrella term for every kind events wake; "reactor" names this
kind alone.

An outside feed's records arriving as facts are an ingester's, not a
reactor's: a reactor is woken by angzarr events only
([ingesters.md](ingesters.md)).

## 1. Declaration and descriptor

A reactor is declared by a marker message, as a policy is
([component-options.md](component-options.md) §1 and §3):

```text
message OrderShippingReactor {
  option (io.angzarr.v1.component) = {
    component_name: "reactor-order-shipping" reactor: { idempotent: true } };
  message Follows { OrderPlaced order_placed = 1; }
  message Sends   { RecordShipmentBooked record_shipment_booked = 1; }
}
```

Its sources are derived from the events it follows, as every event
handler's ([component-options.md](component-options.md) §4). It declares:

```text
  Sends       the commands and facts it may send, of any aggregate; the
              coordinator stamps each output's aggregate from its type's
              declaration (§4)
  idempotent  every effect it runs tolerates running again (§3)
```

Its descriptor (ReactorDescriptor) carries both, with its input_aggregates
([component-descriptors.md](component-descriptors.md) §3).

## 2. Delivery

A reactor's coordinator is the event receiver's coordinator
([event-receivers.md](event-receivers.md)): its position store, one delivery
path, what a failure does, and the bus that
takes its messages ([policies.md](policies.md) §5), unchanged. The kind's step
(event-receivers.md §6.3) differs from a policy's in two things:

- **One effect per call.** As every event handler, a reactor is handed one
  event, the TRIGGER below, as a `ReactorTrigger`: the event whole and its key.
- **A verdict before every effect** (§3).

Delivery is at least once. Before the verdict the coordinator records a start,
where several copies may run (§6), and nothing else before the effect. The bus takes the outputs after the effect, and
then comes the step's one write (event-receivers.md §2, step 6): the position
past the trigger. A delete that the answer asked for was sent
last of its outputs (§4). A crash between the effect and that write
hands the trigger again, and the verdict
is asked again. What the interrupted step delivered is answered DUPLICATE when the verdict or
the effect answers it again; answers that differ the second time are §4's.

So a reactor that finds its effect done must answer everything the effect owed,
every message not yet delivered among them: what it leaves out is lost and nothing reports it. A message its destination has not taken is
sent again a few times without asking the reactor, for a verdict or an effect
(BUS-ORDER-002, C-1166). After a dead letter the event comes back whole, its
verdict first, and it is the SKIP that must bring the message (C-1709).

**An effect that is only slow** may run twice with no crash: a call that
outlasts the host's time limit is given up, and the retry may ask for a verdict
before the first effect shows outside. Behind a broker the retry first waits until the
start has run out (§6), which makes that rarer. Give the effect a shorter limit of its
own, and pass the key.

**The key.** `ReactorTrigger.key` is the trigger's stable key: UUIDv5
of the reaction-id name of the event
([identity-and-streams.md](identity-and-streams.md) §3.2) with no index
netstring, so the same for every delivery of the event, and never equal to an
output's id (a name with one netstring fewer). The effect may pass the key to the outside system as its idempotency key;
the verdict may look it up there.

**Meta-events.** Every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2; decision 14.174) is an
ordinary trigger: handed as any event, verdicted as any, its key derived
from its sequence. An effect for one (a record deleted outside for a
deleted stream) is the reactor's to run; one whose author wrote nothing for a
delete or an end fails on it as unimplemented (GEN-ANSWER-003).

## 3. The verdict

Before EVERY effect (React, HandleRefusal) the coordinator takes a
verdict on the trigger, handing it the trigger and its key exactly as
the effect would be handed them (`VerdictRequest`), and the verdict
answers one of two values:

```text
  DELIVER   run the effect: React (or HandleRefusal) is called with the
            trigger, and its outputs sent
  SKIP      the effect is already applied: it is not run; the event is
            handled, the outputs VerdictResponse carries are sent with their usual keys (§4)
```

The verdict is no business decision: it says whether the effect is
applied, nothing of whether what it found is to be accepted, which is the
destination aggregate's.

The author writes one verdict function for each event that the reactor follows,
`<event>_verdict`, and one for a refusal, `refused_verdict`. Each answers
`Deliver`, or `Skip` with the messages that are still owed. For a delete and an
end it is optional: unwritten, the answer is `Deliver`. The cost, accepted: after a
crash, what the reactor does on a delete or an end may be done twice.

There is no third value. "Cannot tell" is the author's choice: DELIVER
when the effect tolerates running again (an idempotency key passed to
the outside system), SKIP for at most once. Nothing is guessed silently:

- A verdict that FAILS (the outside system is unreachable, an error status) is
  the step's failure, as any (event-receivers.md §3).
- Outputs travel in VerdictResponse only with a SKIP. A verdict left unset
  (`REACTOR_VERDICT_UNSPECIFIED`), or a DELIVER with outputs, is the reactor's
  bug: INTERNAL
  ANGZARR_REASON_REACTOR_VERDICT_INVALID, no effect run, the trigger
  dead-lettered.
- SKIP's outputs are checked, addressed and stamped as React's (§4).

**The verdict is one step, whoever answers it.** The delivery path has
one verdict step and one path after it. Which answers the step is the
declaration's:

- **Declared idempotent** (ReactorDecl.idempotent). The coordinator
  answers the verdict itself, in place of ReactorService.Verdict: DELIVER,
  at once, with no call, no round trip and no latency. The reactor
  implements no verdict capability: no Verdict method, trait or
  interface. Every delivery runs the effect, a redelivery included.
- **Not declared idempotent** (the default). The coordinator calls
  ReactorService.Verdict, and the reactor's generated handler requires
  its verdict.

## 4. Outputs

What React and a SKIP verdict answer are `Output`s, as a
policy's ([policies.md](policies.md) §2), a `DeleteStreamRequest` among them ([bus-interface.md](bus-interface.md) §7.1;
decision 14.174), each a Cover naming its root and a payload in the arm its
type declares; the trigger is the cause of each. The coordinator addresses and stamps them as a policy's
(decision 14.179): over the Cover's, the aggregate its type's
declaration names (its Cover's, where this process has no declaration of
the type, a meta-event's among them; decision 14.187);
the cause's correlation, and produced provenance naming the
cause and the reactor. The id
is the reaction id: for React's outputs, and a SKIP verdict's on a
trigger, from the cause
([identity-and-streams.md](identity-and-streams.md) §3.2); for
a compensation, HandleRefusal's or the one that a SKIP verdict on a refusal
brings, from the refused command (§3.3; [policies.md](policies.md) §2). So a resend, a
redelivery's SKIP or a second DELIVER of an idempotent effect, sends the
same ids, which their destinations answer DUPLICATE.

A command is decided at its destination's head, whichever stream that is
([policies.md](policies.md) §2). A late copy of a refused one may be accepted
(policies.md §7).

**A SKIP's outputs are not a replay.** They are what the verdict finds when it
is asked, which may or may not be what the applied effect fed back. They are
the same where the effect's record is one the verdict reads back (a row of a
database the effect wrote); they differ where the outside system's answer has
changed since (a booking reassigned, a balance moved). The coordinator sends
them under their usual reaction ids all the same, so whatever was already
recorded dedupes: a message of a type to a stream, at a rank among those
already recorded, is answered DUPLICATE and the recorded one stands, whatever the SKIP carried
([identity-and-streams.md](identity-and-streams.md) §7.5), and any other
is a new input, decided as any. Nothing may
assume a SKIP resends the original outputs byte for byte.

The coordinator checks every answer as a policy's (policies.md §2), each
failed check the reactor's bug: an output its
sends does not list (ANGZARR_REASON_UNDECLARED_OUTPUT), a Cover lacking a
root (ANGZARR_REASON_POLICY_COMMAND_NO_ROOT), an output past the hop limit
(ANGZARR_REASON_HOP_COUNT_EXCEEDED).

**The trigger's own stream is a destination like any other** (decision
14.184): a reactor reports what happened outside, and the stream that asked is
the usual one to report to (a run's stop requested, then its exit). So every
output, React's and a SKIP verdict's, a command or a fact, may name it, as a policy's may. Nothing refuses a reactor's self-loop at
run time ([component-options.md](component-options.md) §10), but a chain that goes
on past the hop limit is stopped, as a policy's is ([policies.md](policies.md) §2):
the effect for the last event has run by then, and only its outputs are not sent. A reactor should not subscribe to
the types it reports to the same stream.

**A delete is no exception** (HANDLER-DELETE-002). It is sent last, as a
policy's ([policies.md](policies.md) §1). A reactor may have the stream that
triggered it deleted. The delete ([bus-interface.md](bus-interface.md) §7) is
then a trigger of the reactor's as any (§2). The reactor's request
comes after the rest of its answer, so a report sent beside it is not lost.
Any other output to the stream arriving later is refused, and a second delete
writes nothing. If the stream is deleted while the reactor is at work on an
event of it, the rest of the answer is still sent, and the delete that the
answer asked for is held back (C-1464; decision 14.221). The cost, accepted: a faulty reactor can destroy the stream
that woke it.

A fact it sends is always accepted; a command may be refused (§5). Use a
fact where the destination must record what the effect found, a command
only where it must be able to refuse: the decision is the destination's,
never the reactor's.

The coordinator stamps each output's aggregate from its type's
declaration, any aggregate its sends lists, as a policy's.

## 5. Refusals

A refusal of a command a reactor sent comes back to it as a policy's does
([policies.md](policies.md) §3 and §4), through ReactorService.HandleRefusal,
handed the refusal and its key (`ReactorRefusal`; the key is §3.3's refusal
form with no index netstring), the event that led to the command with it, or that this
event was deleted ([policies.md](policies.md) §3). It is an effect: the verdict is taken first, as
for React. The refusal is the aggregate's decision; the reactor's part is what
follows it outside (a refund for a refused booking, say), which is why the
callback may do I/O and is verdicted. It answers HandleRefusalResponse, a
policy's and a reactor's one answer: a compensation, one fact for the trigger's
stream or none. A SKIP
verdict on a refusal brings no more than that. Once the compensation is
recorded, the command is not sent again ([policies.md](policies.md) §5); an act
outside whose compensation was not recorded does not stop that, so the
callback's verdict must be able to find the act. The refusal is handled in the step that
sent the command, and one write saves
the lot, so a callback that fails there fails the event's step and its dead letter
is the event's ([policies.md](policies.md) §5; decision 14.204). A reactor none of whose
commands can be refused has no refusal callback.

## 6. What a reactor remembers

angzarr keeps a reactor's positions, dead letters and suspensions, and no state
for it. A reactor that has to remember something reports it as a fact, so that it is
recorded with the aggregate.

**Several copies compete** (BUS-ORDER-004;
[event-receivers.md](event-receivers.md) §4.1), **and one of them acts**
(HANDLER-ACT-002; rulings 640 and 641). Two copies handed the same trigger would both hear
from their verdicts that nothing was done yet, and both would act. angzarr cannot
take an effect back. So a copy records its START before it asks for the verdict. This is
the standard pattern of write-ahead intent with reconciliation: the start is the intent, and
the verdict reconciles it with the outside.

A start lies beside the reactor's position on that stream, in the same store. It holds
the event's sequence, a mark that tells this copy's try from every other, and until when it
holds, by the store's own clock. It is no message. It is no position either: a
stream that has only a start is still new to the reactor (event-receivers.md §1.1).

```text
  record   on condition that the position still stands before the event, and that no
           start holds there. A start for an event that the position has passed is void.
           Then the verdict is asked, always (§3), and the effect run.
  renew    on condition that it is still this copy's: whenever it would run out while
           the copy is still at work, a refusal and its effect (§5) and the messages
           included. That ends when a call is given up or breaks off. A copy that finds itself replaced drops its work.
  close    by the write that moves the position. Or on condition that it is still this
           copy's, by whatever else ends the work: a try that was answered with a failure,
           with its dead letter if there is one; logic that could not be reached; a message
           whose target is away, the effect being answered; a stream
           deleted meanwhile, when nothing else of the step is written; a stop.
  keep     where the effect gave no answer: its call was given up at its limit, cut off by a
           stop, or broke off. The effect may still be going on, so its start stays until it
           has run out, and no copy asks before that.
  replace  once it has run out, on condition that it is still the start that was
           read. Of two copies that try, one succeeds; the other finds a start that holds.
```

- **A copy that finds a start that holds** asks for no verdict and runs nothing. The
  broker is told "again later" at once, with the pause of any other return
  ([bus-interface.md](bus-interface.md) §2.2), not the time that the start still has, since the other copy is
  mostly done long before. It is no try, no failure and no alert. An operator's
  catch-up has no broker that brings the event again, so the operator is told that
  another copy is at work on the stream, and asks again.
- **An effect that gave no answer** is one failed try, as any (BUS-STUCK-002), but the next try,
  this copy's own too, waits until the start has run out: up to 70 seconds. The event is given back
  meanwhile, and the copy remembers in memory how many tries it has made `[proposed]`.
  After the last try the dead letter is written at once, and the start stays beside it. So a
  dead letter that is put back, or a new event of the stream, before the start has run out finds it: nothing
  is asked, no try is counted, and the dead letter stays as it is. The broker brings the stream's events again, and once
  the start has run out the verdict is asked, with nothing more for the operator to do.
  A verdict without an answer changed nothing outside, so its start is closed `[proposed]`.
- **How long a start holds**: the limits of the verdict and of the effect
  together, and 10 seconds for logic to stop when it is told to. With the 30 seconds that a call
  has by default that is 70 seconds. The copy that writes the start sets its end, so copies with
  other limits, as in a rolling release, need not agree. Where the platform has switched the limit
  off, it is 70 seconds too, and the renewal carries a long effect.
- **A copy does not begin the effect once its start has run out** by its own steady clock,
  counted from before it wrote the start.

A reactor that is declared idempotent records none. Nor does one that no broker
feeds in a program that is alone on its store: it has one copy ([event-receivers.md](event-receivers.md) §4.1). One that a broker feeds, or whose
store other copies may use ([bus-interface.md](bus-interface.md) §2.4), records it however the event came, by an operator's catch-up too.
Without a broker, the stream of a start that holds is left for a pause, which is no try and no alert. The cost: a small write before
the verdict, and after a copy's death its event waits until the start has run out, for a program that runs as one copy on a shared database too, since it cannot know that.

**When an effect may still run twice.** The key (§2) is for these:

- A copy that was held up, such as a machine that was paused, just after it looked at its
  clock, and goes on once another has replaced it.
- An effect that still goes on, outside or in another process, once its start has run out after its call was given up or
  broke off. The next verdict may then be asked too early to see it.
- A store that lost its last writes, as at a change to a replica that was behind, or whose
  clock was set forward. One whose clock was set back has the event wait longer by as much.

**One live copy, where it must be one, is the host's to ensure** (decision
14.190). A reactor that must have ONE live copy (it owns a process, a device, a
connection with one permitted holder) relies on its host: **the hosting
system MUST ensure that a second copy never starts while the first
lives**, by holding a lock of its own before it starts the reactor and
keeping it until the reactor has stopped. angzarr offers no declaration
and no lease for it. A start is none: it stands for one event, and says nothing
of a copy that is idle. Not a lease of angzarr's, because a lease can expire
under a copy that is only slow, which leaves two; the host sees the
process and the outside system, and can fence both. A reactor whose
effects tolerate running twice (an idempotency key passed outside, §2)
needs no such lock.

**Private caches.** A reactor may keep private
in-memory state (a cache, a connection's session). It is its own: never
declared, never snapshotted, never handed to another component, and
rebuildable. Rebuilding it NEVER re-runs I/O:
the coordinator hands a reactor only triggers its position has not
passed (event-receivers.md §4), so a restart, a rebuild of its cache or
a catch-up of another component hands it nothing it has handled. Only a
new or redelivered trigger runs an effect, and a redelivered one is
verdicted first.

## 7. Failures

A reactor's failures are an event handler's (event-receivers.md §3 and §5): its
Verdict's, its React's, its HandleRefusal's and its answer's checks, classed by
status. A message its destination has not taken is a policy's (policies.md §4
and §5).

**After a dead letter** the event is handed again as any: the verdict is asked first, and on DELIVER the
effect runs. A reactor declared idempotent runs its effect
again.

Aligns with: Spatie's and Cratis Chronicle's reactors (side effects, no
state of their own) and
Propulsion's reactor; Temporal's activity for the effect's role. Chronicle's reactors are re-run and must be
idempotent; Spatie's are never replayed. angzarr hands a reactor only
what it has not handled, and asks before every effect.
