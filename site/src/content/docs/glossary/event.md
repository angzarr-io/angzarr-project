---
title: Event
---
# Event

An immutable fact that something has occurred. Events represent state changes that **have already happened** and cannot be rejected.

## Naming Convention

Events use **past tense** naming - they describe what happened:
- `OrderCreated`
- `StockReserved`
- `PlayerRegistered`
- `FundsDeposited`

## What an Event Carries

Intent plus result: the fields that say what happened, and the resulting value of each attribute it changed (`FundsDeposited { amount, bankroll_after }`). Never the whole state, and never a private field. A consumer that keeps state applies the result only if the event's stream sequence is newer than the one it holds, so a duplicate delivery is harmless.

Events evolve by adding fields; a field's meaning never changes, and readers ignore fields they do not know. Raw events never leave the system: what goes outside is a projector's integration events.

## Event vs Command vs Fact

| Aspect | Event | Command | Fact |
|--------|-------|---------|------|
| Tense | Past | Imperative | Imperative: a request to record (`Record<Something>`) |
| Persisted | Yes | No (transient) | No: the events its handler records are |
| Sequenced | Yes | Optional expected sequence | Never: appended at the loaded head |
| Rejectable | No | Yes | No |
| Example | `OrderCreated` | `CreateOrder` | `RecordPayment` (from Stripe), recorded as `PaymentRecorded` |

## In Angzarr

Events are wrapped in an [EventPage](/glossary/event-page) containing:
- Its body: the aggregate's `event` (an `Any`), or a framework `meta_event` (the end of a stream), which business code never sees
- Sequence number (position in the stream)
- `EventMeta`: its causation, correlation, `recorded_at` and rules version

Events are stored in the [Event Store](/glossary/event-store) and are the source of truth for aggregate state.

## Internal vs External Events

Events can originate from:
- **Internal decisions**: Aggregate processed a command and decided to emit events
- **External facts**: An external system reporting something that already happened (or a compensation a policy or process manager sends after a refusal)

An external fact travels in a `ReferenceBook` through `Record`, its page's provenance the `external` arm, a `FactOrigin` (see [Commands vs Facts](/components/commands-vs-facts)). That provenance is copied onto every event it produces (`EventMeta.causation`'s fact arm), and its `fact_id` is derived from the origin's `external_id`, enabling:
- Deduplication of redeliveries to the same stream
- Traceability from the external system to the events it caused
- Ordinary sequence numbers on those events, for every downstream consumer
