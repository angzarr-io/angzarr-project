---
title: Policy
---
# Policy

Aggregate bridge component. Events from one or more source aggregates in, commands and facts for other aggregates out. Stateless translation; across bounded contexts, the anti-corruption layer.

A policy has any number of sources (decision 14.118); a policy should be single-target, with one policy per target type (guidance, not enforced; decision 14.180). Anything that needs state is a [process manager](/glossary/process-manager).

Policies should contain minimal logic — just enough to map fields and construct target commands. If you need conditionals or business rules, that logic belongs in the source aggregate.

Policies are stateless — each event is processed independently with no memory of previous events.

## Output

A policy's business code emits what its destination declares: a **command** for a type declared `(command)`, a **fact** for one declared `(fact)` (decision 14.69). Each output is a Cover naming its root, a payload and its cause; the policy's coordinator stamps the Cover's aggregate and edition and the output's identity (its causation, a derived command id and the trigger's correlation) and delivers it, again and again until its destination answers (decision 14.195).

When a target refuses one of its commands, the policy's one refusal callback answers as `React` does: outputs to any aggregate its `sends` lists. A compensation back to the source is one such output, a fact of the source aggregate addressed to the trigger's root, so the source's fact must be in the policy's `sends`.

See [Policies](/components/policy) and [Commands vs Facts](/components/commands-vs-facts).
