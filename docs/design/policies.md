# Policies: translation, refusals and sending

**Status:** normative (decisions 14.31, 14.42, 14.69, 14.71, 14.76, 14.89, 14.118, 14.119, 14.120, 14.126, 14.140, 14.141, 14.163, 14.168, 14.174, 14.179, 14.180, 14.187, 14.191, 14.194, 14.195, 14.196, 14.197). The services are `io.angzarr.component.v1.PolicyService` (`proto/io/angzarr/component/v1/policy.proto`, its messages beside it) and `io.angzarr.transport.distributed.v1.PolicyCoordinatorService`.

Policies: stateless translation from source events to the commands and
facts their destination declares. What follows is every runtime's
(decision 14.64).

A policy translates events of its source aggregates into commands and facts
for aggregates. Its sources are derived from the events it
names (PolicyDescriptor.input_aggregates;
[component-options.md](component-options.md) §4): like every event
handler, it may subscribe to more than one (decision 14.118). What it may
send is declared (its sends, decision 14.126): commands and facts of any
aggregate, a compensation back to its source among them (§3). It
declares no destination: each output's aggregate is its type's, stamped
by the coordinator (§2; decisions 14.179 and 14.180).

**Guidance, not enforced** (the owner's ruling, decision 14.180): a
policy should be single-target, with one policy per target type. Nothing
checks it.

A destination is an aggregate. It may be one of the policy's
own source aggregates, at another root than its trigger's (decision 14.69).
A process manager takes events only (decision 14.118): no policy sends to
one; a PM subscribes to the events it needs, and sends its own outputs
([process-managers.md](process-managers.md)).

## 1. A book per call

The policy's coordinator hands React one source stream's EventBook, upcast, in
stream order: consecutive events of that stream whose types the policy names
(decision 14.118), and every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2; decision 14.174), one event or
one or more as it declares (PolicyDecl.per_call, one event by default;
decision 14.174; [event-receivers.md](event-receivers.md) §2.1). Each output
names the event that caused it, by its sequence (and part) in that book, so
the grouping changes nothing of an output's identity or of the refusal path. A
position on a stream passes an event only when the bus has taken every output
of it (§5) ([projectors.md](projectors.md); [upcasting.md](upcasting.md) §7
for a split event).

