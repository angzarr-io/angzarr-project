# Tier: codegen

Cucumber specs for behaviour **angzarr-cli** owns: linting the
`(component)` / `(command)` / `(fact)` / `(event)` / `(commutes_with)`
declarations across a compiled proto tree, and the shape of the handler
interfaces, dispatch tables and descriptors it generates
(`docs/design/component-options.md`, `docs/design/component-descriptors.md`).
Client and coordinator repos do not run this tier.

| Feature | Covers |
|---|---|
| `component_options.feature` | Lint warnings for declarations that are generated but seldom meant: ANZ102 and ANZ103 (C-0516, C-0517), a consumer outside the generated set (C-0858), a cycle (C-1045), a command that cannot refuse (C-1046). The aggregates a handler follows (rule GEN-FOLLOW-001); a declaration that cannot work, under its reason key (GEN-REFUSE-001); what business logic may answer, a handler's refusal callback and a delete included (GEN-ANSWER-001), what its author must write (GEN-ANSWER-002), and an unwritten delete or end (GEN-ANSWER-003); how a message is addressed, the (root) field option included (GEN-ADDRESS-001). C-0514, C-0515, C-0582, C-0648, C-0799, C-0864 and C-1070 are retired |
| `descriptor.feature` | What a component's description holds, for each kind, and that it is answered unchanged (rule GEN-DECLARE-001) |

Generic domain vocabulary only (`order`, `inventory`, `payment`,
`shipping`); scenario IDs are `@C-NNNN`, shared with the other framework
tiers.
