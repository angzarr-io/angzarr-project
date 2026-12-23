# Reactors: effects outside angzarr, a verdict before each

**Status:** normative (decision 14.173, the owner's rulings of 2026-12-17 and 2026-12-18); what a call hands it, one event or a book, decision 14.174; its outputs' Covers stamped, decision 14.179; its kept state, declared, handed and returned with each call and stored as a snapshot beside its position, decision 14.181; its outputs to its trigger's own stream, decision 14.184; a SKIP's state, the check before a state is replaced, one live copy the host's to ensure, and the replay of its letters, decision 14.190; a purge erasing its unsent outputs and kept state, decision 14.191. The service is `io.angzarr.component.v1.ReactorService` (`proto/io/angzarr/component/v1/reactor.proto`), its messages beside it; it answers `ReactorResponse`, its outputs a policy's `Output` (`policy.proto`). The declaration is `ReactorDecl` (`options.proto`), the descriptor `ReactorDescriptor` (`types.proto`).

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
                   facts; no I/O (policies.md)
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
  state       its kept state message, if it keeps one: handed with each
              call and returned with each answer, one per source stream
              (§6; decision 14.181)
```

Its descriptor (ReactorDescriptor) copies all four, the state as a
StateDescriptor, with its input_aggregates
([component-descriptors.md](component-descriptors.md) §3).

## 2. Delivery

A reactor's coordinator is the event receiver's coordinator
([event-receivers.md](event-receivers.md)): its position store, park marks,
one delivery path, the failure setting, the retry policy, and the bus that
takes its messages ([policies.md](policies.md) §5), unchanged. The kind's step
(event-receivers.md §6.4) differs from a policy's in two things:

- **One effect per call, on what the call hands it.** As every event
  handler, a reactor is handed a book per call, one event or one or more
  as it declares (per_call; [event-receivers.md](event-receivers.md)
  §2.1; decision 14.174), as a `ReactorTrigger`: the book, each event
  whole (every part of it when an upcast split it), and each event's key.
  The TRIGGER below is that book; under one event, that event. A
  reactor that declares a state is handed its state for the book's
  stream with it (§6).
- **A verdict before every effect** (§3), one per event of the book.

Delivery is at least once. The coordinator writes nothing before the effect:
no "started" mark, no claim. The bus takes the outputs after the effect, and
then comes the step's one write (event-receivers.md §2, step 7): the position
past the trigger's last event, the kept state, and the outputs themselves
where a message outbox saves them. A crash between the effect and that write
hands the trigger's events again, perhaps grouped otherwise, and the verdict
is asked again. A reactor's kept state is in that write too (§6), so the
redelivery is handed the state as it was before the trigger. Sent directly,
what the interrupted step delivered is answered DUPLICATE when the verdict or
the effect answers it again; answers that differ the second time are §4's.

**Sent directly, the same follows from a message not taken**, with no crash:
the effect has run, nothing is written, and at every retry the verdict is
asked again. If it truthfully says SKIP and answers less than the applied
effect owed, the rest, outputs and state, is lost and nothing reports it. So a
reactor sending directly must answer from its verdict everything the applied
effect owed (§3), or its host composes a message outbox
([bus-interface.md](bus-interface.md) §5). One declared idempotent runs its
outside effect again at every retry, up to every 120 seconds, for as long as
the message waits.

**The keys.** `ReactorTrigger.keys` holds one stable key per event of the
book, in its order: UUIDv5 of the reaction-id name of that event
([identity-and-streams.md](identity-and-streams.md) §3.2) with no index
netstring, so the same for every delivery of the event, however it is grouped,
and never equal to an output's id (a name with one netstring fewer). The
effect may pass an event's key to the outside system as its idempotency key;
the verdict may look it up there.

**Meta-events.** Every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2; decision 14.174) is an
ordinary trigger: handed as any event, verdicted as any, its key derived
from its sequence. An effect for one (a record deleted outside for a
purge's tombstone) is the reactor's to run; one whose code names no arm
for it has the generator's, which runs nothing and answers nothing.

## 3. The verdict

Before EVERY effect (React, HandleRefusal) the coordinator takes a
verdict on the trigger, handing it the trigger and its keys exactly as
the effect would be handed them (`VerdictRequest`), and the verdict
answers one value per event of the book (`VerdictResponse.verdicts`; one
for a refusal). A value has two forms:

```text
  DELIVER   run the effect for the event: React (or HandleRefusal) is
            called with it, and its outputs sent
  SKIP      the effect for the event is already applied: it is not run;
            the event is handled, the outputs VerdictResponse carries
            for it are sent with their usual keys (§4), and the state it
            carries, if any, replaces the kept one (§6)
```

**A book's verdicts.** Any SKIPs come first, then any DELIVERs: a book's
effect is applied in stream order, so the events already applied are a
leading run. The coordinator sends the outputs carried for the skipped
events, hands React the delivered events as its book, with the state the
verdict returned where it returned one, and writes both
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

- A verdict that FAILS (the outside system is unreachable, an error status) is
  the step's failure, retried or handled under the reactor's failure setting,
  as any (event-receivers.md §3).
- Outputs travel in VerdictResponse only for skipped events, each caused
  by one. Verdicts not one per event, one left unset
  (`REACTOR_VERDICT_UNSPECIFIED`), a DELIVER before a SKIP, or an output
  caused by an event not skipped, is the reactor's bug: INTERNAL
  ANGZARR_REASON_REACTOR_VERDICT_INVALID, no effect run, the trigger
  dead-lettered under the failure setting.
- A state returned with nothing SKIPped is the same bug: a state is what
  a SKIP found, and React returns its own.
- SKIP's outputs are checked, addressed and stamped as React's (§4).

**A SKIP may return state** (`VerdictResponse.state`; decision 14.190).
Reactors deal with nondeterministic external systems: what a verdict finds
outside may be an error, or a change someone else made, that the reactor must
remember although it runs no effect (a booking moved to another carrier, a
charge already refunded). So a verdict that SKIPs may return the reactor's new
kept state beside its outputs. It is optional, unlike React's: left unset, the
kept state stays as it is, so a reactor that sends directly sets it wherever
the applied effect would have changed it, its write not having landed (§2).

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

What React, HandleRefusal and a SKIP verdict answer are `Output`s, as a
policy's ([policies.md](policies.md) §2), the purge meta-event among them ([bus-interface.md](bus-interface.md) §7.1;
decision 14.174), each a Cover naming its root, a payload in the
arm its type declares, and its cause (an event of the trigger, by its
sequence in the handed book; filled by the client library under one
event). The coordinator addresses and stamps them as a policy's
(decision 14.179): over the Cover's, the aggregate its type's
declaration names (its Cover's, where this process has no declaration of
the type, a meta-event's among them; decision 14.187) and the cause's
edition; the cause's correlation, and produced provenance naming the
cause and the reactor. The id
is the reaction id: for React's outputs, and a SKIP verdict's on a
trigger, (cause, reactor, index)
([identity-and-streams.md](identity-and-streams.md) §3.2); for
HandleRefusal's, and a SKIP verdict's on a refusal, (refused command,
reactor, index) (§3.3). So a resend, a
redelivery's SKIP or a second DELIVER of an idempotent effect, sends the
same ids, which their destinations answer DUPLICATE.

**An expected sequence** may be set beside a command (Output's
expected_sequence; [policies.md](policies.md) §2; decision 14.196), chiefly
one to the trigger's own stream, whose events the reactor is handed. A late
copy of a command that carries none may be accepted after it was refused
(policies.md §7).

**A SKIP's outputs are not a replay.** They are what the verdict finds when it
is asked, which may or may not be what the applied effect fed back. They are
the same where the effect's record is one the verdict reads back (a row of a
database the effect wrote); they differ where the outside system's answer has
changed since (a booking reassigned, a balance moved). The coordinator sends
them under their usual reaction ids all the same, so whatever was already
recorded dedupes: an output at an index already recorded is answered DUPLICATE
and the recorded one stands, whatever the SKIP carried
([identity-and-streams.md](identity-and-streams.md) §7.5), and an output at an
index nothing was recorded under is a new input, decided as any. Nothing may
assume a SKIP resends the original outputs byte for byte.

The coordinator checks every answer as a policy's (policies.md §2), each
failed check the reactor's bug under its failure setting: an output its
sends does not list (ANGZARR_REASON_UNDECLARED_OUTPUT), a cause not in
the handed book (ANGZARR_REASON_CAUSE_NOT_IN_BOOK), a Cover lacking a
root (ANGZARR_REASON_POLICY_COMMAND_NO_ROOT).

**The trigger's own stream is a destination like any other** (decision
14.184): a reactor reports what happened outside, and the stream that asked is
the usual one to report to (a run's stop requested, then its exit). So every
output, React's, HandleRefusal's and a SKIP verdict's, a command or a fact,
may name it; the check a policy's output to its trigger's stream fails
(policies.md §2) is not a reactor's. Nothing refuses a reactor's self-loop at
run time: the generator warns on a cycle of sends and subscriptions
([component-options.md](component-options.md) §10), and the causation depth
metric shows a runaway (decision 14.126). A reactor should not subscribe to
the types it reports to the same stream.

**The purge meta-event is no exception** (decision 14.184): a reactor may
purge the stream that triggered it, with no check of its own, as when a stream
asks to be erased and the reactor has cleaned up outside. The purge's own
rules then hold ([bus-interface.md](bus-interface.md) §7). The purge event is
a trigger of the reactor's as any (§2), but handed with no kept state, which
the purge erased, and a state returned for it is not kept. The purge waits for
nothing (decision 14.191): what the reactor had decided to send for the
stream's events and had not yet sent is erased. So a report that it cleaned
up, sent beside the purge request, may be lost; one sent in answer to the
purge event is not. Sent directly, a message is answered before the step ends,
so there is nothing unsent to erase; a step the purge overtakes writes
nothing. The root is spent from the purge's write, so any other output to the
stream arriving after it is refused, and a second purge writes nothing. The
cost, accepted: a faulty reactor can destroy the stream that woke it, with its
own kept state there.

A fact it sends is always accepted; a command may be refused (§5). Use a
fact where the destination must record what the effect found, a command
only where it must be able to refuse: the decision is the destination's,
never the reactor's.

The coordinator stamps each output's aggregate from its type's
declaration, any aggregate its sends lists, as a policy's and a process
manager's.

## 5. Refusals

A refusal of a command a reactor sent, or its target having moved past the
sequence the command expected, comes back to it as a policy's does
([policies.md](policies.md) §3 and §4), through ReactorService.HandleRefusal,
handed the refusal and its key (`ReactorRefusal`; the key is §3.3's refusal
form with no index netstring). It is an effect: the verdict is taken first, as
for React. The refusal is the aggregate's decision; the reactor's part is what
follows it outside (a refund for a refused booking, say), which is why the
callback may do I/O and is verdicted. It answers HandleRefusalResponse, a
policy's and a reactor's one answer: outputs and, for a reactor that declares
one, its state (§6). Sent directly, the refusal is handled in the step that
sent the command, handed the state that step has so far, and one write saves
the lot, so a callback that fails there fails the event's step and its letter
is the event's ([policies.md](policies.md) §5; decision 14.204); through a
message outbox it is a step of its own. A reactor that sends no command is
never called on it, and none is for a command replayed after its trigger's
stream was purged ([dlq-admin.md](dlq-admin.md) §4; decision 14.191).

## 6. Kept state, and private caches

**Kept state is declared** (decision 14.181). A reactor that keeps state
between calls names its state message in its declaration
(`ReactorDecl.state`, as an aggregate's `state`;
[component-options.md](component-options.md) §3), and its descriptor
carries it (`ReactorDescriptor.state`). One that names none keeps no
state of angzarr's.

- **State in, state out.** Every call hands the reactor its current state for
  the trigger's stream with the trigger: React's `ReactorTrigger.state`;
  HandleRefusal's `ReactorRefusal.state`, the state for the stream of the
  refusal's trigger (`RefusedCommand.trigger`); and the verdict's, which is
  handed the trigger or the refusal exactly as the effect would be (§3), so a
  redelivery's SKIP or DELIVER may be judged from recorded state. React and
  HandleRefusal return its new state with their outputs
  (`ReactorResponse.state`, `HandleRefusalResponse.state`), filled by the
  client library on every answer, as an aggregate's state is. There is no fold
  step and no event stream of its own: the state is what the last answer
  returned. Before its first answer on a stream it is handed none, and starts
  from its state message's default.
- **One state per source stream**, keyed by the reactor's name and the
  trigger's Cover, its edition included, beside its position on that
  stream: its first trigger on an edition's stream is handed none,
  whatever it keeps for the parent's. Concurrency across streams is unchanged: two streams' states
  are two keys, and one stream's state is never handed for another's
  trigger. Within a stream, a refusal is handled in its trigger's
  stream's turn, never at once with a delivery on that stream: each reads
  and replaces the same state.
- **Checked before it is replaced** (decision 14.190). The coordinator keeps a
  counter with each kept state, raised by every write that replaces it, and a
  step's write lands only if the state is still the version the step read;
  otherwise it lands nothing, and the step is done again from the start on the
  new state, its verdict first. This covers the write of a replay's answer,
  and of a refusal's where a message outbox sent the command, which move no
  position, so that no condition on the position guards them. The counter is
  the store's: it is on no message, and the reactor never sees it. No effect
  is undone by it (one live copy, below). A write so refused is answered by
  the store under a code of its own, never as a position that moved.
- **Written with the position.** The coordinator writes the returned state in
  the step's one write ([event-receivers.md](event-receivers.md) §2, step 7),
  with the reactor's position past the book and, where a message outbox saves
  its outputs, their entries; there HandleRefusal's state goes in the write
  that saves its outputs and clears the refused command's entry
  ([policies.md](policies.md) §5). So a crash leaves the state, the position
  and the outputs as one step left them, and a trigger handed again is handed
  the last state stored. That may be later than the trigger's first delivery:
  a refusal's answer or a replay's replaces the state and moves no position. A
  book whose every event the verdict SKIPs runs no effect, and its write moves
  the position with the state the verdict returned, or, returning none, with
  the kept one unchanged (§3).
- **Stored as a Snapshot, apart from the aggregates' and process managers'
  snapshots** ([snapshots.md](snapshots.md) §6): one per (reactor, source
  stream), its sequence the last event of the stream the reactor handled and
  its rules version the answer's; where it is kept is the storage engine's,
  provided it commits with the position and the step's saved messages. It is
  held, if at all, in the state cache in snapshot form
  ([pipeline.md](pipeline.md) §4).
- **Handed whatever rules version wrote it.** The rules-version check of
  a snapshot ([snapshots.md](snapshots.md) §3) does not apply: it
  discards state so that it is refolded, and nothing refolds this. The
  state is upcast as stored ([upcasting.md](upcasting.md) §3.1). If its
  type then is not the declared one, or it does not decode, the reactor
  has failed, INTERNAL ANGZARR_REASON_REACTOR_STATE_UNREADABLE: no effect
  is run, and the trigger follows its failure setting. It is never handed
  as no state. So a reactor must read the state its older releases wrote,
  or ship an upcaster for it.
- **Its answer's state is checked** as an aggregate's, a SKIP verdict's
  included: of a type other
  than the registered one, the reactor's bug
  `ANGZARR_REASON_STATE_TYPE_MISMATCH`, under its failure setting, nothing
  written. An answer of React or HandleRefusal with its state unset, from
  a reactor that declares one, is its bug too, INTERNAL
  ANGZARR_REASON_REACTOR_STATE_UNSET: the whole answer is refused,
  nothing is sent or stored, the state it was handed stands, and the
  trigger follows the failure setting. A reactor clears its state by
  returning an empty state message. The client library fills the state in
  on every answer, so only a hand-written reactor meets this. A state
  answered by a reactor that declares none is not checked, and is neither
  written nor cached (decision 14.170;
  [component-descriptors.md](component-descriptors.md) §4).
- **A purge takes it.** A purge erases every reactor's kept state for the
  stream; one kept in a store the purge's write does not reach is erased when
  the purge event reaches the reactor's coordinator
  ([bus-interface.md](bus-interface.md) §7).
- **A reset or a purge deletes the state and its counter** (decision 14.201):
  nothing is left behind, and the count starts again. The cost, accepted: a
  writer that read the state before the reset or the purge and writes long
  after it can find the new count equal to the one it read, by chance, and
  overwrite in silence; after a purge that can put back state made from erased
  events. It takes a step slow enough to outlive both the reset and as many
  new writes as the state had. Everywhere else a stale write is refused.

**One live copy is the host's to ensure** (decision 14.190). The check on
the state protects the state, NOT the outside effect. Two live copies of
one reactor, handed the same trigger, both take their verdict and both
run the effect before either writes; one write is then refused, its state
and outputs lost to the other's, but both effects have happened. angzarr
cannot take an effect back, and does not know that a second copy lives.

So a reactor that must have ONE live copy (it owns a process, a device, a
connection with one permitted holder) relies on its host: **the hosting
system MUST ensure that a second copy never starts while the first
lives**, by holding a lock of its own before it starts the reactor and
keeping it until the reactor has stopped. angzarr offers no declaration
and no lease for it. Not a lease of angzarr's, because a lease can expire
under a copy that is only slow, which leaves two; the host sees the
process and the outside system, and can fence both. A reactor whose
effects tolerate running twice (an idempotency key passed outside, §2)
needs no such lock.

**Private caches.** Beside its kept state, a reactor may keep private
in-memory state (a cache, a connection's session). It is its own: never
declared, never snapshotted, never handed to another component, and
rebuildable. Rebuilding it NEVER re-runs I/O:
the coordinator hands a reactor only triggers its position has not
passed (event-receivers.md §4), so a restart, a rebuild of its state or
a catch-up of another component hands it nothing it has handled. Only a
new or redelivered trigger runs an effect, and a redelivered one is
verdicted first. A catch-up from the start (`CatchUpRequest.from_start`)
is refused for a reactor, as for every receiver but a projector that
keeps its own position ([readiness-admin.md](readiness-admin.md) §6).

## 7. Failures

A reactor's failures are an event handler's (event-receivers.md §3;
[bus-interface.md](bus-interface.md) §6): its Verdict's, its React's, its
HandleRefusal's and its answer's checks, classed by status, retried under its
retry policy, for as long as the host lets it, and then handled by
on_handler_failure: PARK, the default, parks the trigger's stream; HALT stops
the reactor. A trigger that does not decode is such a failure too (decision
14.197). A message its destination has not taken is sent again, as a policy's
(policies.md §4 and §5); that waits holding the event, sent directly, so the
effect is verdicted again before each new attempt, and what its verdict does
not answer again is lost (§2).

**Its letters can be replayed** (decision 14.190), a refusal's included,
by [event-receivers.md](event-receivers.md) §4 and §4.1. One whose event
is below its position is resequenced: the verdict is asked first, as
before every effect, and on DELIVER the effect runs, handed the kept state
as it is NOW, never as it was when the letter was written. The state it
returns is stored, its outputs are sent under their usual ids, and the
position is unchanged. The replay carries the resequenced warning, as any
handler's does. A reactor declared idempotent runs its effect on every
replay.

Aligns with: Spatie's and Cratis Chronicle's reactors (side effects, no
state of their own; a reactor here keeps state only by declaring it) and
Propulsion's reactor; Temporal's activity for the effect's role. Chronicle's reactors are re-run and must be
idempotent; Spatie's are never replayed. angzarr hands a reactor only
what it has not handled, and asks before every effect.
