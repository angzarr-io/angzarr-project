# Policies: translation, refusals and sending

**Status:** normative (decisions 14.31, 14.42, 14.69, 14.71, 14.76, 14.89, 14.118, 14.119, 14.120, 14.126, 14.140, 14.141, 14.163, 14.168, 14.174, 14.179, 14.180, 14.187, 14.191, 14.194, 14.195, 14.196, 14.197, 14.217, 14.220, 14.221). The service is `io.angzarr.component.v1.PolicyService` (`proto/io/angzarr/component/v1/policy.proto`, its messages beside it).

Policies: stateless translation from source events to the commands and
facts their destination declares. The rules are HANDLER-SEND-001 to -003
(`policy_addressing.feature`), and HANDLER-REFUSED-001 and -002
(`policy_refusal.feature`). What follows is every runtime's (decision 14.64).

A policy translates events of its source aggregate into commands and facts
for aggregates. Its source is derived from the events it
names (PolicyDescriptor.input_aggregates;
[component-options.md](component-options.md) §4), all of one aggregate.
What it may
send is declared (its sends, decision 14.126): commands and facts of any
aggregate, a compensation back to its source among them (§3). It
declares no destination: each output's aggregate is its type's, stamped
by the coordinator (§2; decisions 14.179 and 14.180).

**Guidance, not enforced** (the owner's ruling, decision 14.180): a
policy should be single-target, with one policy per target type. Nothing
checks it.

A destination is an aggregate. It may be the policy's own source aggregate,
the stream it answers included (C-0656). A policy keeps no state. Work
that needs several aggregates, and a memory of how far it has come, has an
aggregate of its own, which policies feed and policies follow
([integration-aggregates.md](integration-aggregates.md)).

## 1. One event at a time

The policy's coordinator hands React the events of one delivery, upcast, one after another:
those of its source stream that the policy missed, then the one that came, each
of a type the policy names or on the meta-event list
([event-receivers.md](event-receivers.md) §2.2). The policy answers each before it is sent the
next, and that event is the cause of every output of the answer. The
position passes it, and the next is sent, only when each output has been answered (§5). The rules
of such a call: [handler-contract.md](handler-contract.md) §9.1.

**Meta-events.** A policy is handed every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2) as any event. A policy
that must tell its destination of one (a delete, say) answers
it with a command or a fact, like any event, under its correlation: for a
delete, its request's (decision 14.174 Q-H). If it declares that it sends
deletes it may also answer an event with a `DeleteStreamRequest`, for any stream,
the one it answers included ([bus-interface.md](bus-interface.md) §7.1;
HANDLER-DELETE-002). The delete goes last, when every other
message of the answer has been answered, and is sent as directly as they are
(C-1437). A policy whose author wrote nothing for a delete or an end fails on it
as unimplemented, until it is written (GEN-ANSWER-003).

## 2. What a policy sends