**Meta-events.** A policy is handed every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2) as any event. A policy
that must tell its destination of one (a purge's tombstone, say) answers
it with a command or a fact, each naming the meta-event as its cause,
like any output, and carrying its correlation: for the tombstone, the
purge's (decision 14.174 Q-H). It may also answer an event by sending
its destination's stream the purge meta-event, by the ordinary output
path ([bus-interface.md](bus-interface.md) §7.1; decision 14.174). One whose code names no
arm for it has the generator's, which answers nothing.

## 2. What a policy sends

A policy sends what its destination declares (decision 14.69) and what
its own sends lists (decision 14.126): for a type the destination declares
a command, a CommandBook through the destination's Handle, which may
refuse it (§3); for one it declares a fact (its (fact) option,
options.proto; decision 14.91), a ReferenceBook through Record, which
records it and never refuses. The kind (Output's command or fact arm) is
the declaration's, which the policy's generated code reads; business code
never picks it.

An Output carries a Cover, a payload, its cause and, beside a command, an
optional expected sequence, and nothing else. Of
its Cover, the root alone is business code's; the coordinator stamps the
edition and the aggregate, replacing whatever the policy set, and
addresses and stamps every output alike (decision 14.179;
[authority.md](authority.md) §2):

```text
  - aggregate: the coordinator stamps the one its type's declaration
    names, any aggregate whose types its sends lists. Where this
    process has no declaration of the type, the Cover's aggregate is
    used, and the coordinator that receives the output accepts or
    refuses it (decision 14.187): a meta-event's type, which belongs to
    no aggregate (the purge request, bus-interface.md §7.1), and a type
    of an aggregate another process holds. A Cover naming no aggregate
    there is a destination it cannot route (§6's check, below);
  - edition: the trigger's, whatever the Cover's;
  - root: the Cover's, business code's;
  - id: command_id or fact_id derived from (cause, policy, index), the
    index counting the outputs naming the same cause, commands and facts
    together, in the order returned
    ([identity-and-streams.md](identity-and-streams.md) §3.2);
  - correlation_id: the trigger's;
  - provenance: produced, naming the cause's EventRef, the policy's
    registered name, and the cause's depth + 1;
  - no Handling, which is a client's: a command's expected sequence, where
    the policy set one, is copied to CommandPage.expected_sequence.
    Without one the destination decides and appends at the head it loaded.
```


So a type its destination turns from a command into a fact keeps its id,
and a re-run across the change is answered DUPLICATE.

**The expected sequence** (decision 14.196). An event handler MAY say, beside
a command, how much of the destination's stream it has seen: that stream's
next_sequence, "I decided having seen version N". It knows one when it reacts
to an event of the very stream it commands, as a reactor or a process manager
may: the sequence of the last event of the book it was handed, plus one (the
book's end, not the output's cause; a split event counts once, so one past it
is the next sequence). Of any other stream it has seen nothing, and sets none.
A policy may not command its trigger's own stream
(ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER; decision 14.71), so today there is
no stream a policy may use this for; the rules below are every handler's all
the same. Unset, the command is decided at the head; set to 0, the stream is
expected to be empty. A handler never computes or guesses a number: one ahead
of the head is refused now and matches later, when the stream arrives there.
The destination judges it by the command's own conflict mode, as a client's
([pipeline.md](pipeline.md) §5), and one its coordinator refuses comes back
through the refusal callback (§3). Senders should set it on a command where
they know it (§7). Of two commands from one answer to one stream, number the
FIRST and leave the number off the rest, which follow it in order: if the
first records an event, the same number on the second is already behind. A
fact carries none: beside one it is malformed output, the handler's bug.

```text
  - A fact is never refused by business code. A command or fact that is
    not answered, or that its destination could not take for a cause that
    may pass (the destination unreachable, or failing with its own bug; a
    lost race; a stream not yet forked), is sent again under its own id
    after a delay, for as long as its host lets it: there is no limit by
    default (decision 14.195; command-handling.md §3). One to a stream
    that is over is not: a fact answered ANGZARR_REASON_EDITION_ENDED or
    ANGZARR_REASON_STREAM_PURGED is logged and skipped, a command so
    answered is kept as a dead letter and alerted, and either way the
    policy moves on. One rejected as malformed, as one no handler takes,
    or as one its destination cannot decode is the policy's bug, its
    trigger handled by the failure setting (§4).
  - A command or fact of a type the destination does not declare (a type
    sent to the aggregate its Cover names, that aggregate not taking it; a fact
    of a command type, a command of a fact type: deployed versions skewed)
    is a bug, answered INTERNAL by the destination's router
    (ANGZARR_REASON_NO_FACT_HANDLER, ANGZARR_REASON_UNKNOWN_COMMAND_TYPE):
    the policy's, so its trigger follows the failure setting (§4).
  - What the coordinator checks of an answer, each a bug of the policy:
    an output its sends does not list (ANGZARR_REASON_UNDECLARED_OUTPUT,
    args component and output_type); a cause that is unset or names a page the
    handed book does not hold (ANGZARR_REASON_CAUSE_NOT_IN_BOOK, args
    component, stream and sequence; decision 14.141); an output whose Cover lacks a root, the
    Cover or its root unset or a root not 16 bytes
    (ANGZARR_REASON_POLICY_COMMAND_NO_ROOT); an output to the trigger's
    own stream, the same aggregate and root in the trigger's edition
    (ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER; decision 14.71); a
    destination it cannot route
    (ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE), one that has no
    aggregate, its type undeclared here and its Cover naming none,
    included. Any failed check refuses the whole
    answer INTERNAL: nothing is sent, and the book is dead-lettered and
    alerted (decisions 14.24, 14.36).
```

The coordinator measures every output's causation depth (decision 14.126): a
runaway chain of events shows there; cycles are found by the generator from
the components' sends and subscriptions
([component-options.md](component-options.md)).

## 3. Refusals: one path

A destination refuses a policy's command the way it refuses any command:
an OK answer in the refused arm, carrying a TYPED refusal of its own
aggregate (one of the command's CommandOptions.refuses types; e.g.
InsufficientFunds { available, requested }), and it records NOTHING
(decision 14.124). The refusal then comes back to the policy, which
answers it with outputs (decision 14.140).

```text
  - The policy's coordinator calls PolicyService.HandleRefusal with a book
    holding the triggering event, the command as it was sent and the
    refusal (RefusedCommand, core's; decision 14.151). The policy's ONE
    refusal callback (decisions 14.89 and 14.196),
      refused(command, refusal, ctx)
        -> outputs, or a Bug,
    takes the refused command (a choice of the commands the policy sends)
    and the refusal as a choice of exactly those commands' refusals
    (codegen narrows it from the sends; decision 14.126), so matching is
    exhaustive. A reactor's and a process manager's choice holds "the
    target has moved" too (below). It answers HandleRefusalResponse: zero
    or more outputs, each a Cover naming its root, a payload in the
    arm its type declares, and its cause (the triggering event, by its
    sequence in the handed book), to any aggregate whose commands or facts
    its sends lists. The response's state is a reactor's; a policy leaves
    it unset.
  - "The target has moved" (TargetMoved, expected and actual; decision
    14.196) is the one status that comes here: the command expected a
    sequence, and the destination's coordinator refused that sequence, in
    whatever conflict mode (ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH).
    It comes to a reactor or a process manager, since a policy has no
    stream it may state a sequence for (§2).
    That is a target past the number, or past it by more than the window
    cap, or behind it, or one that recorded since what does not commute
    with a COMMUTATIVE command's events. Nothing of the command was
    recorded, and nothing says what happened to the target, only where it
    is. The command is never sent again with the
    same number and never dead-lettered. The callback decides again: it
    answers nothing, right where it also reads the events that moved the
    target, which are on their way to it; or it sends the command without
    a number, and lets the target's own rules judge; or it sends it with
    `actual`, only if it has looked at the target's state again, since to
    copy `actual` unread claims to have seen what it has not. Under
    AGGREGATE_HANDLES the aggregate judges the number itself, so what it
    answers is an ordinary refusal.
  - Compensation back to the source is an output like any other: a fact
    of the source aggregate, addressed to the trigger's root, so the
    source's fact must be in the policy's sends. Nothing is sent to the
    source unless the callback answers it.
  - A policy generated from its declaration has that one callback, required
    when a command it sends can refuse
    ([component-options.md](component-options.md) §12). A policy written by
    hand whose router has no callback, or one that stated a sequence against
    §2 and is told its target moved, answers
    ANGZARR_REASON_NO_REFUSAL_HANDLER, its own bug, and the request it was
    handed is dead-lettered as a failed callback's is (§4) and alerted at the
    policy.
  - There is no other path: no standard refusal fact built by the
    coordinator, and no policy that declines to answer.
```

- **OPEN:** whether RefusedCommand's `refusal` and `moved`, of which exactly
  one is set, become a oneof. To settle before clients are built on `moved`.
  `refusal` is already in the released baseline as a plain field.

## 4. Mechanics

```text
  - The coordinator checks, addresses and stamps HandleRefusal's outputs
    as React's (§2), except that a FACT to the trigger's own stream is
    allowed: a compensation goes back there (§3). A command to it, the
    purge meta-event included, stays refused
    (ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER; decision 14.71). The
    coordinator stamps the aggregate its type's declaration names (§2) and
    the trigger's edition over the Cover's, the trigger's correlation, and
    produced provenance naming the triggering event and the policy. The id
    alone differs: it is derived from the refused command's id, the policy
    and the output's index (identity-and-streams.md §3.3), never from the
    trigger, so an output never shares an id with React's output of the
    same index.
  - When the refusal is answered is the composition's (§5). Sent directly,
    the destination's answer is in the step that sent the command:
    HandleRefusal is called there and then, its outputs are given to the
    bus in their turn, and nothing is written until every message of the
    event is answered. Saved in a message outbox, the refusal arrives
    later, and is a step of its own: HandleRefusal's outputs are saved in
    the one write that clears the refused command's entry, so of two
    copies of the refusal one lands.
  - A fact never loops: it is never refused. A command a HandleRefusal
    answer sends may itself be refused, and comes back the same way. Only
    business code ends such a round. Commands answered "the target has
    moved" are bounded too: sent directly, one attempt makes at most as
    many rounds as the race re-run cap, and then the event is held and
    tried again later, like any failure; what landed is dropped by its id.
  - A command replayed from its dead letter after the trigger's stream was
    purged, and refused, does not reach HandleRefusal: the
    refusal is the replay's outcome, for the operator
    ([dlq-admin.md](dlq-admin.md) §4; decision 14.191).
  - Only a refusal, and "the target has moved", reach HandleRefusal. Any
    other status is no business answer: the message is sent again under
    the same id, or it is the policy's own bug, as §2 says.
  - Whose failure it is decides what happens (decision 14.195). A command
    or fact its destination fails as its own bug, cannot be reached for,
    or loses at the race re-run cap is the destination's failure, and may
    pass: it is sent again until it is answered. Until then the policy has
    not handled the event (sent directly) or the message waits in its
    outbox, an alert is raised once, and the policy is DEGRADED. A host
    may set a time limit; at it the message is dead-lettered
    (rejected_command or rejected_fact) for the destination's operators,
    alerted, the policy reports UNDELIVERED for it, and later messages go
    on, whatever the policy's failure setting: the policy did nothing
    wrong. A message its destination rejects as the policy's own output (a
    status of the caller's class, INVALID_ARGUMENT among them;
    ANGZARR_REASON_UNKNOWN_COMMAND_TYPE; ANGZARR_REASON_NO_FACT_HANDLER;
    ANGZARR_REASON_PAYLOAD_UNDECODABLE; ANGZARR_REASON_NOT_ITS_STREAM) is
    the policy's bug: sending the same bytes again cannot mend it, so it
    is not sent again, and its trigger follows the failure setting.
  - The failure setting, on_handler_failure, governs only the policy's
    own failures: its reaction's fatal error, a retryable one still failing
    at the time limit its host set, its malformed output, an answer a check of §2
    refuses, a trigger that does not decode, and its refusal callback's
    failure. It has two values (decision 14.197). PARK, the default,
    dead-letters, alerts and parks the trigger's stream in the policy's
    position store, its later events waiting while the policy's other
    streams flow, until the letter is replayed or deleted, when the stream
    is caught up from its position; HALT dead-letters, alerts and stops
    the whole policy until every letter holding it is cleared; PARK halts it
    while more streams are parked than the park bound (100 by default;
    decision 14.176; [bus-interface.md](bus-interface.md) §6;
    [event-receivers.md](event-receivers.md) §5). Nothing moves past an
    event by itself: it waits until it is handled or a person moves past
    it.
  - A HandleRefusal that fails (an error status), or whose answer fails
    a check of §2, is a policy bug, alerted; the trigger follows the
    failure setting, at the position it finds (§5): under PARK the
    trigger's stream (RefusedCommand.trigger's cover) is parked there,
    whatever the letter's key (decision 14.168). Its answer's causes are
    checked against the trigger's book.
  - What is dead-lettered then is what is unfinished (decision 14.204).
    Sent directly, that is the whole step: the letter is the trigger's book
    (rejected_events), and a replay runs the step again, React first (§5).
    Through a message outbox the trigger's step is already written: the
    letter is the request the callback was handed (rejected_refusal: the
    trigger's book, the refused command as sent and the answer), and a
    replay runs that callback alone (decision 14.151; dead-letters.md §2
    and §7).
```

## 5. When an event is handled

A policy's business is over when the bus has TAKEN its messages (decision
14.194). It chooses the aggregate and the root each goes to, and tracks no
delivery; the bus does that, and angzarr tracks what each handler has
received. So an event is handled, and the policy's position passes it,
when every message the policy answered for it, HandleRefusal's included,
is taken. What "taken" means is the composition its host picks
([bus-interface.md](bus-interface.md) §5), and no other rule here changes
with it:

```text
  directly       the default. Taken is ANSWERED: the coordinator sends the
                 messages in the order the policy gave them, each to its
                 destination's coordinator, wherever that is, and the
                 answer is applied, duplicate or refused; a refusal is
                 answered in the same step (§4). Then one write moves the
                 position, on condition that it is still the one the
                 delivery read (event-receivers.md §4), with the letter of
                 any message given up at the host's limit. If a message is
                 not taken nothing is written: the policy has not handled
                 the event, the event waits, and is handed again.
  through a      Taken is SAVED: the messages, addressed and stamped, are
  message        rows of that same one write, in the policy's own store.
  outbox         They are sent afterwards, each until it is answered and
                 then cleared, one at a time to a destination stream; what
                 a crash left unsent is sent by the next start, word for
                 word, and the policy is not run again for its trigger.
```

**What a crash, or a message still waiting, costs, sent directly.** A crash
between a delivery and the write runs the policy again for the event, and so
does every retry of a message not taken, for as long as it waits: nothing is
written meanwhile. Its messages carry the same ids (derived from the event,
the policy and the index), so what was already delivered is answered
DUPLICATE. Three things can be left standing, all accepted and documented, and
all removed by a message outbox:

- a policy that answers DIFFERENTLY the second time does not take back the
  first answer: at an index already used the first message stands, and
  what the second answer adds stands beside it. A policy's React and
  HandleRefusal should answer the same for the same input;
- a command was refused, its compensation delivered, and the crash came before
  the write, or another message of the event still waits. The command is sent
  again, and a target that has changed meanwhile may now accept it: the
  command and its compensation both stand;
- the same, where the command stated the sequence it expected and the target
  has moved since: the command is answered "the target has moved" this time,
  and what the handler answers to that stands beside the first compensation.
  Both answers derive their ids from the one command, so if they go to one
  stream at the same index the second is dropped as a DUPLICATE of the first.
  An expected sequence, in any conflict mode, does not close this case.

A failure of the policy's own is found, sent directly, before the write, the
position still at the trigger. Through a message outbox one found while an
entry is being sent (an output its destination rejects as the policy's own, a
refusal callback's failure) finds the position past the trigger; the entry is
cleared in the letter's write. Either way the failure is dead-lettered and
alerted, and the setting applies at the position it finds: PARK and HALT park
the trigger's stream there, so its later events wait in both (decision
14.168).

**A refusal callback that fails, sent directly** (decision 14.204), fails the
event's step, none of which is written: its other messages, a process
manager's own events and a reactor's state are as unfinished as the refusal.
So the letter is a letter of the EVENT, `rejected_events` with the trigger's
book, its reason the callback's failure, exactly as if React had failed. A
replay runs the whole step again at the position: React, its messages under
the same ids, the refusal if the command is refused again, and the callback.
What was delivered is answered DUPLICATE; the three cases above hold for a
replay as for any second run. Deleting the letter moves past the event and
gives up what of its step was not delivered. The cost: the letter does not
show the refusal; the log and the alert do. Not a letter of the refusal,
because clearing it would pass an event whose step was never finished.

**Order** (decision 14.194). The messages one handler sends to one
destination stream arrive in the order of the source stream whose events
caused them: sent directly, the source stream's next event is not handed
while one waits; through a message outbox, the next message to that
destination is not sent while one waits, and other destinations flow. No
order is promised between messages caused by different source streams.

A purge of the trigger's stream erases every message its events caused that is
not yet sent (one waiting in a message outbox), a suspended policy's included,
and waits for none; what the policy sends because of the purge event itself is
sent as any ([bus-interface.md](bus-interface.md) §7; decision 14.191).

A message outbox's entry whose stored bytes do not decode has no typed book to
send. It is never sent and never retried: it is dead-lettered as `undecodable`
(its bytes, its origin and its producer; ANGZARR_REASON_PAYLOAD_UNDECODABLE),
alerted, and cleared from the outbox in the write that keeps the letter
([dead-letters.md](dead-letters.md) §2; decision 14.160). Its producer's
position is untouched, and the producer reports UNDELIVERED until the letter
is deleted.

## 6. React and HandleRefusal

A policy's business logic has two calls: React to one source stream's
book of events, and HandleRefusal to one refusal of a command it sent. The
component layer's rule holds for both: a request carries the books,
read-only; a response carries only what business code decides
([handler-contract.md](handler-contract.md) §2).

**React.** React answers the commands and facts for its destinations, in
the order business code returned them, each naming its cause. An empty
answer: the policy does nothing for these events. The Cover's root is
required for every output: the coordinator fills none in. Generated code
fills it from the output's (root) field, or from the typed root business code
gave ([component-options.md](component-options.md) §15), and an output
whose root is not its root field's is refused at its destination,
ANGZARR_REASON_NOT_ITS_STREAM, the policy's bad output. What the coordinator stamps and
checks is §2.

**HandleRefusal.** HandleRefusal answers one refusal of the policy's command,
or its target having moved, with outputs (§3). It is called by the policy's
coordinator only, for every refusal of one of its commands (but a replayed
one's whose trigger was erased, §4), or, for a reactor, for a command whose
target has moved, and for nothing else. The business process runs the policy's
one refusal callback and answers its outputs (HandleRefusalResponse). An error
status is a policy bug, dead-lettered and alerted (§4).

HandleRefusal is handed a book of the source stream holding the event that
caused the command, the refused command exactly as it was sent, and the
refusal, packed, from the destination's answer, or the target's expected
and actual sequences. Each output's cause is
that event, by its sequence in the handed book; the coordinator builds
the rest (§4). An output the destination's router does not take (a fact
with no payload, a type it has no handler for) is the policy's bad
output, so its bug: not sent again, never dead-lettered, and the trigger
follows the failure setting (§2 and §4;
[command-handling.md](command-handling.md) §3).

## 7. A command or fact that arrives late

A risk every sender's author must know (decision 14.196), a policy's, a
reactor's and a process manager's alike.

A command that expects no sequence may be accepted after it was refused. A
sender that gets no answer sends the command again, so two copies can be
on their way. If one is refused, the handler answers that refusal. If the
target then changes, the other copy can arrive and be accepted: the
command and whatever the handler did instead both stand. It needs a
delayed copy and a change at the target in between.

A handler reacting to an event of the stream it commands should set the
expected sequence (§2): a reactor or a process manager, since a policy may not
command that stream. For a command whose conflict mode is STRICT that keeps
the late copy itself from being accepted. It does not for a COMMUTATIVE or
AGGREGATE_HANDLES command, whose mode may accept an older sequence, nor where
the target's answer depends on anything but its own events, such as the clock
or an outside system; and it does not close what a crash can leave standing
(§5). Otherwise, make the two outcomes safe together: let the target's rules
refuse the command once the compensation is recorded.

A fact expects no sequence and is never refused by business code, so no
compensation can stand beside it, and a copy of a recorded fact is dropped
by its id. What remains is order. If the host sets a time limit
([command-handling.md](command-handling.md) §3) and a fact is given up
unanswered, a delayed copy can still be recorded, after later messages and
after its dead letter was written. An aggregate that records facts must
not assume they arrive in the order they happened. With no time limit, the
default, the next message is not sent until the fact is answered, and this
cannot happen.
