# Policies: translation, refusals and the transient outbox

**Status:** normative (decisions 14.31, 14.42, 14.69, 14.71, 14.76, 14.89, 14.118, 14.119, 14.120, 14.126, 14.140, 14.141, 14.163, 14.168, 14.174, 14.179, 14.180, 14.187, 14.191). The services are `io.angzarr.component.v1.PolicyService` (`proto/io/angzarr/component/v1/policy.proto`, its messages beside it) and `io.angzarr.transport.distributed.v1.PolicyCoordinatorService`.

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

The policy's coordinator hands React one source stream's EventBook,
upcast, in stream order: consecutive events of that stream whose types
the policy names (decision 14.118), and every meta-event on the list
([event-receivers.md](event-receivers.md) §2.2; decision 14.174), one
event or one or more as it
declares (PolicyDecl.per_call, one event by default; decision 14.174;
[event-receivers.md](event-receivers.md) §2.1). Each output names the
event that caused it, by its sequence (and part) in that book, so the
grouping changes nothing of an output's identity or of the refusal path. A
position on a stream passes an event only when every output of it is
sent ([projectors.md](projectors.md); [upcasting.md](upcasting.md) §7 for
a split event).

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

An Output carries a Cover, a payload and its cause and nothing else. Of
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
  - no Handling: the destination appends at the head it loaded, as for
    any input with no expected sequence.
```

So a type its destination turns from a command into a fact keeps its id,
and a re-run across the change is answered DUPLICATE.

```text
  - A fact is never refused. One that is not recorded is answered a
    status; the policy's coordinator retries it with backoff, logs each
    failure, and holds the policy's position on the trigger's stream
    while it retries (decision 14.120), never for ever: within the short
    bound for the destination's bug, and a longer one for a transient
    cause (an unreachable destination, a lost race, an unforked stream;
    by default 24 hours, delays of up to 15 minutes),
    then it is dead-lettered as rejected_fact and alerted, and the
    policy's position moves on (decisions 14.147 and 14.148). One
    answered ANGZARR_REASON_EDITION_ENDED is logged and skipped. One
    rejected as malformed, or as a fact no handler takes, is the policy's
    bug, its trigger handled by the failure setting (§4); one its
    destination cannot decode is the policy's bug too, but bad parsing
    always moves past: its trigger is dead-lettered and the position
    moves past it under every setting
    ([command-handling.md](command-handling.md) §3; decision 14.163).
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

The coordinator measures every output's causation depth (decision
14.126): a runaway chain shows there; cycles are found by the generator
from the components' sends and subscriptions
([component-options.md](component-options.md)).

## 3. Refusals: one path

A destination refuses a policy's command the way it refuses any command:
an OK answer in the refused arm, carrying a TYPED refusal of its own
aggregate (one of the command's CommandOptions.refuses types; e.g.
InsufficientFunds { available, requested }), and it records NOTHING
(decision 14.124). The refusal then comes back to the policy, which
answers it as it answers events: with outputs (decision 14.140).

```text
  - The policy's coordinator calls PolicyService.ReactToRefusal with a book
    holding the triggering event, the command as it was sent and the
    refusal (RefusedCommand, core's; decision 14.151). The policy's ONE refusal callback
    (decision 14.89),
      refused(command, refusal, ctx)
        -> outputs, or a Bug,
    takes the refused command (a choice of the commands the policy sends)
    and the refusal as a choice of exactly those commands' refusals
    (codegen narrows it from the sends; decision 14.126), so matching is
    exhaustive. It answers as React does (ReactResponse): zero or more
    outputs, each a Cover naming its root, a payload in the arm its type
    declares, and its cause (the triggering event, by its sequence in the
    handed book), to any aggregate whose commands or facts its sends
    lists.
  - Compensation back to the source is an output like any other: a fact
    of the source aggregate, addressed to the trigger's root, so the
    source's fact must be in the policy's sends. Nothing is sent to the
    source unless the callback answers it.
  - A policy generated from its declaration has that one callback,
    required when a command it sends can refuse
    ([component-options.md](component-options.md) §12). A policy written
    by hand whose router has no callback answers
    ANGZARR_REASON_NO_REFUSAL_HANDLER, and the request it was handed is
    dead-lettered (rejected_refusal) and alerted at the policy (§4).
  - There is no other path: no standard refusal fact built by the
    coordinator, and no policy that declines to answer.
```

