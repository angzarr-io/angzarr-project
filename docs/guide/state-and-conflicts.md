# State and concurrency: a developer guide

This guide is for anyone writing an aggregate on angzarr (or
angzarr-embedded). It explains what your handler sees, why it always
decides on the current state, what happens when two writers race for one
stream, and how a stale command is judged by its conflict mode.
Its last sections cover versioning commands and re-running event handlers after
a bug fix.

The normative text lives in the design docs and the protos:
- `docs/design/pipeline.md` §2 (the pipeline), §4 (concurrency) and §5
  (the expected sequence);
- `docs/design/command-handling.md` §3 (status codes), §4 (the race
  re-run cap) and §9 (Emit);
- `docs/design/handler-contract.md` §3 to §7 (what a handler is handed and
  answers);
- `docs/design/component-options.md` §11 and §13 (refusals, conflict
  modes and commuting events);
- `docs/design/snapshots.md` (where state snapshots come from and when one
  is offered);
- `proto/io/angzarr/v1/types.proto`, the `handling` region (`Handling`),
  and `proto/io/angzarr/component/v1/command_handler.proto`
  (`HandleRequest`, `HandleResponse`, `RecordRequest`).

Where this guide and those disagree, they win. Report the disagreement.

**Status.** This describes the spec as ruled on 2026-12-09 (decision log
entries 14.84, 14.85, 14.94, 14.104, 14.109, 14.119, 14.120, 14.122 and
14.124, in `docs/design/audit-meta/decision-log.md`); §10 describes the
owner's CQRS principles rulings of 2026-12-10 (P1); §11 the owner's
ruling of 2026-12-18 on personal data (decision 14.178, draft).

## Contents

