# Wire versioning: a package per break, a stamp per store

Decision 14.113 (the legacy package is `v0` and the current stays `v1`; a
per-row `wire` column, no eager re-encode). The rules are STORE-OPEN-001, STORE-OPEN-002 and STORE-FORMAT-001. This is the behaviour; the decision log
has the ruling and its cost. Built: the frozen `proto/io/angzarr/v0`,
`proto/FROZEN`, `scripts/check_frozen_protos.py`, `proto/WIRE_BASELINE` and
their gates in this repository; `angzarr_proto::wire`, migration 0009 and the
store's stamp in angzarr (`crates/angzarr-store-sqlite`). The scenarios are
`features/coordinator-contract/wire_versioning.feature`.

## 0. The problem, as it happened

`io.angzarr.v1` was renumbered in place between angzarr 4d7ef35
(angzarr-project 9999733) and 3c301452 (angzarr-project c4b87ed). A store
keeps each event page and snapshot as the protobuf bytes its writer made, so
a store written before the renumbering decodes under the new schema
*wrongly or not at all*: `Cover`'s `domain` (v1's `aggregate`) and `root` swapped numbers and
both are length-delimited, so a Cover decodes without error into the wrong
fields; `EventPage.sequence` moved from a varint at 9 to a varint at 3, where
the old payload (length-delimited) now sits, which fails decode
(`invalid wire type: LengthDelimited (expected Varint)`, the red tests'
failure today). Twenty-seven taskloom stores were written before it.

Nothing made a *package* the unit of a break, and nothing recorded which
version wrote a store.

## 1. Packages: one per break, old ones frozen

- A package is `io.angzarr.v<N>`; `<N>` is its **ordinal**, the number a
  store records. Today: `v0` (the 4d7ef35 envelope, **frozen**) and `v1`
  (the current one, **released**, not yet frozen).
- **Every wire break gets a new package.** A break is anything `buf breaking
  --use WIRE_JSON` reports (a number or type changed, a field or value
  removed, a name changed) in the **stored set**.
- **Before 1.0, one renumber per review is the exception (decision
  14.130).** `v1` is renumbered in place, once, at the end of a review, as
  a single break. Nothing crosses it: no decoder reads a store or an export
  written under an earlier `v1` numbering. Such a store is refused and left as it
  was, `ANGZARR_REASON_STORE_BEFORE_FIRST_RELEASE` (C-1194), such an export
  `ANGZARR_REASON_IMPORT_REFUSED` (C-1816), and only a new store helps. The
  baseline moves with a new dated draft (§5).
- **The stored set** is every message a store persists as a page or a
  snapshot, with the messages they contain: `EventPage` (`EventMeta`,
  `CommandCause`, `FactCause`, `RequestCause`, `FactOrigin`, `MetaEvent`,
  `StreamEnded`, `UUID`, `Serialization`) and `Snapshot`. (Dead letters hold whole transient
  messages of a package and are not in it.) `google.protobuf.Any` payloads are the
  aggregate's own, opaque here, and versioned by upcasting (upcasting.md).
  A new package is a **complete copy of the stored set** with the change
  applied, never a diff: a version's decoder is self-contained.
- **Freezing.** The commit that creates `v<N+1>` adds `v<N>` to
  `proto/FROZEN` (format in §5) in the same commit, so `v<N>` is immutable
  from the moment it stops being current. A frozen package is never edited,
  never deleted, never renamed and never gains a file, whatever the change
  (a comment included: the files are compiled byte for byte into
  `angzarr-proto`, and the digest is the proof).
- **Released, not frozen.** The current package accepts non-breaking
  additions (a new optional field, a new message). Anything `buf breaking`
  reports is refused with no exception (14.88); the way through is the next
  package.
