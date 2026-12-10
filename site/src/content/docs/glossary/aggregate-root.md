---
title: Aggregate Root
---
# Aggregate Root

The entry point entity for an [aggregate](/glossary/aggregate), and in Angzarr the identity of one aggregate instance: an aggregate is the type (`order`), a root is one instance of it, with its own stream. All external references must go through the root—no direct access to internal entities.

## In Angzarr

- Called `root` in the [Cover](/glossary/cover) structure
- Always a UUID (not a domain-specific ID like `order_id`)
- Combined with aggregate name forms the unique identity: `{aggregate}:{root_id}`

**Example:** An order aggregate has root ID `550e8400-e29b-41d4-a716-446655440000`. Its full identity is `order:550e8400-e29b-41d4-a716-446655440000`.

## DDD Relationship

The aggregate root is standard DDD terminology. From Evans:
- A cluster of domain objects treated as a single unit for data changes
- External entities can only hold references to the root
- The root controls access to internals and enforces invariants

The root ID is stable for the lifetime of the aggregate. Events reference the root ID in their [Cover](/glossary/cover), enabling event sourcing and replay.
