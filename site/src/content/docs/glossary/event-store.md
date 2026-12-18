---
title: Event Store
---
# Event Store

An append-only database that stores events. The event store is the **source of truth** for aggregate state.

## Characteristics

- **Append-only:** Events are never modified or deleted. History is ended (an edition), superseded (a compensating event) or shredded (crypto-shredding: a person's data kept in their own aggregate, encrypted with that aggregate's keys, the keys destroyed on an erasure request, the approach angzarr takes to GDPR erasure)
- **Ordered:** Events have sequence numbers within each stream; there is no order across streams
- **Immutable:** Once written, events cannot change
- **Complete:** Contains full history of all state changes

## In Angzarr

Angzarr supports multiple event store backends:
- PostgreSQL (recommended for production)
- SQLite (local development/testing)
- Redis (high-throughput scenarios)
- NATS JetStream (distributed)

## Operations

| Operation | Description |
|-----------|-------------|
| Append | Add new events with sequence validation |
| Read by root | Get all events for an aggregate |
| Read by correlation | Get events across aggregates in a workflow |
| Temporal query | Get events at a point in time |

## Relationship to Read Models

The event store is the write side. [Projectors](/glossary/projector) consume events and build read-optimized [projections](/glossary/projection) for queries.
