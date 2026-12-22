# Component descriptors: self-description and the coordinator's checks

**Status:** normative (decisions 14.24, 14.31, 14.41, 14.42, 14.53, 14.55; as amended by decisions 14.78, 14.91, 14.101, 14.102, 14.118, 14.122, 14.124, 14.126, 14.146, 14.155, 14.168, 14.170, 14.173, 14.174, 14.179, 14.180 and 14.181; 14.24 dropped by 14.180). Moved from `proto/io/angzarr/v1/types.proto`'s comments (decision 14.109). Covers what a component descriptor is, how it is generated, its kinds, and the checks the coordinator makes of it and of every answer against it (decision 14.146). The messages are `types.proto`'s `ComponentKind`, `ComponentDescriptor`, `AggregateDescriptor`, `ProcessManagerDescriptor`, `PolicyDescriptor`, `ProjectorDescriptor`, `ReactorDescriptor`, `IngesterDescriptor`, `UpcasterDescriptor`, `UpcastRule`, `StateDescriptor`, `CommandDescriptor`, `FactDescriptor` and `EventDescriptor`; the service is `component/v1/component.proto`'s `ComponentService`.

## 1. What a descriptor is

A ComponentDescriptor is component self-description: the one component a
business process is. The coordinator pulls it from the business process
(ComponentService.Describe; [component-registration.md](component-registration.md)
§3); holding it is what makes the component registered
([component-registration.md](component-registration.md) §4). Never stored.

ComponentKind names a kind of component as a bare tag: in a dead
letter (AngzarrDeadLetter.source_component_kind, stored), in the DLQ
admin's StoredDeadLetter, and as a reason's component_kind arg. A
declaration and a descriptor say their kind by the case of their `kind`
oneof (decision 14.78), and each language derives this tag from it, one
value per arm. COMPONENT_KIND_UPCASTER is the upcaster arm's, which only
an upcaster sidecar answers (decision 14.155;
[upcasting.md](upcasting.md) §8): an upcaster is part of its component,
with no coordinator of its own, so it registers nothing and is never a
dead letter's source (its rule bug is its component's;
[upcasting.md](upcasting.md) §5).

## 2. Always generated

Generated, then validated (decisions 14.42 and 14.146). angzarr-cli
generates the whole descriptor at build time from the component's protos
(its (component) declaration, its (command), (fact) and (event) entries
and its (state) message), with rules_version the build's baked-in
version, and a policy's and a projector's sources derived from the events
they name ([component-options.md](component-options.md) §4; decision
14.78). The proto is the only place a declaration lives, so the
descriptor is always the generated one: business code never writes its
own. Code written by hand in place of generated handlers registers
against the generated descriptor of its component, and the coordinator
holds it to that descriptor's declarations. The business process answers
Describe with it unchanged, and the client library's router never builds
or checks it, nor does the component host: the coordinator owns every
descriptor check (decision 14.102).

## 3. Kinds

The kind is a oneof (decision 14.78, from the owner's ruling #2): each
arm holds exactly what that kind has, so no field is set on a kind that
may not have it.

Type identity is a fully-qualified NAME everywhere in a descriptor (the
state's type_name, a process manager's starting_types), never a type URL
(decision 14.101).

Every event handler's descriptor (a process manager's, a policy's, a
projector's, a reactor's) carries per_call, copied from its declaration's
and never unspecified: whether a call hands it one event or a book
(decision 14.174; [component-options.md](component-options.md) §16).
Its coordinator forms what it hands by it, and reads an unspecified one
as one event.

- **Aggregate.** The aggregate of the stream it owns is copied from its
  declaration (AggregateDecl.aggregate). Required: after the one component
  name (F8) the name no longer implies the aggregate (decision 14.101,
  ruled 2026-11-02). Its state type is the message its declaration names
  (AggregateDecl.state); one declaring none has no StateDescriptor, and is
  never snapshotted (decision 14.170). Its commands (CommandDescriptor:
  each command's type name, emits, conflict mode, refuses and root
  field), its facts (FactDescriptor: each fact's type name, emits and
  root field) and every one of its
  events (EventDescriptor: each event's type name and the events it
  commutes with) are copied from their options
  ([component-options.md](component-options.md) §6, §7, §11 and §13). Its
  events are those it folds and those its commands and facts emit, each
  listed once, commuting or not. The coordinator judges a stale command
  by them ([pipeline.md](pipeline.md) §5) and checks every answer against
  them (§4). A RootField is an input's (root) field by its number and
  kind, NATURAL_KEY for a string, UUID for an io.angzarr.v1.UUID
  ([component-options.md](component-options.md) §15): the coordinator
  reads the field from the upcast payload by number, with no schema, and
  refuses an input addressed to any stream but the one it names
  (ANGZARR_REASON_NOT_ITS_STREAM; decision 14.150).
