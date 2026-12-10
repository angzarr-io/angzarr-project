---
title: Bounded Context
---
# Bounded Context

A semantic boundary within which a domain model is defined and applicable. Terms have specific, unambiguous meanings within a bounded context. This is a **solution-space** concept defined by shared [ubiquitous language](https://martinfowler.com/bliki/UbiquitousLanguage.html) and team ownership.

## DDD Definition

From Eric Evans: A bounded context "explicitly defines the context within which a model applies... keep the model strictly consistent within these bounds."

Key characteristics:
- **Linguistic boundary**: Same words have consistent meaning within the context
- **Team ownership**: Typically owned by one team
- **Multiple aggregates**: Contains all aggregates that share the ubiquitous language
- **Model consistency**: Internal model is unified, no contradictions

## Not Directly Modeled in Angzarr

Angzarr does **not** model bounded contexts. It models [aggregates](/glossary/aggregate): an angzarr aggregate is DDD's aggregate type (`player`, `table`), with its own streams, one per [root](/glossary/aggregate-root) (an aggregate instance).

**The relationship:**
- **Domain → Bounded Contexts**: the DDD domain is the whole business; it is split into bounded contexts.
- **Team → Bounded Context**: 1:many possible, but **discouraged**. Language shifts between related contexts cause confusion—a team context-switching between "Order" (e-commerce) and "Order" (fulfillment) will make mistakes.
- **Bounded Context → Aggregates**: 1:many. A bounded context is one model's boundary and holds several aggregates.
- **Aggregate → Roots**: 1:many. Each root is one instance of the aggregate, with its own stream.

```mermaid
flowchart LR
    Domain --"1:many"--> BC[Bounded Context]
    Team --"1:many<br/>(discouraged)"--> BC
    BC --"1:many"--> Aggregates
    Aggregates --"1:many"--> Roots
```

Prefer one team per bounded context. When a team must own multiple contexts, make the language boundaries explicit and minimize context-switching.

Teams track bounded context membership via K8s labels, not framework enforcement.

**Example:** In a poker system, a "Game Operations" bounded context (one team, shared language) might contain:
- the `player` aggregate
- the `table` aggregate
- the `hand` aggregate

These are three Angzarr aggregates within one bounded context.

## Implications

### For Policies

Policies connect Angzarr aggregates. Whether a policy is an ACL depends on whether it crosses bounded context boundaries:

| Policy Type | Crosses BC? | Translation? | Example |
|-----------|-------------|--------------|---------|
| Internal coordination | No | Minimal—shared language | `table` → `hand` within Game Ops |
| Anti-Corruption Layer | Yes | Heavy—different languages | Game Ops → Payments |

The code looks similar; the semantic weight differs. Use infrastructure tagging to distinguish:

```yaml
# Helm values or K8s labels
labels:
  angzarr.io/bounded-context: "game-ops"
  angzarr.io/policy-type: "acl"  # or "internal"
```

This enables:
- Querying all ACLs: `kubectl get pods -l angzarr.io/policy-type=acl`
- Grouping by bounded context in dashboards
- Policy enforcement (e.g., ACLs require additional review)

### For Team Organization

Bounded contexts should align with team ownership. When planning Angzarr deployments:
1. Identify your bounded contexts (team/language boundaries)
2. Map Angzarr aggregates to contexts
3. Policies within a context = internal; across contexts = ACLs
4. Thick ACLs suggest misaligned boundaries

## References

- Martin Fowler, "[BoundedContext](https://martinfowler.com/bliki/BoundedContext.html)"
- Eric Evans at DDD Europe 2019, "[Defining Bounded Contexts](https://www.infoq.com/news/2019/06/bounded-context-eric-evans/)"
- [Aggregate glossary entry](/glossary/aggregate) for Angzarr's concept
