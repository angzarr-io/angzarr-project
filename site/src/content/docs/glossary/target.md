---
title: Target
---
# Target

A subscription filter specifying which events a component receives. Combines an aggregate name with optional event type filters.

## Structure

```protobuf
message Target {
  string aggregate = 1;           // Aggregate to subscribe to
  repeated string types = 2;   // Event types (empty = all)
}
```

## Configuration

**Environment variable:**
```bash
# Format: aggregate:Type1,Type2;aggregate2:Type3
ANGZARR_SUBSCRIPTIONS="order:OrderCreated,OrderCompleted;inventory"
```

## Filter Semantics

| Configuration | Events Received |
|---------------|-----------------|
| `order` | All events from order aggregate |
| `order:OrderCreated` | Only OrderCreated from order |
| `order:OrderCreated,OrderCancelled` | Both types |

## Use by Component Type

| Component | Typical Target |
|-----------|---------------|
| Policy | One or more aggregates, specific events |
| Process Manager | Multiple aggregates |
| Projector | Single aggregate, all or specific events |
