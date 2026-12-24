# Snapshots: where they come from and when one is offered

**Status:** normative (decisions 14.40, 14.66; as amended by decision 14.104, reversing 14.88's refusal; a process manager's state under the same mechanism, decision 14.166, through the same Record, decision 14.168; snapshotted only when its state is declared, decision 14.170; a reactor's kept state, a Snapshot per source stream stored apart, decision 14.181; a snapshot in the step's one write, decision 14.183). Moved from `proto/io/angzarr/v1/types.proto`'s comments (decision 14.109). Covers what a snapshot is for, how the coordinator writes and offers one, and the validity checks (state type and rules version) that decide whether it may be used. The message is `types.proto`'s `aggregate_snapshot` region (`Snapshot`); the registration it is checked against is `ComponentDescriptor` ([component-descriptors.md](component-descriptors.md)), and rules_version on events is [identity-and-streams.md](identity-and-streams.md) §5.4.

## 1. A framework optimisation

A Snapshot is the state of an aggregate's stream, or of a process
manager's instance stream, at a given sequence number: one mechanism for
both (decision 14.166). A reactor's kept state for one source stream is
the same message, stored apart (§6; decision 14.181). A projector's state is never
snapshotted here: a projector owns its own. State must be a protobuf
Message to serialize into Any.

Only a component that declares its state is snapshotted: an aggregate's,
a process manager's or a reactor's declaration names its state message (`state`,
[component-options.md](component-options.md) §3; decision 14.170), which
is the type it is snapshotted as. One that declares none is never
snapshotted: its descriptor carries no StateDescriptor, its answers carry
no state, nothing is written, offered or held in a runtime's state cache
for its streams, and every load folds its stream from the first event.

An aggregate's and a process manager's snapshots are a framework
optimisation, never business data (a reactor's kept state is the one
copy of it, §6). How often
they are taken and how many are kept is framework/storage policy,
configured per aggregate or process manager and following the edition's storage configuration;
the default keeps the newest snapshot only. Business milestones are
domain events, never retained snapshots.

## 2. Where snapshots come from