## 4. Mechanics

```text
  - The coordinator checks, addresses and stamps ReactToRefusal's outputs
    as React's (§2), except that a FACT to the trigger's own stream is
    allowed: a compensation goes back there (§3). A command to it, the
    purge meta-event included, stays refused
    (ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER; decision 14.71). The
    coordinator stamps the aggregate its type's
    declaration names (§2) and the trigger's edition over the Cover's, the trigger's correlation, and produced provenance
    naming the triggering event and the policy. The id alone differs: it
    is derived from the refused command's id, the policy and the output's
    index (identity-and-streams.md §3.3), never from the trigger, so an
    output never shares an id with React's output of the same index.
  - Distributed: the coordinator calls ReactToRefusal when the outbox relay
    receives the refusal, and writes the answer's outputs as new outbox
    entries in the same transaction that clears the command's entry. A
    crash before that commit retries the step; deduplication is by the
    outputs' ids at their destinations, so a retry records nothing twice.
  - A fact never loops: it is never refused. A command a ReactToRefusal
    answer sends may itself be refused, and comes back the same way; the
    causation depth (identity-and-streams.md §6.3) shows a runaway.
  - A command replayed from its dead letter after the trigger's stream was
    purged, and refused, does not reach ReactToRefusal: the
    refusal is the replay's outcome, for the operator
    ([dlq-admin.md](dlq-admin.md) §4; decision 14.191).
  - Only a refusal reaches ReactToRefusal. A status is no business answer:
    a command that reaches the race re-run cap is dead-lettered and
    alerted; a fatal bug (INTERNAL, UNKNOWN,
    DATA_LOSS) is dead-lettered and alerted at once; any other failure is
    a retryable bug, retried with exponential backoff and jitter up to a
    configured cap, then dead-lettered and alerted. A fact is
    dead-lettered only as §2 says.
  - Whose failure it is decides the position (decision 14.163). A command
    its destination fails as its own bug, keeps failing to the retry cap,
    or loses at the race re-run cap is the destination's failure: its
    letter (rejected_command) is for the destination's operators, the
    policy reports UNDELIVERED for it, and the policy's position moves
    past the trigger whatever its failure setting, inline or relayed, as
    for a fact parked at its bound: the policy did nothing wrong. A
    command its destination rejects as the policy's own output (a status
    of the caller's class, INVALID_ARGUMENT among them;
    ANGZARR_REASON_UNKNOWN_COMMAND_TYPE; ANGZARR_REASON_NOT_ITS_STREAM)
    is the policy's bug, and its trigger follows the failure setting.
  - The failure setting, on_handler_failure, governs only the policy's
    own failures: its reaction's error or retryable failure at the cap,
    its malformed output, an answer a check of §2 refuses, and its
    refusal callback's failure. SKIP dead-letters and moves past the
    trigger; PARK, the default, dead-letters, alerts and parks the
    trigger's stream in the policy's position store, its later events
    dropped while the policy's other streams flow, until the letter is
    replayed or deleted, when the stream is caught up from its position;
    HALT dead-letters, alerts and stops the whole policy until every
    letter holding it is cleared; past the park bound (100 streams by
    default) PARK halts ([bus-interface.md](bus-interface.md) §6;
    [event-receivers.md](event-receivers.md) §5). A trigger that does
    not decode moves past under every setting.
  - A ReactToRefusal that fails (an error status), or whose answer fails
    a check of §2, is a policy bug, alerted; the trigger follows the
    failure setting, from the position §5 left: under PARK the
    trigger's stream (RefusedCommand.trigger's cover) is parked there,
    whatever the letter's key (decision 14.168). Its answer's causes are checked against the trigger's book,
    but what is dead-lettered is the whole request it was handed
    (rejected_refusal: the trigger's book, the refused command as sent
    and the refusal), so a redrive re-runs exactly the callback that
    failed (decision 14.151; dead-letters.md §2 and §7).
```

