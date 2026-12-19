---
title: Commands vs Facts
---
This document explores a fundamental tension in event-sourced systems: the difference between **commands** (requests that can be rejected) and **facts** (external realities that must be recorded).

---

## The Problem

In traditional CQRS/ES, the flow is clear:

```text title="illustrative - command flow"
Client → Command → Aggregate → Accept/Reject → Event
```

Commands express *intent*. The aggregate validates business rules and either:
- **Accepts**: Emits events recording what happened
- **Rejects**: Returns an error

But what happens when the thing has *already happened*? Consider:

| Scenario | Source | Can You Reject It? |
|----------|--------|-------------------|
| Stripe processed a payment | External webhook | No — money moved |
| FedEx delivered the package | External tracking | No — it's delivered |
| Game timer expired | Clock/scheduler | No — time passed |
| Regulatory ruling issued | Legal system | No — it's binding |

These aren't requests. They're **facts about external reality**. The aggregate can't reject them — the world has already changed.

---

## The Terminology Problem

Traditional CQRS conflates two distinct concepts:

| Concept | Traditional Term | Actual Meaning |
|---------|-----------------|----------------|
| Request for action | Command | "Please do X" — rejectable |
| Notification of fact | Command | "X happened" — not rejectable |

When a policy receives `PaymentProcessedByStripe` and needs to inform the Order aggregate, it sends a "command" like `RecordPayment`. But this isn't really a command — the aggregate can't refuse to acknowledge that payment occurred.

This creates awkward patterns:
- Aggregates with commands that "can never fail"
- Validation logic that always returns success
- Optimistic concurrency that doesn't make sense (sequence numbers guard against concurrent *decisions*, not concurrent *fact recording*)

---

## How Other Frameworks Handle This

### The Decider Pattern (Jérémie Chassaing)

