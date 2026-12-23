# Component options: declaring components, and the generator's rules

**Status:** normative (decisions 2.2, 14.24, 14.31, 14.34, 14.37, 14.42, 14.50, 14.69, 14.74 to 14.76, 14.78; as amended by decisions 14.82, 14.87, 14.89, 14.91, 14.93 to 14.99, 14.118, 14.122, 14.124, 14.126, 14.132, 14.146, 14.150, 14.153, 14.154, 14.168, 14.170, 14.173, 14.174, 14.180 and 14.181; 14.24 dropped by 14.180). Moved from `proto/io/angzarr/v1/options.proto`'s comments (decision 14.109). The options are that file's: `(io.angzarr.v1.component)` (ComponentOptions and its kind arms), `(io.angzarr.v1.command)` (CommandOptions), `(io.angzarr.v1.fact)` (FactOptions), `(io.angzarr.v1.event)` (EventConsumer), `(io.angzarr.v1.commutes_with)` and the field option `(io.angzarr.v1.root)`.

What the component options declare, and the rules angzarr-cli's code
generator holds a descriptor set to. The refusal path at run time is
`docs/design/policies.md` §3; a process manager's inputs and outputs are
`docs/design/process-managers.md`; how a stale command is judged is
`docs/design/pipeline.md` §5.

## 1. The annotations are the declaration

A component (aggregate, policy, process manager, projector, reactor,
ingester) is declared by
annotating a MESSAGE — its state message or a marker for the stateful
kinds, a marker message for the policy, reactor and ingester —
with
(io.angzarr.v1.component). Its
commands, facts and events are other messages carrying
(io.angzarr.v1.command), (io.angzarr.v1.fact) or (io.angzarr.v1.event)
that point back at the anchor. There are no services and no rpcs: the
annotations ARE the declaration. Code generators read these from
descriptors and emit a strict per-component handler interface plus a
local dispatch table; they do NOT emit gRPC service code — transport stays
on the generic component services and the Any envelope so the coordinator
remains business-blind.

The annotated message is the component's anchor: for an aggregate or a
process manager the message its identity hangs on, for a projector its
per-delivery projection message, and for the stateless policy an empty
marker message naming the policy. Every (command), (fact) and (event)
option names the anchor, and an aggregate's inputs are declared in its
package (§6).

An aggregate or a process manager names its state, the message its events
fold into and that it is snapshotted as, by its declaration's `state`
(decision 14.170). The state may be the anchor itself, or a message of any
package, the anchor then an empty marker. Declared apart, the state's
package can be versioned whenever its fold changes (a snapshot of another
state type is not offered; [snapshots.md](snapshots.md) §3) while the
inputs, refusals and events, and every option naming the anchor, stay as
they are. A component naming no state folds its events into its anchor
and is never snapshotted: state is declared to opt in to snapshots, an
optimisation, and nothing else changes with it. A reactor names its kept
state the same way (`ReactorDecl.state`, decision 14.181): its anchor
stays a marker, and the state, one per source stream, is handed with
each call, returned with each answer and stored as a snapshot beside its
position ([reactors.md](reactors.md) §6); naming none, it keeps no state
of angzarr's.

```text
  option (io.angzarr.v1.component) = {
    component_name: "table" aggregate: { aggregate: "table" } };
  option (io.angzarr.v1.component) = {
    component_name: "wallet"
    aggregate: { aggregate: "wallet" state: "examples.wallet.state.v1.WalletState" } };
  option (io.angzarr.v1.component) = {
    component_name: "policy-table-wallet"
    policy: { sends: "examples.v1.HoldFunds" } };
  option (io.angzarr.v1.component) = {
    component_name: "projector-table-ledger" projector: {} };
```

## 2. Type references are strings

Type references are strings, deliberately (decision 14.99):
protobuf options cannot hold a type reference, so an option names a
message by its fully-qualified name (component, an aggregate's state,
emits, refuses, an (event) entry's component, starting_types, sends,
commutes_with).
Generation resolves every one against the descriptor set and fails on a
name that names no message (an (event) entry's out-of-set component
excepted: a reference, warned; §8).

