---
title: Projection
---
# Projection

A query-optimized read model built by a [projector](/glossary/projector) from event streams. Projections are the "read side" of [CQRS](/glossary/cqrs).

## Characteristics

- **Derived:** Built from events, not the source of truth
- **Generally disposable:** Can be rebuilt by replaying events. A projection over a very long history (a long-lived root with millions of events, slow projection storage) may be impractical to rebuild; how it is salvaged or migrated is its projector's business logic
- **Optimized:** Structured for specific query patterns
- **Eventually consistent:** May lag behind writes

## Examples

| Events | Projection | Query Pattern |
|--------|------------|---------------|
| `OrderCreated`, `ItemAdded` | Order summary table | Get order by ID |
| `PlayerRegistered`, `FundsDeposited` | Player balance view | Get current balance |
| `HandStarted`, `BetPlaced` | Active hands dashboard | List active hands |

## Projection vs Event Store

| Aspect | Projection | Event Store |
|--------|------------|-------------|
| Source of truth | No | Yes |
| Structure | Query-optimized | Append-only log |
| Rebuildable | Yes (replay events) | No (is the source) |
| Consistency | Eventually | Immediately |

## In Angzarr

Projectors output to:
- Databases (PostgreSQL, Redis)
- APIs (REST endpoints)
- Files (reports, exports)
- External systems (webhooks, queues): never raw domain events, but the system's own versioned integration events, each carrying state plus a version, which the projector's business code maps from events

The write side never reads a projection: an aggregate takes what it needs as events, facts or its command's context.
