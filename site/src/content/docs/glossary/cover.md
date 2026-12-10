---
title: Cover
---
# Cover

Identity and routing metadata for events and commands. The Cover tells the system where something belongs and how to route it.

## Structure

```protobuf
message Cover {
  string aggregate = 1;        // Aggregate name
  UUID root = 2;            // Aggregate root identifier
  string correlation_id = 3; // Cross-aggregate workflow ID
  Edition edition = 4;      // Timeline/branch identifier
}
```

## Fields

| Field | Purpose | Example |
|-------|---------|---------|
| `aggregate` | Aggregate (type) name | `"order"`, `"inventory"` |
| `root` | Aggregate instance | UUID |
| `correlation_id` | Workflow tracking | `"checkout-123"` |
| `edition` | Timeline branching | Main (unset) or an edition's per-stream fork |

## Addressing Patterns

**By root:** Single aggregate instance
```
Cover { aggregate: "order", root: <uuid> }
```

**By correlation:** All aggregates in a workflow
```
Cover { aggregate: "order", correlation_id: "checkout-123" }
```

**Both:** Specific instance within workflow
```
Cover { aggregate: "order", root: <uuid>, correlation_id: "checkout-123" }
```

## Default Values

When not specified, Angzarr uses defaults:
- **Event ID:** `{aggregate}:{root_id}:{sequence}`
- **Event source:** `angzarr/{aggregate}`