- **`v0`** is created by this decision: `proto/io/angzarr/v0/stored.proto`,
  package `io.angzarr.v0`, holding the stored set exactly as angzarr-project
  9999733 had it (§2's table), frozen at once. It is the *only* old shape a
  store can hold: nothing older was ever written to a store.
- **The business message's format is another thing**: how the payload inside a page was turned into bytes. Its name
  stands beside the bytes, in the page's or the snapshot's `serialization`, and a payload that names none is protobuf,
  as every one from `v0` is
  (PLATFORM-FORMAT-001; [distributed-transport.md](distributed-transport.md)
  §4). The package is about the page.
- Other layers (`handler`, `transport.*`, `component`) are transient RPC
  surfaces, not stored, and keep their own `v1`; a break there is the same
  rule (new package) but needs no stamp or decoder.

## 2. The mapping, old to new

`io.angzarr.v0` -> `io.angzarr.v1`, field by field (values copied; a field
absent stays absent). Source: angzarr-project 9999733 `types.proto` against
c4b87ed.

| Message | v0 (4d7ef35) | v1 | Mapping |
|---|---|---|---|
| `Cover` | `root`=1, `domain`=2, `edition`=4 | `aggregate`=1, `root`=2 | swap 1/2; 4 dropped |
| `UUID` | `value`=1 | `value`=1 | same |
| `FactOrigin` | `external_id`=1, `description`=2 | same | same |
| `EventPage` | `payload`=3 (Any), `meta`=8, `sequence`=9 (varint) | `body`: `event`=1 (Any) / `meta_event`=4; `meta`=2; `sequence`=3 (`Sequence{sequence=1}`) | `payload` -> `body.event`; `meta` 8 -> 2; `sequence` 9 -> `Sequence{sequence}` at 3; `meta_event` never set |
| `EventMeta` | `causation.command_id`=17 (UUID, always set), `fact`=16 (FactOrigin, set iff the producer was a Fact), `correlation_id`=14, `recorded_at`=5, `rules_version`=7 | `causation`: `command`=1 (`CommandCause{command_id=1, provenance: client=2 / produced=3}`) / `fact`=2 (`FactCause{fact_id=1, provenance: external=2 / produced=3}`); `correlation_id`=3; `recorded_at`=4; `program_version`=5 | `fact` unset: `causation.command = CommandCause{command_id}`, provenance unset; `fact` set: `causation.fact = FactCause{fact_id: command_id, external: fact}`; 14 -> 3; 5 -> 4; 7 -> 5 |
| `Snapshot` | `sequence`=2 (varint), `state`=3 (Any), `rules_version`=5 | `sequence`=1 (`Sequence`), `state`=2, `program_version`=3 | 2 -> `Sequence{sequence}` at 1; 3 -> 2; 5 -> 3 |
| `AngzarrDeadLetter`, `CommandBook` | whole-message rewrites (oneofs, provenance, `CommandPage` renumbered) | | **not mapped**: transient |
| `Any`, `Timestamp` | well-known | | unchanged |

(`EventBook` is never stored; the store keeps pages and
snapshots separately, and the `events.command_id`, `correlation_id`,
`recorded_at` columns are copies the store makes itself.)

**Where it lives.** In `angzarr-proto` (the crate generated from this
repository's `proto/`), because the mapping is pure and every consumer of a
stored page needs the same one:

- `angzarr_proto::wire::v0`, the frozen messages as prost structs spelled by
  hand, field for field as `stored.proto` has them (a frozen package cannot
  drift, and the crate builds against a spec pin that predates the file; once
  every pin carries it, build.rs may generate them from it instead), and the
  generated `v1`;
- `angzarr_proto::wire`: `WireVersion`, `WIRE_CURRENT`,
  and `decode_page(wire, bytes)`, `decode_snapshot(wire, bytes)`,
  which decode as the package the ordinal names and return the **current**
  type, applying each package's step to its successor in order
  (`upgrade::v0_to_v1`, `v1_to_v2`, ...); a package defines only its step to
  the next, so adding `v2` never touches `v0`'s mapping.
- encoding is only ever current: `EventPage::encode` is v1's. There is no
  way to ask the library to write an old package.

**"Deserialize to the old version, write the new"** is then literal: a
reader decodes with the old package's types (exactly what the old writer
meant), maps to the current types, and every write, by anyone, is current.
A store therefore holds, over its life, rows of several versions; each row
says which (§4). Nothing rewrites an old row unless asked (`rewrite_to_
current`, §6).

**Shipping.** Every package a store could hold stays compiled in
(`angzarr-proto` ships `v0` and `v1`). Dropping a decoder is a later
decision and requires every supported store to have been rewritten; it is
not done by deleting a frozen file, which the gate refuses.

## 3. How a reader picks a decoder

In order, at the store's open and then per row:

1. **The stamp.** If the store has a `wire_stamp` row, `newest` greater than
   this build's `WIRE_CURRENT` -> **refuse the open**,
   `angzarr-ports-store-wire-newer-than-build{stamped, build}`, store
   untouched (no migration, no write). This is checked before any row is
   read, and complements the migration ledger's own newer-than-build check
   (a build that knows migration 0009 but not `v2`).
2. **The row.** Each `events` and `snapshots` row carries `wire`, the ordinal
   of the package that wrote it. The decoder is that package's; an ordinal
   this build has no decoder for (and was not refused by 1, i.e. a store
   hand-edited) is `...wire-unknown-version{wire}`.
3. **No stamp: refuse.** A store that holds anything and notes no format is
   refused, `angzarr-ports-store-wire-unrecognised`, and left as it was. So is
   one whose tables something other than angzarr has changed. The format is
   never guessed from the bytes: a wrong guess would write over what it
   misread. The refusal says that an earlier release, one that can still tell
   such a store's format, notes it by opening the store.

An empty store is stamped with the current package. What else refuses a store
of an earlier release has a key of its own
([reason-keys.md](reason-keys.md) §10.87 to §10.89): it holds tables that this
release has no place for, its update is kept for a step of the platform's, or it
is from before the first release.

## 4. The stamp

```sql
-- 0009_wire_stamp.sql
CREATE TABLE wire_stamp (
    id     INTEGER PRIMARY KEY CHECK (id = 1),   -- one row
    oldest INTEGER NOT NULL,                      -- lowest ordinal a row may hold
    newest INTEGER NOT NULL,                      -- highest ordinal ever written
    CHECK (oldest <= newest)
);
-- and in events and snapshots, each row's ordinal:
    wire   INTEGER NOT NULL
```

- **Per row, not per store only**, because "write the new" over a legacy
  store makes a store of two versions, and one number per store cannot say which
  rows are which.
- **Who writes it: the store adapter, in the write's own transaction.** Every
  row inserted carries `wire = WIRE_CURRENT` and the same transaction runs
  `UPDATE wire_stamp SET newest = max(newest, WIRE_CURRENT)`. A read-only
  open writes nothing. `oldest` is a lower bound: `WIRE_CURRENT` in a new
  store, and moved up only by `rewrite_to_current` (to `WIRE_CURRENT`); a delete does not
  recompute it.
- **When.** A new store is stamped `(CURRENT, CURRENT)` as it is made. A stamped
  store that a newer build opens is stamped anew by its first write: `newest`
  rises.
- **Checked at each write** (STORE-FORMAT-001). A program writes only while the
  store's format is the one that it found when it opened the store. If another
  release has changed it since, nothing is written, and the program stops and
  has to be restarted ([reason-keys.md](reason-keys.md) §10.90).

## 5. The buf gate

Two checks, both in `just contracts`, CI and the pre-push hook. (a) runs from
the first release on: before it, a removed field, value or message disappears,
without `reserved`, and the numbers close up.

**(a) Breaking change in the current (non-frozen) packages: refused, no
exception.** The existing `proto-breaking` (`buf breaking`, WIRE_JSON,
against the merge base with the spec draft) stays. It is *relative*: a
break committed straight onto the draft has no earlier base to be compared
with, which is how an in-place renumber can pass (the reading of how
3c301452 landed; not verified against the draft's history). So the
baseline becomes absolute: `proto/WIRE_BASELINE` holds one full commit SHA,
the last released protos; `proto-breaking` also runs `buf breaking
--against <WIRE_BASELINE>`. `WIRE_BASELINE` may only move to a commit that
is itself `buf breaking`-clean against the previous baseline, so moving it
cannot launder a break; a human moves it when cutting a release. What it
guards, exactly: a wire-breaking edit to any package (frozen or not) that is
committed where there is no earlier base to differ from, such as straight
onto the draft, or after a history reset, is refused against the released
commit it names. It guards nothing the baseline itself already contains: a human who
moves it to a clean successor accepts that successor as released; a break inside a branch
that is repaired before it merges is not seen.

Type names are wire too: events and snapshots are stored as `Any`, whose
`type_url` names the message, so the gate refuses a removed or renamed
message, enum, service or RPC (buf has no rename rule; a rename is a
delete and an add). `proto/buf.yaml`'s `breaking.use` adds
`PACKAGE_MESSAGE_NO_DELETE`, `PACKAGE_ENUM_NO_DELETE`,
`PACKAGE_SERVICE_NO_DELETE` and `RPC_NO_DELETE` to `WIRE_JSON`, which holds
no such rule; the package-level rules, so moving a type between files of
one package stays legal. Such a break is admitted only by moving the
baseline, as below.

A deliberate break (before 1.0, the one renumber per review, §1) moves the
baseline with a new dated draft: the commit that sets `WIRE_BASELINE` to
the break's commit also points the justfile's `DRAFT_BRANCH` at a new
`spec/<date>-draft`, cut from that commit when the owner approves. A
second cut on the same date takes a `-<n>` suffix before `-draft`
(`spec/<date>-<n>-draft`), which the protected pattern `spec/*-draft`
covers. The
push that creates that branch on the remote (the remote lacks the
`DRAFT_BRANCH` ref) has no draft to take a merge base with, so `push-check`
holds it to the `WIRE_BASELINE` its own commit names, and to nothing else:
`buf breaking` against that baseline commit, with no clean-move check (the
cut is the move) and no manual override. A commit that names no baseline
cannot create the draft. `scripts/push_breaking_base.py` makes that choice,
unit-tested by `scripts/test_push_breaking_base.py` (in `just test`). Every
other push is held to the remote's draft: a push to the existing draft, and
a push to any branch while `<remote>/<DRAFT_BRANCH>` is missing here, which
fails until it is fetched. Checked against the new draft, the merge base
already names the new baseline, so the clean-move check has no older
baseline to compare with; checked against the old draft, the move is
refused, as it must be.

**(b) Any change to a frozen package: refused.** `proto/FROZEN` is a
manifest, `sha256sum`'s format with a package header:

```
package io.angzarr.v0 dir=io/angzarr/v0
<64 hex>  io/angzarr/v0/stored.proto
```

`scripts/check_frozen_protos.py --proto-dir proto --base-manifest <FROZEN at
the merge base>` fails if: a listed file's digest differs or the file is
gone; a file exists under a frozen `dir` that is not listed (a new file);
an entry present in the base manifest is missing or differs in this one (a
package cannot be unfrozen, nor its manifest edited to match an edited
file); a listed `package` line's package name is not what the files declare.
A new `package` block with matching digests is allowed (that is freezing).
Unit tests: `scripts/test_check_frozen_protos.py`, run by `test-check-
frozen-protos` (in `just test`); the recipe `proto-frozen` runs it for real
and joins `contracts`. angzarr's `angzarr-proto` build script repeats the
digest check over the files it embeds, so a stale pin cannot compile a
changed frozen file.

`buf lint`'s `PACKAGE_VERSION_SUFFIX` is already excepted; nothing in lint
changes. `buf breaking` is not used for (b): it cannot forbid an additive
change, and a frozen package must refuse even those.

## 6. The API

A program opens each store as it opens any, and the open does the one-time work
(the backup, the migrations). What there is to call beside it:

```rust
// angzarr-ports
pub struct WireVersion(pub u8);            // the ordinal; WireVersion::V0, V1
impl WireVersion { pub const CURRENT: WireVersion; pub fn package(self) -> &'static str; }
pub struct WireStamp { pub oldest: WireVersion, pub newest: WireVersion }

// angzarr-store-sqlite, beside ledger_at
impl SqliteStore {
    /// Read-only; migrates nothing. None: no file, or no stamp.
    pub async fn wire_stamp_at(path: &Path) -> Result<Option<WireStamp>, StoreError>;
    pub async fn wire_stamp(&self) -> Result<WireStamp, StoreError>;
    /// Optional. Re-encodes every old row (page and snapshot) as the current
    /// package in one transaction, then `oldest = CURRENT`. Not needed to
    /// read; needed only before a decoder is dropped.
    pub async fn rewrite_to_current(&self) -> Result<WireRewritten, StoreError>;
}
```

`StoreError`'s variants for it, each with a code (crate-prefixed `angzarr-ports-
store-...`), args and an en-US message, as every store error has:

| Variant | Code | When |
|---|---|---|
| `WireNewerThanBuild { stamped, build }` | `...-wire-newer-than-build` | stamp `newest` above this build |
| `WireUnrecognised` | `...-wire-unrecognised` | the store notes no format, or its tables are not angzarr's |
| `WireUnknownVersion { wire }` | `...-wire-unknown-version` | a row's ordinal has no decoder |

## 7. What this does not do

- It does not version `Any` payloads (upcasting.md does).
- It does not make the transient messages (`CommandBook`, RPC types)
  survive a break; they are not stored.
- It does not decide when a decoder may be dropped.
- `angzarr-store-transfer`'s export carries a `generation` header by which an
  importer picks its mapping. The six earliest export formats are refused,
  `ANGZARR_REASON_IMPORT_REFUSED`; an earlier release can still read them.
- **A business message in an export** keeps the name of its format `[proposed]`. One in
  `protobuf` is written as ProtoJSON, by the types that the export is given. One in `json`
  goes out as it is, with nothing converted. One in another format, or one that could not
  be brought back byte for byte in this way, goes out as its raw bytes. An import gives each the bytes
  and the format that it had.