For a component that declares its state (§1), the client library returns
the post-command state on EVERY answer
(io.angzarr.component.v1.Accepted.state, an aggregate's and a process
manager's alike, decision 14.168); business code never decides when. For
one that declares none it returns no state, and the coordinator writes no
snapshot. The
coordinator persists it per the component's storage policy, the
aggregate's or the process manager's (default: keep the newest only), setting sequence (the last event folded in) and
rules_version (the response's, in full, stamped by the coordinator, never
by business code), and offers the stored bytes, unchanged, with the next
delivery to that stream, subject to the validity checks (§3).

A snapshot that is due commits in the same write as the step's events,
and a process manager's outputs and position with them; there is no
separate snapshot write (decision 14.183). One that cannot be written
fails the step, which lands nothing, as when any write is refused
([health.md](health.md) §5), though the snapshot itself could be rebuilt
from the events. One refused for its size is the component's bug, fatal
and not retried (decision 14.189): an event handler's step follows its
failure setting, and every later step of the stream that has one due fails
the same, until the storage policy or the state changes. So a step costs one commit, and a slower writer, losing
the race at its append, never replaces a newer snapshot with an older one.

The coordinator decides when to write one; the client library never does. A
delivery that offers a snapshot carries only the pages after it: the
coordinator drops the pages it covers, and the client library folds what it is
given (decision 14.40).

A fork uses only snapshots of its own, never its parent's, which may hold
events after the fork point.

## 3. Validity

A snapshot records what produced it: the state's type (the type URL of
`state`) and the rules version reported with the response that returned
the state (rules_version, the business binary's full version). The
coordinator, never the business logic, decides whether a snapshot may be
used. Its state is first upcast, as stored, through the component's
upcaster registry by its type URL, like an event's payload
([upcasting.md](upcasting.md) §3.1); the checks below judge the upcast
state. It offers a snapshot with a delivery (the history of
io.angzarr.component.v1.HandleRequest or RecordRequest, a process
manager's included) only if both hold:

1. the fully-qualified name its state's type URL ends in (the text after
   its last "/") equals the type_name of the StateDescriptor the
   component registered; and
2. its rules_version passes the compatibility rule (§4) against
   the version the component registered
   (ComponentDescriptor.rules_version).

A snapshot that fails either check is simply not offered: the delivery
carries no snapshot and every page from sequence 0, and business code
folds the full history. The business logic declares no snapshot
compatibility and never checks or refuses a delivered snapshot. A
state-schema change or a rules change therefore never needs a snapshot
migration: the next load replays, and the next snapshot is written under
the current rules version. A state type renamed with its rules version
compatible may still be carried across by an upcaster rule taking the
old type ([upcasting.md](upcasting.md) §3.1); without one, the old
snapshot fails check 1 and is not offered.

## 4. The compatibility rule

The default rule: strip ONE leading "v" or "V" from each version, then
both parse as SemVer 2.0.0 and their major and minor numbers are equal
(patch, pre-release and build metadata are ignored), so "v1.4.2" and
"1.4.7" are compatible. When either does not parse as SemVer 2.0.0 once
so stripped, the two are compatible only when they are equal as recorded
(exact string equality, nothing stripped): a rules_version that is not
SemVer is accepted at registration (decision 14.104, reversing
14.88's refusal), and a snapshot recorded under it is offered to that
version alone.

Nothing replaces the default rule: no configuration of a component accepts
or rejects snapshot versions by pattern (decision 14.66).

## 5. Queries

Queries (EventQueryService, including a TemporalQuery) choose snapshots
the same way: a coordinator answering a query returns a snapshot only if
it passes both checks against that coordinator's own registration (one
business process per coordinator; during a rolling deployment each
instance's coordinator judges by its own instance's version). A server
holding no registration (a coordinator before its first successful
Describe, or a standalone query server, which has no component behind
it; see [queries-and-subscriptions.md](queries-and-subscriptions.md) §1)
returns no snapshot and
every page from sequence 0.

A TemporalQuery as_of_time T may start from a snapshot iff the event at
its sequence (the last event folded into `state`) has
EventMeta.recorded_at <= T, i.e. iff the snapshot lies within the prefix
recorded by T ([queries-and-subscriptions.md](queries-and-subscriptions.md)
§3).

A query never answers a reactor's kept state (§6): a query of a stream
offers that stream's own snapshot, the one its aggregate wrote.

## 6. A reactor's kept state

A reactor that declares a state (`ReactorDecl.state`;
[reactors.md](reactors.md) §6) keeps one state per source stream, and
the coordinator stores it as a Snapshot, apart from the snapshots of
aggregates and process managers (decision 14.181):

- **The message.** A Snapshot: `state` what the reactor's last answer on
  the stream returned (ReactorResponse.state, or VerdictResponse.state
  where a SKIP returned one), `sequence` the last event
  of the stream the reactor handled, `rules_version` that answer's,
  stamped by the coordinator.
- **Where it is stored.** Apart from the snapshots of §2, sharing the code
  that encodes, writes and reads them, not their storage: one per reactor and
  source stream, as its position is. So a reactor's state on an aggregate's
  stream never displaces that aggregate's snapshot of it, nor another
  reactor's state. The store contract is only that the position, the state and
  what a message outbox saves commit atomically; where the state is kept, and
  how that is achieved, is each storage engine's. SQLite keeps it in a table
  of its own in the database file that holds the reactor's position, because a
  transaction across attached files is not crash-atomic in WAL mode.
- **When it is written.** On every answer of React and HandleRefusal, and of a
  SKIP verdict that returns a state (decision 14.190), in the step's one write
  with the reactor's position ([event-receivers.md](event-receivers.md) §2,
  step 7): the storage policy does not apply, since no fold rebuilds the state
  and a state written apart from its position would disagree with it after a
  crash. A state the store refuses for its size is the reactor's bug, fatal
  and not retried (decision 14.189): the step fails, and its failure setting
  says what follows. The newest is kept; nothing older is.
- **What it replaces.** Only the version the step was handed: the store
  keeps a counter beside each reactor's state, on no message, and refuses
  the whole write if the state has been replaced since; the step is then
  done again on the new one ([reactors.md](reactors.md) §6; decision
  14.190).
- **When it is offered.** With each call on the stream
  (ReactorTrigger.state, ReactorRefusal.state), upcast as stored, whatever
  rules version wrote it: check 2 of §3 does not apply, since it discards
  state so that it is refolded, and there are no pages to refold this
  from. One whose type, upcast, is not the registered one
  (`ReactorDescriptor.state`), or that does not decode, is the reactor's
  failure (ANGZARR_REASON_REACTOR_STATE_UNREADABLE), never handed as no
  state ([reactors.md](reactors.md) §6; decision 14.181).
- **The state cache** may hold it, per reactor and source stream, in
  snapshot form ([pipeline.md](pipeline.md) §4).
- **A purge takes it, and so does a reset.** Either deletes the kept state and
  the counter beside it, so nothing is left behind
  ([bus-interface.md](bus-interface.md) §7; decision 14.201). Its one accepted
  cost, a rare overwrite, is [reactors.md](reactors.md) §6's.