- **Process manager** (an event handler with its own stream, decision
  14.118, deciding through the aggregate pipeline on facts its
  coordinator wraps, decision 14.168). The aggregate of its own workflow stream is copied from its
  declaration (ProcessManagerDecl.aggregate); required (decision 14.101).
  Its state is as an aggregate's. Its input_aggregates are derived from the
  events it names, as a projector's. Its starting_types are the
  fully-qualified type NAMES of the events that may start an instance
  (§5). Its sends are the commands and facts it may send (decision
  14.126). Its events are its own: the events it folds
  ([component-options.md](component-options.md) §4), the only events it
  may record.
- **Policy**: its sources and what it sends. The
  input_aggregates are the aggregates whose events it reacts to, derived by the
  generator from the events it names
  ([component-options.md](component-options.md) §4). It names no
  destination: the coordinator stamps each Output's aggregate from its
  type's declaration, or from its Cover where the type has none in this
  process (decisions 14.179, 14.180 and 14.187). Its
  sends are as a process manager's; the coordinator answers an output of
  another type ANGZARR_REASON_UNDECLARED_OUTPUT.
- **Projector**: its sources, the aggregates whose events it projects,
  derived by angzarr-cli from the events it names
  ([component-options.md](component-options.md) §4; decision 14.78). There is no wildcard aggregate (decision 14.53).
  accepts_resequenced is copied from ProjectorDecl.accepts_resequenced:
  only when it is set is a replay of its letter below its position handed
  to it, resequenced (decision 14.168;
  [event-receivers.md](event-receivers.md) §4.1).
- **Reactor** (decision 14.173; [reactors.md](reactors.md)): an event
  handler that may do I/O. Its input_aggregates are derived from the
  events it names, as a projector's. Its sends are as a process
  manager's: commands and facts, each output's aggregate stamped by the
  coordinator from its type's declaration. idempotent is copied from ReactorDecl.idempotent:
  set, its coordinator answers the verdict DELIVER itself, in place of
  ReactorService.Verdict, and never calls it
  ([reactors.md](reactors.md) §3). Its state, a StateDescriptor, is its
  kept state's type as ReactorDecl.state names it, absent for one that
  keeps none (decision 14.181; [reactors.md](reactors.md) §6).
- **Ingester** (on hold, not normative; decision 14.173; [ingesters.md](ingesters.md)): woken by
  an outside feed, so it has no sources. Its sends are the facts it may
  record, facts only, each fact's aggregate stamped by the coordinator
  from its type's declaration.
- **Upcaster** (decision 14.155): an upcaster sidecar's, never a business
  process's. Its name is its component's; its aggregate is the one it
  upcasts for; its rules are each the type it takes and the types it may
  produce. Built from the rules registered with the upcaster, not
  generated from protos: an upcaster's rules are code, and no option
  declares them. Its checks and the routing it drives:
  [upcasting.md](upcasting.md) §8.

