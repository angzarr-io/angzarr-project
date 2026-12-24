---
title: Integration Aggregate
---
# Integration Aggregate

An ordinary [aggregate](/glossary/aggregate) whose purpose is to join several others. It records how far some shared work has come, and decides what is next.

[Policies](/glossary/policy) on the aggregates it joins feed it with [facts](/features/facts). It records [events](/glossary/event). Policies that follow its stream send [commands](/glossary/command) and facts. It sends nothing itself.

Other frameworks use a **process manager** for this. Angzarr has no such component.

Use one when you need to:
- Decide the next step from what happened in several aggregates
- Keep the state of work that crosses aggregates

[Learn more](/components/integration-aggregate)
