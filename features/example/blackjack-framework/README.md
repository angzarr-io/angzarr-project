# Tier: blackjack framework concepts

Framework concepts — translators (policies), the buy-in (an integration aggregate), the
wallet-ledger and table-ledger projectors, snapshots, a stateful bot playing a seat and conflict modes — demonstrated through
the blackjack components. In-process tier only: these scenarios observe
internals (what a translator emits, a buy-in's progress, a rebuilt read
model) that the cluster does not expose.

| File | Scope | IDs |
|------|-------|-----|
| `policy.feature` | One settled round feeding the table-to-wallet translator: a round result and loyalty points per seat | EU-1530..1549 |
| `buying_in.feature` | Buy-in steps, ignoring foreign and repeated news, rebuilding progress | EU-1550..1564 |
| `projector.feature` | The wallet ledger and the table ledger, each from its own aggregate only (decision 14.96), the not-seen answer, idempotent replay and rebuild per ledger | EU-1565..1579, EU-1613 |
| `snapshot.feature` | Rebuild from snapshot equals full replay | EU-1590..1599 |
| `bot_play.feature` | A player bot playing a seat (decision 14.38): a driver seats it without a buy-in; TurnStarted becomes DecideMove, MoveDecided becomes Hit / Stand / DoubleDown, until the hand stands, busts or doubles | EU-1600..1619 |
| `conflict_modes.feature` | A lobby profile edited from stale screens (decision 14.122): COMMUTATIVE edits pass when every change since commutes and are sent back when one does not; every edit decided on the profile as it is now; an AGGREGATE_HANDLES reorder merging the changes since | EU-1620..1625 |

`session.feature` (EU-1580..1589, a whole session across every component, run in the in-process test tier) and the
top-up, fact, compensation, buy-in failure, retraction and lasting-snapshot
scenarios of the earlier spec wait on rulings; each is listed, by ID, in
[`docs/design/blackjack-latest-proto-rulings.md`](../../../docs/design/blackjack-latest-proto-rulings.md).