A policy sends what its destination declares (decision 14.69) and what
its own sends lists (decision 14.126): for a type the destination declares
a command, a CommandBook through the destination's Handle, which may
refuse it (§3); for one it declares a fact (its (fact) option,
options.proto; decision 14.91), a ReferenceBook through Record, which
records it and never refuses. The kind (Output's command or fact arm) is
the declaration's, which the policy's generated code reads; business code
never picks it.

An Output carries a Cover, a payload and its cause, and nothing else. Of
its Cover, the root alone is business code's; the coordinator stamps the
aggregate, replacing whatever the policy set, and addresses and stamps every output alike (decision 14.179;
[authority.md](authority.md) §2):

```text
  - aggregate: the coordinator stamps the one its type's declaration
    names, any aggregate whose types its sends lists. Where this
    process has no declaration of the type, the Cover's aggregate is
    used, and the coordinator that receives the output accepts or
    refuses it (decision 14.187): a meta-event's type, which belongs to
    no aggregate (a delete's, bus-interface.md §7.1), and a type
    of an aggregate another process holds. A Cover naming no aggregate
    there is a destination it cannot route (§6's check, below);
  - root: the Cover's, business code's;
  - id: command_id or fact_id derived from the cause, the policy, the
    destination stream, the message's type, and its rank among the
    answer's messages of that type to that stream (C-1364)
    ([identity-and-streams.md](identity-and-streams.md) §3.2);
  - correlation_id: the trigger's;
  - provenance: produced, naming the cause's EventRef, the policy's
    registered name, and the cause's depth + 1;
  - no Handling, which is a client's: the destination decides a policy's or
    a reactor's command at the head it loaded (decision 14.220).
```


So a type its destination turns from a command into a fact keeps its id,
and a re-run across the change is answered DUPLICATE.

```text
  - A fact is never refused by business code. A command or fact that is
    not answered, or that its destination could not take for a cause that
    may pass (a crash, or a lost race), is sent again
    under its own id a few times, and then its event is dead-lettered; one
    whose destination is away, its logic not given it, has the event wait
    until it is back (BUS-AWAY-001); one
    that meets a bug of its destination has it dead-lettered at once
    (BUS-STUCK-002). One to a stream that is over, answered
    ANGZARR_REASON_STREAM_ENDED or ANGZARR_REASON_STREAM_DELETED, has it
    dead-lettered at once too, a command as a fact, but holds nothing up: the
    policy moves on to the stream's next event (BUS-STUCK-008). It is not
    told: that is no refusal. One
    rejected as
    malformed, as one no handler takes, or as one its destination cannot
    decode is the policy's bug (§4).
  - A command or fact of a type the destination does not declare (a type
    sent to the aggregate its Cover names, that aggregate not taking it; a fact
    of a command type, a command of a fact type: deployed versions skewed)
    is a bug, answered INTERNAL by the destination's router
    (ANGZARR_REASON_NO_FACT_HANDLER, ANGZARR_REASON_UNKNOWN_COMMAND_TYPE):
    the policy's (§4). Not so a fact that any aggregate may take, sent to one
    that does not take it: an alert is raised, there is no dead letter, and the
    event counts as handled (command-handling.md §3).
  - What the coordinator checks of an answer, each a bug of the policy:
    an output its sends does not list (ANGZARR_REASON_UNDECLARED_OUTPUT,
    args component and output_type), one with no payload among them; an
    output whose Cover lacks a root, the
    Cover or its root unset or a root not 16 bytes
    (ANGZARR_REASON_POLICY_COMMAND_NO_ROOT); a destination it cannot route
    (ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE), one that has no
    aggregate, its type undeclared here and its Cover naming none,
    included. Any failed check refuses the whole
    answer INTERNAL: nothing is sent, and the book is dead-lettered and
    alerted (decisions 14.24, 14.36).
```

**The hop limit** (HANDLER-SEND-003). An output's causation depth, the cause's
depth + 1, is its hop count. If it would exceed the limit, the answer is refused
whole as the policy's error, like any failed check above: INTERNAL
`ANGZARR_REASON_HOP_COUNT_EXCEEDED`, args component, output_type and limit. An answer
without outputs passes. The limit is 100, or the one number that the platform sets for
the whole application, and a message exactly at it is sent. It holds for a command, a fact and a delete,
and for a refusal's compensation (§3). The coordinator also measures the depth
of every input taken (decision 14.126). Nothing looks for cycles as such at run
time ([component-options.md](component-options.md) §10).

Costs, accepted: the event's stream waits for that handler until the logic is
repaired or the limit raised; a chain that is meant to be longer needs a higher
limit; and what a chain recorded before it was stopped stands. An alarm that goes
off begins at depth 0, since the scheduler's clock is a client.

## 3. Refusals: one path

A destination refuses a policy's command the way it refuses any command:
an OK answer in the refused arm, carrying a TYPED refusal of its own
aggregate (one of the messages the command's Refuses names; e.g.
InsufficientFunds { available, requested }), and it records NOTHING
(decision 14.124). The refusal then comes back to the policy, which
answers it with a compensation (decision 14.140). The callback translates the refusal, as React translates an
event; it decides nothing.

```text
  - The policy's coordinator calls PolicyService.HandleRefusal with a book
    holding the triggering event, the command as it was sent and the
    refusal (RefusedCommand, core's; decision 14.151). The policy's ONE
    refusal callback (decision 14.89),
      refused(command, refusal, ctx)
        -> one fact, or nothing, or a Bug,
    takes the refused command (a choice of the commands the policy sends)
    and the refusal as a choice of exactly those commands' refusals
    (codegen narrows it from the sends; decision 14.126), so matching is exhaustive. It answers HandleRefusalResponse: one
    fact of the source aggregate, or none, which must be in the policy's
    sends. It names no target: the coordinator addresses it to the
    trigger's stream.
  - Beside the two, the library gives the callback the whole event that led to
    the command, a policy's and a reactor's alike: the book of RefusedCommand
    holds it. A delete or an end that led to it is that event, and has no
    contents (C-1465, C-2451).
  - If the event's stream was deleted meanwhile, the callback hears that,
    and none of the event's contents (C-2298). The book then holds the
    stream's StreamDeleted, the one event the stream still has. The refused
    command's causation still names the event, so the library tells the two
    apart: it names the StreamDeleted only where the delete itself led to the
    command. An author must be ready for an event without contents. A reactor's
    verdict on the refusal is asked with the same (C-2448).
  - One fact only: between two messages a crash could lose the second, and a
    command could be refused in turn, without end. Who else must know hears
    it from the event that the source aggregate records.
  - A policy generated from its declaration has that one callback, required when a
    command that it sends can be refused, and none otherwise
    ([component-options.md](component-options.md) §12; C-0861). A policy written by
    hand whose router has no callback answers
    ANGZARR_REASON_NO_REFUSAL_HANDLER, its own bug, and the request it was
    handed is dead-lettered as a failed callback's is (§4) and alerted at the
    policy.
  - There is no other path: no standard refusal fact built by the
    coordinator, and no policy that declines to answer.
```

## 4. Mechanics

```text
  - The coordinator checks the compensation, addresses it to the trigger's
    stream, and stamps it as React's outputs (§2): the trigger's
    correlation, and produced provenance naming the triggering event and the
    policy. The id alone differs: it is derived from the refused command's id
    in place of the trigger (identity-and-streams.md §3.3), so it never
    shares an id with an output of React's, and the refused command leads to
    it (§5).
  - The refusal is answered in the step that sent the command (§5): the
    destination's answer is there, HandleRefusal is called there and then,
    its compensation is recorded, and the position is not written until every
    message of the event is answered.
  - Before it calls Verdict or HandleRefusal for a refusal, the coordinator
    looks whether the event's stream was deleted. It asks what it holds
    already and reads no store: the StreamDeleted came to it as any event does,
    and waits behind the one in hand. In the process that holds the stream it
    is there as soon as the delete is saved. In another process it is there
    once the news has arrived; until then the event is given whole, as
    any older event of the stream still may be (HANDLER-DELETE-001; C-2449). A
    delete in the very moment of the call can slip through too.
  - If the trigger is the delete or the end of its stream, or the stream was
    ended meanwhile, it records no fact: the trigger is dead-lettered, as for
    any message to a stream that is over (§2), and the policy moves on. If the
    stream was deleted meanwhile, the event is gone and no dead letter can hold
    it: that is logged and alerted (C-2298).
  - Only a refusal reaches HandleRefusal. Any
    other status is no business answer: the message is sent again under
    the same id, or it is the policy's own bug, as §2 says.
  - Whose failure it is decides what the dead letter says. A command or fact its
    destination fails as its own bug, crashes on, or loses at
    the race re-run cap is the destination's failure: the event's dead letter has as its
    reason what the destination answered.
    A message its destination rejects as the policy's own output (a
    status of the caller's class, INVALID_ARGUMENT among them;
    ANGZARR_REASON_UNKNOWN_COMMAND_TYPE; ANGZARR_REASON_NO_FACT_HANDLER;
    ANGZARR_REASON_PAYLOAD_UNDECODABLE; ANGZARR_REASON_NOT_ITS_STREAM) is
    the policy's bug.
  - The policy's own failures are its reaction's, its malformed output, an
    answer a check of §2 refuses, a trigger that does not decode, and its
    refusal callback's error or refused answer. What follows each is
    BUS-STUCK-002's ([event-receivers.md](event-receivers.md) §5).
  - What is dead-lettered then is the whole step, which is unfinished
    (decision 14.204): the dead letter is the trigger's book (rejected_events),
    and a replay runs the step again, React first (§5).
```

## 5. When an event is handled

A policy sends directly (BUS-ORDER-003; decisions 14.194 and 14.217). It
chooses the aggregate and the root each message goes to, and tracks no
delivery: the bus does that ([bus-interface.md](bus-interface.md) §5). The
coordinator sends each message to its destination's coordinator, wherever that is.
They have no order among them: each is sent whatever becomes of the others, only
one that failed is tried again, and what depends on something having happened
follows the event that records it. Only a delete goes last (§1). An event is handled when each
message the policy answered for it, its compensations included, has been
accepted or refused by its target; a refusal is answered in the same step
(§4). Then one write moves the position, on condition that it is still the one
the delivery read (event-receivers.md §4). If a target fails on its message at each of a
few tries, the event is dead-lettered and the position stays: when the stream is next
looked at, the event is handed again, whole. If the target's stream is over, the event is
dead-lettered at once, and the position passes it when the other messages are taken. While a target is away, the event waits,
with no dead letter, and is handed again until the message is taken
([bus-interface.md](bus-interface.md) §2.2).

Nothing is saved for sending.

**What a crash or a dead letter costs.** A crash
between a delivery and the write, or a message that its target did not take, has the
policy run again for the whole event. During the few tries of a message the
policy is not asked (BUS-ORDER-002). Its messages carry the same ids (§2), so
what was already delivered is answered DUPLICATE. Two things can be left
standing, both accepted and documented:

- a policy that answers DIFFERENTLY the second time does not take back the
  first answer: what was sent stands, and what the second answer adds stands
  beside it, but a message of the same type to the same stream, at the same
  rank, is taken for the first and dropped, whatever it holds. A policy's React and
  HandleRefusal should answer the same for the same input. A policy decides on
  the saved event alone, so only a new release of it answers differently;
- a copy of a refused command that was delayed on its way is decided when it
  arrives, and may be accepted (C-1492).

**The trigger's stream is the saga log.** A refused command that is sent again
could be accepted by then, and stand beside its compensation. So when an event
is handled again, its coordinator looks, before it sends a command, in the
trigger's stream for the compensation of that command, by the id derived from
the command's (§4). If it is there, the command counts as answered: it is not
sent, and the callback is not called. If not, nobody has acted on a refusal,
and the command is sent.

When it looks depends on who else may have been given the event:

- **Nobody**, in a program that is alone on its store: an event that came with its message, and
  was not handed over before, looks up nothing.
- **Another copy**, behind a broker (decision 14.233) or on a store that other copies use
  (decision 14.236). Behind a broker the trigger's stream is at the coordinator of its
  aggregate, so a look is a call there. It looks where a compensation may be:
  - the policy NOTED, for this event, that it compensates. The coordinator writes
    that note in the policy's own store after the callback answered and before it sends the
    compensation, on condition that the position still stands at the event, and the write that moves
    the position clears it. Note and position are read in one read, just before each try
    of a command;
  - the event was READ where its stream is, and did not come with its message: for a
    gap, or because an operator put it back. The one it would ask has just answered.

  An event that came with its message, with no note, looks up nothing: its commands go out
  also while the coordinator of the source is away.

If that read finds that the position has moved, or the note is refused for that, another
copy has handled the event: this one drops the rest of it, sends neither the command nor a
compensation, and leaves no dead letter ([event-receivers.md](event-receivers.md) §4.1).

Four gaps remain. In each the target accepts what it refused before, and the command and
its compensation both stand, as with a late copy (C-1492):

- **Between copies.** Two of them work on the same event. Either the second has read, and
  its command is on its way while the first is refused, notes it and compensates: for
  as long as one try may take. Or the first is refused, the second's command is accepted,
  and the first notes that it compensates before the second's position is written: for as
  long as the callback takes.
- **A compensation that lands late.** No answer to it came, the event is handled again, and
  the look finds nothing yet. The command is sent, and then the compensation is recorded.
- **The trigger's stream was deleted** after the compensation, which went with it, and the
  trigger's message comes before the delete's.
- **A store that lost the note.** The policy's store was restored from an older copy, or
  moved by an export and an import, which do not carry the note, while a compensation was
  out; or a release that keeps no note compensated just before an upgrade. If the event then
  comes with its message once more, its command is sent. An event that is read finds the
  compensation.

A compensation for which the aggregate recorded no event cannot be found; the
command is then decided afresh.

One target that is away holds back the source stream: its later events are not
handed until the message is answered. Other streams go on, and it goes on by itself
once the target is back.

A failure of the policy's own is found before the write, the position still at
the trigger. It is dead-lettered and alerted, and the event is unhandled.

**A refusal callback that fails** (decision 14.204) fails the event's step,
none of which is written: its other messages are as unfinished as the refusal.
So the dead letter is a dead letter of the EVENT, `rejected_events` with the trigger's
book, its reason the callback's failure, exactly as if React had failed. When
the event is handed again the whole step runs: React, its messages under
the same ids, the refusal if the command is refused again, and the callback, but for a
command that was compensated (above).
What was delivered is answered DUPLICATE; what is said above holds as for any
second run. The cost: the dead letter does not
show the refusal; the log and the alert do. Not a dead letter of the refusal,
because clearing it would pass an event whose step was never finished.

**Order** (decision 14.194). The messages one handler sends to one
destination stream arrive in the order of the source stream whose events
caused them: the source stream's next event is not handed
before all are answered. No order is promised between messages caused by different source streams.

A delete of the trigger's stream waits for no message of its events: one that
is being sent stands or not as its destination answers. What the policy then
answers to the event it was handed is still sent, since the event did happen
(C-1464); only a delete that it asks for is held back (decision 14.221). What the policy sends
because of the delete itself is sent as any
([bus-interface.md](bus-interface.md) §7; decision 14.191).

## 6. React and HandleRefusal

A policy's business logic has two calls: React to the events of one delivery, and
HandleRefusal to one refusal of a command it sent. The
component layer's rule holds for both: a request carries the events as the coordinator
holds them, read-only; a response carries only what business code decides
([handler-contract.md](handler-contract.md) §2).

**React.** React answers each event with the commands and facts for its destinations. An empty
answer: the policy does nothing for the event. The Cover's root is
required for every output: the coordinator fills none in. Generated code
fills it from the output's (root) field, or from the typed root business code
gave ([component-options.md](component-options.md) §15), and an output
whose root is not its root field's is refused at its destination,
ANGZARR_REASON_NOT_ITS_STREAM, the policy's bad output. What the coordinator stamps and
checks is §2.

**HandleRefusal.** HandleRefusal answers one refusal of the policy's command
with a compensation (§3). It is called by the policy's
coordinator only, for every refusal of one of its commands, and for nothing else. The business process runs the policy's
one refusal callback and answers its fact, or none (HandleRefusalResponse). An error
status is a policy bug, dead-lettered and alerted (§4).

HandleRefusal is handed a book of the source stream holding the event that
caused the command, the refused command exactly as it was sent, and the
refusal, packed, from the destination's answer. The coordinator builds the rest (§4). An output the destination's router does not take (a fact
with no payload, a type it has no handler for) is the policy's bad
output, so its bug: the dead letter is the event's (§2 and §4;
[command-handling.md](command-handling.md) §3).

## 7. A command or fact that arrives late

A risk every sender's author must know, a policy's and a reactor's alike
(decision 14.220; C-1492).

A command may be accepted after it was refused. A
sender that gets no answer sends the command again, so two copies can be
on their way. If one is refused, the handler answers that refusal. If the
target then changes, the other copy can arrive and be accepted: the
command and whatever the handler did instead both stand. It needs a
delayed copy and a change at the target in between.

Nothing stops the late copy: it is decided afresh, at the head. So make the two
outcomes safe together: let the target's rules
refuse the command once the compensation is recorded, or have the late
acceptance recorded and undone (§5).

A fact is never refused by business code, so no
compensation can stand beside it, and a copy of a recorded fact is dropped
by its id. What remains is order between senders: facts that different source
streams caused arrive in any order. An aggregate that records facts must not
assume they arrive in the order they happened.

A fact is known by its id only if it led to an event, since the id is on the
events. One that led to none may be judged again, on a newer state, whenever it
is sent again.
