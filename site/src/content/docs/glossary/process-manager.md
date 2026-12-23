---
title: Process Manager
---
# Process Manager

Multi-aggregate orchestrator: events in; its own events, commands and facts out. Stateful correlation via correlation ID.

**Abbreviation:** `pmg`

A process manager is an event handler with its own state and its own stream, rooted at the correlation ID. The PM tracks the state of a specific cross-aggregate business process. It takes events only, from one or more aggregates, and never a command or a fact. It answers its own events, recorded on its own stream, and the commands and facts it sends; its step is done when the bus has taken them (decision 14.194). It runs one turn at a time per instance. A refusal of a command it sent comes back to its refusal callback, as the fact `RecordRefusal`; compensation is its decision, sent as facts (decision 14.118).

Use a process manager when you need to:
- Gather what happened in several aggregates (their events)
- Maintain workflow state across aggregate boundaries
- Coordinate complex multi-step business processes
