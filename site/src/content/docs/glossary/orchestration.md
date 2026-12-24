---
title: Orchestration vs Choreography
---
# Orchestration vs Choreography

Two fundamental patterns for coordinating distributed workflows.

## Orchestration

One place (an integration aggregate) decides each step of the workflow:

```mermaid
flowchart LR
    O["Orchestrator<br/>(Integration Aggregate)"] -->|events| P[Policies]
    P --> A[Aggregate A]
    P --> B[Aggregate B]
    P --> C[Aggregate C]
```

**Characteristics:**
- Central control point
- Explicit workflow definition
- Easier to understand/debug
- Single point of failure

**In Angzarr:** an [integration aggregate](/glossary/integration-aggregate) records each next step as its own event, and [policies](/glossary/policy) that follow it turn those events into commands and facts.

## Choreography

Components react independently to events:

```mermaid
flowchart LR
    A[Aggregate A] -->|event| B[Aggregate B]
    B -->|event| C[Aggregate C]
    B -->|event| D[Aggregate D]
```

**Characteristics:**
- Decentralized control
- Loose coupling
- Harder to trace workflows
- More resilient

**In Angzarr:** Multiple policies can create choreographed behavior by each reacting to different events.

## When to Use Each

| Scenario | Pattern |
|----------|---------|
| Complex multi-step workflow | Orchestration (integration aggregate) |
| Simple translation between aggregates | Choreography (Policy) |
| Independent reactions | Choreography |
| Need central monitoring | Orchestration |
| Maximum decoupling | Choreography |

## Hybrid Approach

Angzarr supports combining both:
- Policies for explicit translation between aggregates
- Multiple policies reacting to same events (choreography)
- Integration aggregates for complex orchestration
