---
title: Command
---
# Command

A request to perform an action. Commands express intent and **may be rejected** if business rules are violated.

## Naming Convention

Commands use **imperative** naming - they tell the system what to do:
- `CreateOrder`
- `ReserveStock`
- `RegisterPlayer`
- `DepositFunds`

## Command vs Event

| Aspect | Command | Event |
|--------|---------|-------|
| Tense | Imperative (do this) | Past (this happened) |
| Rejection | Can be rejected | Cannot be rejected |
| Validation | Validated by aggregate | Already validated |
| Example | `CreateOrder` | `OrderCreated` |

## In Angzarr

Commands are wrapped in a [CommandBook](/glossary/command-book) containing exactly one command:
- The command payload
- Its identity: a `command_id` and a `correlation_id`
- `Handling`: the optional expected sequence (`ExpectedSequenceMismatch` when the stream has moved), on client commands only

A policy's reaction command is not a CommandBook: its coordinator delivers it as a `ReactionDelivery`, with its derived id, its trigger's correlation and its trigger as causation, and no Handling.

Reaction commands come from policies and process managers. A process manager takes events only, never a command; its commands go through its transactional outbox. A target that refuses a reaction command records nothing. The sender's refusal callback (`ReactToRefusal`) answers the refusal as it answers an event, with outputs: a policy's to any aggregate its `sends` lists, a compensation fact back to its source among them (see [Policies](/components/policy)); a process manager's with its own events and outputs. There is no compensation channel: compensation is the sender's decision, sent as facts.

A command names a business intent (`RelocateCustomer`), not a field edit (`UpdateCustomer`).

## Commands vs Facts

Not all messages to aggregates are rejectable requests. External realities (payments processed, packages delivered) are **facts** that must be recorded, not decided upon.

Angzarr distinguishes these by the page's body arm: a `Command` or a [`Fact`](/components/commands-vs-facts), declared by its own option, `(command)` or `(fact)`. A fact's `command_id` is derived from its origin, so a redelivery is deduplicated. This preserves semantic clarity: commands request decisions, facts notify of external reality.