## 5. Transient outbox

A policy's commands and facts, React's and ReactToRefusal's alike, go
through the transient outbox. The outbox is not a policy mechanism: it is ONE
transactional outbox, a capability that names no component kind. Any
component whose output leaves its own stream uses it, under the same
rules: the coordinator stores the output, addressed and stamped,
atomically with the component's source checkpoint (its position past the
triggering event), then sends it, then clears it. A crash before the send
completes re-sends the stored output verbatim, at the coordinator's
next start: the one thing a start does is read the outbox's pending
entries, and only those, and send them, its cost what was pending,
never the history (decision 14.166); the component is never
re-run for a trigger whose output is stored, so the ids re-sent are the
ones first stamped and the destinations deduplicate them. Components
using it therefore carry NO purity or determinism requirement: one run's
output is recorded once and re-sent as recorded. ReactToRefusal's outputs are put
into the outbox, as new entries, in the same transaction that clears the
refused command's entry (§4), and sent and retried the same way. A
process manager writes its outputs into its own outbox with its own
events ([process-managers.md](process-managers.md) §2).

The write that stores the outputs moves the policy's position past the
trigger (decision 14.163), on condition that the position is still the
one the delivery read ([event-receivers.md](event-receivers.md) §4). A
failure found before that write (the reaction's, an answer a check of §2
refuses) finds the position at the trigger; one found after it, while the
entry is relayed (an output its destination rejects as the policy's own,
a refusal callback's failure), finds it past. Either is dead-lettered and
alerted, and the setting applies at the position it finds: SKIP leaves it
past the trigger, and PARK and HALT park the trigger's stream where the
position is, so a failure while relaying holds the stream's later events
as one before the write does (decision 14.168). A destination's failure
moves the policy past in any case (§4), so on that the relayed path and a
step run inline agree.

A purge of the trigger's stream erases every message its events caused that
is not yet sent, a suspended policy's included, and waits for none; what the
policy sends because of the purge event itself is sent as any
([bus-interface.md](bus-interface.md) §7; decision 14.191).

An entry whose stored bytes do not decode has no typed book to send. It
is never relayed and never retried: it is dead-lettered as `undecodable`
(its bytes, its origin and its producer; ANGZARR_REASON_PAYLOAD_UNDECODABLE),
alerted, and cleared from the outbox in the write that keeps the letter
([dead-letters.md](dead-letters.md) §2; decision 14.160). Its producer's
position is untouched, and the producer reports UNDELIVERED until the
letter is deleted.

## 6. React and ReactToRefusal

A policy's business logic has two calls: React to one source stream's
book of events, and ReactToRefusal to one refusal of a command it sent. The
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

**ReactToRefusal.** ReactToRefusal answers one refusal of the policy's
command as React answers events: with outputs (§3). It is called by the
policy's coordinator only, for every refusal of one of its commands (but
a replayed one's whose trigger was erased, §4) and
for nothing else. The business process runs the policy's one refusal
callback and answers its outputs (ReactResponse). An error status is a
policy bug: its request dead-lettered (rejected_refusal) and alerted
(§4).

ReactToRefusal is handed a book of the source stream holding the event that
caused the command, the refused command exactly as it was sent, and the
refusal, packed, from the destination's answer. Each output's cause is
that event, by its sequence in the handed book; the coordinator builds
the rest (§4). An output the destination's router does not take (a fact
with no payload, a type it has no handler for) is the policy's bad
output, so its bug: not sent again, never dead-lettered, and the trigger
follows the failure setting (§2 and §4;
[command-handling.md](command-handling.md) §3).
