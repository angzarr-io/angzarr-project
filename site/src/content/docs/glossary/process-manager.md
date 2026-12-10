---
title: Process Manager
---
# Process Manager

Multi-domain orchestrator: events in; its own events, commands and facts out. Stateful correlation via correlation ID.

**Abbreviation:** `pmg`

A process manager is an event handler with its own state and its own stream, rooted at the correlation ID. The PM tracks the state of a specific cross-domain business process. It takes events only, from one or more domains, and never a command or a fact. It answers its own events, recorded on its own stream, and the commands and facts it sends, which go through a transactional outbox: written with its events, then sent. A refusal of a command it sent comes back to its refusal callback (`ReactToRefusal`); compensation is its decision, sent as facts (decision 14.118).

Use a process manager when you need to:
- Gather what happened in several domains (their events)
- Maintain workflow state across domain boundaries
- Coordinate complex multi-step business processes