1. [What your handler is handed](#1-what-your-handler-is-handed)
2. [Why the handler always decides on current state](#2-why-the-handler-always-decides-on-current-state)
3. [Racing writers and the race re-run cap](#3-racing-writers-and-the-race-re-run-cap)
4. [The client's expected sequence](#4-the-clients-expected-sequence)
5. [Conflict modes and business rules](#5-conflict-modes-and-business-rules)
6. [What your handler returns: Emit, the state and the rules version](#6-what-your-handler-returns-emit-the-state-and-the-rules-version)
7. [Snapshots](#7-snapshots)
8. [Versioning commands](#8-versioning-commands)
9. [Re-running event handlers](#9-re-running-event-handlers)
10. [What an event carries: intent plus result](#10-what-an-event-carries-intent-plus-result)
11. [Personal data lives in its person's aggregate](#11-personal-data-lives-in-its-persons-aggregate)

## 1. What your handler is handed

Your aggregate's business process serves two calls, one per verb
(decision 14.119): `CommandHandlerService.Handle` for a command, which it
may refuse, and `Record` for a fact, which it cannot. `HandleRequest`
carries:

- `command`: the `CommandBook` (its cover, the stream; its page, with the
  `command_id`, the `correlation_id`, the payload and its provenance: the
  client's `Handling`, or what produced it);
- `history`: the stream as the coordinator loaded it, a validated snapshot
  (if one is offered) and every page after it, and `next_sequence`, the
  head;
- `recorded_at`, when the input was accepted;
- `window`, for an AGGREGATE_HANDLES command only: the events after the
  client's expected sequence (§5).

`RecordRequest` carries the fact's `ReferenceBook`, the history and
`recorded_at`.

Before `Handle` is called, the coordinator has run pipeline steps 1 to 4
(`docs/design/pipeline.md` §2): validated the input, assigned its ids,
loaded the stream and deduplicated (a `command_id` the stream already
holds is answered DUPLICATE and your handler never runs), and checked the
expected sequence (§4 below). Every payload is in its current shape: the
coordinator upcast it through your component's upcaster sidecar.

The client library decodes the snapshot's state, folds every delivered
page into it in order, and calls your handler with the typed command or
fact and the state. You write no fold loop and no envelope checks.

## 2. Why the handler always decides on current state

The coordinator appends your answer's events **at the head it loaded**,
using the store's per-stream optimistic append. If another write to the
same stream landed between the load and the append, the append fails, and
the coordinator **re-runs the whole input on the new head**: it loads
again, deduplicates again, and calls your handler again with the moved
state (`docs/design/pipeline.md` §4).

So your handler never sees a stale view of its own stream. Whatever it
decides, it decides against the state it is about to append to. It cannot
see concurrent writers itself, which is why the atomicity of the write is
the coordinator's job and never yours.

Ordering is per stream only. Writes to other streams never cause a re-run,
and nothing orders one stream's events against another's.

## 3. Racing writers and the race re-run cap

Re-runs are bounded by the **race re-run cap**: a count of runs, the first
included, default 10, configurable, at least 1 (a configuration of 0 is
refused when it is loaded; decision 14.84). The coordinator backs off
exponentially, with jitter, between runs (`docs/design/command-handling.md`
§4). There is no opt-out.

When every run loses its race until the cap, nothing is persisted, and
what happens next depends on who is waiting:

| Input | Caller | At the cap |
|---|---|---|
| A command or fact | waiting (`Handle`, `HandleSync`, `Record`, `RecordSync`) | answered ABORTED `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` (args `stream`, `attempts`, `cap`), a transient race: re-read and send again. **Not** dead-lettered, because the caller holds it |
| A command | none (`HandleAsync`, an event handler's output) | dead-lettered with reason `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` and alerted; an event handler that sent it reports it UNDELIVERED and moves past its trigger, whatever its failure setting: the lost race is the destination's (decision 14.163) |
| A fact | an event handler's output | retried again by that handler's coordinator, each failure logged, holding the handler's position: a lost race is a transient cause, so the retries continue under the longer bound (delays growing to at most 15 minutes, for 24 hours by default). Then dead-lettered as `rejected_fact` with reason `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` and alerted, and the handler's position moves on; a redrive records it (decisions 14.120, 14.147 and 14.148; `docs/design/command-handling.md` §3). A client's fact is never dead-lettered: the client is the waiting caller above |

A race at the cap is rare. If you see it often, one stream is too hot:
split the work across more streams (more roots), not more retries.

## 4. The client's expected sequence

A client that wants "only if nothing changed since I looked" sets
`Handling.expected_sequence` on its command: the `next_sequence` it decided
against ("I decided having seen version N"). How a stale one is judged is
the command's conflict mode (§5; `docs/design/pipeline.md` §5):

- **Set, and equal to the head the coordinator loaded:** the command goes
  on to your handler, in every mode.
- **Set, and behind the head:** judged by the mode (§5). Under STRICT, the
  default, the coordinator answers ABORTED
  `ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH` (args `expected`, `actual`)
  **before your handler runs**. Nothing is written; the client re-reads and
  decides again.
- **Set, and ahead of the head**, or behind by more than the window cap
  (configuration, default 1000): the mismatch, in every mode.
- **Unset:** the client stated none, and the command is decided on the
  current state. The coordinator never stamps one in.

Three consequences:

- **Deduplication comes first.** A retry of an applied command is answered
  DUPLICATE, whatever its expected sequence.
- **A STRICT command is never re-run.** One that was at the head and loses
  a race at its write is answered the mismatch; one with no expected
  sequence is re-run on the new head.
- **The mismatch is a status, not a refusal.** No command declares it, and
  no refusal callback ever sees it. A `HandleAsync` command so answered is
  dead-lettered with it as the dead letter's reason, and alerted.

Event handlers' outputs carry no `Handling` (an event handler never saw the
destination's state), so they are never stale; they are appended at the
head the destination loaded.

## 5. Conflict modes and business rules

Each command names how a stale expected sequence is judged, in its
`(command)` option's `conflict` (decision 14.122):

- **STRICT** (unset, the default): anything but the head is the mismatch
  (§4).
- **AGGREGATE_HANDLES**: your handler is called once, at the head, with the
  head's state and the **window**, the events after the client's expected
  sequence, and resolves it. The generated handler takes the window and can
  answer only through its resolve, so you cannot forget it. At the head the
  window is empty; after a lost race it is widened and your handler runs
  again.
- **COMMUTATIVE**: your handler is called once, at the head. The answer is
  accepted when every pair of a window event's type and an answered
  event's type is declared commuting, by `(io.angzarr.v1.commutes_with)`
  on both events of the pair (the generator refuses a pair declared on one
  side only, naming the line to add); otherwise the caller is answered ABORTED
  `ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE` and nothing is written.

**The example: a lobby profile.** `proto/io/angzarr/examples/v1/lobby.proto`
(scenarios: `features/example/blackjack-framework/conflict_modes.feature`)
holds a person's preferred seat and favourite tables, edited from settings
screens that send the expected sequence they showed:

- `AddFavoriteTable`, `RemoveFavoriteTable` and `SetSeatPreference` are
  COMMUTATIVE. Adding a favourite from a stale screen passes when the
  window holds a seat change and another favourite; it is still decided on
  the current profile, so a list filled since is refused `FavoritesFull`.
- `SeatPreferenceSet` does not commute with itself: two screens setting
  the seat from one view would silently lose one, so the second is sent
  back ABORTED `ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE`.
- `ReorderFavorites` is AGGREGATE_HANDLES: the handler merges the window,
  keeping favourites added since at the end and dropping those removed
  since.

**Writing the pairs with an LLM.** Declaring pairs is a review of every
event pair, which an LLM does well from your protos. A suggested prompt:

```text
Here are the event messages of one aggregate, with its state message and
the handlers that fold each event into the state: <paste>.
For each ordered pair of event types (A, B), including A with itself,
decide whether A and B COMMUTE: folding A then B gives the same state as
B then A, AND a command that emitted B without having seen A loses no
information A wrote. A blind set of a field never commutes with another
write of that field. If unsure, answer no.
Output, for each event, the option lines
  option (io.angzarr.v1.commutes_with) = "<fully-qualified event name>";
naming every event it commutes with, declaring every pair on BOTH of its
events, and one line of reason per pair.
```

Review the answer as you would a colleague's: a pair wrongly declared
loses an update without a trace, a pair wrongly left out only sends a
caller back.

Whatever the mode, your handler decides on the current state, so most of
what is called conflict resolution is ordinary business logic: look at the
state, and either emit events or refuse with a typed refusal your command
declares.

The blackjack table (`proto/io/angzarr/examples/v1/table.proto`, its
Concurrency paragraph) shows the pattern:

- **Two bets on one seat.** Two `PlaceBet` commands for seat 2, prepared
  from the same view, race. The first lands. The second is re-run on the
  state the first left, finds a bet already placed, and the handler
  refuses it `AlreadyBet { seat }`. Two bets on different seats prepared
  from the same view both land: neither handler finds anything wrong.
- **Two actions on one hand.** Of two `Hit`/`Stand`/`DoubleDown` commands
  prepared from the same view, the second is decided on the state the
  first left, and is refused by the rules when it no longer fits
  (`NotYourTurn`, `NoRoundInProgress`).

To do the same in your aggregate:

1. Decide what "concurrent" means for each command **as a business
   question**: which states make it wrong? Usually it is the same question
   as validation, asked of the current state.
2. Declare one refusal message per reason, and list it in the command's
   `refuses` (`docs/design/component-options.md` §11). A command whose
   `refuses` is empty cannot refuse, and the generator asks whether it
   should be a fact.
3. In the handler, check the state and return the refusal or the events.
   A refusal is an **answer**, not an error: the caller is answered OK
   with the refusal in its `refused` arm, and the generated client matches
   it against exactly the command's refusals.
4. If a client needs "only if unchanged", it sets `expected_sequence`
   (§4); the command's mode says what "changed" means.

A fact can never be refused. A fact handler records the fact on whatever
the current state is, flagging oddities with events of its own (a payment
received for an unknown order, say).

## 6. What your handler returns: Emit, the state and the rules version

Every command and fact handler returns an `Emit`, in every client library
(`docs/design/command-handling.md` §9): `Emit::of(events)`, a list of
events applied in order, optionally followed by `.then(step)`, a
continuation run on the state with those events folded in. All of it is
one decision: a refusal or a bug anywhere refuses or fails it all, and the
wire carries one event list (`Accepted.events`). A step must be
idempotent on its own result, and each library gives a test helper for
that. There is no step cap: a step that always continues never terminates,
which is a handler bug.

The client library fills the rest of the answer:

- `state` (`Accepted.state`): the state with the answer's events folded
  in. Never set by business code.
- `rules_version`: the full version of your business binary, baked in when
  it is built (for example `1.4.2+build.7`), the same value your component
  registered (`ComponentDescriptor.rules_version`). The coordinator stamps
  it onto every event (`EventMeta.rules_version`) and any snapshot written
  from the answer. An answer reporting another version is refused,
  INTERNAL `ANGZARR_REASON_RULES_VERSION_MISMATCH`, and nothing is
  persisted (`docs/design/handler-contract.md` §7). An answer whose state
  is not the registered state type is refused the same way,
  `ANGZARR_REASON_STATE_TYPE_MISMATCH`.

The coordinator wraps each returned event in an `EventPage` under the
input's cover, at the next sequences, with one `EventMeta` for the write.
Your handler cannot choose a cover, a sequence or meta.

## 7. Snapshots

Snapshots are a framework optimisation, never business data
(`docs/design/snapshots.md`). Because the client library returns the state
on every answer, the coordinator can store it as a snapshot whenever its
storage policy says to (by default it keeps the newest only), and offer it
with the next delivery, dropping the pages it covers. Neither side asks for
one, and your handler never checks one.

A snapshot is offered only when both hold (`docs/design/snapshots.md` §3,
§4):

1. its state type equals the `StateDescriptor.type_name` your component
   registered; and
2. its rules version is compatible with the registered one: after
   stripping one leading `v`, both SemVer with equal major.minor; or, when
   either is not SemVer, equal as recorded.

Otherwise the delivery carries no snapshot and every page from 0, and the
client library folds the full history. So a state-schema change or a rules
change never needs a snapshot migration: the next load replays, and the
next snapshot is written under the new version.

Your component's descriptor names the state type
(`StateDescriptor.type_name`, the fully-qualified message name, no type
URL prefix), generated from your state message's `(component)` anchor
(`docs/design/component-descriptors.md` §3). Do not write it by hand.

## 8. Versioning commands

Commands **can** be upcast. Your component's coordinator runs an incoming
command's (or fact's) payload through the same upcaster chain as events,
by type URL, before dispatch, in the component's upcaster sidecar
(`docs/design/upcasting.md` §3). Your business code, and the client
library around it, only ever see the current type. A type URL that reaches
no handler after upcasting is refused INTERNAL
(`ANGZARR_REASON_UNKNOWN_COMMAND_TYPE`, or `ANGZARR_REASON_NO_FACT_HANDLER`
for a fact), naming the type URL as sent and the type URL the chain ended
at.

**Prefer not to** (`docs/design/upcasting.md` §4). In order of
preference:

1. **Evolve the command compatibly.** Add fields. In proto3 an absent field
   reads as its default, so old clients keep working. Never renumber or
   retype a field.
2. **Handle both versions in the aggregate during a transition.** Register a
   handler for the old type URL beside the new one, decide what the old
   command means (a business decision, not a schema one), and delete the
   old handler once the old clients are gone.
3. **Upcast, only as a migration aid with a planned removal.** Command
   upcasting hides stale clients: they keep working, so nothing tells anyone
   to upgrade them. It also adds machinery for data that is never stored.
   When you add one, record the date or release by which it is deleted.

Event upcasting has none of these caveats. Stored events never go away, so
their upcasters are permanent.

## 9. Re-running event handlers

You shipped a policy with a bug, fixed it, and released a new build (so a
new `rules_version`, which is the build's version). The events it caused
are wrong. Re-running the policy will **not** fix them, by design. The
normative text is `docs/design/identity-and-streams.md` §7.4 (Handler
re-runs); the reasoning is decision 13.4 and
`docs/design/audit-meta/idempotency.md`.

**What deduplicates.** Each command or fact a policy emits gets a derived
id: UUIDv5 of the trigger event, the policy's registered component name
and the output's position in its answer
(`docs/design/identity-and-streams.md` §3.2). Nothing about the policy's
code or `rules_version` goes in. So if you reset the policy's checkpoint
and let it run over triggers it already handled, it emits the same ids,
and every destination aggregate answers DUPLICATE with
the events the first, buggy run produced. Even if the fixed code would now
emit different commands, the re-run changes nothing.

**History is never lost.** Nothing in angzarr overwrites, deletes or
re-sequences an event of the main timeline. The buggy-era events stay in
their streams, and stay readable, with the `rules_version` that produced
them.

**Checkpoint resets are for recovery only**: re-delivering triggers whose
output never made it into the outbox (for example after restoring a
position store). Do not use them to repair.

**How to repair: issue new commands.**
1. Find what to fix. `GetCorrelatedEvents` gives you each affected
   workflow; `EventMeta.rules_version` tells you which events the buggy
   version decided. (Which trigger led to which reaction command is in the
   coordinators' traces, not on the events; see
   `docs/design/queries-and-subscriptions.md` §4.)
2. Decide the correction as a business question. Often it is a
   compensating command ("reverse charge", "reissue reminder"), not "do it
   again": downstream readers may already have acted on the wrong events.
3. Send it as NEW commands, each with a fresh `command_id` (let the SDK or
   coordinator mint it). New ids apply; their events append after the old
   ones, with later sequence numbers, and projections see the correction.
4. Where the fix is "run the corrected policy over these triggers", use a
   re-drive: a new command whose events the fixed policy reacts to.
   angzarr will ship standard re-drive commands for this (backlog RD-1);
   until then, define one in your aggregate.

**Risks.**
- **Assuming a reset repairs.** It does not, silently: every command is
  answered DUPLICATE and the dashboards look healthy. Check that your fix
  produced new events.
- **Repairing twice.** A repair command is an ordinary command: give each
  correction one id and reuse it on retry, or a retried repair applies
  twice.
- **Readers of the old events.** Projections, external sinks and other
  event handlers have already seen the buggy events. A correction must make sense
  to them as a new fact, which is why compensating commands are usually
  better than replays.
- **Reaction ids are frozen.** Never rename a policy's registered name to
  "force" new ids: renaming changes every id it derives from then on, so
  any trigger it handles again (a reset, a redelivery not yet in the
  outbox) applies a second time, with no record of why.

## 10. What an event carries: intent plus result

Every event is named in the past tense for what happened, and carries:

- its **intent**: the fields that say what happened (`amount`);
- its **result**: the resulting value of each attribute it changed
  (`bankroll_after`).

`FundsDeposited { amount, bankroll_after }`, not `FundsDeposited
{ amount }` alone, and not the whole wallet. An event never carries the
whole state, and never a private field (a hidden card, a field another
component has no business reading).

**Why.** Delivery is at least once, so every consumer is handed
duplicates. A consumer that keeps state applies an event's result only if
the event's stream sequence is newer than the one it holds: a duplicate
or an older event changes nothing, and a later event repairs a missed
one, because it carries the result. The intent keeps the event's audit
meaning, and it is what lets a pair of events be judged commuting (§5): a
blind set of a field never commutes, while an event that says what it
did can. Anything that leaves the system (CloudEvents, webhooks, Kafka)
carries resulting state plus a version, through a projector's
integration-event types, never a raw event.

**How it is held.** By review, not by the generator: the generator cannot
tell which attributes an event changed. A suggested prompt for an LLM
review of your events:

```text
Here are the event messages of one aggregate, with its state message and
the handlers that emit each event and fold it into the state: <paste>.
For each event, list the state attributes it changes. Then check that the
event carries (1) the fields that state what happened, its intent, and
(2) the resulting value of EVERY attribute it changes, named for the
attribute (e.g. bankroll_after). Report each event missing a result, each
event carrying an attribute it does not change, each event carrying the
whole state, and each field that is private (another component has no
business reading it). Check the name is past tense for what happened.
Output, per event, the fields to add or remove, with one line of reason.
```

Review the answer as you would a colleague's: a missing result makes a
consumer remember every event it applied; an extra field couples every
consumer to state the event did not change.

## 11. Personal data lives in its person's aggregate

A person's personal data (name, email, address) lives in that person's own
aggregate, and only there:

- the person's aggregate records it in event types declared `claimed`, so
  the payloads are stored encrypted under that aggregate's keys;
- every other aggregate, process manager, command or fact sent elsewhere,
  read-model key and integration event refers to the person by the
  aggregate's root, never by a copy of the data (`PlayerSeated { player }`,
  not `PlayerSeated { player, email }`);
- the person's aggregate is rooted at a minted UUID, never at
  `compute_root` of their email or any other personal value: the root is
  copied everywhere, survives a shred, and anyone could recompute it from
  a guess.

**Why.** An erasure request is met by shredding the person's aggregate:
its keys are destroyed and its claimed payloads can never be read again,
while no event is deleted. That forgets the person only if every copy of
their data was under those keys. A copy elsewhere survives the shred.

**The cost.** A stream that holds two people's data (a conversation, a
joint account whose events name both) cannot forget one of them without
the other. Model it as two people's aggregates and a shared stream that
holds their roots.

**How it is held.** By review, as §10 is. The normative text is
`docs/design/personal-data.md` §2.
