# Component descriptors: self-description and the coordinator's checks

**Status:** normative (decisions 14.24, 14.31, 14.41, 14.42, 14.53, 14.55; as amended by decisions 14.78, 14.91, 14.101, 14.102, 14.118, 14.122, 14.124 and 14.126). Moved from `proto/io/angzarr/v1/types.proto`'s comments (decision 14.109). Covers what a component descriptor is, how it is generated or written by hand, its kinds, and the checks the coordinator makes of it. The messages are `types.proto`'s `ComponentKind`, `ComponentDescriptor`, `AggregateDescriptor`, `ProcessManagerDescriptor`, `PolicyDescriptor`, `ProjectorDescriptor`, `StateDescriptor`, `CommandDescriptor` and `EventDescriptor`; the service is `component/v1/component.proto`'s `ComponentService`.

## 1. What a descriptor is

A ComponentDescriptor is component self-description: the one component a
business process is. The coordinator pulls it from the business process
(ComponentService.Describe; [component-registration.md](component-registration.md)
§3); holding it is what makes the component registered
([component-registration.md](component-registration.md) §4). Never stored.

ComponentKind names a kind of dispatch component as a bare tag: in a dead
letter (AngzarrDeadLetter.source_component_kind, stored), in the DLQ
admin's StoredDeadLetter, and as a reason's component_kind arg. A
declaration and a descriptor say their kind by the case of their `kind`
oneof (decision 14.78), and each language derives this tag from it.

## 2. Generated or written by hand

Generated or written by hand, then validated (decision 14.42, amended).
angzarr-cli generates the whole descriptor at build time from the
component's protos (its (component) declaration, its (command) and
(event) entries and its (state) message), with rules_version the build's
baked-in version, and a policy's and a projector's sources derived from
the events they name ([component-options.md](component-options.md) §4;
decision 14.78). Generated code is
hand-replaceable: business code may write the descriptor itself instead,
to this message's documented schema (a client library may offer one
builder per kind for it), and a hand-written descriptor is held to
exactly the rules a generated one is. Either way the business process
answers Describe with it unchanged, and the client library's router never
builds or checks it, nor does the component host: the coordinator owns
every descriptor check (decision 14.102).

## 3. Kinds

The kind is a oneof (decision 14.78, from the owner's ruling #2): each
arm holds exactly what that kind has, so no field is set on a kind that
may not have it.

Type identity is a fully-qualified NAME everywhere in a descriptor (the
state's type_name, a process manager's starting_types), never a type URL
(decision 14.101).

- **Aggregate.** The aggregate of the stream it owns is copied from its
  declaration (AggregateDecl.aggregate). Required: after the one component
  name (F8) the name no longer implies the aggregate (decision 14.101,
  ruled 2026-11-02). Its event-sourced state is generated from the state message's
  descriptor by angzarr-cli, or written by hand to the same rules. Its
  commands (CommandDescriptor: each command's type name, conflict mode
  and refuses) and its commuting events (EventDescriptor: each event's
  type name and the events it commutes with) are copied from their
  options ([component-options.md](component-options.md) §11 and §13):
  the coordinator judges a stale command by them
  ([pipeline.md](pipeline.md) §5) and answers a refusal of an unlisted
  type ANGZARR_REASON_UNDECLARED_REFUSAL (decision 14.124).
- **Process manager** (an event handler with its own stream, decision
  14.118). The aggregate of its own workflow stream is copied from its
  declaration (ProcessManagerDecl.aggregate); required (decision 14.101).
  Its state is as an aggregate's. Its input_aggregates are derived from the
  events it names, as a projector's. Its starting_types are the
  fully-qualified type NAMES of the events that may start an instance
  (§5). Its sends are the commands and facts it may send (decision
  14.126).
- **Policy**: its sources, its one destination and what it sends. The
  input_aggregates are the aggregates whose events it reacts to, derived by the
  generator from the events it names
  ([component-options.md](component-options.md) §4). The output_aggregate is
  the one aggregate its commands and facts go to (PolicyDecl.output_aggregate,
  options.proto; decision 14.24); every Output is addressed to it. Its
  sends are as a process manager's; the coordinator answers an output of
  another type ANGZARR_REASON_UNDECLARED_OUTPUT.
- **Projector**: its sources, the aggregates whose events it projects,
  derived by angzarr-cli from the events it names
  ([component-options.md](component-options.md) §4; decision 14.78). There is no wildcard aggregate (decision 14.53).

A StateDescriptor is a component's state message, as the business-blind
coordinator needs it: its type, which the snapshot rule checks
([snapshots.md](snapshots.md) §3). Nothing of its schema.

## 4. The coordinator's checks

The COORDINATOR validates what a type cannot hold to, and refuses (see
[component-registration.md](component-registration.md) §6) a descriptor
that has:

- an empty rules_version (`ANGZARR_REASON_MISSING_RULES_VERSION`);
- no kind, the oneof unset (`ANGZARR_REASON_DESCRIPTOR_NO_KIND`);
- an aggregate or a process manager with no aggregate
  (`ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE`) or no state
  (`ANGZARR_REASON_MISSING_STATE_TYPE`);
- an event handler (a policy, a process manager, a projector) with no
  source (`ANGZARR_REASON_NO_INPUT_AGGREGATE`: empty input_aggregates; decision
  14.101, one rule, the coordinator's; for a projector also decision
  14.55);
- a policy with no output_aggregate
  (`ANGZARR_REASON_POLICY_NO_OUTPUT_AGGREGATE`).

The coordinator owns every descriptor check.

rules_version is the business binary's full version, baked in when it is
built: the same value the component reports on every answer. Because the
coordinator refuses a descriptor with an empty rules_version, a binary
built without a version is never registered and never delivered to
([component-registration.md](component-registration.md) §6 for how the
refusal surfaces). The coordinator checks
snapshot versions against it before offering a snapshot
([snapshots.md](snapshots.md) §3), and refuses an answer that reports any
other version.

An answer whose rules_version or state type is not the registered one is
the coordinator's to refuse (`ANGZARR_REASON_RULES_VERSION_MISMATCH`,
`ANGZARR_REASON_STATE_TYPE_MISMATCH`).

## 5. A process manager's starting types

starting_types are the fully-qualified type NAMES (no type URL prefix:
"examples.v1.TableOpened", never "/examples.v1.TableOpened") of the event
types that may START a PM instance, copied from its declaration's
starting_types ([component-options.md](component-options.md) §9; decision
14.132). The coordinator matches an event by the name its type URL ends
in, after upcasting (decision 14.41). An event for a correlation with no
PM instance is handed over only if its type is listed here
([process-managers.md](process-managers.md) §4).