A StateDescriptor is a component's state message, as the business-blind
coordinator needs it: its type, which the snapshot rule checks
([snapshots.md](snapshots.md) §3). Nothing of its schema. It is the
message an aggregate's, process manager's or reactor's declaration names
as its state (`state`, which may be an aggregate's or a process manager's
anchor; decision 14.181 for a reactor's), and is absent for one that names none,
which is never snapshotted (decision 14.170;
[component-options.md](component-options.md) §3).

## 4. The coordinator's checks

The COORDINATOR validates what a type cannot hold to, and refuses (see
[component-registration.md](component-registration.md) §6) a descriptor
that has:

- an empty rules_version (`ANGZARR_REASON_MISSING_RULES_VERSION`);
- no kind, the oneof unset (`ANGZARR_REASON_DESCRIPTOR_NO_KIND`);
- an aggregate or a process manager with no aggregate
  (`ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE`). One with no state is not
  refused: it declares none, and is never snapshotted (decision 14.170);
- an event handler (a policy, a process manager, a projector, a
  reactor) with no source (`ANGZARR_REASON_NO_INPUT_AGGREGATE`: empty input_aggregates; decision
  14.101, one rule, the coordinator's; for a projector also decision
  14.55);
- an ingester whose sends name a command
  (`ANGZARR_REASON_UNDECLARED_OUTPUT`, `output_type` the command):
  an ingester records facts only (decision 14.173);
- a kind its coordinator does not take from the peer that answered: from
  a business process, COMPONENT_KIND_UPCASTER; from an upcaster sidecar,
  any other (`ANGZARR_REASON_DESCRIPTOR_NO_KIND`, as an unset kind);
- an upcaster with no aggregate (`ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE`),
  or not its component's, or whose rules do not end in its component's
  current types ([upcasting.md](upcasting.md) §8).

The coordinator owns every descriptor check. Where a runtime knows its
component before it reads the descriptor (a registration in process, by
the component's type or by its generated descriptor's name; a host's
child, by its configuration and its first description), it holds the
descriptor to that component too, each refusal a refusal to register
(decision 14.157): a name no generated descriptor declares
(`ANGZARR_REASON_COMPONENT_NOT_DECLARED`), a generated descriptor that does
not decode (`ANGZARR_REASON_DESCRIPTOR_UNDECODABLE`), another kind than
the component's (`ANGZARR_REASON_DESCRIPTOR_NO_KIND`), and another
component of its kind: another aggregate or sources, or
a restarted child's other name or routing
(`ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT`).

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
`ANGZARR_REASON_STATE_TYPE_MISMATCH`). The state type is checked only for a
component that registered one; an answer's state from one that registered
none is not checked, and is neither written nor cached (decision 14.170).

The coordinator checks EVERY answer against the registered descriptor's
declarations, always, before anything of it is recorded or sent (decision
14.146). There is no setting, mode or build feature that turns a check
off: the one adjustable part is the existing failure setting
(on_handler_failure: SKIP, PARK or HALT; decision 14.163), which says what
an event handler's position does after its bug. The checks:

```text
  - an event a command's or a fact's emits does not list, or one that is
    not a process manager's own event:
    ANGZARR_REASON_UNDECLARED_EVENT (component, input_type, event_type);
  - a refusal a command's refuses does not list:
    ANGZARR_REASON_UNDECLARED_REFUSAL (command_type, refusal_type);
  - an output an event handler's or an ingester's sends does not list,
    or an ingester's output that is not a fact:
    ANGZARR_REASON_UNDECLARED_OUTPUT (component, output_type);
  - a reactor's verdict unset, or DELIVER with outputs:
    ANGZARR_REASON_REACTOR_VERDICT_INVALID (component, verdict).
```

The answer's rules_version is compared FIRST: the declarations belong to
the registered build, so an answer from another build is
ANGZARR_REASON_RULES_VERSION_MISMATCH, never an undeclared answer. Each
violation is the component's bug, INTERNAL and fatal, and takes the
component's existing fatal-bug path, as ANGZARR_REASON_FOLD_FAILED_EMITTED
does: a waiting caller is answered the status, an input nobody waits for
is dead-lettered with it and alerted, and an event handler's book is
dead-lettered as rejected_events and alerted, its position following its
failure setting ([command-handling.md](command-handling.md) §3). An
upcast stored page is never checked against emits: the checks apply to
new answers only.

## 5. A process manager's starting types

starting_types are the fully-qualified type NAMES (no type URL prefix:
"examples.v1.TableOpened", never "/examples.v1.TableOpened") of the event
types that may START a PM instance, copied from its declaration's
starting_types ([component-options.md](component-options.md) §9; decision
14.132). The coordinator matches an event by the name its type URL ends
in, after upcasting (decision 14.41). An event for a correlation with no
PM instance is handed over only if its type is listed here
([process-managers.md](process-managers.md) §4).
