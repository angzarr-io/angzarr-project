# Tier: codegen

Cucumber specs for behaviour **angzarr-cli** owns: linting the
`(component)` / `(command)` / `(fact)` / `(event)` / `(commutes_with)`
declarations across a compiled proto tree, and the shape of the handler
interfaces, dispatch tables and descriptors it generates
(`docs/design/component-options.md`, `docs/design/component-descriptors.md`).
Client and coordinator repos do not run this tier.

| Feature | Covers |
|---|---|
| `component_options.feature` | cross-component lint warnings ANZ100-ANZ103 (exit status unaffected); sources derived from the events named, one aggregate or several (14.78, 14.118): an event handler naming no event (C-0855), a policy with events of two aggregates (C-1038), a process manager handling another aggregate's event and folding its own (C-1036), an event no component folds and no override covers (C-0879), an override on an owned event (C-0857), an event folded by two aggregates (C-1037); a consumer outside the generated set skipped with a warning naming it (C-0858; 14.99); the one required component name (C-0859; 14.87), unique in an application (C-1039); a policy with no destination aggregate (C-0582); `starting_types` warned when empty (C-0611), refused when not an event the PM handles (C-1040); a command or fact naming a PM refused (C-1041); `sends` (14.126): the one refusal callback narrowed to the sent commands' refusals (C-1042), none for a sent command that cannot refuse (C-0861), a sends entry naming no aggregate's command or fact refused (C-1043), a reaction returning only what it sends (C-1044), a cycle warned (C-1045), a policy's sends listing its source's fact, answerable from its refusal callback only (C-1078; 14.140); a command that cannot refuse warned (C-1046); `refuses` shaping the handler and the clients' per-command refusal union (C-1047; 14.124); AGGREGATE_HANDLES handed the window (C-1048); commuting events of the same aggregate only (C-1049), never on a PM (C-1050; 14.122), declared on both sides (C-1070; Q8); a refuses type of another aggregate or unresolved refused (C-0626, C-0627); two attributes, `#[handles_cmd]` returning `Emit` and `#[handles_fact]` returning `FactEmit`, each following the option (C-0648, C-0864; 14.110), a fact step returning a refusal a failure (C-0876), a message under the other kind's attribute a failure (C-0877), both options a failure (C-0865; 14.91); a policy's generated code sending each output in the arm its destination declares (C-0794; 14.69); every handler returning a list of events (C-0797; 14.75) |
| `descriptor.feature` | The whole ComponentDescriptor generated at build time (14.42), its kind a oneof (14.78) and types named by name (14.101): the build version and state type_name (C-0535), Describe answered with it unchanged (C-0565), a policy's derived input aggregates, output aggregate and sends (C-1033), each kind's arm and nothing else (C-0716), a PM's aggregate, sources, starting events and sends (C-1034), an aggregate's commands with their emits, conflict modes and refusals and its events with what they commute with (C-1035), its facts' emits and every one of its events (C-1094; 14.146), a PM's own events (C-1034), a projector's derived input aggregates (C-0867) |

Generic domain vocabulary only (`order`, `inventory`, `payment`,
`shipping`); scenario IDs are `@C-NNNN`, shared with the other framework
tiers.