## 3. Kinds and the component name

The kind is a oneof (decision 14.78, from the owner's ruling #2): each arm
holds exactly what that kind declares, so nothing can be set on a kind
that may not have it, and there is no per-kind validity table.

```text
  aggregate        its aggregate: the stream it OWNS (writes its events to)
  process_manager  its aggregate: its own workflow stream (decision 14.31);
                   the events that start an instance; what it sends;
                   what a call hands it (per_call, §16)
  policy           what it sends, of any aggregate; what a call hands it
                   (per_call, §16)
  projector        whether it accepts a resequenced replay
                   (accepts_resequenced, decision 14.168;
                   event-receivers.md §4.1); whether it keeps its own
                   position (keeps_position, decision 14.172); what a
                   call hands it (per_call, §16)
  reactor          what it sends, to any aggregate; whether every effect
                   it runs is idempotent (idempotent, decision 14.173;
                   reactors.md §3); what a call hands it (per_call, §16);
                   its kept state, if any (state, decision 14.181;
                   reactors.md §6)
  ingester         the facts it records, to any aggregate (decision
                   14.173; on hold, ingesters.md); no events, so no
                   sources
```

What each kind may emit, and what its coordinator checks of it:

```text
  kind             emits                          the coordinator checks
  aggregate        its events                     emits, refuses (§6, §7)
  process manager  its own events; its sends      its events; sends
  policy           commands and facts, its        sends; causes in the
                   sends                          book
  projector        nothing (a projection)         nothing sent
  reactor          commands and facts, its sends, sends; causes in the
                   to any aggregate               book; the verdict
  ingester         facts only, its sends, to any  sends, facts only; the
                   aggregate, keyed by the        record's id (external_id)
                   outside record's id
```

A reactor's `idempotent` (ReactorDecl): set, every effect it runs
tolerates running again, it implements no verdict capability (no Verdict
method, trait or interface), and its coordinator answers DELIVER in
ReactorService.Verdict's place, with no call; unset, the default, its
generated handler requires its verdict, called before every effect. An
ingester's sends naming a command fail generation, and an (event) entry
naming an ingester fails generation: nothing of angzarr's wakes it.

The component's ONE name, ComponentOptions.component_name (decision
14.87; the owner's ruling F8 of 2026-11-02, amending 14.50), is what
the host config's [[component]] entry, the generated registration,
hand-written code, the derived reaction ids (an event handler's name
seeds them) and Produced.component call it. REQUIRED: a declaration with
an empty one fails generation. There is no default and no per-kind
formula. A name is lower-case ASCII letters, digits and "-", starting
with a letter; anything else fails generation. Two components of one
descriptor set with one name fail generation (decision 14.132), since the
name seeds derived ids and routing; `angzarr lint app` holds an
application's components to the same rule. Generated code is named after
the anchor message.

Each kind's required field:

```text
  AggregateDecl.aggregate             the aggregate of the event stream it owns.
                                   Required. Deployment discovery
                                   advertises it: an aggregate's
                                   angzarr.io/aggregate label carries it.
  AggregateDecl.state,                its state message, in any package, the
  ProcessManagerDecl.state            anchor or another (§1; decision
                                   14.170): what its events fold into and
                                   it is snapshotted as, the descriptor's
                                   StateDescriptor. Optional: unset, its
                                   events fold into the anchor and it is
                                   never snapshotted. One naming no message
                                   fails generation.
  ReactorDecl.state                   its kept state message, as above:
                                   one per source stream, handed with
                                   each call and stored as a snapshot
                                   (decision 14.181; reactors.md §6).
                                   Optional: unset, it keeps none.
  ProcessManagerDecl.aggregate        the aggregate of its own workflow stream:
                                   its events are persisted there and its
                                   state is rebuilt from it. Required. Its
                                   angzarr.io/pm label carries it.
```

## 4. Sources are derived from the events named

An event handler's (a policy's, a process manager's, a projector's, a
reactor's)
SOURCES are never declared: they are derived from the events it names
(decision 14.78, from the owner's ruling #3), and may be one aggregate or
several (decision 14.118). The owner of an event is the one stateful
component in the descriptor set that folds it, and the event's aggregate is
its owner's aggregate. An aggregate's (event) entry always folds. A process
manager's entry folds an event no aggregate in the set folds and that
carries no aggregate override (its own events); its entry for an event an
aggregate folds, or one with an override, makes the event a trigger it
handles. An event whose owner is outside the descriptor set names its
aggregate on the consumer's entry (EventConsumer.aggregate, an override for that
case alone; §8).

Generation fails for:

```text
  - an event handler naming no event (one strict check, whether reached
    from the lint, the descriptor path or the build entry point);
  - a consumed event with no owner in the set and no override;
  - an override on an event that has an owner in the set (a folding
    entry included);
  - an event folded by two stateful components.
```

## 5. Streams, subscriptions and the policy pair

An aggregate owns its streams, subscribes to nothing and takes
commands and facts. A process manager is an event handler with its own
stream (decisions 14.31 and 14.118): it subscribes to the events it
names, takes no command or fact, persists its own events to its workflow
stream and sends the commands and facts its `sends` lists, to any aggregate.
Policies and projectors own no stream.

Each declaration is one component, served by its own business process
behind its own coordinator
([component-registration.md](component-registration.md) §1). A policy
translates the events of its sources into the commands and facts its
sends lists. It declares no destination: the coordinator stamps each
output's aggregate from its type's declaration, or from its Cover where
the type has none in this process (decisions 14.179, 14.180 and 14.187). Guidance, not enforced: a policy should be single-target, with
one policy per target type. The rest of a policy's outputs is
`docs/design/policies.md` §2.

A projector's one handler serves all its sources, dispatching each event
by its type and receiving its source aggregate with it (decision 14.50). Each
stream's run arrives independently, in any order across streams: there is
no cross-stream order (decision 14.96). Multi-aggregate projectors
should be rare. They are not substitutes for process managers or business
logic: the capability exists for system capabilities such as the
timekeeping module, global logging and the like (the owner, 2026-11-02;
decision 14.96).

There are no compensation declarations: a process manager pairs each
step with its undo in code (decision 14.74). A refusal of an event
handler's command is a rejection plus a fact: the target refuses and
records nothing, and the event handler's one refusal callback answers it
with outputs, as it answers events: a compensation back to the source is a
fact among them (decision 2.2, as amended by 14.31, 14.78, 14.126 and
14.140; §12).

## 6. Commands

(io.angzarr.v1.command) marks a message as a COMMAND: a request its
aggregate decides and may refuse (decision 14.91, amending 14.34).
It generates one strict handler method on the aggregate that owns it,
taking the typed message as input (the scaffold writes #[handles_cmd];
decision 14.110) and returning `Result<Emit<S>, Refuses<..>>`. It is owned
by exactly one aggregate: a process manager takes events only (decision
14.118), so a command naming one fails generation. A FACT is declared by
its own option, (io.angzarr.v1.fact) (§7): a message carries one of the
two, never both (generation fails on both).

CommandOptions.component, the anchor message of the aggregate that
handles the command, is resolved against the compiled descriptor set;
generation fails on an unknown or ambiguous reference. A command is
declared in its aggregate's own package, the anchor's, which is the
marker's where the aggregate declares its state apart, never the state's
(decision 14.170): generation fails on one declared in any other (decision
14.154).

emits. The whole set of events the command may record, required as
refuses and sends are: an empty emits means the command records no events
(decision 14.146). A handling returns a list of these events, empty, one
or many (decision 14.75; the generated list is typed by them, or by the
aggregate's event choice where a language types a list by one type). The
coordinator checks every answer against the descriptor's copy, always: an
answered event the command does not list is a bug, answered
ANGZARR_REASON_UNDECLARED_EVENT ([component-descriptors.md](component-descriptors.md)
§4). Business output is payloads, plus the post-command state the
client library adds to every answer, nothing more: the framework builds
the EventBook, uses the command's cover, and stamps sequences and
EventMeta. A handler answers payloads only
(io.angzarr.component.v1.Accepted), so it cannot choose a cover, a
sequence or meta.

refuses. The typed REFUSAL messages the command's handler may refuse with
(§11). The generator warns of a command with an empty refuses: "never
refused: should this be a fact?" (decision 14.126). A warning, not an
error: a command with an explicit expected sequence that sets a value is
legitimate (decision 14.132).

conflict. How the coordinator judges a client's command whose expected
sequence is not the stream's head (§13).

## 7. Facts

(io.angzarr.v1.fact) marks a message as a FACT: something that already
happened, which its aggregate records and cannot refuse (decision 14.91,
ruled 2026-11-02, replacing CommandOptions.fact; decision 14.34). It
generates one handler on the aggregate that owns it, under its own
attribute, #[handles_fact] (decision 14.110), returning
`Result<FactEmit<S>, Bug>`: a fact's handling cannot refuse, because `Bug`
holds no refusal. Converting a message between (command) and (fact)
changes its option, its attribute and its signature, and the generator
writes the attribute and signature that the option calls for; a (fact)
message handled by #[handles_cmd], or a (command) message handled by
#[handles_fact], fails generation. A fact naming a process manager fails
generation (§6). A fact is recorded by CommandHandlerService.Record
(`docs/design/handler-contract.md` §3). An event handler sends what its
destination declares (decision 14.69): a fact for a type carrying (fact),
a command for one carrying (command), so its fact is never refused, and
only its commands have a refusal path (`docs/design/policies.md` §2).

FactOptions.component and FactOptions.emits mean what CommandOptions'
do (§6): an empty emits means the fact records no events, and an answered
event the fact does not list is ANGZARR_REASON_UNDECLARED_EVENT. A fact, like a command, is declared in its aggregate's own package, its
anchor's (decisions 14.154 and 14.170).

Why its own option, not one message with a kind (a oneof of
CommandOptions and FactOptions under one extension): the two share only
`component` and `emits`, and a command alone has `refuses` and
`conflict`. Separate options put each field only where it means
something, and read as the declaration they are:
`option (io.angzarr.v1.command) = {...}` or
`option (io.angzarr.v1.fact) = {...}`.

## 8. Event consumers

(io.angzarr.v1.event) marks a message as an EVENT consumed by ONE
component. The extension is repeated, so an event consumed by several
components (e.g. folded into its aggregate AND triggering a policy)
carries one (event) entry per consumer. An entry that folds (§4)
generates a state applier, run during rebuild; any other entry generates
an event handler's handler. One process manager may both fold its own
events and handle other aggregates' events.

EventConsumer.component, the consumer's anchor message: a component
outside the descriptor set being generated is a REFERENCE, not an error
(decision 14.50): the generator skips the entry, so one aggregate's protos
generate alone. But it WARNS for each skipped entry, by the component's
name (decision 14.99): "consumer <component> of <event> is outside
this generation and was skipped; cross-aggregate references, which generally
should not exist, are flagged this way: check it". `angzarr lint app`
reports a consumer an application lists but does not have.
A policy whose end is outside the generation is generated where both
ends are references (decision 14.153).

EventConsumer.aggregate is an OVERRIDE ONLY (decision 14.78): the event's
source aggregate, for an event whose owner is outside the descriptor set (a
contract-only proto, a remote aggregate's events). A consumer's sources are
otherwise derived from the owner's aggregate (§4). Set on an event that has
an owner in the set (a folding entry included), generation fails.

## 9. Starting a process manager

ProcessManagerDecl.starting_types lists the fully-qualified names of the
events, of those the process manager handles, that may START an instance
(decisions 14.91 and 14.118). What happens to an event for a correlation
with no instance whose type is not listed is
`docs/design/process-managers.md` §4. The generator's rules: each listed
type must be an event the PM handles (generation fails otherwise); the
generator copies the list into the PM's descriptor
(ProcessManagerDescriptor.starting_types); a PM listing none can never
start an instance, so the generator warns.

## 10. Sends

Each component that sends (a policy, a process manager, a reactor, an
ingester) declares the commands and facts it may send: PolicyDecl.sends,
ProcessManagerDecl.sends, ReactorDecl.sends and IngesterDecl.sends
(decisions 14.126 and 14.173). A projector sends nothing; an ingester
sends facts only. A policy, a process manager and a reactor may also
send a stream the purge meta-event ([bus-interface.md](bus-interface.md)
§7.1; decision 14.174), which no declaration gates.

```text
  option (io.angzarr.v1.component) = {
    component_name: "policy-order-inventory"
    policy: {
      sends: "examples.v1.ReserveStock"
      sends: "examples.v1.RecordStockHoldRequest"
    }
  };
```

- Each entry must be a command or fact of an aggregate. A policy's React
  and its refusal callback may each send any entry, a compensation fact
  of its source among them (decisions 14.140 and 14.180).
- A generated reaction returns a list of a choice of exactly the sends
  types and the purge meta-event, which takes a typed root (§15) of the
  aggregate to purge, whichever that is, and fills the Cover's aggregate
  and root from it: another output does not compile. A handler not generated that
  answers an unlisted output is a bug, refused at run time
  ANGZARR_REASON_UNDECLARED_OUTPUT.
- The sends narrow the one refusal callback to the refusals of the sent
  commands (§12).
- The generator builds the component graph from the sends and the
  subscriptions, and WARNS on each cycle it finds, naming it (a warning,
  not an error: a game loop is a legitimate cycle). There is no run-time
  cycle detection: a runaway shows as the causation depth metric
  (`docs/design/identity-and-streams.md` §6.3).

The descriptors carry the sends (PolicyDescriptor.sends,
ProcessManagerDescriptor.sends), so a coordinator can hold an answer to
them.

## 11. Refusals: the refusing side

A command's handler refuses with a TYPED refusal of its own aggregate (typed
only; decision 14.95), named by the command's annotation, exactly as
emits names its events (the owner's ruling, for consistency):

```text
  message HoldFunds {
    option (io.angzarr.v1.command) = {
      component: "examples.v1.WalletState"
      refuses: "examples.v1.InsufficientFunds"
    };
    ...
  }
```

A refusal is an ANSWER, never an error status (decision 14.124): the
coordinator answers it OK, the refusal message packed in the answer's
`refused` arm. Its type is its key: there is no wire key, no declared
status and no nested code enum. A refusal reaches the sending event
handler's refusal callback (§12) or, for a client, the client's answer.
The refusing aggregate records nothing.

The generated handler returns its events (a list, decision 14.75) or one
of the refuses types (a typed choice the generator builds in each
language), and the generator emits, per command, a client answer that is
accepted or refused with a choice of exactly its refuses types, so a
client matches it exhaustively (decision 14.132). An answer refusing with
a type the command does not list is a bug, answered
ANGZARR_REASON_UNDECLARED_REFUSAL.

Generator diagnostics, mirroring emits': a refuses type that does not
resolve, or that is not a message of the command's own aggregate,
declared in its package, its anchor's (decisions 14.154 and 14.170),
fails generation. A command may name several refuses types (decision 14.50).
One message per refusal (decision 14.82; the owner's ruling F3 of
2026-11-02, amending 14.50). An aggregate whose commands refuse for several
reasons declares one message per reason, its args its fields, and names
each in the refuses of every command that refuses with it:

```text
  message PlaceBet {
    option (io.angzarr.v1.command) = {
      component: "examples.v1.TableState"
      refuses: "examples.v1.AlreadyBet"
      refuses: "examples.v1.BetNotEven"
    };
    ...
  }
  message AlreadyBet { int32 seat = 1; }
```

A fact has no refuses: a fact cannot be refused. An empty refuses means
the command cannot refuse, so every command an event handler sends has a
refusal path by construction: its refusals, or none (decision 14.99).

## 12. Refusals: the event handler's side

The event handler's side is ONE path, specified in
`docs/design/policies.md` §3: when a command an event handler sent is
refused, its coordinator calls the handler's ONE refusal callback
(PolicyService.HandleRefusal for a policy; decisions 14.89 and 14.126),

```text
    refused(command, refusal, ctx)
      -> outputs, or a Bug,
```

which takes the refused command, a choice of exactly the commands in its sends
that can come back, and the answer, a choice of exactly those commands'
refuses types, and for a reactor or a process manager "the target has moved"
too (decision 14.196), so matching is exhaustive with no hand-written bug
branch. It answers outputs (zero or more commands and facts of its sends, to
any aggregate they name; a policy's and a reactor's HandleRefusalResponse, a
reactor's with its kept state (decision 14.181), a process manager's Accepted,
with its own events, when its coordinator records the refusal as the fact
RecordRefusal, decision 14.168) or a Bug, and cannot decline. A reactor or a
process manager that sends a command has the callback, since the target may
have moved past a sequence it stated; one whose commands name no refuses has
"the target has moved" as its only choice. A policy can state no such sequence
([policies.md](policies.md) §2): its choice holds refusals alone, and one
whose commands name no refuses has no refusal callback. Where there is a
callback it is required in every language the generator writes (a missing one
does not compile in Rust, and is an abstract method of the Python base class).
A policy written by hand whose router has no refusal callback answers
ANGZARR_REASON_NO_REFUSAL_HANDLER (`docs/design/reason-keys.md` §8.8).

## 13. Conflict modes and commuting events

CommandOptions.conflict names how the coordinator judges a command whose
expected sequence is behind the head, a client's or an event handler's
(decisions 14.122 and 14.196; `docs/design/pipeline.md` §5). Only an
aggregate's commands have one.

```text
  CONFLICT_MODE_UNSPECIFIED        STRICT, the default: anything but the
                                   head is a mismatch.
  CONFLICT_MODE_AGGREGATE_HANDLES  the handler is handed the window, the
                                   events after the expected sequence,
                                   and resolves it.
  CONFLICT_MODE_COMMUTATIVE        accepted when every pair of a window
                                   event and an answered event commutes.
```

An AGGREGATE_HANDLES command's generated handler takes the window and can
answer only through the window's resolve, so forgetting it does not
compile; the handlers of commands naming another mode take no window.

(io.angzarr.v1.commutes_with), on an aggregate's event message, lists the
events of the same aggregate it commutes with. Both sides declare a pair
(the owner's ruling Q8, 2026-12-09): commuting is symmetric, so A naming
B requires B naming A. Generation fails for an entry that is not an event
of the same aggregate, for commutes_with on an event a process manager
folds (conflict modes are an aggregate's), and for a pair declared on one
side only, with an error that names both events and the exact
declaration to add to the other:
`option (io.angzarr.v1.commutes_with) = "<the first event>";`.
The generator copies each command's mode and refuses, and each event's
commuting events, into the AggregateDescriptor (its commands and events).

## 14. Generation failures, warnings and lints

Every rule above that the generator or `angzarr lint app` enforces,
gathered; each is stated in its section.

```text
  Generation fails:
    - a type reference that names no message (§2), an (event) entry's
      out-of-set component excepted, an aggregate's state included (§3);
    - an empty or ill-formed component_name; two components with one
      name (§3);
    - an event handler naming no event; a consumed event with no owner in
      the set and no override; an override on an event with an owner in
      the set; an event folded by two stateful components (§4, §8);
    - a message carrying both (command) and (fact); a command or fact
      naming a process manager (§6, §7);
    - a command's component unknown or ambiguous (§6);
    - a command, a fact or a refusal declared outside its aggregate's own
      package, its anchor's, whatever package its state is in (§6, §7,
      §11);
    - a refuses type that does not resolve, or is not a message of the
      command's own aggregate (§11);
    - a starting_types entry that is not an event the PM handles (§9);
    - a sends entry that is not a command or fact of an aggregate (§10);
    - a commutes_with entry that is not an event of the same aggregate,
      commutes_with on a process manager's event, or a pair declared on
      one side only (§13);
    - a (root) mark on a message that is neither a command nor a fact,
      on a field that is not a string or an io.angzarr.v1.UUID, on a
      repeated or map field or a oneof member, or on two fields of one
      message (§15);
    - in a generation of policies alone, a policy whose source no
      aggregate or process manager of the descriptor set owns (§8).
  The order in which several applicable errors are reported is
  unspecified: a test must not depend on which of them is reported first
  when more than one applies.
  The generator warns:
    - for each (event) entry skipped as out of this generation (§8);
    - for a PM listing no starting_types (§9);
    - for each cycle in the graph of sends and subscriptions (§10);
    - for a command with an empty refuses (§6).
  `angzarr lint app` reports:
    - two components of one application with one name (§3);
    - a consumer an application lists but does not have (§8).
```

Each generation failure is refused under a reason key, the protos being
a component's declarations (decision 14.157;
[reason-keys.md](reason-keys.md) §13): a type reference that names no
message, an aggregate's state among them, or a command's component that
is no component, `ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED`; an empty or ill-formed
component_name, `ANGZARR_REASON_COMPONENT_NAME_INVALID`; two components
with one name, `ANGZARR_REASON_DUPLICATE_COMPONENT`; a component with no
kind arm, `ANGZARR_REASON_DESCRIPTOR_NO_KIND`; an event
handler naming no event, `ANGZARR_REASON_EVENT_HANDLER_NO_EVENT`; a
consumed event with no owner and no override,
`ANGZARR_REASON_EVENT_SOURCE_UNKNOWN`; an override on an owned event,
`ANGZARR_REASON_OVERRIDE_ON_OWNED_EVENT`; an event folded twice,
`ANGZARR_REASON_EVENT_FOLDED_TWICE`; both (command) and (fact),
`ANGZARR_REASON_COMMAND_AND_FACT`; a command or fact naming a process
manager, `ANGZARR_REASON_INPUT_FOR_PROCESS_MANAGER`; a command, fact or
refusal outside its aggregate's package, a refusal of another aggregate
included, `ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE`; an unresolved
refuses type, `ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED`; a starting type
the PM does not handle, `ANGZARR_REASON_STARTING_TYPE_NOT_HANDLED`; a
sends entry it may not send, `ANGZARR_REASON_SENDS_NOT_INPUT`; the three
commuting rules, `ANGZARR_REASON_COMMUTING_NOT_OWN_EVENT`,
`ANGZARR_REASON_COMMUTING_ON_PROCESS_MANAGER` and
`ANGZARR_REASON_COMMUTING_ONE_SIDED`; a (root) mark no root derives from,
`ANGZARR_REASON_ROOT_FIELD_UNUSABLE`; in a generation of policies alone,
a source no component owns,
`ANGZARR_REASON_INPUT_AGGREGATE_ABSENT`; and a hand-written handler
routed as the other kind than its message's option (§7; decision
14.110), `ANGZARR_REASON_HANDLER_KIND_MISMATCH`. The names and types the
generated code derives from the protos are refused under keys too
([reason-keys.md](reason-keys.md) §13.16 to §13.22).

`angzarr lint app` answers each lint under the reason key a runtime's
host answers for the same condition at start (decision 14.157;
[reason-keys.md](reason-keys.md) §10): a component the configuration
lists that the protos do not declare,
`ANGZARR_REASON_COMPONENT_NOT_DECLARED`; one name listed twice,
`ANGZARR_REASON_DUPLICATE_COMPONENT`; an aggregate or process manager the
protos declare that the configuration does not list,
`ANGZARR_REASON_REGISTERED_NOT_CONFIGURED`; an `expose` on what is not an
aggregate, `ANGZARR_REASON_EXPOSED_NOT_AGGREGATE`; a policy whose input
aggregate no listed component has,
`ANGZARR_REASON_INPUT_AGGREGATE_ABSENT`; a configuration that does not
load, `ANGZARR_REASON_CONFIG_INVALID`; a language with no launch and none
given, `EMBEDDED_REASON_NO_LAUNCH`; a launch with no program,
`EMBEDDED_REASON_LAUNCH_EMPTY`.

## 15. Root fields

(io.angzarr.v1.root) marks the ONE field of a command or fact message
that names its stream's root (the owner's ruling R9, 2026-12-10; decision
14.150). The Cover addresses the input (decision 14.179); the root field
has two roles (decision 14.180): generated code fills the Cover's root
from it, and the coordinator checks that the payload agrees with the
stamped Cover. The proto is the only place a declaration lives, so this
is the declaration a natural-key root check needs; no language's code
carries its own.

```text
  message ReserveStock {
    option (io.angzarr.v1.command) = {
      component: "examples.v1.InventoryState"
      emits: "examples.v1.StockReserved"
    };
    string sku = 1 [(io.angzarr.v1.root) = true];
    int32 quantity = 2;
  }
```

The field's type says how it names the stream:

```text
  string                a natural key: the root is compute_root(the
                        type's aggregate, the key)
                        (identity-and-streams.md §3.1). ReserveStock with
                        sku "SKU-42" lands on the inventory stream rooted
                        at compute_root("inventory", "SKU-42").
  io.angzarr.v1.UUID    the root itself.
```

Any other type, a repeated or map field, a oneof member, a second marked
field, or a mark on a message that is neither a command nor a fact fails
generation (§14). A command or fact may mark none: its sender names the
root.

Typed roots. The generator gives every sender of a command or fact (an
event handler's output, a client's builder) a root it cannot get wrong:

```text
  - a type marking a root field is sent with no root: the generated code
    derives it from the field, so its output always lands on the stream
    its own field names;
  - a type marking none takes a typed root of its aggregate, one root
    type per aggregate, built from a UUID or from a natural key under
    that aggregate. Another aggregate's root, or raw bytes, does not
    compile (or, where a language types nothing, is not accepted by the
    generated sender).
```

Generated code fills the root of Output.cover (and a client's
Cover.root) from the field, so the wire carries a root as before. The
descriptor copies the field by number and kind (RootField;
[component-descriptors.md](component-descriptors.md) §3), and the
coordinator, business-blind, reads it from the upcast payload by number
and checks that it agrees with the stamped Cover the input carries,
refusing an input of a rooted type whose field names another root,
whoever sent it: INVALID_ARGUMENT ANGZARR_REASON_NOT_ITS_STREAM
([pipeline.md](pipeline.md) §2 and §3).

## 16. What a call hands an event handler

Every event handler (a policy, a projector, a process manager, a
reactor) declares, on its kind's arm, what one call hands it
(`per_call`, of the enum `CallShape`; decision 14.174). Every call hands
it a BOOK, consecutive events of one source stream whose types it
names, and every meta-event on the list (event-receivers.md §2.2), in
stream order, upcast, each whole; the declaration says how many
a book may hold:

```text
  CALL_SHAPE_EVENT  one: every book it is handed holds one event (every
                    part of it when an upcast split it). The default:
                    per_call unset is one event.
  CALL_SHAPE_BOOK   one or more: the consecutive events available,
                    with no bound; business code relies on no grouping.
```

```text
  option (io.angzarr.v1.component) = {
    component_name: "projector-order-totals"
    projector: { per_call: CALL_SHAPE_BOOK } };
```

The generator copies the resolved value into the kind's descriptor
(`per_call`, never unspecified; [component-descriptors.md](component-descriptors.md)
§3) and emits the handler to match. For one event, a handler taking one
typed event: the generated adapter unwraps the book of one and fills
every cause the answer names (each output's, and each of a process
manager's events') with that event. For a book, a handler taking the
typed book, business code naming each cause by its sequence in the book.
Every client library carries both adapters for every kind.

The request carries a book under both, a book of one being the one-event
case: the descriptor, not the wire, says the shape, so changing the
declaration changes no message. Every coordinator honours it the same
way: the book is the unit of a step, delivered, checked, written,
retried and lettered whole ([event-receivers.md](event-receivers.md)
§2.1). A process manager's book holds one instance's events
([process-managers.md](process-managers.md) §1); a reactor's verdict is
one per event of its book ([reactors.md](reactors.md) §3). An aggregate
and an ingester are handed no events and declare no `per_call`.
