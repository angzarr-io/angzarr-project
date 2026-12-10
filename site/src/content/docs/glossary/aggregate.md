---
title: Aggregate
---
# Aggregate

A cluster of domain objects treated as a single unit for data changes. The aggregate is the **consistency boundary**—all invariants within it are enforced in a single transaction.

**Abbreviation:** `agg`

## DDD Definition

Vaughn Vernon defines it: "A properly designed Aggregate is one that can be modified in any way required by the business with its invariants completely consistent within a single transaction."

Key properties:
- **Consistency boundary**: Everything inside must be consistent after each transaction
- **Root entity**: External references only go through the [aggregate root](/glossary/aggregate-root)
- **Transactional unit**: Only one aggregate is modified per transaction

## In Angzarr

An angzarr aggregate is DDD's aggregate **type**: a named kind of thing (`order`, `inventory`, `player`) with its own streams, one per [root](/glossary/aggregate-root) (an aggregate instance). Its name is the first part of every stream's identity ([Cover](/glossary/cover): aggregate, edition, root), never contains `:`, and is its unit of deployment and routing: one command handler, one coordinator, its own DLQ topic. Components are named after it (`agg-{aggregate}`).

Aggregates are the core building blocks:
- Receive commands from clients or other components
- Validate business rules against current state
- Never read a projection: data that lives in the angzarr system comes in as events, facts or the command's context
- May read an outside system (an API) for decision-making, bounded by a timeout with a fast fallback (refuse, or answer `UNAVAILABLE`)—but only *read*, never write
- Emit events that represent state changes
- Are identified by a [root ID](/glossary/aggregate-root) within their aggregate

Side effects to external systems belong in [projectors](/glossary/projector), not aggregates.

## Aggregates and Bounded Contexts

An aggregate is **not** a bounded context. A bounded context is one model's boundary, with its own ubiquitous language, and holds several aggregates; Angzarr does not model it (see [Domain](/glossary/domain) for the DDD terms).

| | Angzarr aggregate | DDD bounded context |
|---|---|---|
| **Scope** | One aggregate type | Several aggregates sharing a language |
| **Purpose** | Consistency boundary, deployment unit, routing | Linguistic boundary, team ownership |
| **Modeled by** | Angzarr directly | Organization, not modeled |

**Example:** in a poker system, a "Game Operations" team might own the `player`, `table` and `hand` aggregates: three aggregates in one bounded context, because one team owns them with a shared language.

Policies between aggregates of one bounded context are internal coordination: the aggregates share a language, and no translation is needed. Policies crossing bounded contexts are anti-corruption layers: they translate between languages, and a thick translation layer signals a modeling problem. The policy's *code* looks the same either way.

### Bounded Context Membership

Track which aggregates belong to which bounded context with infrastructure labels:

```yaml
# K8s labels on aggregate deployments
labels:
  angzarr.io/bounded-context: "game-ops"
  angzarr.io/aggregate: "player"

# On policies, also indicate type
labels:
  angzarr.io/policy-type: "acl"      # crosses BC boundary
  # or
  angzarr.io/policy-type: "internal" # within BC
```

This makes bounded context membership queryable and enables policy enforcement without framework-level modeling.

## Sizing Guidance

Aggregates should be:
- **Large enough** to enforce their invariants without runtime dependencies on other aggregates
- **Small enough** that unrelated updates don't compete for locks

Common anti-patterns:
- **Too small**: Aggregate can't make decisions alone, requires orchestration across aggregates for every operation
- **Too large**: Aggregate becomes a bottleneck, unrelated changes conflict

The test: **Can this aggregate enforce its business rules without calling out?** If it needs synchronous coordination with another aggregate, either the boundary is wrong or the invariant is shared (and should be in one aggregate).

## References

- Vaughn Vernon, "[Effective Aggregate Design](https://www.dddcommunity.org/library/vernon_2011/)"
