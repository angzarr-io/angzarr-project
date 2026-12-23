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
- `Handling`: the optional expected sequence (`ExpectedSequenceMismatch` when the stream has moved), on client commands only; an event handler's command states its own in the page's `expected_sequence`

A policy's or process manager's command travels in a CommandBook too, its page's provenance the `produced` arm: its coordinator stamps its derived id, its trigger's correlation, and the provenance naming the trigger as causation, the sending component and the causation depth. `Handling` exists only in a client's provenance, so a produced command carries none (decision 14.119).

Reaction commands come from policies and process managers. A process manager takes events only, never a command. A target that refuses a reaction command records nothing. The sender's refusal callback (a policy's `HandleRefusal`; a process manager's, by the fact `RecordRefusal`) answers the refusal as it answers an event, with outputs: a policy's to any aggregate its `sends` lists, a compensation fact back to its source among them (see [Policies](/components/policy)); a process manager's with its own events and outputs. There is no compensation channel: compensation is the sender's decision, sent as facts.

A command names a business intent (`RelocateCustomer`), not a field edit (`UpdateCustomer`).

## Commands vs Facts

Not all messages to aggregates are rejectable requests. External realities (payments processed, packages delivered) are **facts** that must be recorded, not decided upon. A fact is named in the imperative too, as a request to record (`RecordPayment`), never refused.

Angzarr keeps them apart from the type up: a message is declared by its own option, `(command)` or `(fact)`; a command travels in a `CommandBook` through `Handle`, and a [fact](/components/commands-vs-facts) in a `ReferenceBook` through `Record`, which answers accepted only (decisions 14.119 and 14.121). A fact's `fact_id` is derived from its provenance, so a redelivery is deduplicated. This preserves semantic clarity: commands request decisions, facts notify of external reality.
