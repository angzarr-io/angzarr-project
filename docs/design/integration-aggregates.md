# Integration aggregates

**Status:** normative, except §6, which is designed and not built (decisions
14.216 to 14.218). The rules are HANDLER-FOLLOW-001 and HANDLER-DELETE-001
(`handler_sources.feature`, `per_call_delivery.feature`).

## 1. What one is

Some work needs several aggregates. A buy-in, for one, needs a seat at a table
and funds in a wallet. An **integration aggregate** joins them: it records how
far the work has come and decides what is next.

It is an ordinary aggregate. angzarr has no kind, no service and no option for
it, and does not know that it joins anything. Facts and commands feed it, it
records events, it may keep a state and snapshots, and it sends nothing. Its
sending is done by policies that follow its stream.

Everything that holds for an aggregate holds for it:

- it takes one message at a time in each stream, so two facts that arrive
  together from two aggregates are decided one after the other (C-1727);
- a fact that it has already recorded is known by its id;
- a fact is never refused. One that comes too early, too late or twice is its
  own rules' business: it records something else, or nothing.

A policy and a reactor each follow one aggregate, so neither can join several.
A projector may follow several, but it only writes for reading.

## 2. How policies feed it

```text
  table  --events--> policy-table-buy-in  --facts--+
                                                   v
                                                buy-in  (records events)
                                                   ^  |
  wallet --events--> policy-wallet-buy-in --facts--+  |
                                                      |
  wallet <--messages-- policy-buy-in-wallet <--events-+
  table  <--messages-- policy-buy-in-table  <--events-+
```

- **In.** One policy for each aggregate that it joins. The policy turns an
  event into a fact of the integration aggregate. Use a fact, not a command:
  what the event tells has happened, and cannot be refused.
- **Out.** One policy for each aggregate that it asks something of. The policy
  turns an event of the integration aggregate into a command or a fact
  ([policies.md](policies.md) §2).
- **The root.** Every message names the stream it is for. Choose a root that
  every policy feeding the aggregate can work out from its own source stream:
  the order's own id, where all of the work belongs to one order. A delete, an
  end and a shred of that stream then find it too (§3). An id that the events
  carry, as the buy-in's here, serves for the events that carry it. The
  correlation id serves too, with two costs: a delete carries the correlation
  of its own request, and work whose messages do not all carry the same
  correlation is split in two
  ([identity-and-streams.md](identity-and-streams.md) §6.2).
- **What events must hold.** A policy keeps no state. So an event of the
  integration aggregate carries all that the messages made from it need.
- **No order between sources.** The events of one stream arrive in order. The
  events of two streams do not, so any of them can be the first to arrive. The
  aggregate meets the first one with an empty state (C-1729).

Why it records first and sends later: the decision is saved before anything
is sent. After a crash the policy is handed the same saved event, and sends the
same messages under the same ids. The cost, accepted: one more event and one
more policy than if the aggregate sent for itself.

## 3. How news gets to it

- **A refused command** comes back to the policy that sent it
  ([policies.md](policies.md) §3). That policy knows the event that caused the
  command, and answers with a fact for the integration aggregate, which
  decides what to undo.
- **A delete, an end or a shred** of a stream that it joins is handed to every
  handler of that stream ([event-receivers.md](event-receivers.md) §2.2), so
  to the policy that feeds it. The policy may answer with a fact. What the
  integration aggregate has recorded stays (C-1728).

**Its root must be one that the policy can work out.** A policy handed a
delete, an end or a shred has the source stream's own root and the event, and
no more. The correlation of a delete is that of the request to delete, not that
of the work. angzarr does not look up which integration aggregates a stream
took part in. So give the aggregate a root that comes from the source stream
(§2) if it must hear of these.

A stream of the integration aggregate can itself end or be deleted. A fact
that arrives later is logged and skipped, and a command is kept as a dead
letter ([command-handling.md](command-handling.md) §3).

**A command that was refused can still be accepted.** After a crash, or a
letter, the policy sends its commands again, and a target that has changed
since may now accept one that it refused before ([policies.md](policies.md)
§5). The integration aggregate may by then have given up. So it must have an
answer to a late acceptance: it records an event for it, and a policy undoes
it. The same holds for any news that comes once its work is over.

**A fact that led to no event may be judged again.** The id of a fact is known
from the events that it led to. A fact that led to none leaves nothing to know
it by. If it is sent again, the aggregate judges it on the state it has then,
which may be newer. This holds for every fact, whoever sent it. If that
matters, record an event for it.

## 4. Example: the buy-in

`proto/io/angzarr/examples/v1/buy_in.proto` and `policies.proto`; the
scenarios are `features/example/blackjack-framework/buying_in.feature`.

```text
  event it follows from   fact for the buy-in   buy-in records   then sent
  table  SeatHeld         RecordSeatHeld        BuyInStarted     HoldFunds, to the wallet
  wallet FundsHeld        RecordFundsHeld       BuyInFundsHeld   ConfirmSeat, to the table
  table  PlayerSeated     RecordPlayerSeated    BuyInSeated      CaptureFunds, to the wallet
  wallet FundsCaptured    RecordFundsCaptured   BuyInCompleted   nothing
```

If the wallet refuses `HoldFunds`, the refusal comes back to
`policy-buy-in-wallet`. It sends the buy-in `RecordFundsRefused`. The buy-in
records `BuyInFailed`, and `policy-buy-in-table` releases the seat.

Money or a seat that comes once the buy-in is over is recorded as
`BuyInLateFundsHeld` or `BuyInLateSeat`, and a policy gives it back at once.

The buy-in's root is an id that the events of the table and the wallet carry. So
it hears nothing of the delete of a table or a wallet, and the example has no
need to.

## 5. When not to use one

Use a policy alone where one event always leads to the same message, and
nothing has to be remembered. Use an integration aggregate where the next step
depends on what has already happened in more than one place, or where someone
must be able to ask how far the work has come.

## 6. Wrapped events

> **Designed, not built.** No runtime does this, and the protos and features
> say nothing of it. Until it is built, write the policy of §2.

Many policies of §2 only copy an event into a fact. An aggregate that has a
fact handler for another aggregate's event does not need one. It is handed
that event as a fact.

It is a policy that angzarr supplies. It has the ordinary policy interface,
unchanged ([policies.md](policies.md) §6), and everything that holds for a
policy holds for it: its position on each source stream, its tries, its
letters. The coordinator of the aggregate that is fed runs it.

- **Nothing is declared.** angzarr works it out from the handler: a fact
  handler whose type is another aggregate's event.
- **The fact's id** comes from the event, so the same event is taken once.
- **The root** is the event's correlation.
- **What is stored** is what the aggregate decides, and nothing else. The
  event stays in its own stream.
- **The aggregate's generated page** lists the events of others that it takes.

Write a policy of your own where the event needs translating, or where the
root is not the correlation. A delete is such a case: its correlation is that
of the request to delete (§3).

Limits, accepted:

- A fact that led to no event may be judged again, as any such fact (§3): here,
  when a crash comes before the position is saved.
- The aggregate depends on the other's event type itself, so a change of that
  type reaches it. A policy in between keeps such a change out.
