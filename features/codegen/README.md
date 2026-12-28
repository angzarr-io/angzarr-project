# Tier: codegen

Cucumber specs for behaviour **angzarr-cli** owns: linting the
`(component)`, `(command)` and `(fact)` declarations, and the messages nested in
them, across a compiled proto tree, and the shape of the handler
interfaces, dispatch tables and descriptors it generates
(`docs/design/component-options.md`, `docs/design/component-descriptors.md`).
Client and coordinator repos do not run this tier.

| Feature | Covers |
|---|---|
| `component_options.feature` | Lint warnings for declarations that are generated but seldom meant: an event whose aggregate is generated elsewhere (ANZ102, C-0516), an aggregate that takes nothing (ANZ103, C-0517), a cycle (C-1045), a command that cannot refuse (C-1046). The aggregates a handler follows (rule GEN-FOLLOW-001); a declaration that cannot work, under its reason key (GEN-REFUSE-001; a misspelled or misplaced part of one, C-2284 to C-2286; a fact that any aggregate may take, its events not declared, C-2452); what business logic may answer, a handler's refusal callback and a delete included (GEN-ANSWER-001; a fact that any aggregate may take, C-2453), what its author must write (GEN-ANSWER-002), and an unwritten delete or end, which fails until it is written (GEN-ANSWER-003); how a message is addressed, the (root) field option included (GEN-ADDRESS-001). C-0514, C-0515, C-0582, C-0627, C-0648, C-0799, C-0857, C-0858, C-0864, C-1070 and C-1258 are retired |
| `descriptor.feature` | What a component's description holds, for each kind, and that it is answered unchanged (rule GEN-DECLARE-001). C-1103 is retired |

Generic domain vocabulary only (`order`, `inventory`, `payment`,
`shipping`); scenario IDs are `@C-NNNN`, shared with the other framework
tiers.
