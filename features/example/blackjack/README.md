# Tier: blackjack rules

House-rule scenarios for the blackjack example: the wallet, the table's seats
and chips, playing a round, and the deterministic shoe. In-process tier only:
scenarios set up prior history (including the exact cards in the shoe) and
drive the aggregates directly. The cluster tier uses named shoe seeds instead
and lives in [`../blackjack-acceptance/`](../blackjack-acceptance/).

| File | Scope | IDs |
|------|-------|-----|
| `wallet.feature` | Wallet (the "wallet" aggregate, the "player" aggregate until decision 14.38): identity, deposits, withdrawals, buy-in holds, loyalty, round history, ledger rule L1 | EU-1400..1439 |
| `table.feature` | Table creation, seat holds and confirmation, leaving | EU-1440..1469 |
| `round.feature` | Betting, dealing, card values, turns and the decision points they record (TurnStarted), dealer play, settlement, reshuffling, L2 per round | EU-1470..1519 |
| `shoe.feature` | Golden vectors for the shuffle pinned in `cards.proto` | EU-1520..1529 |

Every scenario cites a house rule or ledger invariant from
[`RULES.md`](RULES.md) with `# Rule:`; `just check-rules` enforces it.

Protos: `proto/io/angzarr/examples/v1/`.
