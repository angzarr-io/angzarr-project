# Snapshots: where they come from and when one is offered

**Status:** normative (decisions 14.40, 14.66; as amended by decision 14.104, reversing 14.88's refusal; snapshotted only when its state is declared, decision 14.170; a snapshot in the step's one write, decision 14.183). Moved from `proto/io/angzarr/v1/types.proto`'s comments (decision 14.109). Covers what a snapshot is for, how the coordinator writes and offers one, and the validity checks (state type and rules version) that decide whether it may be used. The message is `types.proto`'s `aggregate_snapshot` region (`Snapshot`); the registration it is checked against is `ComponentDescriptor` ([component-descriptors.md](component-descriptors.md)), and rules_version on events is [identity-and-streams.md](identity-and-streams.md) §5.4.

## 1. A framework optimisation

A Snapshot is the state of an aggregate's stream at a given sequence number. Only aggregates have one: a projector keeps its read
model itself ([projectors.md](projectors.md) §4). State must be a protobuf
Message to serialize into Any.

Only an aggregate that declares its state is snapshotted: its declaration names its state message (`Keeps`,
[component-options.md](component-options.md) §3; decision 14.170), which
is the type it is snapshotted as. One that declares none is never
snapshotted: its descriptor carries no StateDescriptor, its answers carry
no state, nothing is written, offered or held in a runtime's state cache
for its streams, and every load folds its stream from the first event.

An aggregate's snapshots are a framework
optimisation, never business data. One is kept, the newest (STORE-KEEP-005); how often one is
taken is configured per aggregate. Business milestones are
domain events, never retained snapshots.

## 2. Where snapshots come from

For an aggregate that declares its state (§1), the client library returns
the post-command state on EVERY answer
(io.angzarr.component.v1.Accepted.state); business code never decides when. For
one that declares none it returns no state, and the coordinator writes no
snapshot. The
coordinator persists it in place of the one before, setting sequence (the last event folded in) and
rules_version (the response's, in full, stamped by the coordinator, never
by business code), and offers the stored bytes, unchanged, with the next
delivery to that stream, subject to the validity checks (§3).

A snapshot that is due commits in the same write as the step's events; there is no
separate snapshot write (decision 14.183). One that cannot be made
or saved, for its size or any reason of its own, never fails the step: the
write lands without it, still one write, and the failure is logged. The
snapshot stored before stays, and is still right. The new one stays due, so
the next step tries it again, and logs it again if it fails. A store that
cannot be written fails the step as ever ([health.md](health.md) §5). A step costs one commit, and a slower writer, losing
the race at its append, never replaces a newer snapshot with an older one.

The coordinator decides when to write one; the client library never does. A
delivery that offers a snapshot carries only the pages after it: the
coordinator drops the pages it covers, and the client library folds what it is
given (decision 14.40).

## 3. Validity

A snapshot records what produced it: the state's type (the type URL of
`state`) and the rules version reported with the response that returned
the state (rules_version, the business binary's full version). The
coordinator, never the business logic, decides whether a snapshot may be
used. It is never upcast. The coordinator offers a snapshot with a delivery
(the first part of the stream that Handle or Record is handed,
io.angzarr.component.v1.HandleRequest or RecordRequest) only if both hold:

1. the fully-qualified name its state's type URL ends in (the text after
   its last "/") equals the type_name of the StateDescriptor the
   component registered; and
2. its rules_version is the one the component registered
   (ComponentDescriptor.rules_version), byte for byte (§4).

A snapshot that fails either check is simply not offered: the delivery
carries no snapshot and every page from sequence 0, and business code
folds the full history. The business logic declares no snapshot
compatibility and never checks or refuses a delivered snapshot. A
state-schema change or a rules change therefore never needs a snapshot
migration: the next load replays, and the next snapshot is written under
the current rules version.

One whose content does not decode is not used either. The coordinator cannot
see that, the business process does, and answers DATA_LOSS
`ANGZARR_REASON_PAYLOAD_UNDECODABLE` of kind `snapshot`: the coordinator logs
it and gives the message again, with no snapshot and every page from sequence
0. The next snapshot that is due replaces it.

## 4. Any other version drops a snapshot

Versions are compared for equality alone, patch and build metadata included,
and never parsed. Any release may work out the same kind of state
differently, a mended sum in a patch above all, and an old snapshot would
carry the mistake on unseen. Not "the same major and minor version", with
authors told to raise the minor one: whoever forgot would get a wrong state
in silence. The cost: each stream is read whole once after every release, and
again and again while copies of two versions run side by side.

No configuration of a component accepts or rejects snapshot versions by
pattern (decision 14.66).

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
