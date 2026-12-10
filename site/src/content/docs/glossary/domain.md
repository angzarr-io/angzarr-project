---
title: Domain
---
# Domain

**In DDD:** the whole business: the subject area the software serves (a casino, an airline, an insurer). It is the problem space, not a code construct. Angzarr does not model it.

## The DDD Terms and Angzarr

| DDD term | What it is | In Angzarr |
|----------|------------|------------|
| **Domain** | The whole business | Not modeled |
| **Subdomain** | A business capability within it (core, supporting, generic) | Not modeled |
| **Bounded context** | One model's boundary, with its own ubiquitous language; it holds several aggregates | Not modeled; tracked by labels |
| **Aggregate** (type) | A consistency boundary: one kind of thing whose invariants hold in one transaction | An angzarr [aggregate](/glossary/aggregate) (`player`, `table`) |
| **Aggregate root** (instance) | One instance of an aggregate | A [root](/glossary/aggregate-root): one stream of that aggregate |

```mermaid
flowchart LR
    Domain --"1:many"--> BC[Bounded Context]
    BC --"1:many"--> Aggregates
    Aggregates --"1:many"--> Roots
```

**Example:** a poker business (the domain) might have a "Game Operations" bounded context, owned by one team with one language, holding the `player`, `table` and `hand` aggregates; each table in play is one root of the `table` aggregate.

## Why Angzarr Models Only Aggregates

Angzarr models what it can enforce: aggregate boundaries, event streams, deployment units. It deliberately does *not* model domains or bounded contexts because:

1. Bounded contexts are organizational/team constructs
2. They're defined by shared language, not code structure
3. They change as organizations evolve
4. Enforcing them in infrastructure would be overly rigid

Track which aggregates belong to which bounded context with infrastructure labels; see [Aggregate](/glossary/aggregate#bounded-context-membership).

## References

- Eric Evans, *Domain-Driven Design* (2003)
- Martin Fowler, "[BoundedContext](https://martinfowler.com/bliki/BoundedContext.html)"
- [Bounded Context glossary entry](/glossary/bounded-context)