The [Functional Event Sourcing Decider](https://thinkbeforecoding.com/post/2021/12/17/functional-event-sourcing-decider) separates concerns:

```text title="illustrative - decider pattern"
decide: Command → State → Event list    # Decision logic
evolve: State → Event → State           # State transitions
```

Some implementations extend this with a separate path for facts:

```text title="illustrative - fact recording path"
record: Fact → State → Event list       # No validation, just acknowledge
```

### Martin Fowler's Recording Pattern

From [Event Sourcing](https://martinfowler.com/eaaDev/EventSourcing.html):

> "Turn the interaction into events at the boundary of the system and use the record of events to remember what happened."

External interactions become `*Recorded` events:
- `PaymentReceived` (internal decision)
- `ExternalPaymentRecorded` (external fact)

### Anti-Corruption Layer

Many systems use an [ACL](https://learn.microsoft.com/en-us/azure/architecture/patterns/anti-corruption-layer) to translate external facts into internal domain concepts at the system boundary, before they reach aggregates.

---

## Angzarr's Solution

Angzarr gives a fact its own book and its own verb (decisions 14.119 and 14.121). A command travels in a `CommandBook` through the coordinator's `Handle`, `HandleAsync` or `HandleSync`, which answer accepted or refused; a fact travels in a `ReferenceBook` through `Record` or `RecordSync`, which answer accepted only, so a refused fact cannot be represented. Each page carries a provenance oneof: a command's is `client` (with its `Handling`) or `produced`; a fact's is `external` (its `FactOrigin`) or `produced`.

### Commands vs Facts

| Message | Book and provenance | Declared by | Can be refused | Sequence |
|---------|------|-------------|----------------|----------|
| Command (client) | `CommandBook`, provenance `client` | `(command)` | Yes, typed refusals only | Optional expected sequence, judged by the command's conflict mode |
| Command (policy) | `CommandBook`, provenance `produced` | `(command)` | Yes, back through the policy's `ReactToRefusal` | None: appended at the head the destination loaded |
| Fact (external) | `ReferenceBook`, provenance `external` (its `FactOrigin`) | `(fact)` | No | None: appended at the head the coordinator loaded |
| Fact (policy) | `ReferenceBook`, provenance `produced` | `(fact)` | No | None: appended at the head the coordinator loaded |

Each kind reaches its own handler call, `CommandHandlerService.Handle` for a command and `CommandHandlerService.Record` for a fact (decision 14.121), and the generated code uses `#[handles_cmd]` for a command, returning `Result<Emit<S>, Refuses<..>>`, and `#[handles_fact]` for a fact, returning `Result<FactEmit<S>, Bug>`: the message's option decides which. A fact's failure is a `Bug` only, so it holds no refusal. Converting a message between `(command)` and `(fact)` changes its option, its attribute and its signature.

When the coordinator receives a fact:
1. **Validation** — an `external` provenance requires a non-empty `external_id` (a fact has no `Handling` to set)
2. **Idempotency** — its `fact_id` is derived from its provenance, so a redelivery to the same stream is answered `DUPLICATE`, like any command
3. **Handle** — the fact's handler records it (possibly with events that flag it, e.g. a payment for an unknown order) and never refuses it
4. **Append** — at the head the coordinator loaded, like any input; a lost race re-runs it on the new head, and at the race re-run cap its sender is answered `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` and retries

A failing fact handler is a bug, not a refusal. A fact is never refused, and a fact that is not recorded is not dropped: it is answered an error status and its sender retries it (decision 14.120). A client that sends one holds it and decides; nothing of it is dead-lettered. A fact an event handler sent is retried by that handler's coordinator, holding its position while it retries, but never for ever: within a short bound (the retry policy's cap) when the destination's own bug fails it (an undeclared event, a fold that fails), and a longer one with backoff (by default 24 hours, delays of up to 15 minutes) for a transient cause (an unreachable destination, a lost race, a stream not forked in the edition). At its bound it is dead-lettered and alerted, and the sender's position moves on. That fact is parked, not lost: redriven from the dead letter queue, it is recorded (decisions 14.147 and 14.148). A short outage costs only the delay. One to an edition that has ended is logged and skipped. A fact rejected as malformed is its sender's bug.

### Protocol Structure

```protobuf file=proto/io/angzarr/v1/types.proto region=command_page
```

```protobuf file=proto/io/angzarr/v1/types.proto region=fact_page
```

Where a fact came from rides on its page's provenance (`external`, a `FactOrigin { external_id, description }`, or `produced`) and is copied onto every event the fact produces (`EventMeta.causation`'s fact arm), so the audit trail shows which events were externally sourced. The rules are `docs/design/pipeline.md` §6 and §7.

### Flow Comparison

**Policy flow (a command for another aggregate):**
```text title="illustrative - policy command flow"
Policy receives: OrderCompleted
Policy emits:    Output { root, command: StartFulfillment, cause } (no ids, no Handling)
Coordinator:     Stamps command_id, correlation, produced provenance → Handle (a CommandBook)
Destination:     Handle → Accept (events at its head) / Refuse (ReactToRefusal: outputs, a compensation fact back to the source among them)
```

**External fact flow (webhook):**
```text title="illustrative - fact flow"
Stripe webhook: RecordPayment fact
               - external.external_id = "pi_xxx"
               - external.description = "Stripe webhook"
Coordinator:   Record (a ReferenceBook) → derive fact_id → deduplicate → append at head → publish
```

Downstream consumers (policies, projectors, process managers) see the events a fact produces like any other events, with ordinary sequence numbers.

### Benefits

1. **Semantic clarity**: Facts are not commands. The type system reflects reality.

2. **No fake validation**: Aggregates don't need "commands that can't fail."

3. **Correct concurrency**: Facts carry no expected sequence, so they are never stale — they're recorded at the current head.

4. **Idempotency by design**: External IDs naturally deduplicate (Stripe payment ID, tracking number, etc.).

5. **Audit trail accuracy**: Events record their fact origin, externally sourced vs internally decided.

---

## When to Use Each

### Use Commands when:

- The aggregate is making a **decision**
- Business rules can **reject** the request
- A stale decision should be **refused** (an expected sequence, checked by the coordinator)
- The source is an internal actor with intent

**Examples:**
- `CreateOrder` — validate inventory, customer status
- `ReserveFunds` — check available balance
- `PlaceBet` — validate game state, bet limits

### Use Facts when:

- Something **already happened** in the external world
- The aggregate must **acknowledge**, not decide
- Several deliveries of the same fact should **deduplicate**
- The source is an external system or physical reality

A fact is named in the imperative, as a request to record what happened
(`Record<Something>`); the event it records is named in the past tense.

**Examples:**
- `RecordPayment` — Stripe confirmed payment (recorded as `PaymentRecorded`)
- `RecordDelivery` — FedEx tracking update (recorded as `DeliveryRecorded`)
- `RecordGameTimeExpiry` — clock exhausted (recorded as `GameTimeExpired`)
- `RecordRegulatoryHold` — compliance system action (recorded as `RegulatoryHoldPlaced`)

---

## Policies Send What the Destination Declares

A policy emits, for each type, the arm its destination declares: a **Command** for a type declared `(command)`, which the destination may refuse, and a **Fact** for a type declared `(fact)` (its own option, decision 14.91), which the destination records and never refuses. The policy's generated code picks the arm (`Output.body`); business code never does. An output is only a Cover naming its root, a payload and its cause, so its coordinator stamps either arm the same Cover aggregate and edition and the same identity (the reaction's derived id, commands and facts counted together, and the `produced` provenance naming the trigger) and sends a command as a `CommandBook` through `Handle`, a fact as a `ReferenceBook` through `Record`: a policy sets neither the id nor the provenance. When a target refuses one of its commands, the refusal comes back to the policy's refusal callback, which answers with outputs as `React` does; a compensation back to the source is a fact among them (see [Policies: Refusals](/components/policy#refusals)).

---

## Related Concepts

- [Command](/glossary/command) — Requests that may be rejected
- [Event](/glossary/event) — Immutable records of what happened
- [Policy](/glossary/policy) — Aggregate bridges that emit commands and facts
- [Sequence](/glossary/sequence) — Optimistic concurrency for commands

---

## Further Reading

- [Functional Event Sourcing Decider](https://thinkbeforecoding.com/post/2021/12/17/functional-event-sourcing-decider) — Jérémie Chassaing
- [Internal and External Events](https://event-driven.io/en/internal_external_events/) — Oskar Dudycz
- [Commands & Events: What's the difference?](https://codeopinion.com/commands-events-whats-the-difference/) — CodeOpinion
- [Martin Fowler - Event Sourcing](https://martinfowler.com/eaaDev/EventSourcing.html)
- [Anti-Corruption Layer](https://learn.microsoft.com/en-us/azure/architecture/patterns/anti-corruption-layer) — Azure Architecture
