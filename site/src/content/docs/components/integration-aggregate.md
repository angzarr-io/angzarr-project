---
title: Integration Aggregates
---

An **integration aggregate** joins several aggregates. It records how far some shared work has come, and decides what is next.

It is an ordinary [aggregate](/components/aggregate). There is no separate kind of component for it. Facts and commands feed it, it records events, and it sends nothing. [Policies](/components/policy) do the sending. The rules are `docs/design/integration-aggregates.md`.

---

## When to use one

| Use case | What to use |
|----------|-------------|
| One event always leads to the same message | A policy |
| The next step depends on what happened in several aggregates | An integration aggregate |
| Someone must be able to ask how far the work has come | An integration aggregate |
| A rule across streams (a unique username) | An integration aggregate |

Start with policies. Keep an integration aggregate small: it answers "how far are we?" and "what is next?". Rules about seats belong to the table, and rules about money to the wallet.

---

## How it works

```mermaid
flowchart LR
    T[Table] -->|events| P1[policy-table-buy-in]
    W[Wallet] -->|events| P2[policy-wallet-buy-in]
    P1 -->|facts| B[Buy-in]
    P2 -->|facts| B
    B -->|events| P3[policy-buy-in-wallet]
    B -->|events| P4[policy-buy-in-table]
    P3 -->|commands and facts| W
    P4 -->|commands and facts| T
```

- **In:** one policy for each aggregate that it joins. The policy turns an event into a fact. A fact has already happened, so it cannot be refused.
- **Out:** one policy for each aggregate that it asks something of. The policy turns an event of the integration aggregate into a command or a fact.
- **The root:** each event that the policies read carries what the root is made from. Here that is the buy-in's id. Where all of the work has one [correlation](/glossary/correlation-id), the root can be the correlation.
- **One at a time:** an aggregate takes one message at a time in each stream. Two facts that arrive together are decided one after the other.
- **No order between sources:** events of two aggregates arrive in any order. The first fact, whichever it is, meets an empty state.

The decision is saved before anything is sent. After a crash, a policy is handed the same saved event and sends the same messages under the same ids.

---

## Example: a buy-in

A buy-in needs a seat at the table and funds in the wallet. The contract is `proto/io/angzarr/examples/v1/buy_in.proto`.

| Event it follows from | Fact for the buy-in | The buy-in records | Then sent |
|-----------------------|---------------------|--------------------|-----------|
| Table: `SeatHeld` | `RecordSeatHeld` | `BuyInStarted` | `HoldFunds`, to the wallet |
| Wallet: `FundsHeld` | `RecordFundsHeld` | `BuyInFundsHeld` | `ConfirmSeat`, to the table |
| Table: `PlayerSeated` | `RecordPlayerSeated` | `BuyInSeated` | `CaptureFunds`, to the wallet |
| Wallet: `FundsCaptured` | `RecordFundsCaptured` | `BuyInCompleted` | nothing |

---

## Refusals

A target that refuses a command records nothing. The refusal comes back to the policy that sent the command, and that policy tells the integration aggregate with a fact. The aggregate then decides what to undo.

If the wallet refuses `HoldFunds`, `policy-buy-in-wallet` sends the buy-in `RecordFundsRefused`. The buy-in records `BuyInFailed`, and `policy-buy-in-table` releases the seat. An undo is sent as a fact, so it cannot be refused.

---

## Deletes, ends and shreds

A policy that follows a stream is told when that stream is deleted or ended, and when a subject in it is shredded. It may answer with a fact for the integration aggregate. It has only the root of that stream and the event, so it must be able to work out the root of the integration aggregate from them. What the integration aggregate has recorded stays.

---

## Deadlines

An aggregate asks the scheduler for an instant, and the scheduler sends it a fact when that instant is reached (`docs/design/scheduler.md`).

---

## Wrapped events

:::note[Designed, not built]
No runtime does this yet. Until one does, write the policy yourself.
:::

Many policies only copy an event into a fact. An aggregate that has a fact handler for another aggregate's event will be handed that event as a fact. angzarr supplies the policy that does it, and works it out from the handler. The root is the event's correlation. Write a policy of your own where the event needs translating or where the root is another one.

---

## Next Steps

- **[Policies](/components/policy)** — Stateless translation between aggregates
- **[Commands vs Facts](/features/facts)** — Commands, facts, and why an undo is sent as a fact
- **[Testing](/operations/testing)** — Testing with Gherkin
