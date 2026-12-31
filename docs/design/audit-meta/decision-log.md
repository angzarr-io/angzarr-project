# Audit-meta decision log (passes 1–14)

> **Renamed by 14.33 (2026-10-28):** where an entry below says "saga" for
> the stateless event-to-command mapper (`SagaService`, `SagaResponse`,
> `COMPONENT_KIND_SAGA`, `reaction_command_id`), read "policy"
> (`PolicyService`, `PolicyResponse`, `COMPONENT_KIND_POLICY`,
> `policy_command_id`). The entries keep their text.

> **Renamed in the example by 14.38 (2026-10-28):** where an entry below
> names the blackjack example's "player" aggregate (`PlayerState`,
> `player.proto`, `HoldFunds`'s domain, `BuyInPlayerPolicy`,
> `PlayerBuyInPolicy`, the settlement `TablePlayerPolicy`), read the
> wallet (`WalletState`, `wallet.proto`, `BuyInWalletPolicy`,
> `WalletBuyInPolicy`, `TableWalletPolicy`). "player" is now the bot that
> decides a seat's moves.

> **Renamed by 14.44 (2026-10-30):** every reason key now travels with its
> enum's prefix (`ROUTER_REASON_`, `HOST_REASON_`, `COORDINATOR_REASON_`;
> `reasons.proto`), and the entries below are rewritten to name the keys so.
> 14.37's old reasons and the retired keys stay bare, as they were answered.

> **Renamed by 14.163 (2026-12-14):** where an entry below says
> `on_policy_bug`, `OnPolicyBug`, "the bug setting" or "the bug rule", or
> a process manager's "like setting", read the failure setting every
> event handler has, `on_handler_failure`: `OnPolicyBug::MovePast` is
> SKIP; `OnPolicyBug::Stay`, which handed the held trigger again, is
> replaced by PARK (the default), which holds the stream until its
> letter is replayed or deleted; HALT is new. The entries keep their
> text.

> **Renamed by 14.173 (2026-12-17):** where an entry below
> says "reactor" for any event handler (a policy, a process manager, a
> projector; 5.6, 13.4 and others), read "event handler", the umbrella
> term. "Reactor" names one kind, the event handler that may do I/O
> ([reactors.md](../reactors.md)). The entries keep their text.

Part of the [audit-meta design record](../audit-meta-followups.md).

Each entry gives the decision, why it was made, the cost accepted with it,
and the established practice it aligns with (or knowingly diverges from).
The yardstick for every pass: be consistent with established CQRS/ES
frameworks, and diverge only for polyglot ease or to hide CQRS/ES complexity
from business code.

Claims about other frameworks come from knowledge unless marked otherwise.
They were not re-verified against each framework's current documentation for
this note. Three of them were wrong in earlier passes; the
[corrections](#corrections) section records them.

Only the protos and the `rust/angzarr-proto` crate changed in these passes.
Every code consequence is in the [backlog](backlog.md).

## Pass 1 (9cfed59, 17bc1cd): provenance, sequences, one command per book

> **Amended by 12.4 (pass 12):** `EventMeta` is now `command_id`, `causation_id`, `fact`, `correlation_id`, `recorded_at` and `program_version`; no actor, no origin, no base sequence.
>
> **Amended by 13.1 and 13.3 (pass 13):** `EventMeta` is now `oneof causation { command_id 17 | triggering_event 18 }`, `fact`, `correlation_id`, `recorded_at` and `program_version`; `causation_id` is no longer on events.

**1.1 Every persisted event carries `EventMeta`.** The fields are
`Provenance` (actor, correlation), the origin (request, causation or fact),
`recorded_at`, the base sequence, and `program_version`.
- Why: any event must be explainable after the fact: who caused it, why, when,
  against what state and under which rules.
- Cost: bytes on every event, and stamping work in every coordinator.
- Aligns with: event metadata in Marten (correlation and causation ids,
  headers), Axon `MetaData`, the KurrentDB `$correlationId`/`$causationId`
  metadata convention, and CloudEvents context attributes.

**1.2 Sequences are `uint64` everywhere.**
- Why: a stream's sequence space is not bounded at 2^32.
- Cost: a WIRE_JSON break, plus code changes in six client languages and every
  storage backend.
- Aligns with: KurrentDB stream revisions (u64) and Marten's `long` versions.

**1.3 Correlation is recorded per page, never on the `Cover`.**
`Query.correlation_id` selects by it, and one write has one correlation.
- Why: a cover is stream identity. Correlation varies per write.
- Cost: core reads correlation from the cover in many places.
- Aligns with: correlation as message metadata (NServiceBus, MassTransit,
  KurrentDB), not stream identity.

> **Reaffirmed by 14.28 (pass 14):** the owner kept the structure and had the protos say so firmly.

**1.4 A `CommandBook` holds exactly one command.**
- Why: deduplication and the outcome are per command. Core already ran only
  the first page and silently ignored the rest.
- Cost: no wire batching. A client library may batch calls.
- Aligns with: Axon, Marten/Wolverine and Eventuous, which all dispatch one
  command at a time.

**1.5 The expected sequence is optional.** When it is present it is checked;
when it is absent the head is stamped. Both happen before business code, and
the base the decision used is always recorded.
- Why: decide always sees a concrete sequence, and the record always says
  what the decision saw.
- Cost: coordinator work on every command.
- Aligns with: expected-version appends in Marten, Eventuous, Equinox and
  KurrentDB, and the Decider pattern.

**1.6 Deferred sequences are deleted.** `EventPage.sequence` is always
definite.
- Why: deferred types existed only for facts and 2PC, and both are gone.
- Cost: none beyond deleting code.

**1.7 Facts are commands.** A fact is an external-only command, idempotent on
`external_id`, handled by an infallible ingest handler. A failing ingest is a
bug: it is dead-lettered, never rejected.
- Why: one input path into an aggregate. The framework deduplicates before
  business code, and the type system enforces "facts can't be rejected"
  (`ingest` has no error arm).
- Cost: facts share the command pipeline and its configuration.
- Aligns with: **Equinox ingesters**, which feed external sources into
  streams idempotently, and the Wolverine/NServiceBus inbox. *Correction:*
  pass 1 claimed this matched Event Modeling's translation pattern. It does
  not (see [C1](#corrections)).

**1.8 Only two conflict strategies: `STRICT` (the default) and
`AGGREGATE_HANDLES`.** `COMMUTATIVE`, `MANUAL` and the `Replay` RPC are
deleted. Conflict-resolution helpers live in the client libraries.
- Why: the other strategies hid business decisions inside the framework.
- Cost: users of `COMMUTATIVE` move the rule into decide.
- Aligns with: optimistic concurrency, and Axon's `ConflictResolver`, where
  the handler sees the unseen events.
- **Partly reversed in pass 6** (decision 6.12): `COMMUTATIVE` is back, as an
  opt-in resolver in the client libraries, never a coordinator-side diff or a
  `Replay` RPC. `MANUAL` stays deleted.

**1.9 `Cover.ext` is removed.** Parent references live in event payloads,
and sagas route from payloads.
- Why: a cover is identity only.
- Cost: storage `ext` columns, router stamping, about 60 core sites, Python's
  `unpack_parent_cover`, and the poker protos.

**1.10 No `reserved` statements.** Removed fields and messages are deleted
outright.
- Why: nothing has been released, and stored data is wiped across schema
  changes.
- Cost: old binaries mis-decode new data. This is accepted until v0.1.0.
- Diverges from: protobuf's own guidance, deliberately, while pre-freeze.
- **Superseded in pass 6** (decision 6.6, D6): reserve from the first stored
  production event onwards. Deletions up to and including pass 6 stay
  unreserved.

**1.11 Editions stay in wire identity, and the main timeline is `""`.**
`Cover.edition` and `EventRef.stream.edition` carry it, and
`DeleteEditionEvents` refuses `""`. (Pass 6 replaced `DeleteEditionEvents`
with the administrative `DeleteEdition`, which also refuses `""`; decision
6.5.)
- Why: an edition's events can never be mistaken for, or copied as,
  main-timeline events. Placement is a storage choice.
- Cost: the edition column stays in every schema.
- **Superseded in pass 7** (decision 7.1): editions stay in wire identity,
  but main is the **unset** edition (`optional string edition`), not `""`.

**1.12 `rust/angzarr-proto` is a leaf crate.** It is prost only (no tonic,
no `google.api`) and builds for wasm32.
- Why: annals and hatpick share the wire types without pulling in angzarr's
  runtime.
- Cost: a fourth Rust generation of the same types, until core, the router
  and client-rust remap onto it (backlog TG-1).
- Restored by 14.64: the `grpc` feature added since (tonic stubs on the
  same messages) moved to the component and transport crates, and
  angzarr-proto (now in angzarr-core) is prost only again.

## Pass 2 (46404df): removals and DRY

**2.1 `CASCADE`, `ISOLATED` and the cascade error modes are deleted.**
Reactions always run asynchronously.
- Why: synchronous cascades coupled aggregates' availability and hid
  partial failure.
- Cost: replay, migration and recovery tooling cannot write silently. It must
  let reactions run, or rebuild projections afterwards.
- Aligns with: Axon, Marten/Wolverine and NServiceBus, where reactions are
  asynchronous messages.

> **Amended by 14.31 (pass 14):** the side channel stays deleted, but a refusal is no longer a domain event of the refusing side. A saga's target (an aggregate or a process manager) refuses the saga's command with a business rejection, optionally carrying a typed refusal object of its own domain (one of the command's `refuses` types), and records nothing. The refusal goes back to the saga, which builds one unrefusable refusal fact for the exact stream of its triggering event: by default its generated code passes through the standard `CommandRefused { command, refusal, trigger }`, the typed object packed as an `Any`, which the source handles in its `on_refused_<Command>(refusal, state)`; or, where angzarr-cli selects translate at code generation, the saga's callback reads `Refusal { event, command, response }` and returns a domestic fact, which is why translate exists: a source that does not want to unpack a foreign object, or import foreign protos, gets a domestic fact instead. Either way the fact's id is the refused command's id, the source decides what the refusal means and records its own events, and both calls go through the outbox (the fact written in the transaction that clears the command's entry), retried and deduplicated by that one id. Process managers take the replies to their steps as commands from sagas, and the refusals of their own steps as these facts.

> **Amended by 14.42 (pass 14):** the coordinator, not the policy's generated code, builds the pass-through `CommandRefused` and addresses every refusal fact. The router runs only a translate callback, or answers that it has none.

> **Amended by 14.171 (ruled 2026-12-16):** the decision stands: no call mode waits for reactions, and `CASCADE` is not restored. angzarr-embedded's sync inline configuration runs every reaction before the call returns because its hub is driven by the caller's call, not because the call asks; its answer is the call mode's, and a reaction's failure is never the caller's.

**2.2 The compensation and notification channel is deleted.** In its place,
process managers handle replies, and refusals are domain events.
- Why: a refusal is a business fact and belongs in a stream. A side channel
  duplicated the saga mechanism.
- Cost: compensating flows are re-modelled as refusal events plus a saga or
  PM.
- Aligns with: event-driven choreography, where a refusal is an event (as in
  Event Modeling and Axon sagas reacting to events).

**2.3 `undoes`/`compensates` annotations are removed.** This follows from
2.2.

**2.4 Speculative execution is replaced by editions.** A what-if is an
ordinary command in an edition. An unconfigured edition falls back to the
configured default edition store, and projector output follows the edition's
storage.
- Why: one execution path. A what-if needs no special RPCs.
- Cost: edition lifetime and multi-instance affinity are still open (see the
  open questions in the [index](../audit-meta-followups.md)).

**2.5 Snapshots are framework policy only.** `SnapshotRetention` is deleted.
The default keeps the newest snapshot, and business milestones are events.
- Why: a snapshot is an optimisation, not data.
- Cost: users of `PERSIST` re-model milestones as events, and as-of queries
  are slower where old snapshots used to exist.
- Aligns with: Marten, Axon and Eventuous, where snapshots are caches.

**2.6 `PayloadReference` is transport-only.** It belongs on a bus envelope,
never on a persisted page.
- Why: the event store records resolved payloads.
- Aligns with: the claim-check pattern (Enterprise Integration Patterns).

**2.7 The DRY refactor.** `EventRef { Cover stream; sequence }`, a shared
`Provenance`, and `Cover.edition` as a name. `EventPage.created_at` is
deleted, so `recorded_at` is the event's only timestamp.

**2.8 `CommandPage.body` is `oneof { Command, Fact }`, with each kind's
origin inside its arm.** Dispatch is reflective: the arm picks the pipeline,
and the type URL picks the handler. `ReactionOrigin` is renamed `Causation`.
- Why: the arm is the fact marker, so a fact structurally cannot carry a
  causation origin.
- Cost: regenerated clients.
- **Origins revised in pass 6** (decision 6.1, D1): the arms stay, but the
  per-arm origins (`Command.origin`, `Fact.source`) moved to one shared
  `Origin` on the page, and "a fact cannot carry a causation origin" is now a
  validation rule rather than a structural one.

**2.9 The dedup signal is an enum, never persisted** (now
`Outcome.delivery`).

## Pass 3 (9ded171): handling separated from data

**3.1 `Handling { optional expected_sequence; merge }` lives on
`CommandBook`.** The coordinator resolves it in place before business code,
and it is never persisted.
- Why: commands cross boundaries as bare books (saga and PM output, the DLQ,
  `ContextualCommand`), so the request envelope cannot carry handling.
- Aligns with: Marten/Eventuous/Axon, where the expected version travels with
  the command.

**3.2 Request wrappers are deleted.** These are `CommandRequest`,
`ContextualCommandRequest`, `SagaHandleRequest` and
`ProcessManagerCoordinatorRequest`.

> **Amended by 14.81 (ruled 2026-11-02):** the precedence chain is gone. A command handler's conflict resolution is its state's (COMMUTATIVE where its `(state)` option lists it, else STRICT); `Handling.conflict_resolution` is reserved, and there is no per-command-type or per-component configuration and no override permission.

> **Superseded by 14.92 (ruled 2026-11-02; the owner's decision 47):** the coordinator has no conflict-resolution concept. There is no resolution to configure or default.

**3.3 Defaults come from configuration.** Precedence: Handling, then
command-type config, then component config, then STRICT.
- Why: operators set policy, and a caller may override it only where
  configuration allows.

**3.4 Violations are refused loudly.** A client is answered
`INVALID_ARGUMENT`. A reaction command is dead-lettered as a bug. Reaction
commands carry no `Handling`.

## Pass 4 (8a803c9): sync is a call-level choice

**4.1 One RPC per mode.** `Handle` is DECISION, `HandleAsync` is ASYNC (it
returns `Empty`), and `HandleSync` is SIMPLE. `SyncMode` and `EventRequest`
are deleted.
- Why: how long the caller waits is not a property of the command.
- Aligns with: Google AIP-style method naming, and the gRPC convention of one
  method per response shape.

**4.2 DLQ replay delivers through `HandleAsync`.** Replay already rides the
bus, and its response carries no decision.

## Pass 5 (b5a4da8): the critical review's fixes

The review's findings are in [critical-review.md](critical-review.md). The
idempotency research and design are in [idempotency.md](idempotency.md).

> **Superseded by 12.2 (pass 12):** no key store; deduplication is by `command_id` on the events.

**5.1 Idempotency key store (claims).** Keys are `request_id`+index, the
causation tuple, and the fact's `external_id`. (Superseded by 10.1: a
request key is `request_id` alone.) They are scoped per addressed
aggregate, and a claim is written in the same transaction as the append. The
outcome is an applied sequence range, and zero events is allowed. Concurrency
is optimistic. A duplicate re-reads its events by range.
- Why: `HandleAsync` and DLQ replay deliver at least once, and request-origin
  commands had no deduplication at all (W1). Dedup inferred from event rows
  left no claim for a decision that emitted no events (W2).
- Cost: a store. A backend without atomic claims cannot offer `HandleAsync`
  or replay.
- Aligns with: Stripe and the IETF Idempotency-Key draft (client keys, a
  fingerprint, 24-hour retention), and the NServiceBus outbox (atomic with
  business data, 7-day retention). Divergences are in
  [idempotency.md](idempotency.md).

**5.2 Rejections are released, not claimed** (Wolverine-style).
- Why: a rejected command wrote nothing, so a retry after the state changes
  must be able to succeed.
- Cost: a retried rejection runs business code again.
- Aligns with: Wolverine, AWS Powertools (which deletes the record when the
  handler throws) and the NServiceBus outbox (rollback). Diverges from Stripe,
  which stores error results.

> **Superseded by 12.2 (pass 12):** no fingerprint; a reused id with a different payload goes undetected (an accepted cost).

**5.3 Payload fingerprint.** It is computed over the bytes as received. SDKs
serialise deterministically. A request key that comes back with a different
fingerprint is refused `FAILED_PRECONDITION`. (Extended by 10.2 to fact
keys, by default, and by 10.4 to causation keys, always dead-lettered;
the fingerprint's exact form is 10.3.)
- Why: a reused key with a different body is a client bug, never a duplicate.
- Aligns with: Stripe, which errors on changed parameters, and the IETF draft
  (422).

> **Superseded by 12.2 (pass 12):** deduplication is forever; no retention, and no DLQ age refusal.

**5.4 Retention is 24 hours for client keys and 7 days for causation and
fact keys.** DLQ replay refuses entries older than their key's retention
unless overridden.
- Aligns with: Stripe (24 hours) and the NServiceBus outbox's default
  deduplication window (7 days).

> **Superseded by 12.2 (pass 12):** every command has a `command_id` before it is enqueued, so neither path requires a client-supplied one.

**5.5 `request_id` is required for `HandleAsync` and DLQ replay.**

> **Amended by 14.31 (pass 14):** the outbox is one component-kind-agnostic capability: any component whose output leaves its own stream uses it, and today that is the saga, for its commands and its refusal facts. A process manager needs none: it is a domain, its only output is its own events, and it consumes no stream, so it has no checkpoint.

**5.6 A transient outbox for all reactors.** Output is stored atomically with
the source checkpoint, dispatched, then cleared, so that only keys remain.
Redelivery re-sends verbatim. There is no purity contract and no
nondeterminism dead-letter.
- Why: without it, a reactor re-run can emit different commands under the
  same causation keys (W3). The user was wary of purity contracts: only
  workflow engines require determinism.
- Cost: an outbox write per reaction.
- Aligns with: the NServiceBus outbox, MassTransit's transactional outbox and
  Wolverine's durable outbox. Diverges from Temporal-style deterministic
  replay, deliberately.

> **Superseded in part by 12.1 and 12.3 (pass 12):** no actor exists to stamp. Correlation is still copied from the trigger, and the coordinator now also stamps `causation_id` and the derived `command_id`.

**5.7 The coordinator stamps reaction provenance (W4, W5).** Actor and
correlation are copied from the trigger, and a reactor that sets differing
values is refused. Correlation is never empty: it is the caller's value, or
it is derived from `request_id` (or `external_id`). A keyless request gets a
newly minted correlation (pass-5 choice; superseded by 8.3: request ids are
always assigned, so the derivation is the request id verbatim and nothing
mints a correlation).
- Aligns with: correlation propagation in NServiceBus, MassTransit and the
  KurrentDB conventions.

**5.8 Business output is payloads plus an optional snapshot (W7).** Setting
meta, a sequence or a different cover is refused. The "custom covers" escape
hatch is removed from `CommandOptions.emits`.
- Pass-5 choice: a caller of `Handle`/`HandleSync` is answered `INTERNAL`,
  and asynchronous and reaction paths dead-letter. It is never a business
  rejection.

> **Superseded by 12.6 (pass 12):** the business logic reports `program_version` with every response; `ComponentDescriptor.rules_version` is deleted.

> **Partly restored by 14.1 (pass 14):** `ComponentDescriptor.rules_version` is back, as the binary's full build version, alongside the per-response report.

**5.9 `program_version` is declared at registration and stamped by the
coordinator (W8).**
- Pass-5 choice: it is declared on `ComponentDescriptor.program_version` (field
  4). That is the runtime self-description a component gives when it
  registers, and the program version changes per deployment, not per proto.
  `ComponentOptions` in `options.proto` is a compile-time annotation and the
  wrong lifetime.
- annals treats the value as load-bearing; see
  [annals-divergence.md](annals-divergence.md).

**5.10 Non-main editions never reach external sinks, and the edition is in
the default CloudEvent id and source (W10).**
- Pass-5 choice: the id is `{domain}:{edition}:{root}:{sequence}` (main gives
  `{domain}::{root}:{sequence}`). The source is `angzarr/{domain}` on main and
  `angzarr/{domain}/editions/{edition}` otherwise.
- **Amended in pass 7** (decision 7.1): main has no edition segment, so its
  id is `{domain}:{root}:{sequence}`; the source rule is unchanged.

> **Amended by 14.37 (pass 14):** `ProjectorFailure.message` (3) is deleted, unreserved; the failure is `code` and `diagnostic` (4), a key and its args, never text.

**5.11 HandleSync answers OK, with per-projector failures in the `Outcome`
(W11).** It adds `Outcome.projector_failures` and `ProjectorFailure
{ projector, code, message }`.

> **Reversed by 14.105 (ruled 2026-11-02):** HandleSync has no partial answer. A synchronous projector that fails after the decision commits fails the call UNAVAILABLE `ANGZARR_REASON_SYNC_PROJECTION_FAILED`; `ProjectorFailure` is deleted.

**5.12 A failed fact ingest is answered "accepted, parked" (W11).**
- Pass-5 choice: a new value, `DeliveryOutcome.DELIVERY_OUTCOME_PARKED` (3),
  rather than an `Outcome` field. The delivery outcome already answers "what
  happened to this delivery", and PARKED excludes APPLIED and DUPLICATE. A
  separate boolean could contradict it. A parked fact is not claimed.

**5.13 One set of retryable status codes (W11).**
- Pass-5 choice: `UNAVAILABLE`, `DEADLINE_EXCEEDED`, `RESOURCE_EXHAUSTED` and
  `ABORTED` are retryable. Everything else is terminal.
- A stale expected sequence under STRICT moves from `FAILED_PRECONDITION` to
  `ABORTED`, which gRPC's status-code guide names for a failed test-and-set.
  That frees `FAILED_PRECONDITION` for business rejections and fingerprint
  mismatches, so nothing has to parse messages.
- Cost: core retries `INTERNAL`, `UNKNOWN`, `DATA_LOSS` and `CANCELLED`
  today, and detects sequence conflicts by a message prefix. Backends must map
  transient faults to `UNAVAILABLE` (backlog ST-1).

**5.14 Under AGGREGATE_HANDLES the snapshot delivered is at or below
`expected_sequence-1` (W12).** The conflict window always arrives as pages.

**5.15 `recorded_at` is non-decreasing per stream, and `as_of_time` is a
prefix (W13).** The coordinator stamps max(previous, now).
- Aligns with: KurrentDB's and Marten's per-stream ordering.

> **Superseded in part by 12.4 (pass 12):** `base_sequence` is deleted (the projector rename stands).

**5.16 Renames (W14).** `EventMeta.decided_at` becomes `base_sequence`, and
the projector coordinator's fire-and-forget `Handle` becomes `HandleAsync`
(HTTP `/v1/projector/async`).
- Why: `decided_at` read as a time but holds a sequence, and the mode names
  should match the command coordinator's.

**5.17 PM replies route by correlation, and causation always names the
triggering event (W6).** The process_manager.proto text that said a reply's
causation "names the PM's own event" was wrong.

> **Amended by 12.2 and 12.3 (pass 12):** a replay keeps the original `command_id`, `correlation_id` and `causation_id`; the operator and `retention_overridden` are deleted (who replayed goes to the security log), and so is `override_retention`.

**5.18 A DLQ replay keeps the original provenance, origin and keys (W9).**
The replay's operator, time, mode, retention override and outcome are
recorded in the entry. An event-book replay re-delivers to the failed
component only.
- Pass-5 choice: the audit fields are on the admin row,
  `StoredDeadLetter.replays` (a list of `DeadLetterReplay` with a
  `ReplayOutcome`). They are not on `AngzarrDeadLetter`, because the
  published entry stays immutable and its bytes are what replay re-sends.
  `ReplayDeadLetterOk.new_correlation_id` becomes `correlation_id` (the
  original), and `ReplayDeadLetterRequest.override_retention` is added. The
  operator comes from the call's credentials, never from the request body.

> **Superseded by 12.2 (pass 12):** `IdempotencyClaim` is deleted.

**5.19 `IdempotencyClaim` is a storage-only documented schema.**
- Pass-5 choice: add it. It pins the key union, scope, fingerprint, range and
  expiry in one typed place that every backend (and annals' optional unique
  index) can match. It reuses the origin messages as the key, so the key
  cannot drift from the wire.
- Cost: a message that no RPC carries, which is labelled storage-only.

**5.20 annals keeps its atomic in-process chain** as a documented,
intentional divergence. See [annals-divergence.md](annals-divergence.md).

**5.21 Scope: protos and documentation only.** No angzarr code changes now.
The user is not taking on heavy refactoring, and everything is recorded in
the [backlog](backlog.md).

## Pass 6 (650d774): the debatable items decided

The user decided the review's D1–D11 (see
[critical-review.md](critical-review.md)) before this pass, and added the
restoration of `COMMUTATIVE` during it. As before, only the protos, the
`rust/angzarr-proto` crate and these documents changed. Wire breaks are
accepted, and this round's deletions stay unreserved (6.6).

> **Superseded by 12.1 (pass 12):** `Origin`, `RequestOrigin` and `Causation` are deleted; the page carries `command_id`, `correlation_id`, `causation_id` and `fact_origin`. The `Command`/`Fact` arms stay.

**6.1 One `Origin` message (D1).** `Origin { oneof kind { RequestOrigin
request; Causation causation; FactOrigin fact; } }` is the only origin
shape. It is on the command page (`CommandPage.origin`, field 7), copied
unchanged onto every event (`EventMeta.origin`, field 12, replacing the
inline oneof), and is the idempotency key (`IdempotencyClaim.key`, field 10,
replacing its inline oneof). `Command.origin` and `Fact.source` are
deleted.
- Validation: a Fact requires a fact origin (with a non-empty
  `external_id`); a Command requires a request or causation origin, and a
  Command sent with no origin is a keyless request (recorded as an empty
  `RequestOrigin`, so `EventMeta.origin` is always set). A mismatch is
  refused loudly: `INVALID_ARGUMENT` for a client, dead-letter and alert for
  a reactor.
- **Pass-6 choice: the `Command`/`Fact` arms stay**, each now holding only
  its payload. The arm still carries the payload's kind (a decision request
  or an already-happened fact) and drives reflective dispatch (decide or
  ingest), and generated code and the router's arm-versus-handler guard key
  on it. The origin says why the command exists; the arm says what it is.
  Collapsing to one `payload` plus the origin would make the origin double
  as the dispatch marker, which is the conflation D1 set out to remove.
- Why: the union was stated three times, splitting provenance across page
  and arm and needing mapping code in every language.
- Cost: "a fact cannot carry a causation" is no longer structural: it is a
  coordinator check (backlog OR-1).
- Aligns with: correlation and causation as message metadata, separate from
  the message body (NServiceBus headers, Marten metadata).

**6.2 No root-request pointer (D2).** Correlation is enough: every event of
a workflow carries the originating correlation, and `GetCorrelatedEvents`
(6.4) returns the workflow. A reaction's events keep only their causation.
annals' request-on-every-event is a documented divergence, or annals drops
it (see [annals-divergence.md](annals-divergence.md)).
- Aligns with: correlation as the workflow id (NServiceBus
  `ConversationId`), without MassTransit's separate `InitiatorId`.

**6.3 An optional attempt-audit sink (D3).** Attempts and their outcomes
(rejections included) are reported to an optional observability sink, never
to the event store. Only the interface and in-memory and no-op
implementations are planned; they are angzarr core code, held until the user
says when. The interface specification is backlog AU-1. No proto changed.
- Why: a rejection leaves nothing in any stream, and an operator sometimes
  needs to see what was tried.
- Aligns with: the NServiceBus audit queue, kept outside the business
  store.

> **Amended by 13.3 (pass 13):** forward causation from the result is exact only for PM process events (`triggering_event`); reaction commands' events are linked by correlation, and exact trigger edges come from traces.

**6.4 A cross-domain correlation query (D4).** `EventQueryService.
GetCorrelatedEvents(CorrelationQuery { correlation_id, edition })` streams
one `EventBook` per stream holding its pages of that correlation, across all
domains. `Query.correlation_id` stays within one domain.
- Forward causation is derived, not queried: reaction provenance copies the
  trigger's correlation, so the result is closed under "what did this event
  cause". The events caused by E are the result pages whose
  `EventMeta.origin.causation.event` equals E's `EventRef`.
- Backend indexes (a correlation index per backend) are backlog CQ-1.
- Aligns with: KurrentDB's `$by_correlation_id` system projection.

> **Superseded by 14.32 (pass 14):** editions are per-stream forks: creating one appends a fork event to an origin stream (`ForkStream`), and the fork travels with the data, each saga command in the edition forking the stream it reaches; there is no registry, no `CreateEdition` and no `Edition` record. An unknown edition is one with no stream forked and not yet deleted. `DeleteEdition` stays: sequenced after the edition's in-flight work, it removes every row tagged with the edition; main knows nothing of any of it.

**6.5 Editions need an explicit, administrative create (D5).** A new
`EditionAdminService` in `meta.proto` has `CreateEdition` and
`DeleteEdition`. They are administrative operations: no domain command, no
event, no replay.
- `CreateEditionRequest { name, diverge_at, store }` records the divergence
  point (a time: the edition reads main's prefix recorded at or before it;
  the default is main's head at create) and an optional non-default edition
  store. The record is `Edition { name, diverged_at, store, created_at,
  created_by }`.
- A created edition with no store uses the default edition store (its name
  is recorded at create, so a later change of the default does not move
  it). A never-created name used by a command, query or subscription is
  refused `NOT_FOUND`.
- `DeleteEdition` deletes the record and everything stored under the
  edition in every domain (events, snapshots, projector output, claims). It
  refuses `""` (`INVALID_ARGUMENT`) and an unknown name (`NOT_FOUND`).
  (Pass 7, decision 7.1: main is unnamed, so the `""` rule reads "the name is
  required and non-empty"; the code is unchanged.)
- **Pass-6 choice: the RPCs live in a new `EditionAdminService` in
  `meta.proto`** (package `io.angzarr.v1`). `meta.proto` held
  `DeleteEditionEvents` with no service. The status console's
  `io.angzarr.status.v1` package is the operations console's own DLQ API,
  and editions are framework administration rather than a console concern.
  `meta.proto`'s "meta domain commands/events" framing is replaced by
  "administrative operations, not CQRS".
- **`DeleteEditionEvents` is retired.** It deleted one (edition, domain);
  `DeleteEdition` deletes the whole edition, and a per-domain delete has no
  user.
- Cost: what-if callers must create an edition first.

**6.6 Reserve from the first stored production event (D6).** Supersedes
1.10. Up to and including this pass, removed fields stay unreserved; from
the first production event any store keeps, every removal reserves its
number and name in the same change. The policy is written in
`proto/buf.yaml`. It ties to the gate-wire-compat trigger (backlog GAP-3).

> **Superseded by 14.92 (ruled 2026-11-02; the owner's decision 47):** the coordinator has no conflict-resolution concept.

**6.7 The AGGREGATE_HANDLES nonce (D7).** `ContextualCommand.conflict_nonce`
(bytes, field 3) is set when the resolved resolution is AGGREGATE_HANDLES or
COMMUTATIVE, and empty under STRICT. The client library passes it to the
handler and demands `resolve_conflicts(window, nonce)` with exactly that
value before the handler returns; otherwise it discards the output and fails
the command as stale (`ABORTED`).
- **Pass-6 choice: an opaque per-delivery value minted by the coordinator**,
  not `expected_sequence` itself. A handler cannot satisfy the check without
  receiving the parameter, which is the point. It is never persisted or
  returned, and the coordinator does not check it: enforcement is local to
  the client library, with no gRPC round trip.
- Set even for an empty window, so the handler path is uniform.
- Aligns with: Axon, which fails a command when conflicting events exist and
  the handler never examined them.

> **Amended by 12.6 (pass 12):** validity is checked in the client library, where the state is decoded, against the reported program version; a refused snapshot is answered `snapshot_refused` and the coordinator re-delivers without it.

> **Amended by 14.1 (pass 14):** the coordinator checks validity before offering a snapshot, against the registered state type and the domain's version-compatibility rule; a snapshot that fails is not offered.

**6.8 Snapshots record what produced them (D8).** `Snapshot.program_version`
(field 5; 4 was pass 2's retention field) is stamped by the framework, and
the state type is the `Any` type URL. On load, a mismatch with the current
registration (state type or `ComponentDescriptor.program_version`) discards the
snapshot and replays from events.
- Cost: a deployment that changes `program_version` replays every stream on its
  next load. That is the price of never migrating snapshots.
- Aligns with: snapshots as caches (Marten, Axon, Eventuous), invalidated
  rather than upcast.

**6.9 Cleanups (D9).**
- `AggregateRoot` is deleted; `GetAggregateRoots` streams `Cover`, which
  carries the edition.
- `ComponentKind` moves from `options.proto` to `types.proto`, and
  `options.proto` imports `types.proto` (no cycle: `types.proto` imports
  nothing from it). `ComponentDescriptor.component_type` becomes `kind`
  (field 5); `AngzarrDeadLetter.source_component_type` becomes
  `source_component_kind` (field 15); `StoredDeadLetter.source_component_type`
  becomes `source_component_kind` (field 14), so `dlq_admin.proto` imports
  `types.proto`.
- `AngzarrDeadLetter.cover` is dropped: the payload's cover is the stream.
- `Projection.sequence` becomes `next_sequence` (field 3 kept): it holds the
  stream's next_sequence after the projected events (client-rust sets it
  from `book.next_sequence`).
- **Pass-6 choice: `Synchronize` is deleted.** Core implements it as a
  bidirectional stream that answers each incoming `Query` with
  `GetEventBook`'s result. It never switches to live events, so it is not the
  catch-up subscription the site's `pitch.mdx` advertises. It skips the
  unary RPC's validation, is exposed through the gateway despite "not
  REST", and has no production caller (only core's own unit test). Bulk
  reads are `GetEvents`, and live events are `EventStreamService.Subscribe`.
  A real catch-up subscription, if wanted, is a new design, not this RPC.
- The edition admin RPCs (6.5).

**6.10 `MergeStrategy` becomes `ConflictResolution` (D10).** Values are
`CONFLICT_RESOLUTION_*` (lint-conformant), with numbers unchanged, and
`Handling.merge` becomes `Handling.conflict_resolution`. Cover, Book and Page
are kept.
- Aligns with: Axon's "conflict resolution".

**6.11 The fact codegen marker is resolved (D11).** Handler registration
(`#[handles_fact]` / ingest) is the declaration, and the router guards arm
against handler kind. There is no proto flag. `CommandPage`'s comment now
says so, matching the index and backlog FA-3.

> **Superseded in part by 12.7 (pass 12):** COMMUTATIVE is the DEFAULT where the state declares conflict units (otherwise STRICT); it is no longer opt-in only.

**6.12 `COMMUTATIVE` is restored, opt-in, in the client libraries (user,
during pass 6).** `CONFLICT_RESOLUTION_COMMUTATIVE = 1` (its old number).
- The window and the nonce are delivered exactly as under
  AGGREGATE_HANDLES, with the same snapshot bound (at or below
  `expected_sequence-1`). The client library compares, by protobuf
  reflection, the state fields the window changed with those the command's
  events change. If they are disjoint, the library acknowledges the nonce
  itself; otherwise the command fails as stale (`ABORTED`). There is no
  `Replay` RPC and no coordinator-side diff.
- Opt-in only: per command type or per component in configuration, or in
  `Handling` where configuration allows. STRICT stays the default.
- **Reverses part of 1.8**, which deleted `COMMUTATIVE` because it hid
  business decisions inside the framework. The reason for the reversal is
  goal 2: implementors should not have to write conflict logic for the
  common case of non-overlapping edits. Moving the resolver into the client
  library, behind an explicit opt-in, removes the earlier objections: the
  coordinator stays domain-blind, there is no replay RPC, and nothing is the
  default.
- Diverges from: every mainstream framework. None of Axon, Marten,
  Eventuous, KurrentDB or NServiceBus ships automatic field-overlap merging.
  It is justified by goal 2, and it is opt-in because a structural diff
  cannot see semantic links between fields: two commands that touch
  different fields can still break an invariant that spans them.
- The "protobuf reflection" diff was left unspecified here; pass 8 (8.1)
  replaces it with declared conflict units, and decide on the head (which
  keeps invariants checked).

## Pass 7: the main timeline is the unset edition

Decided by the user. As before, only the protos, the `rust/angzarr-proto`
crate and these documents changed, wire breaks are accepted, and nothing is
reserved: no field was removed, and the 6.6 policy (deletions unreserved
until the first stored production event) now covers passes up to and
including 7.

**7.1 Main is the absent edition, not `""` (supersedes 1.11's "main is
`""`").** `Cover.edition` becomes `optional string edition` (field 4
kept), so `EventRef.stream` and every other nested `Cover` follow.
- **Unset means main.** A set edition is a named edition and must be
  non-empty: a set `""` is malformed and refused `INVALID_ARGUMENT`
  wherever a `Cover` is accepted. Explicit presence makes the two
  distinguishable on the wire.
- `CorrelationQuery.edition` becomes `optional string` with the same
  convention.
- `CreateEditionRequest.name` and `DeleteEditionRequest.name` stay plain
  strings, documented as required and non-empty. Main cannot be named to
  them at all, so `DeleteEdition`'s "refuses `""`" rule becomes "a name is
  required" (`INVALID_ARGUMENT` when empty), and `CreateEdition` likewise.
  They stay plain strings because `DeleteEdition`'s name is an HTTP path
  segment and neither RPC has a main case to express. `Edition.name` is
  always non-empty.
- CloudEvents: the default id is `{domain}:{root}:{sequence}` on main (no
  edition segment) and `{domain}:{edition}:{root}:{sequence}` on a named
  edition; three segments against at least four, since domains, roots and
  sequences never contain `:`. The source is unchanged: `angzarr/{domain}`
  on main and `angzarr/{domain}/editions/{edition}` otherwise.
- The example `TrainingProjection.edition` follows the same convention.
- Why: no magic value. `""` as main relied on proto3's implicit default, so
  "forgot to set it" and "meant main" were the same bytes, and the empty
  string had to be special-cased in every refusal rule and in the CloudEvent
  id (the old `{domain}::{root}:{sequence}`). With explicit presence, main is
  simply the absence of an edition, which is also how annals models it
  (`Option<EditionName>`, `None` = main), and a malformed `""` is caught
  instead of silently meaning main.
- Cost: every generated client sees a presence-tracked field (`Option` in
  Rust, a pointer in Go, `HasField` in Python, and so on), and core's edition
  handling and its CloudEvent id change (backlog ED-2, ED-3, EA-1). The
  storage representation of main (for example NULL in the edition column) is
  each backend's choice and never reaches the wire.
- Aligns with: protobuf's own guidance to use explicit presence when unset
  and empty must differ.

## Pass 8: conflict units, minted ids and always-assigned request ids

Decided by the user. As before, only the protos, the `rust/angzarr-proto`
crate and these documents changed, and nothing is reserved (the 6.6 policy
now covers passes up to and including 8; nothing was removed).

> **Amended by 12.7 and 12.8 (pass 12):** `bool commutative_state` is replaced by `StateOptions state = 50106`; `ConflictUnit` gains `whole_state = 4`. The unit rules are unchanged.

> **Superseded by 14.92 (ruled 2026-11-02; the owner's decision 47):** the coordinator has no conflict-resolution concept. Conflict units, `(conflict)` and `(state)` are deleted.

**8.1 COMMUTATIVE compares declared conflict units (replaces 6.12's
"reflection diff").** `options.proto` gains
`extend google.protobuf.MessageOptions { bool commutative_state = 50106; }`,
`extend google.protobuf.FieldOptions { ConflictUnit conflict = 50107; }` and
`message ConflictUnit { bool descend = 1; string element_key = 2; bool
ordered = 3; }`. A generated `changed(before, after)` returns a set of unit
paths:

| Field kind | Unit | Example path |
|---|---|---|
| scalar / string / bytes / enum | the field | `title` |
| optional scalar | the field; set↔unset is a change | `deadline` |
| message, not `descend` | the whole message (deep equality) | `settings` |
| message with `descend` | each marked inner field, recursively | `settings.cooldown_days` |
| map | one unit per key (added, removed or changed) | `items[42]` |
| map of messages with `descend` | per key, then per inner field | `items[42].weight` |
| repeated message with `element_key` | per element by key; plus `field[#order]` if `ordered` and the order changed | `columns[due]` |
| repeated message without `element_key` | the whole list | `columns` |
| repeated scalar | the whole list | `tags` |
| oneof | the whole oneof (a case switch or a value change) | `payment` |

- **Unmarked fields conflict with everything** (fail-safe): a changed
  unmarked field reports a wildcard unit (`*` + its path) that overlaps any
  non-empty set. An unmarked field can only make COMMUTATIVE stricter.
- **Floats compare bitwise** (IEEE 754 bits: NaN = NaN with equal bits, +0
  ≠ −0), so every language agrees.
- **Overlap** is equality or a path prefix at a `.`/`[` boundary, so every
  coarser fallback (a non-unique element key falls back to the whole list)
  stays sound.
- **Recursive `descend`** is allowed to a depth of 32 descended messages; at
  the bound the field is one whole-message unit (coarser, still sound).
- **Path syntax** is fixed for parity: proto field names, `.` joins, keys in
  brackets (decimal integers, `true`/`false`, enum numbers, string and bytes
  keys with `\`, `]` and `#` escaped by `\`), so `[#order]` never collides
  with a key.
- **The resolver**: `window = changed(state@expected, state@head)`; decide
  runs on head; `mine = changed(head, head + events)`. Disjoint: the library
  acknowledges the nonce. Otherwise `ABORTED`. **Invariants are checked on
  head**, so the residual risk is only a caller's intent that depended on a
  disjoint unit the window changed (read A, write B).
- **The resolver uses the current markers** (the code running decide);
  markers are never stored with events.
- **COMMUTATIVE requires `commutative_state`**; otherwise the command is
  malformed (`INVALID_ARGUMENT`, refused by the client library, which alone
  knows the state type) and such a configuration is refused at registration.
- **Extension numbers**: 50106 and 50107, after the existing 50100, 50104
  and 50105. 50101–50103 are skipped because deleted options used them and
  stale descriptors in old branches still carry them.
- **One protoc plugin generates `changed()` for every language**, plus a
  shared golden fixture parity suite (backlog CR-1). annals generates the
  same function from the same markers.
- Worked example: hatpick's `ListState { option commutative_state; map<string,
  Item> items [conflict]; repeated Column columns [conflict]; Settings
  settings [conflict] }` gives per-item units, one unit for the column list
  and one for the settings, which is hatpick's "touched" rule. (The fixture
  `rust/angzarr-proto/tests/fixtures/list_state.proto` carries it.)
- Why: "reflection diff" left granularity undefined per language, so seven
  client libraries and annals would each have invented one. Declared units
  make the merge rule part of the schema, reviewable and identical
  everywhere.
- Cost: a protoc plugin and golden suite to build (CR-1); state authors
  annotate fields.
- Aligns with: nothing directly (6.12's divergence stands). The unit model
  resembles CRDT-style per-key maps and JSON Merge Patch granularity, but is
  only a conflict detector: the merge is always "decide on head".

**8.2 Every framework-minted id is a UUIDv7 (RFC 9562).** Request ids,
anything an SDK mints for its caller (request ids, new roots), and (through
8.3) derived correlations. Canonical lowercase 36-character text in string
fields, 16 bytes in `UUID`. Client-supplied ids stay opaque strings that are
never parsed. (Superseded by 9.1: every UUID is the 16-byte `UUID`
message, and client request and correlation ids must be UUIDs.) The conflict nonce and the DLQ's int64 row ids are not
identifiers and are not covered. Documented as the `minted_ids` region of
`types.proto`.
- Why: time-ordered ids index and sort well, and one rule in both runtimes
  keeps annals and angzarr records alike.
- Aligns with: RFC 9562's recommendation of v7 for new time-ordered keys,
  and the same idea as Marten's sequential (comb) Guid ids.

> **Superseded by 12.1 (pass 12):** request ids become command ids, still always assigned (client-supplied or a minted v7), but `minted` is deleted and minted ids deduplicate like any other.

**8.3 Request ids are always assigned; only client-supplied ones
deduplicate.** A request without a `request_id` gets a minted v7 recorded in
its origin, so every command and event has a request id for audit.
`RequestOrigin` gains `bool minted = 3`: set only by the coordinator (a
client that sets it is malformed), recorded with the origin in `EventMeta`.
A minted id is never claimed, never fingerprinted and never deduplicates;
`HandleAsync` and DLQ replay still require a client-supplied one (empty or
minted is refused). Supersedes "refuse keyless" for annals too.
- **Representation chosen**: a bool on `RequestOrigin`, not a separate
  `minted_request_id` field. Alternatives: (a) a separate field, which would
  leave `request_id` empty on keyless requests and make every audit reader
  check two fields; (b) a prefix or other magic in the id string, which would
  break opacity of client ids. The bool keeps one field holding "the request
  id", costs zero bytes for the common client-keyed case (proto3 default
  false), and keeps `IdempotencyClaim.key` as the origin verbatim.
- **Correlation when absent** = the request id verbatim (always present now);
  for a fact, `external_id` verbatim; a causation is stamped from its
  trigger. No hashing and no name-based UUID (this supersedes backlog PS-3's
  earlier "name-based UUID" wording); nothing mints a correlation itself,
  so pass 5's "keyless request gets a freshly minted correlation" is
  unreachable and removed.
  (The fact half is superseded by 9.2: a fact's correlation is
  UUIDv5 of its `external_id`; request ids are UUIDs, so the request half
  is still verbatim.)
- Why: audit wants a request id everywhere; dedup must only trust keys the
  client will reproduce on retry.
- Cost: core, the clients and annals mint and record the id (backlog MI-1,
  MI-2); a wire field.
- Aligns with: request-id middleware convention (an `X-Request-Id` is
  generated when absent and logged), while Stripe-style dedup honours only
  the client's `Idempotency-Key`.

## Pass 9: one UUID type, v5 derived ids, text at the boundary

Decided by the user. As before, only the protos, the `rust/angzarr-proto`
crate and these documents changed, and nothing is reserved (the 6.6 policy
now covers passes up to and including 9; no field number was removed, four
fields changed type in place).

**9.1 Every UUID on the wire is the `UUID` message (16 bytes).** Supersedes
8.2's "canonical lowercase 36-character text in string fields" and its
"client-supplied ids stay opaque strings that are never parsed", and the
string request and correlation ids of passes 1–8. Fields changed from
`string` to `UUID`:
- `RequestOrigin.request_id` (1)
- `Provenance.correlation_id` (2)
- `Query.correlation_id` (6)
- `CorrelationQuery.correlation_id` (1)
- `EventStreamFilter.correlation_id` (1)
- `io.angzarr.status.v1.StoredDeadLetter.correlation_id` (3)
- `io.angzarr.status.v1.ReplayDeadLetterOk.correlation_id` (1)

The REST routes that put a correlation in the path now name its bytes:
`/v1/stream/{correlation_id.value}` and
`/v1/query/correlations/{correlation_id.value}/events`.
`buf breaking` against pass 8 reports exactly these seven type changes
(string to message) and nothing else. Both encodings are length-delimited,
so old bytes would misdecode rather than fail: stored data is wiped, as
for every pre-production pass.

Client-supplied request and correlation ids must be UUIDs of any version: a
set `UUID` whose value is not exactly 16 bytes (empty included) is refused
`INVALID_ARGUMENT`; unset means "not supplied". Only the length is checked.
Minted ids stay UUIDv7, and `RequestOrigin.minted` stays.

Checked and left as they are:
- `FactOrigin.external_id` stays a string: it is the external system's id,
  in that system's format.
- The CloudEvent `id` stays a string: the CloudEvents spec makes it one (its
  default embeds the root as canonical text).
- Actors (`Provenance.actor`, `Edition.created_by`,
  `DeadLetterReplay.operator`) stay strings: they are pseudonymous ids from
  an identity system, not ids the framework mints or derives.
- Edition names and store names are names, not ids. The DLQ's int64 row
  ids and the conflict nonce are not identifiers (as 8.2 said).
- The example domain protos (`io.angzarr.examples`) are user payloads and
  keep their own id types.
- Why: every stored event carries a request id and a correlation id in its
  meta (and the claim store, the correlation index and the DLQ repeat
  them). 16 bytes against 36 characters of text, a fixed-width index key,
  and one representation in every language.
- Cost: clients can no longer use arbitrary strings (an order number, a
  trace id) as request or correlation ids; they must map them to a UUID
  (UUIDv5 of their own namespace is the obvious way). **Protobuf JSON
  renders the bytes as base64** (e.g. `{"value": "1HQbGlLNQ8+t0T27lhVRCw=="}`),
  and REST paths take URL-safe base64: accepted, storage cost over JSON
  readability. The display helpers (9.3) are for humans. Storage columns
  become uuid-typed (backlog UU-3).
- Aligns with: UUID event ids in Marten (`Guid`) and KurrentDB, MassTransit's
  `Guid` `CorrelationId`, and the 16-byte UUID columns of Postgres (`uuid`)
  and MySQL (`BINARY(16)`). Diverges from Marten's, NServiceBus's and
  KurrentDB's string correlation ids, which accept any text: deliberately,
  for storage.

> **Amended by 12.1 (pass 12):** a fact's command id is the same v5 value as its default correlation, and a third namespace (`ANGZARR_COMMAND_NAMESPACE`) derives reaction command ids. The fingerprint namespace of 10.3 is gone.

**9.2 Derived ids are UUIDv5 under fixed angzarr namespaces.** Supersedes
8.3's "for a fact, `external_id` verbatim" and its "no hashing and no
name-based UUID" (which in turn had superseded PS-3's name-based wording).
- **Correlation when absent**: a request's is its request id (now a UUID,
  so verbatim, unchanged); a fact's is
  **UUIDv5(`ANGZARR_FACT_CORRELATION_NAMESPACE`, `external_id`)**; a
  causation's is stamped from its trigger, unchanged. Still nothing mints a
  correlation.
- **Derived roots**: `compute_root(domain, key)` =
  **UUIDv5(`ANGZARR_ROOT_NAMESPACE`, `"{domain}:{key}"`)**, RFC 9562, the
  name being UTF-8 with no normalisation. The domain never contains `:`, so
  the name splits unambiguously.
- **Roots**: caller-chosen roots are any 16 bytes; framework-derived roots
  are UUIDv5 as specified; minted roots are v7.
- **The namespaces**, each generated once as a random UUIDv4 (as RFC 9562
  suggests for a new namespace) and fixed forever:
  - `ANGZARR_ROOT_NAMESPACE` = `d4741b1a-52cd-43cf-add1-3dbb9615510b`
  - `ANGZARR_FACT_CORRELATION_NAMESPACE` =
    `e9ef0ae2-6fc6-4c14-b713-ef03971dd867`
- **Two namespaces, not one (recommended and applied).** `"{domain}:{key}"`
  is itself a valid `external_id`, so under one namespace a fact's
  correlation could equal a stream's root. Separate namespaces make the two
  id spaces unrelated by construction, at no cost. The alternative (one
  namespace, with a prefix such as `"fact:"` on the name) works too but puts
  a magic string in the derivation every runtime must reproduce.
- Documented in the `derived_ids` region of `types.proto`, with worked
  values (`compute_root("player", "alice@example.com")` =
  `cfe936c0-2912-5ca9-96e6-f37c0b441759`; fact `"pi_1234"` =
  `917f26ae-ea2e-58af-86de-77013a69617e`), which the crate's tests check.
- Why: the correlation is a UUID now, and an external id is not one; a
  name-based UUID is deterministic, so every redelivery of one fact still
  lands in one correlation. v5 roots give every runtime the same root for
  the same business key.
- Cost: changing a namespace would change every derived id, so they are
  frozen; core, every client and annals implement the derivation (backlog
  UU-2). Two sources whose external ids coincide still share a correlation
  (as before; a sender that must separate them supplies `correlation_id`).
- Aligns with: RFC 9562 name-based UUIDs (its standard namespaces do the
  same for DNS names and URLs), and the common practice of deriving
  deterministic ids from business keys.

**9.3 Text is a boundary concern.** Operations use UUID objects: compare,
store, hash and pass the 16 bytes. Conversion to and from canonical text
(36 lowercase hex characters, hyphenated 8-4-4-4-12, RFC 9562) happens only
at display and input boundaries (logs, consoles, CLI arguments, a DLQ filter
literal, CloudEvent attributes), through per-language helpers. Input
accepts the hyphenated form in either case; output is always lowercase.
- **Rust**: `angzarr-proto` implements them for the generated `v1::Uuid`
  in `angzarr_proto::ids`: `Display` and `FromStr`, `from_bytes`/`to_bytes`
  and `From<[u8; 16]>`/`TryFrom<&Uuid> for [u8; 16]`,
  `From<uuid::Uuid>`/`TryFrom<&Uuid> for uuid::Uuid`, `is_well_formed`,
  `compute_root`, `fact_correlation` and the two namespace constants. It
  depends on the `uuid` crate (re-exported) without default features and
  with only `v5` (which adds `sha1_smol`): no std requirement and no RNG,
  so it stays wasm32-safe and light. It does not mint v7 (that needs a clock
  and an RNG; backlog MI-2).
- **Every other client**: backlog UU-1.
- Why: one rendering everywhere, without paying for text in storage.
- Cost: seven helper sets to write and keep in parity.
- Aligns with: the usual split between a binary UUID value type and its
  string form (Java `UUID`, .NET `Guid`, Go `google/uuid`, Python `uuid`).

## Pass 10: no request index, fact mismatch refused, v5 fingerprint

Decided by the user. As before, only the protos, the `rust/angzarr-proto`
crate and these documents changed, and nothing is reserved (the 6.6 policy
now covers passes up to and including 10: `RequestOrigin.index` (2) is
deleted outright, and `IdempotencyClaim.fingerprint` (5) changes type in
place). `buf breaking` against pass 9 reports exactly those: the deleted
`index`, unreserved (name and number), and `fingerprint` from `bytes` to
a message. Both are length-delimited, so old claim bytes would misdecode:
stored data is wiped, as for every pre-production pass.

> **Carried into 12.1 (pass 12):** the per-command id is now `CommandPage.command_id`.

**10.1 `RequestOrigin.index` is deleted; a request id is per command.**
Supersedes 5.1's `request_id`+index key. Each command carries its own
idempotency key: a caller that sends several commands together (a batch,
one API call fanning out) mints one request id per command and groups them
by a shared `correlation_id`. The request claim key is `request_id` alone,
still scoped to the addressed aggregate ((`CommandBook.cover`, key) is
unique). `Causation.index` stays: one trigger and one reactor can emit
several commands, and the framework, not a caller, must tell them apart.
- Why: since pass 1 there is one command per book, and every command's
  request id is a UUID (9.1) that the caller is free to mint. An index only
  mattered when one id named a multi-command request; it made every
  client keep a counter in step across retries, and gave the key a second
  field with no meaning of its own. Grouping is what correlation is for.
- Cost: a batch caller mints N ids instead of one (and must keep each one
  stable across retries of that command); the wire loses a field (a
  pre-production break, data wiped as before).
- Aligns with: Stripe and the IETF draft, where an `Idempotency-Key` names
  one operation, and the messaging inboxes (NServiceBus, MassTransit,
  Wolverine), which key on one message id per message.

> **Superseded by 12.2 (pass 12):** with no fingerprint there is nothing to compare; a fact re-sent with a different payload is answered DUPLICATE, undetected.

**10.2 A fact re-sent with the same `external_id` and a different payload
is refused by default; configurable to DUPLICATE plus an alert.** Resolves
the fact half of backlog KS-10.
- **Default**: refused `FAILED_PRECONDITION`, like a reused request key.
  Never answered DUPLICATE and never claimed; through `HandleAsync` it is a
  terminal failure and is dead-lettered.
- **Configurable** per command type (the payload's type URL) or per
  component: DUPLICATE instead (answered from the claimed range, as an
  exact duplicate is), plus an alert and a metric. Precedence as for
  Handling's defaults: command type, then component, then the built-in
  default (refuse). This is **coordinator configuration, not wire**: no
  message carries it (backlog KS-11).
- **Causation mismatch**: left open by this decision; decided in 10.4.
- Why: a payload that changed under the same external id is either a bug in
  the source or a correction the domain never saw; silently answering
  DUPLICATE would lose it. Refusing makes it visible. Some sources (webhooks
  that re-render a timestamp or reorder JSON on redelivery) legitimately
  vary the bytes, and for those an operator opts into DUPLICATE without
  losing visibility, since the alert still fires.
- Cost: a source with unstable bytes is refused until configured; the
  coordinator gains a setting and an alert.
- Aligns with: Stripe and the IETF draft (an error on a reused key with a
  different payload) for the default; the inbox pattern's
  "same message id, drop it" for the opt-in.

> **Superseded by 12.2 (pass 12):** the fingerprint and `ANGZARR_FINGERPRINT_NAMESPACE` are deleted.

**10.3 The fingerprint is a UUIDv5.** `fingerprint = UUIDv5(
ANGZARR_FINGERPRINT_NAMESPACE, name)`, where name is the UTF-8 type URL's
byte length as a **4-byte unsigned big-endian integer**, then the type URL
bytes, then the `Any` value bytes, all as received.
`IdempotencyClaim.fingerprint` becomes `UUID` (16 bytes; was `bytes`).
- **The third namespace**, generated once as a random UUIDv4 and fixed:
  `ANGZARR_FINGERPRINT_NAMESPACE` = `a749bd8c-7bf0-47e6-a5c9-dc54ebde74aa`,
  documented in the `derived_ids` region with the root and fact-correlation
  namespaces.
- **Why a 4-byte big-endian length** rather than a varint: fixed width, so
  every language writes it with its standard integer encoder (no varint
  helper outside protobuf), and it cannot be mis-sized. A protobuf message
  is under 2 GiB, so the length always fits. The prefix is what makes the
  type URL / value boundary unambiguous.
- **Worked example** (in `types.proto` and the crate's tests): type URL
  `type.googleapis.com/examples.Deposit` (36 bytes) and value `08 2a` give
  the name `00000024` ++ the 36 type URL bytes ++ `082a` (42 bytes) and the
  fingerprint `6d42fa9e-0dca-5047-94b1-0ae371532630`. Computed independently
  with Python's `uuid.uuid5` over the same bytes.
- **Misuse detection, not security.** The fingerprint catches an honest
  client that reuses a key for a different payload. It makes no claim
  against an adversary, so SHA-1's chosen-collision weakness is irrelevant
  to it. It is **unrelated to the deferred event hash chain**, which will use
  its own strong hash with anchoring.
- Rust: `angzarr_proto::ids::fingerprint(type_url, payload)` and
  `FINGERPRINT_NAMESPACE`.
- Why: one fixed 16-byte value and one derivation that every runtime
  already has (the v5 code of 9.2), instead of an unspecified "hash" that
  each backend and language would choose for itself.
- Cost: core, the clients and annals compute it identically (backlog KS-4,
  UU-2's golden list); changing the namespace or encoding would make every
  stored claim mismatch its retries, so both are frozen.
- Aligns with: RFC 9562 name-based UUIDs, as in 9.2; the IETF draft
  recommends a fingerprint without fixing its algorithm.

> **Superseded by 12.2 (pass 12):** no fingerprint, so no causation mismatch to detect.

**10.4 A causation key re-sent with a different fingerprint is refused and
dead-lettered, with an alert.** Resolves the causation half left open by
10.2 (backlog KS-12). Documentation only: no field, message or number
changes.
- **Refused**: never applied and never answered DUPLICATE.
- **Dead-lettered with an alert**: the command goes to the DLQ as a
  `rejected_command`, and the alert names the stream, the (event,
  component, index) key and both fingerprints.
- **Not configurable**, unlike facts (10.2).
- Why: with the transient outbox (5.6, backlog OB-1, OB-2) a reaction's
  commands are stored once and re-sent verbatim, so a redelivery always
  matches its claim. A mismatch can only be a framework bug or a corrupted
  outbox. Answering DUPLICATE would hide the bug and silently drop a
  command; applying it would run a command the claim says already ran.
  Facts get an opt-in because external sources legitimately re-render
  bytes; nothing legitimate varies a reaction's output.
- Cost: none on the wire; the coordinator gains a dead-letter path and an
  alert on the causation branch.
- Aligns with: 3.4 (violations are refused loudly; a reaction command is
  dead-lettered and alerted), and the request-key refusal of 5.3.

## Pass 12: command ids, dedup on events, no actor, state options

Decided by the user in the illuminated review of fd61f93 (flow 1, the
client command; its findings are referenced below as T4, T5 and so on, and
tracked in [critical-review.md](critical-review.md)). The protos, the
`rust/angzarr-proto` crate and these documents changed. A developer guide
was added: [docs/guide/state-and-conflicts.md](../../guide/state-and-conflicts.md).
(Pass 11, at fd61f93, was the documentation-only decision 10.4, recorded
under pass 10.)

Nothing is reserved: the 6.6 policy now covers every pass up to and
including 12, so removed fields, messages and enum values are deleted
outright and stored data is wiped. `buf breaking` against fd61f93 reports
exactly the deliberate breaks:
- the deleted, unreserved fields `EventMeta.provenance` (1), `origin` (12)
  and `base_sequence` (6); `CommandPage.provenance` (2) and `origin` (7);
  `ComponentDescriptor.rules_version` (4); `Edition.created_by` (5);
  `DeadLetterReplay.operator` (1) and `retention_overridden` (4); and
  `ReplayDeadLetterRequest.override_retention` (3);
- `CommandHandlerService.Handle` returning `CommandHandlerResponse` instead
  of `EventBook`;
- extension 50106 renamed from `commutative_state` to `state` and retyped
  from `bool` to a message.
The deleted messages (`Provenance`, `Origin`, `RequestOrigin`, `Causation`,
`IdempotencyClaim`) are not wire breaks under `WIRE_JSON`, so they are not
listed. New fields take fresh numbers (`EventMeta` 13–16, `CommandPage`
8–11), so old bytes never misdecode into them.

**12.1 One `command_id` per command; `causation_id` is plain metadata.**
Every command carries `CommandPage.command_id` (`UUID`, field 8), assigned
before deduplication:
- **Client Command**: client-supplied (any UUID version, reused on every
  retry), or a UUIDv7 the coordinator mints when the caller supplies none.
- **Reaction command** (saga or PM): derived as UUIDv5 under the new
  `ANGZARR_COMMAND_NAMESPACE` `e2c9f744-9fe1-4b4b-bfee-ae514dde293b`, over
  six **netstrings**: the trigger's domain, its edition (`""` for main), its
  root (canonical text), its sequence, the reacting component's name, and
  the command's index. Worked example (in `types.proto` and the crate's
  tests, computed independently with Python's `uuid.uuid5`): trigger
  `list` / main / `01920c8e-7b3a-7cc2-9f4e-5a1b2c3d4e5f` / 7, component
  `reminders`, index 0 has the name
  `4:list,0:,36:01920c8e-7b3a-7cc2-9f4e-5a1b2c3d4e5f,1:7,9:reminders,1:0,`
  and the id `45764676-e6e4-56fe-8c80-d782423577ee`.
- **Fact**: derived as UUIDv5(`ANGZARR_FACT_CORRELATION_NAMESPACE`,
  `external_id`). This is the same value as the fact's default correlation,
  just as a client command's absent correlation is its command id. The
  namespace keeps its name and value, so `pi_1234` is still
  `917f26ae-ea2e-58af-86de-77013a69617e`.

> **Amended by 13.3 (pass 13):** `causation_id` stays on the command but is no longer copied onto its events; the events' causation is the command (`EventMeta.causation.command_id`).

`causation_id` (an `EventRef`, `CommandPage` field 10) names the trigger
on reaction commands and is copied onto their events. It is metadata, not a
key. `FactOrigin` (`external_id`, `description`) stays for audit, as
`CommandPage.fact_origin` (11). `Origin`, `RequestOrigin` (with `minted`)
and `Causation` are deleted. `correlation_id` moves inline (`CommandPage`
9). Validation: a Fact needs `fact_origin` (with a non-empty
`external_id`), and a Command never has one.
- **Netstrings, not `:`-joined text**: a component or edition name may
  contain `:` or `,`. Netstrings (length, `:`, bytes, `,`) split
  unambiguously whatever the strings hold, need no escaping, and every
  language can write them with its standard integer formatting.
- **`minted` deleted** (a judgement call; the brief allowed keeping it "if
  still needed"). It existed because minted ids were never keys. Now every
  id deduplicates, and `EventMeta` has no slot for the flag, so nothing would
  read it.
- **The reacting component is no longer recorded on events** (it was
  `Causation.component`). It is encoded one way in the command id: an
  auditor can test a candidate component by recomputing the id. The
  coordinator's security log names the delivering component.
- Why: this is the established message-metadata convention. KurrentDB
  (`$correlationId`, `$causationId` and event ids), NServiceBus, MassTransit
  and Marten all give a message one id, a correlation id and a causation
  id. Three origin shapes with their own keys had no parallel anywhere.
- Cost: the reaction derivation must match exactly in core, every client
  that derives it, and annals (backlog CI-2). Its namespace and encoding are
  frozen.
- Supersedes: 6.1 (one `Origin`), 8.3 (`minted`), 5.7's actor stamping,
  and the keys of 5.1. Amends 9.2 (the third namespace replaces the
  fingerprint's).

**12.2 Deduplication is by `command_id`, on the events.** "Already
applied?" means "the addressed stream already holds events whose
`EventMeta.command_id` is this command's". Every backend keeps a
(non-unique) index on (stream, `command_id`). A hit is answered DUPLICATE
with those events, and business code does not run. A concurrent duplicate
loses the append's optimistic race, re-runs from the lookup, and is answered
DUPLICATE.
- **Deleted**: `IdempotencyClaim`; the fingerprint (its namespace,
  `ids::fingerprint` and the 9/10 design: 10.2, 10.3, 10.4); expiry, purge
  and retention (5.4); the DLQ retention refusal and
  `override_retention`/`retention_overridden`; the race-loser text (T7);
  the fact-mismatch refuse-or-configure rule (10.2, KS-10, KS-11); the
  "atomic claims" backend capability; and the client-key requirement on
  `HandleAsync` and DLQ replay (5.5).
- **Accepted costs** (the user's):
  - a decision that emitted **zero events** leaves nothing to find, so a
    redelivery decides again, against the then-current state
    (Equinox-style). That is correct against the current state, but not
    deduplicated;
  - a **reused id with a different payload goes undetected**: it is
    answered DUPLICATE with the first command's events;
  - **dedup is forever**: a command id that applied to a stream can never
    apply to it again.
- **Judgement call: `HandleAsync` no longer requires a client-supplied
  id.** The coordinator mints before enqueueing, so redelivery from the
  queue and DLQ replay are deduplicated. Only the caller's own retry needs
  a caller-supplied id, exactly as for `Handle`. This also resolves CH1:
  reaction commands through `HandleAsync` carry their derived id.
- Why: the key store existed to cover zero-event decisions and to detect
  payload reuse. The user judged both not worth a second store, its
  transaction coupling, its retention rules and its backend capability.
  The events are already the durable record, and the id written with them
  is atomic with the append on every backend.
- Aligns with: KurrentDB (idempotent appends keyed on event ids) and
  Equinox (processed ids kept in the stream, so zero-event decisions
  re-decide). It diverges from Stripe and the IETF draft, which store a
  response and detect payload reuse.
- Supersedes: 5.1, 5.3, 5.4, 5.5, 5.19, 10.2, 10.3, 10.4, the KS backlog
  workstream, and [idempotency.md](idempotency.md)'s key-store design (now
  rewritten).

> **Amended by 14.174 (the owner's rulings, 2026-12-18):** dedup lasts as long as the stream's history. A purge wipes the stream's command ids with the rest of its data and spends its root, so a command resent after a purge is refused FAILED_PRECONDITION `ANGZARR_REASON_STREAM_PURGED`, with an expected sequence or without, never applied again.

**12.3 No actor anywhere; who did it goes to security logs.**
`Provenance.actor`, `Edition.created_by` and `DeadLetterReplay.operator`
are deleted. Every coordinator authenticates its caller and writes who
called what (with the `command_id`) to a separate security log owned by the
deployment. The principle is stated once, in the `security_logs` region of
`types.proto`, and referenced from `meta.proto` and `dlq_admin.proto`.
- Why: identity is personal data and a security concern, not domain
  history. Putting it in immutable events pollutes the data model and makes
  erasure a rewrite.
- Cost: an auditor joins the event store with the security log by
  `command_id` to answer "who".
- Supersedes: the pseudonymous actor (pass 1 and 5.7), W4 (the reaction
  actor stamping), T4 (actor authentication: there is no actor to
  authenticate), and the actor-in-proto question for the edition and DLQ
  records.

> **Superseded in part by 13.1 and 13.3 (pass 13):** `command_id` (13) and `causation_id` (15) are replaced by `oneof causation { command_id 17 | triggering_event 18 }`.

**12.4 `EventMeta` is `{command_id, causation_id, fact, correlation_id,
recorded_at, rules_version}`.** The fields are 13, 15, 16, 14, 5 and 7.
`Provenance` is deleted (correlation is inline), and so are `origin` and
`base_sequence`.
- `base_sequence` is deleted because it is derivable: the head a decision
  saw is the sequence of its write's first event. A write is exactly the
  events sharing one `command_id`, and nobody else persisted the value.
- Supersedes: 1.1's field list and 5.16's `base_sequence` rename.

**12.5 The pipeline order is normative.** In every runtime and mode the
order is: validate → assign ids (mint or derive) → load the stream, then the
dedup lookup → resolve and check Handling (against the loaded head) →
business code. The load precedes the lookup so that a retry racing its
original's commit is never applied twice under READ COMMITTED. A retry of an applied STRICT command
with a now-stale sequence is therefore DUPLICATE, never ABORTED (T6). The
order is written once, in the `handling` region of `types.proto`.

> **Superseded by 14.1 (pass 14):** `program_version` is the business binary's full build version, also carried on `ComponentDescriptor.program_version`; the coordinator, not the client library, decides snapshot validity, and `snapshot_refused` is removed.

**12.6 `program_version` is reported per response.**
`CommandHandlerService.Handle` returns `CommandHandlerResponse { EventBook
events = 1; string rules_version = 2; bool snapshot_refused = 3; }`.
`ProcessManagerHandleResponse` gains `rules_version` (3) and
`snapshot_refused` (4). The coordinator stamps the reported version onto
events and snapshots. `ComponentDescriptor.rules_version` is deleted.
`program_version` is a short label that the domain's author chooses (for
example `"v3"`), bumped when decide, ingest or apply semantics change.
- **Snapshot validity is checked where the state is decoded**, in the
  client library, by comparing the state type URL and the program version.
  **Judgement call, the mechanism**: on a mismatch the library answers
  `snapshot_refused` without running business code, and the coordinator
  re-delivers with no snapshot and every page from 0, and stops offering
  that snapshot. Without a signal the library could not obtain the earlier
  pages.
- Why: a rolling deployment runs two program versions at once. A per-response
  report stamps each event with the rules that actually decided it, with no
  separate registration handshake. It also resolves T13: the coordinator
  needed a "registered state type" it never had.
- Cost: a string per response. Snapshot refusal costs one extra round trip
  after each rules bump.
- Supersedes: 5.9 (declared at registration). Amends 6.8 (where validity is
  checked).

> **Amended by 14.81 (ruled 2026-11-02):** not a default: the state's declaration is the resolution, and nothing overrides it.

> **Superseded by 14.92 (ruled 2026-11-02; the owner's decision 47):** the coordinator has no conflict-resolution concept.

**12.7 COMMUTATIVE is the default where the state declares conflict units;
`StateOptions` replaces the bool.**
- The `(state)` message option (50106) is `StateOptions { repeated
  ConflictResolution conflict_resolutions = 1; }`. No option means STRICT +
  AGGREGATE_HANDLES (the implicit base), and the list adds to it (in
  practice, COMMUTATIVE).
- `ComponentDescriptor.state` (6) is `StateDescriptor { string type_url = 1;
  StateOptions options = 2; }`, carrying the full resolved list. The
  coordinator takes its built-in default from it (COMMUTATIVE if listed,
  otherwise STRICT) and refuses a command or configuration naming an
  unsupported resolution (`INVALID_ARGUMENT`). That makes T3's
  registration-time promise enforceable.
- `StateOptions` is defined in `types.proto`, beside `ConflictResolution`,
  because `options.proto` imports `types.proto`. A `StateDescriptor`
  pointing into `options.proto` would have been an import cycle.
- Coordinators stay domain-blind: a list of enum values is not the
  domain's schema.
- Why: a state whose author marked conflict units has said which edits are
  independent. Making STRICT the default would make that work opt-in a
  second time. The risk is documented, not hidden (12.8).
- Cost: a modelling mistake in the markers (a dependent value split across
  units) now merges by default. The guide treats this as a modelling
  failure and shows the fixes.
- Supersedes: 6.12's "opt-in only, never a default" and 8.1's
  `bool commutative_state`.

**12.8 `ConflictUnit.whole_state`, generator diagnostics, and the guide.**
`ConflictUnit` gains `bool whole_state = 4`: an explicit "this field
conflicts with everything", which silences the unmarked-field warning. The
generator emits one warning (`unmarked-field`) and nine errors
(`no-marked-fields`, `unspecified-resolution`, `marker-outside-state`,
`descend-non-message`, `bad-element-key`, `ordered-without-key`,
`whole-state-combined`, `oneof-member-refined` and
`oneof-partially-marked`). They are listed in `options.proto`, and their
exact texts and fixes are in the guide. Codegen is `angzarr_build::compile`
for Rust (prost-build plus the generator) and `protoc-gen-angzarr` for
everything else (CR-1, renamed from `protoc-gen-angzarr-conflict`).
- **The guide** (`docs/guide/state-and-conflicts.md`) covers: custom
  options, the `state` option, marking fields, the resolver, the
  COMMUTATIVE risk section with two worked failures on hatpick's ListState,
  the diagnostics, the build setup, registration, and versioning commands.
- **Judgement call: the guide lives in `docs/guide/`, not the site.** The
  generators it describes do not exist yet, and the site documents shipped
  behaviour. It moves to the site when CR-1 lands (backlog DOC-7).

**12.9 Smaller rules.**
- A Fact with **any** Handling field is malformed (it was only
  `expected_sequence`).
- An empty Handling is the same as an unset one, for every command (it was
  only stated for reaction commands).
- The `ContextualCommand` window boundary is named explicitly: pages
  `command.handling.expected_sequence .. events.next_sequence-1`.

> **Amended by 14.31 (pass 14):** `ProcessManagerCoordinatorService` is deleted (a process manager is a domain, with no trigger entry point); a saga's refusal facts also carry the framework-only `causation_id`.

**12.10 Framework-only fields and routes are authenticated by mTLS
identity, on the same RPCs.** `causation_id`, and the caller-supplied
trigger books of `SagaCoordinatorService.Execute` and
`ProcessManagerCoordinatorService.Handle`, are accepted only from callers
authenticated as framework components. A client that sends them is refused
**PERMISSION_DENIED** (a judgement call: the message is well formed, but the
caller is not allowed to send it, and INVALID_ARGUMENT would tell the caller
to fix the message). The rule is in the `entry_points` region of
`command_handler.proto`.
- Resolves T5 (forged causation), SG3 (forged triggers) and CH1: reaction
  delivery and DLQ replay are framework-authenticated, and carry derived or
  original ids.
- Cost: deployments issue framework components their own mTLS identities.

> **Amended by 14.39 (pass 14):** the client library no longer upcasts. The component's coordinator upcasts an incoming command's or fact's payload through the upcaster sidecar before dispatch; the router is handed the current type only. The discouragement stands.

**12.11 Commands can be upcast, but it is discouraged.** The client library
applies the same upcaster chain to an incoming command payload, by type
URL, before dispatch. A command type URL with no handler and no upcaster
path is refused INVALID_ARGUMENT, naming the type URL. The docs
(`upcaster.proto` and the guide's "Versioning commands") steer authors
first to additive fields, then to domain handlers for both versions, and
only last to an upcaster, as a migration aid with a planned removal.
Command upcasting hides stale clients and adds machinery for data that is
never stored.
- Supersedes: "commands are never upcast", the review's first answer to
  the same question (plan, review question 4), revised by the user before
  this pass landed.
- Wire: none. The chain runs inside `CommandHandlerService.Handle`, so
  `UpcastRequest` is unchanged.

**12.12 The crate.** `rust/angzarr-proto`:
- maps every proto `bytes` field to `bytes::Bytes` (`prost_build`
  `.bytes(["."])`; wasm32-safe);
- relies on prost 0.14 deriving `Eq` and `Hash` on every float-free
  message (`Uuid`, `Cover`, `EventRef`, `FactOrigin`, `StateOptions`,
  `StateDescriptor`, `ConflictUnit`, ...). An explicit `type_attribute`
  would conflict with that derive, so a compile-time test pins it instead;
- replaces `ids::fingerprint` and `FINGERPRINT_NAMESPACE` with
  `COMMAND_NAMESPACE`, `reaction_command_id(trigger, component, index)` and
  `fact_command_id(external_id)`, keeping `fact_correlation` (now the same
  value) and the display helpers. Its tests check values computed
  independently with Python's `uuid.uuid5`.

## Pass 13: causation is the direct cause; PM process events; reactor re-runs

Decided by the user after pass 12 (eec6676), closing the two questions pass
12 left open: the meta of a PM's own process events (review PM2, backlog
PR-3) and reactor re-runs (review T8). The protos, the `rust/angzarr-proto`
crate's tests and these documents changed; the crate's API did not.

Nothing is reserved: the 6.6 policy now covers every pass up to and
including 13 (`proto/buf.yaml`). `buf breaking` against eec6676 reports
exactly the deliberate breaks: `EventMeta` field 13 (`command_id`) and field
15 (`causation_id`) deleted without reserving their numbers or names (four
lines, a number and a name each). The new fields take fresh numbers (17,
18), so pass-12 bytes never misdecode into them; the crate's tests decode
pass-12 bytes for 13 and 15 to an empty `EventMeta`. Because `command_id`
keeps its name, its JSON (`commandId`) is unchanged.

> **Amended by 14.31 (pass 14):** a process manager is a domain with no triggers, so every event, a PM's included, carries `command_id`. `triggering_event` (18) is deleted, unreserved; `causation` keeps one arm.

**13.1 `EventMeta.causation` is a oneof of the event's direct cause.**
`oneof causation { UUID command_id = 17; EventRef triggering_event = 18; }`.
`command_id` is set on every event a command produced (client, reaction or
fact) and is still the deduplication key (12.2). `triggering_event` is set
only on a process manager's own process events (13.2). Exactly one is set
on every persisted event. Field 13 is deleted, unreserved.
- Why: the standard's causation (KurrentDB's `$causationId`, NServiceBus,
  Marten, Wolverine) is a message's DIRECT cause. An event's direct cause is
  the command that produced it; a process event has no command, and its
  direct cause is the trigger the PM reacted to. A oneof states that the two
  never coexist.
- Cost: readers switch on the arm; the dedup index reads one arm.
- Supersedes: 12.4's field list (with 13.3).

> **Superseded by 14.31 (pass 14):** a process manager is a domain with no triggers; its inputs are commands (which sagas send it) and facts. Its events carry `causation.command_id` and their input's correlation, and deduplicate on `command_id` before the handler runs. No PM event is trigger-caused, so `triggering_event`, its index and the trigger lookup are deleted.

**13.2 PM process events name their trigger, carry its correlation, and
deduplicate on it.** The PM's coordinator stamps each process event with
`causation.triggering_event` (the trigger's `EventRef`, the same event its
commands' `causation_id` names), the trigger's `correlation_id`,
`recorded_at` and the response's `program_version`; never a `command_id` or a
fact. "Already applied?" for a trigger is "the PM's stream holds events whose
`triggering_event` is this trigger", on a (stream, `triggering_event`)
index; on a hit nothing is appended. A PM writes at most one process write
per trigger, so the trigger alone is the key. Business output stays
payloads only. Resolves PM2; closes PR-3 (implementation: PR-4).
- Why: the PM's stream is an aggregate's stream, and its events need the
  same "already applied?" answer as a command's, for a checkpoint reset or a
  redelivery that bypasses the outbox. The trigger is the identity the
  coordinator already has; deriving a synthetic command id for events no
  command produced would invent a message that never existed.
- Cost: a second, non-unique index on PM streams; the zero-output cost of
  12.2 applies (a reaction that wrote no process events leaves nothing to
  find).
- Rejected: a `command_id` derived from the trigger and PM name at a
  reserved index (backlog PR-3's suggestion), for the reason above.

**13.3 No command-causation on events.** `EventMeta.causation_id` (15) is
deleted. The triggering event of a reaction command (the events' "grand
cause") is not stored on events; that edge goes to OpenTelemetry traces and
logs, as in Marten and Wolverine, by the same principle that sent the actor
to security logs (12.3). `CommandPage.causation_id` (10) **stays**: it is
the command message's own causation per the standard (a command's
causation is its trigger), the input its derived `command_id` hashes, and
transport and trace metadata, not persisted on its events.
- **Forward causation** (`CorrelationQuery`): process events are linked to
  their trigger exactly (`triggering_event`); events of reaction commands
  are linked only by correlation (coarse), grouped per command by
  `command_id`; exact trigger edges come from traces.
- Why: each event records its own direct cause, as the standard does; the
  trigger is one hop further back, and the convention keeps hops in the
  trace. The event store records why (direct cause, correlation, rules),
  not the whole call graph.
- Cost (accepted): the store alone cannot answer "which events did this
  saga's reaction to E produce"; that needs the traces, and their retention
  is the deployment's. Backlog PS-6 (record the edge in spans) and CQ-2
  (the helper) carry it.
- Supersedes: 12.1's "copied onto their events" and 12.4's field list; 6.4's
  "forward causation is derivable from the result" (now exact for process
  events only).

**13.4 Reactor re-runs: no switch; repairs are new commands.** A reaction
`command_id` depends only on (trigger, component, index), never on the
reactor's `program_version` or code. A re-run over a handled trigger (a
checkpoint reset) re-derives the same ids, which every destination answers
DUPLICATE, and a PM's process events dedupe on `triggering_event`.
Checkpoint resets are for recovery only. Repairing what a buggy reactor did
is done with NEW commands (new ids), which append new, correct events after
the buggy-era ones. **History is never lost**: nothing is overwritten,
either way. The framework will ship standard re-drive commands that trigger
reprocessing (backlog RD-1). Resolves T8. The guide's "Re-running reactors"
(`docs/guide/state-and-conflicts.md`) and [idempotency.md](idempotency.md)
document it.
- Considered and dropped: a per-reactor configuration switch putting the
  reactor's `program_version` into the derivation, so a re-run after a
  version bump would yield new ids and apply. It made toggling the switch,
  or bumping the version, silently change every id derived afterwards, and
  made a reset a repair mechanism with no record of intent. With it gone,
  the question of where a saga reports its `program_version` is moot.
- Why: deduplication stays one simple rule (an id applies once, forever),
  and every repair is an explicit command with its own id and audit trail,
  as in the event-sourcing practice of compensating rather than rewriting.
- Cost: a re-run never repairs anything; the developer issues (until RD-1,
  hand-builds) re-drive commands.

**13.5 No reacting-component field.** Events and commands carry no field
naming the reacting saga or PM: source control says what makes what.
Confirms 12.1's "the reacting component is no longer recorded on events".

**13.6 No command-causation on events** (the principle of 13.3, recorded on
its own): an event never carries its producing command's causation. Events
record their direct cause only.

## Pass 14: the coordinator selects snapshots by build version

Decided by the owner on 2026-10-19, superseding 12.6 and backlog RV-3 as
pass 12 wrote it. The protos, the `rust/angzarr-proto` crate's tests, the
contract features and these documents changed; the crate's API gained one
field.

> **Amended by 14.3–14.29 (pass 14):** the coordinator pulls the descriptors (`ComponentService.Describe`); a versionless descriptor fails registration visibly in the coordinator's readiness, not with a status. One leading `v`/`V` is stripped before parsing; queries use the same rule; a response reporting a version other than the registered one is refused; a registration without a version is refused; `snapshot_refused` is NOT reserved (policy 6.6 holds); the upcast type travels in `ErrorInfo` metadata `upcast_type_url`.

> **Amended by 14.39 and 14.40 (pass 14):** the client library's steps in `Handle` are dispatch, then conflicts: the coordinator has upcast the payload (14.39) and dropped the pages the snapshot covers (14.40), so the library folds the starting state and every page it is given.

**14.1 `program_version` is the build version, and the coordinator decides
snapshot validity.** Supersedes 12.6; amends 6.8; partly restores 5.9.
- **The business logic declares no snapshot compatibility.** It implements
  the gRPC protocol and reports its version, nothing more.
- **The version is the business binary's full version**, baked in at build
  time (e.g. by versionator), never a label chosen by hand. It is still
  reported on every `CommandHandlerResponse` and
  `ProcessManagerHandleResponse` (`rules_version`), and the coordinator
  stamps it **in full** on `EventMeta.program_version` and
  `Snapshot.program_version`, per response, so a rolling deployment stamps
  each event with the build that decided it.
- **`ComponentDescriptor.rules_version` (4) is back**: the registration
  hello a component sends its coordinator on startup carries the same full
  version.
- **The coordinator offers a snapshot only if** its state type URL equals
  the registered `StateDescriptor.type_url` and its `program_version` passes
  the domain's compatibility rule against the registered version.
  - Default rule: both versions parse as SemVer 2.0.0 and their major and
    minor numbers are equal. If either does not parse, exact string
    equality.
  - Coordinator configuration may replace the rule per domain with an
    accept pattern and an optional reject pattern, matched against the
    snapshot's version. A reject match wins. Patterns use RE2 syntax
    (linear time, no lookaround, no backreferences) with full-match
    semantics; a pattern outside it is refused when configuration loads.
  - A snapshot that fails is simply not offered: the delivery carries every
    page from sequence 0.
- **`snapshot_refused` is removed** from `CommandHandlerResponse` (3) and
  `ProcessManagerHandleResponse` (4), with the re-deliver-without-snapshot
  path. Both numbers and names are **reserved**, by the owner's ruling,
  ahead of the 6.6 policy (`proto/buf.yaml`).
- The client library's steps in `Handle` are now upcast, dispatch,
  conflicts. It folds whatever snapshot it is given.
- Why: compatibility is an operational policy, not business logic. A
  build version needs no author discipline to bump, and the coordinator
  already holds the registration, so it can refuse a snapshot before
  delivery instead of paying a refused round trip. The registered state
  type also settles T13 at its source.
- Cost: every build changes the stamped version, so the default rule must
  tolerate patch and build-metadata changes (it compares major.minor); a
  semantic change shipped as a patch release reuses old snapshots unless
  the domain's rule says otherwise. Operators own the per-domain override.
- Aligns with: snapshots as caches invalidated by a version check (Marten,
  Axon, Eventuous), here checked where the snapshot is loaded.

> **Amended by 14.37 (pass 14):** the status message is the reason key, never text: an unknown command type is `ROUTER_REASON_UNKNOWN_COMMAND_TYPE` (a fact `ROUTER_REASON_NO_FACT_HANDLER`), with the sent type URL as `ErrorInfo` metadata `type_url` beside `upcast_type_url`.

> **Amended by 14.39 (pass 14):** the coordinator, not the client library, upcasts Command and Fact payloads, through the upcaster sidecar. The router refuses the type it was given; the coordinator answers the caller naming both type URLs.

**14.2 An unknown type after upcasting names both type URLs; facts are
upcast too.** The client library upcasts Command and Fact payloads alike.
A payload whose type URL, after upcasting, reaches no handler is refused
`INVALID_ARGUMENT`; the status message names the type URL as sent, and the
status details carry the type URL the chain ended at. Clarifies 12.11 for
the router work (backlog VC-1).

**14.3 One leading `v` is ignored by the default rule.** Before parsing
SemVer 2.0.0, the default rule strips one leading `v` or `V` from each
version, so `"v1.4.2"` and `"1.4.7"` compare by major.minor. Anything else
that does not parse still falls back to exact equality of the versions as
recorded (`"vv1.4.2"` is not stripped twice). Owner ruling, 2026-10-19.
- Why: git tags and many build tools write versions with a `v` prefix.

**14.4 Queries choose snapshots by the same rule.** While a component
owning the queried domain is registered, `EventQueryService` (a
`TemporalQuery` included) returns a snapshot only if it passes the state
type check and the domain's compatibility rule against that registration.
While none is registered, a query returns no snapshot and every page from
sequence 0. Owner ruling, 2026-10-19.
- Why: a query's caller folds the returned book exactly as business code
  does, so an incompatible snapshot is as wrong there.
- Cost: a query for an unregistered domain replays from 0.

**14.5 Version skew is a handler bug.** A `CommandHandlerResponse` or
`ProcessManagerHandleResponse` whose `rules_version` differs from the
version in the component's registration (an empty one included) is
refused: nothing is persisted or sent; a caller of `Handle` or
`HandleSync` is answered `INTERNAL`; an asynchronous or reaction delivery
(a PM's trigger included) is dead-lettered and alerted, as for any other
handler bug (5.8). Owner ruling, 2026-10-19.
- Why: the registered version is what snapshot selection trusts; a binary
  answering under another version would stamp events and snapshots that
  selection never vetted.

> **Amended by 14.10 (pass 14):** the coordinator pulls the descriptor, so a versionless one is refused in the coordinator's readiness (NOT_SERVING, error log, alert), not with `INVALID_ARGUMENT`.

**14.6 A registration must carry a version.** A `ComponentDescriptor` with
an empty `program_version` is refused `INVALID_ARGUMENT`, so a binary built
without a baked version cannot register. With 14.5, an empty version on a
response is refused too. Owner ruling, 2026-10-19.

**14.7 `snapshot_refused` is not reserved.** Correcting 14.1: policy 6.6
holds, so `CommandHandlerResponse` field 3 and
`ProcessManagerHandleResponse` field 4 are deleted outright, numbers and
names unreserved, and `proto/buf.yaml` keeps no exception. Owner ruling,
2026-10-19.

> **Amended by 14.37 (pass 14):** the sent type URL travels in `ErrorInfo` too, as `type_url`; the status message is the reason key.

> **Amended by 14.39 (pass 14):** the caller still sees `type_url` (as sent) and `upcast_type_url` (where the sidecar's chain ended), but the coordinator fills them. The router knows only the type it was given, which it reports as `type_url`.

**14.8 The upcast type travels in `ErrorInfo`.** Making 14.2 concrete: the
`INVALID_ARGUMENT` status for an unknown type after upcasting carries a
`google.rpc.ErrorInfo` whose metadata key `upcast_type_url` holds the type
URL the chain ended at (the sent one when no upcaster applies), as the
router already does (ADR 0001: errors cross as `google.rpc.Status` with an
`ErrorInfo`). Owner ruling, 2026-10-19.

> **Replaced by 14.21 (pass 14):** a query is judged against the answering coordinator's own registration; with one business process per coordinator there are never several.

**14.9 With several versions registered, a query's snapshot must pass
them all.** While several instances of a domain's component are registered
with different versions (a rolling deployment), a query (`EventQueryService`,
a `TemporalQuery` included) returns a snapshot only if it passes the
compatibility rule against every registered version; otherwise it returns
no snapshot and every page from sequence 0. Settles the open question in
14.4. Owner ruling, 2026-10-19.
- Why: a query has no instance of its own, so the only safe snapshot is
  one every running build would accept.
- Cost: during a rolling deployment across a major.minor change, queries
  replay from 0 until the old instances deregister.

> **Amended by 14.19 (pass 14):** `Describe` returns one `ComponentDescriptor` and `ComponentDescriptors` is deleted; the "one process may host several components" rationale below no longer holds. The pull direction stands.

> **Amended by 14.42 (pass 14):** angzarr-cli generates the descriptor at build time, from the protos. The business process answers `Describe` with it unchanged, and the coordinator validates it (output domain included). The router holds no descriptor logic.

**14.10 The coordinator pulls the descriptors.** Every business process
serves `ComponentService.Describe(DescribeRequest) returns
(ComponentDescriptors)` (new `component.proto`; `ComponentDescriptors {
repeated ComponentDescriptor components = 1; }` in `types.proto`),
answered by the client library from its components' generated descriptors,
one per hosted component. The coordinator calls it when it first connects
to the business process and again every time its channel comes back up;
each successful answer replaces the held descriptors, and holding one is
what "registered" means. Nothing (command, fact, trigger, event) is
delivered to a component without a held descriptor: a waiting caller is
answered `UNAVAILABLE`, and queued and reaction deliveries stay queued. An
answer with an empty `program_version` is refused as a whole: the
coordinator holds nothing from it, logs an error naming the process and
the component, raises an alert and stays `NOT_SERVING`. The coordinator
reports `SERVING` (grpc.health.v1 and its readiness probe) only after a
successful Describe. Version skew on responses stays refused (14.5).
Amends 14.6 (the refusal surfaces in readiness, not as `INVALID_ARGUMENT`,
because the coordinator is the caller). Owner ruling, 2026-10-19.
- Direction: pull, keeping the existing dial direction (coordinator to
  business), as Dapr's sidecar does when it calls the app's configuration
  endpoint on startup.
- Rejected: push, the business process calling its coordinator to
  register (as Envoy's xDS clients, Temporal workers and Axon's
  connector do). The coordinator already dials the business process, and
  push would give every business process a coordinator address and client
  code of its own.
- One shared service, not a Describe RPC on each kind service: one process
  may host several components of different kinds (the router's
  `component_descriptors` already returns a list), so one call per process
  describes them all, and a process serves it once whatever it hosts.
- Cost: a coordinator whose business process is up but answered badly
  stays not ready until the channel is re-established; it is visibly broken
  rather than silently delivering.

**14.11 A failing Describe is alerted only after a grace period.** Amends
14.10. Every failed `ComponentService.Describe` call (unreachable, or an
error status) is logged. An alert is raised only once Describe has kept
failing for longer than the coordinator's `describe_alert_grace_period`
(configuration; default 2 minutes). Until a later Describe succeeds the
coordinator holds nothing from that process, delivers nothing and stays
`NOT_SERVING`. A versionless answer still alerts at once (14.10). Owner
ruling, 2026-10-19.
- Why: a business process that is restarting fails Describe briefly and
  routinely; paging on that is noise, while one that stays down is not.

> **Amended by 14.14 (pass 14):** the PM's state has its own field, `ProcessManagerHandleResponse.process_state` (5); it no longer rides on the last `process_events` book.

> **Amended by 14.40 (pass 14):** the coordinator also loads the snapshot and drops the pages it covers. The router decodes the starting state and folds every page it is given.

**14.12 The client library returns the state on every response.** The
router returns the post-command state in
`CommandHandlerResponse.events.snapshot.state` on EVERY response, and a
process manager's post-reaction state as `snapshot.state` on the last
`process_events` book (a book with no pages when the reaction wrote no
process events). Business code never decides when, and there is no
request flag or ask. The coordinator persists it per the domain's storage
policy (default: newest only), stamping `sequence` and `program_version`,
and offers the stored bytes unchanged with the next delivery, subject to
14.1's checks and the window bound. Owner ruling, 2026-10-19 (the PM
placement is the spec's: the response has no other state slot).
- Why: snapshot cadence is storage policy, not business logic (2.x, SN-2);
  the library already holds the folded state after deciding.
- Cost: a state message on every response, whether or not the policy
  stores it.

**14.13 Client delivery-mode names follow the RPCs.** Client methods are
`handle_async`, `handle` and `handle_sync`; the command builder's are
`execute_async`, `execute` and `execute_sync`, named after `HandleAsync`,
`Handle` and `HandleSync`. The client parity scenarios follow the protos:
a command built without an expected sequence leaves it unset (the
coordinator stamps the head), the builder method is
`with_expected_sequence`, the default conflict resolution is
`UNSPECIFIED`, a cover has no correlation id, and an `EventPage` payload
is never a `PayloadReference`. Owner ruling, 2026-10-19.

> **Superseded by 14.31 (pass 14):** a process manager is a domain served by `CommandHandlerService`; its state is `CommandHandlerResponse.events.snapshot.state`, as an aggregate's, and `ProcessManagerHandleResponse` is deleted.

**14.14 A process manager's state has its own response field.** Amends
14.12. `ProcessManagerHandleResponse` gains `Snapshot process_state = 5`,
the counterpart of the request's `process_state`: the client library sets
`process_state.state` to the post-reaction state on every response, and
the coordinator stamps `sequence` and `program_version` and persists it per
the PM domain's storage policy. The `process_events` books carry payloads
only; a snapshot on them is refused like any other non-payload output.
Field 5, not 4, so bytes from the deleted `snapshot_refused` (4, a bool)
can never decode into a message. Owner ruling, 2026-10-19.
- Why: a dedicated field says what it is; riding on the last book (or a
  page-less one) was a convention every implementation would have to know.

**14.15 Builders never invent a correlation id.** A client's command
builder sends no `correlation_id` unless the sender sets one; the
coordinator applies the proto's rule (an absent correlation is the
command id, itself minted as a UUIDv7 when absent; a fact's is its derived
id). Parity C-0305 says so. Owner ruling, 2026-10-19.
- Why: one rule, applied in one place; a client-minted correlation would
  differ from the command id the coordinator mints and split the trail.

> **Superseded by 14.20 (pass 14):** each PM has its own coordinator; `ProcessManagerHandleRequest.component` and its refusals are deleted.

**14.16 One process manager per request.** The coordinator delivers a
trigger to each subscribed PM component separately.
`ProcessManagerHandleRequest` gains `string component = 3`, the PM's name
as `ComponentService.Describe` reported it, and the response is that one
PM's process events (covers: its own stream), commands and
`process_state`. There is no fan-out to co-resident PMs and no merging of
answers. An empty `component` is refused `INVALID_ARGUMENT` (malformed); a
PM the process does not host is refused `NOT_FOUND`; both terminal in the
existing status set. Owner ruling, 2026-10-19.
- Why: each PM is its own aggregate with its own stream and state; a
  merged answer had no single stream to append to or state to store.

> **Parked by 14.27 (pass 14):** there is no batch helper; this rule waits until a caller needs batching.

**14.17 A batch shares one correlation unless it opts out.** By default
the command builder's batch helper sends ONE `correlation_id` across the
batch's commands: the caller's if given, otherwise one it mints (UUIDv7).
An explicit opt-out sends none, so each command defaults coordinator-side
to its own command id. A single, unbatched builder still sends none unless
the caller sets one (14.15). SDK helpers still mint a command id per
command for retries (CI-7). Owner ruling, 2026-10-19.
- Why: a batch is usually one piece of work, and sharing its correlation
  is what lets `GetCorrelatedEvents` find all of it.

**14.18 Correlation ids in the scenarios are UUIDs.** The client and
parity scenarios used strings ("trace-123", "workflow-123") for
correlation ids; they are 16-byte `UUID`s since 9.1, so the scenarios now
use UUID text. Owner ruling, 2026-10-19.

**14.19 One coordinator, one component, one business process.** A
component is one aggregate, one saga, one process manager or one
projector, and nothing hosts several. A saga or process manager emitting
commands to several aggregates or domains, and a process manager or
projector with several input domains, are still one component.
`ComponentService.Describe` returns one `ComponentDescriptor`;
`ComponentDescriptors` is deleted (it was never in a release). Amends
14.10, whose "one process may host several components" rationale is
withdrawn; the pull direction stands. Parity C-0498 (a host serving
several components) is deleted. Owner ruling, 2026-10-20.
- Evidence (owner's session log): the multi-component support came from
  an agent plan nobody asked for, and its only production use was reverted
  the same day.
- Why: in event-sourcing terms, co-hosting couples independent
  subscribers (one's failure, deploy or backlog stalls the others), and it
  forces one `program_version` on components that change independently. One
  component per process keeps each subscriber's position, version and
  readiness its own.
- Cost: more processes and coordinators to deploy; a small example runs
  several binaries.

> **Amended by 14.31 (pass 14):** a process manager's coordinator is a command handler coordinator for its domain; several PMs told of one event are several sagas, each sending its own PM a command.

**14.20 Each process manager has its own coordinator.** Supersedes 14.16.
`ProcessManagerHandleRequest.component` (3) and its `INVALID_ARGUMENT` /
`NOT_FOUND` refusals are deleted, as are the "never fans out / never
merged" rules: with one PM per process and per coordinator there is
nothing to fan out to or merge. Several PMs reacting to one domain are
several coordinators, each delivering to its own PM with its own process
state. Scenarios C-0576 and C-0577 are deleted; C-0578 is rewritten.
Owner ruling, 2026-10-20.

> **Amended by 14.26 (pass 14):** a standalone query server holds no registration and returns no snapshot.

**14.21 A query is judged by the answering coordinator's registration.**
Replaces 14.9. A query returns a snapshot only if it passes the state type
check and the domain's compatibility rule against the registration of
the coordinator answering it; while that coordinator holds none, it
returns no snapshot. During a rolling deployment each instance's
coordinator judges by its own instance's version. C-0560 is rewritten.
Owner ruling, 2026-10-20.

> **Amended by 14.25 (pass 14):** the open question is settled: the owning coordinator upcasts on every read and publish path through its own business process.

> **Amended by 14.39 (pass 14):** an upcaster is served by an upcaster sidecar, its own process, never by the business process. It is still part of its component: no `ComponentKind`, no descriptor, no coordinator of its own. `upcaster.proto` again allows a separate binary: the sidecar.

**14.22 An upcaster is part of its component.** An upcaster belongs to
the component whose streams it upcasts. It has no `ComponentKind`, no
descriptor and no coordinator of its own, and `UpcasterService` is served
only by that component's own business process. The sentence allowing an
upcaster to be "deployed as a separate binary" is deleted from
`upcaster.proto`; no service or enum value needed removing (there is no
upcaster kind). How a saga, process manager or projector reading another
component's stream gets that component's upcasting stays open (backlog
GAP-1). Owner ruling, 2026-10-20.

> **Amended by 14.24 (pass 14):** a saga has exactly one source and one destination domain; `output_domains` is PROCESS_MANAGER only.

**14.23 One saga per (source domain, destination domain) pair.** Every
reaction that turns one domain's events into another domain's commands
belongs to that pair's single saga, recorded on `ComponentOptions`
(`options.proto`) and `SagaService` (`saga.proto`). In the blackjack
example, the round-history and loyalty sagas (both table -> player) are
merged into `TablePlayerSaga` (saga-table-player): per outcome in seat
order, `RecordRoundResult` then `AwardLoyaltyPoints`. Owner ruling, 2026-10-20.
- Why: one subscriber per pair, so one position, one deployment and one
  version per translation, and no two sagas racing over the same event
  for the same destination.

> **Amended by 14.31 (pass 14):** a process manager sends no commands; `output_domains` (6) is deleted and `output_domain` is SAGA only.

> **Amended by 14.42 (pass 14):** the policy's coordinator refuses a command for any domain but `ComponentDescriptor.output_domain`, not the client library. The descriptor now carries the output domain.

**14.24 A saga has exactly one source and one destination domain.**
Amends 14.23. A saga is a translator between two domains:
`ComponentOptions.input_domain` is its one source and `output_domain` its
one destination (required); `output_domains` is PROCESS_MANAGER only.
Anything needing several destinations is a process manager. Refusals
follow the existing style: angzarr-cli lint fails generation for a saga
with `output_domains` or no `output_domain`; at run time the client library
refuses a saga answer holding a command for any other domain
(`SagaService.Handle` fails `INTERNAL` with no commands, and the
coordinator dead-letters the trigger and alerts). The coordinator does not
check it itself, because `ComponentDescriptor` carries no output domains.
The blackjack example's one saga, `TablePlayerSaga` (table -> player),
already has one destination; no example saga changed. Owner ruling,
2026-10-20.
- Why: a translator between two domains is the saga's whole job; fan-out
  to several destinations is coordination, which is what a process
  manager is for.

> **Amended by 14.29 (pass 14):** "publishing to the bus" means wherever stored events reach a subscriber, live publishing and reads of stored history alike.

> **Amended by 14.39 (pass 14):** the coordinator calls the upcaster sidecar's `UpcasterService`, not its business process's. It also upcasts every incoming command and fact payload before dispatch. The cost moves with it: a sidecar that is down stalls the stream's loads, queries, history reads and deliveries.

> **Dropped as a rule by 14.180 (the owner's ruling, 2026-12-18):** a policy declares no output aggregate and nothing enforces one; each output's aggregate is its type's, stamped by the coordinator (14.179). Kept as guidance, not enforced: "a policy should be single-target, with one policy per target type."

**14.25 The owning coordinator upcasts on every way out of its stream.**
Amends 14.22 and settles backlog GAP-1's open question. The coordinator of
the component that owns a stream upcasts that stream's events on every
read and publish path by calling its own business process's
`UpcasterService`: loading for `Handle` (and a PM's `process_state`),
answering queries, and publishing to the bus. Consumers (sagas, process
managers, projectors) only ever see current event shapes and have no
upcasters of their own. The store is never rewritten. Owner ruling,
2026-10-20.
- Why: the owner of a stream is the only party that knows its old shapes;
  upcasting once on the way out keeps every reader on one shape.
- Cost: publishing and queries call the business process; a business
  process that is down stalls its stream's publishing and queries as well
  as its commands.

> **Amended by 14.39 (pass 14):** option (a) below would mean configuring the standalone server with the stream owner's upcaster sidecar address. The question is still open.

**14.26 Event-store queries may run standalone.** `EventQueryService`
(`query.proto`) is a read-only interface independent of
`CommandHandlerCoordinatorService`. An aggregate (or process manager)
coordinator serves it for its own component's domain; a standalone query
server may serve it for downstream readers with no component behind it,
and serves no command RPCs. Snapshots: through a coordinator, judged
against that coordinator's registration (14.21); a standalone server holds
no registration, so it returns no snapshot and every page from sequence 0
(C-0556, C-0589). Owner ruling, 2026-10-20.
- **Open (owner question): upcasting on a standalone server.** 14.25
  assumes a component behind the server. Proposed options:
  (a) the standalone server is configured with the stream owner's
  `UpcasterService` address and upcasts through it, as the owner's
  coordinator would (consistent results, but a runtime dependency on the
  owner's business process);
  (b) it serves events as stored, and its readers must accept old shapes
  (no dependency, but contradicts "readers only ever see current shapes");
  (c) it is not allowed for a domain whose component declares upcasters.
  Recommended: (a). Not specified in the protos until ruled.

**14.27 No batch helper; the batch-correlation rule is parked.** The
command builder's batch helper is dropped, with parity C-0572 to C-0574.
14.17's rule (a batch shares one correlation by default, the caller's or
one the helper mints as a UUIDv7, with an explicit opt-out) is parked
until a caller needs batching. Decision 1.4 already permits a client
library to batch separate calls on its side; each is still its own
CommandBook. C-0575 stands: a single command never gets a minted
correlation. Owner ruling, 2026-10-20.

**14.28 One command per CommandBook, reaffirmed.** The owner reaffirmed
1.4 and kept the structure: `CommandBook { cover, page, handling }`, with
`CommandPage` as the one command, never a list. The `command_book` and
`command_page` comments now say so, citing 1.4: deduplication, the
expected-sequence check and the outcome are per command, and there is no
wire batching. Site pages that showed `repeated CommandPage pages` or
several pages per book (the CommandBook glossary entry, `pitch.mdx`,
`architecture.md`, and code samples in `patterns.mdx`, `saga.mdx` and
`commands-vs-facts.md`) now show one page. Owner ruling, 2026-10-20.
- Why the page structure is kept: several command pages per book may come
  later as an enhancement, and the structure gives such a design somewhere
  to land. It would need new per-page error, outcome and deduplication
  semantics, and it is not planned. The protos describe only what holds
  now: exactly one command.

> **Amended by 14.39 (pass 14):** the upcasting is the sidecar's, called by the owning coordinator.

**14.29 Upcasting covers stored history, not only live publishing.**
Amends 14.25. The coordinator publishes only what it appends, and business
code writes current shapes, so live publishing never carries an old
shape. Old shapes reach a subscriber when it reads stored history
(catching up, filling a gap, rebuilding). The owning coordinator upcasts
wherever stored events reach a consumer, live publishing and history reads
alike. C-0586 now exercises a subscriber reading stored history. Owner
ruling, 2026-10-20 (from core's report).

> **Amended by 14.31 (pass 14):** a process manager has no trigger; its root is the correlation of the commands and facts addressed to it (their cover root, which a set `correlation_id` must equal), and its edition theirs. A saga's command takes its trigger's correlation, so the rule reaches the same instance.

> **Amended by 14.36 (pass 14, as amended):** the root is no longer the correlation by rule. A policy always names its command's root, for a PM as for an aggregate; "root = correlation" is a convention it may follow. The command still carries its trigger's correlation, and a `correlation_id` that differs from the cover's root is no longer malformed.

**14.30 A process manager's root is its trigger's correlation id.** A
PM instance's stream is (the PM's domain, the trigger's edition, the
trigger's `correlation_id`), and its root IS that correlation id,
unchanged: no derivation (no hash, no UUIDv5) and no text fallback. The
`ProcessManagerService` comment (`process_manager.proto`, Stream) and
`Cover.root` say so, and `buy_in.proto` no longer says the root is
"derived from it by core". Carries over prior angzarr core's decision D-11
(`CorrelationRootExt::correlation_root`), whose UUID branch passed a
correlation through unchanged; its other branch, UUIDv5 of a non-UUID
("friendly") correlation, has nothing to apply to, because every
correlation is a 16-byte `UUID` since 9.1. Owner ruling, 2026-10-27.
- Why: the correlation already names the one cross-domain process the PM
  tracks, and replies route to the instance by it; using it as the root
  makes "this correlation's PM stream" a lookup, with no formula for core,
  the clients and annals to keep identical.
- Cost: a PM has one instance per correlation (per edition); a workflow
  needing two instances of the same PM under one correlation cannot have
  them.
- Aligns with: MassTransit's saga state machines, whose instance key is
  the `Guid` `CorrelationId` ("Saga instances are identified by a unique
  identifier (`Guid`), represented by the `CorrelationId` on the saga
  instance";
  <https://masstransit.massient.com/documentation/patterns/saga>, where
  masstransit.io's saga documentation now redirects).

> **Amended by 14.36 (pass 14, as amended):** "The root is the correlation" below is a convention only: a policy always names a PM command's root, keeping its trigger's correlation; a set `correlation_id` other than the cover's root is no longer malformed, so the start rule is the only rule a PM's coordinator adds to an aggregate's.

> **Amended by 14.37 (pass 14):** `RefusalResponse` is `oneof reason { refusal (1) | diagnostic (3) }`; its `message` (2) is deleted, unreserved: no text crosses. A pass-through refusal with no path is answered `ROUTER_REASON_NO_REFUSAL_HANDLER`, not `ROUTER_REASON_NO_FACT_HANDLER`.

> **Amended by 14.42 (pass 14):** the coordinator owns admission: deduplication, the refusal fact's stream check and the start rule. The router's `admit` is deleted. The coordinator also builds and addresses every refusal fact; the router answers only a translate callback's fact, or none.

> **Amended by 14.78 (ruled 2026-11-02):** one refusal path. Pass-through, `CommandRefused` and the source domain's `on_refused_<Command>` dispatch are gone; a refusal reaches the policy's `Translate`, which answers a fact of its source.

> **Amended by 14.118 and 14.126 (ruled 2026-12-09):** a process manager handles EVENTS ONLY, from one or more sources, and never takes commands; event handlers that send commands declare `sends`, reversing "no `sends`".

**14.31 A process manager is a domain.** Owner rulings of 2026-10-27
(ruling 7 of the angzarr/annals common plan) and 2026-10-28 (rulings 7 and
9 as settled after the pm-inputs survey; two earlier drafts of this entry,
"facts in, facts out" and "facts only", are withdrawn). It also writes into
the spec the owner's ruling **P1** of 2026-10-26 ("a pm would calculate
the data needed for cross-domain commands, emit events with that data,
then sagas for those domains would fire the events"), which the protos
had never carried. Amends 2.2, 5.6, 12.10, 13.1, 13.2, 14.14, 14.20, 14.24
and 14.30.
- **A PM is just a domain.** Its inputs are COMMANDS, which it may refuse,
  and FACTS (timeouts, webhooks, refusal facts), which it never refuses.
  It has NO triggers: it subscribes to no domain, and the saga for
  (another domain, the PM's domain) turns that domain's events into
  commands to the PM. Its only output is its own events (P1): it sends no
  commands. It is served exactly as an aggregate is: its business process
  implements `CommandHandlerService` and its coordinator serves
  `CommandHandlerCoordinatorService` for its domain. So
  `ProcessManagerService`, `ProcessManagerCoordinatorService`,
  `ProcessManagerHandleRequest` and `ProcessManagerHandleResponse` are
  deleted, unreserved (6.6); `process_manager.proto` keeps only the
  comment that says what sets a PM apart: its root and its start rule.
  Its `(command)` entries are declared like an aggregate's, and `Handling`
  applies to its commands as to any domain's.
- **The root is the correlation (14.30 amended; a convention only, 14.36
  as amended).**
  A PM instance's root is its correlation id, unchanged. A command or fact addressed to a PM names
  the instance in its cover; a `correlation_id` left unset is given the
  root, and one set to anything else is malformed. A saga addressing a PM
  therefore names the instance its trigger's correlation names. This is
  the one pipeline rule a PM's coordinator adds to an aggregate's.
- **Refusals (2.2 amended; owner's rulings, 2026-10-28; plan ruling 7,
  "REFUSAL WIRING").** In the owner's words: "saga calls foreign command
  handler, which refuses. saga then calls its domain command handler and
  passes it a fact (that the foreign CH refused)". A saga's target, an
  aggregate or a PM alike, refuses a saga's command as it refuses any
  command (a business rejection, `FAILED_PRECONDITION`) and records
  NOTHING. The refusal goes back to the SAGA, which builds ONE unrefusable
  refusal fact for its OWN source domain; that domain's fact handler
  decides what the refusal means and records its own events.
  - **A typed refusal object.** "The base CommandRefused fact is created
    by the saga. It will have an Any type to pack the foreign refusal
    object into. The foreign refusal object is business-specific code. The
    refusal object is passed back to the saga by the command-refused
    return type." Which refusal objects a command's handler may return is
    named by an ANNOTATION, like `emits` (the owner's ruling, for
    consistency): `CommandOptions.refuses` (4), `repeated string`, the
    fully-qualified refusal types, messages of the command's own domain,
    in exactly `emits`' form (it names the types directly, as `emits` does,
    not a wrapper message). When set, the generated handler returns its
    events or one of those typed refusals; when empty, a raw refusal
    payload (`Any`) or a message only. The client library packs the chosen
    refusal object, the concrete message, into the status details as an
    `Any`; and the refused saga receives `RefusalResponse { refusal,
    message }` (`types.proto`: `refusal` the packed object; `message` the
    status message, which the transport always carries, kept for the
    translating callback and for a dead letter but never forwarded).
    Generation fails, mirroring `emits`' references, on a `refuses` type
    that does not resolve or is not a message of the command's own domain.
    (The draft's `<Command>Refusal` naming convention and its orphan-name
    lint are withdrawn.)
  - **The saga builds the fact, so the coordinator calls it in both
    modes.** `SagaService.OnRefused(Refusal { event, command, response })
    returns (OnRefusedResponse)`. Pass-through (the default): the saga's
    generated code, with no user code, answers the standard
    `CommandRefused { command, refusal, trigger }` and nothing else
    (`refusal` the typed object still packed; `trigger` the triggering
    event's `EventRef`), and the source domain's command handler has a
    generated dispatch by the foreign command's type,
    `on_refused_<Command>(refusal, state) -> events`, where its author
    writes the reaction and unpacks the refusal object; the source imports
    the foreign protos (accepted). Translate: the saga's callback
    `on_refused_<Command>(Refusal)` reads the typed refusal object and
    returns a DOMESTIC fact, so the source never refers to the foreign
    protos. **This is why translate exists** (owner's ruling): since
    `CommandRefused` carries only the foreign object, with no reason or
    message, a domain that does not want to unpack a foreign object, or
    import foreign protos, has the saga unpack it there and hand over a
    domestic fact.
  - **The switch is the CLI's only.** "cli may have to have that switch,
    as it's compile time." angzarr-cli selects pass-through or translate
    per saga or per saga command, as a flag and as a build-config entry;
    pass-through is its default, and selecting translate makes the saga's
    callback for that command required, so a missing one fails generation
    (or the build). No proto option carries the mode, and nothing about it
    is visible at run time beyond which fact type arrives.
  - **No declaration of what a saga sends.** "Declaring commands it may
    send is a mistake, period." So there is no `sends`; and the source's
    `on_refused_<Command>` dispatch is inferred from the handlers it
    defines (the handler registration is the declaration, as for facts),
    so there is no `refusals` either (the owner's ruling, accepting the
    drafter's choice). Consequence,
    stated plainly: the generator can no longer check refusal coverage
    against what a saga sends. A refusal with no path, a pass-through
    `CommandRefused` whose command type the source defines no handler for,
    is caught only at RUN time: answered `ROUTER_REASON_NO_FACT_HANDLER`, dead-lettered
    and alerted. What the generator can still check: the `refuses`
    diagnostics above, and that a command selected for translate has its
    callback.
  - **Identity: the refused command's id.** The refusal fact's
    `command_id` IS the refused command's `command_id`, in both modes, with
    no prefix and no derivation; its `fact_origin.external_id` is that id's
    canonical text (accepted). One id therefore appears in two streams by
    design: never applied in the foreign (target) stream, which recorded
    nothing, and recorded as the refusal fact in the domestic (source)
    stream. Both ends deduplicate on it.
  - **The exact stream (owner's ruling).** A refusal fact is accepted only
    by the exact stream its trigger `EventRef` names: domain, root and
    edition. The coordinator addresses it there; a fact for any other
    stream is a saga bug, and every coordinator refuses it.
  - **Mechanics.** The coordinator stamps the fact's `causation_id` (the
    triggering event) and the trigger's correlation, and writes
    it as a new outbox entry in the transaction that clears the command's
    entry; a crash retries the step. annals makes the same calls directly,
    in the chain. Only a business rejection reaches `OnRefused`;
    retryable failures are retried and any other terminal failure is a
    bug, dead-lettered and alerted. The fact is unrefusable, so
    compensation cannot loop.
  - **Owner's rulings (2026-10-28, accepted):** the `refuses` annotation
    (above); `RefusalResponse { Any refusal; string message }`; the
    source's `on_refused_<Command>` dispatch inferred from the handlers it
    defines, with no `refusals` declaration. A refusal with no path is
    dead-lettered for a human and alerted; a failing translating callback
    is dead-lettered and alerted like any handler failure; a fact its
    source cannot ingest is dead-lettered and alerted at the source.
  - **A context object was considered and deferred.** The owner first
    asked for an opaque context the saga could attach to a command and get
    back in the callback, then judged it unnecessary complexity: a
    stateless saga's event, command and response already carry everything
    it used, except data it used but left out of the command, and the fix
    for that is to put the data in the command. Taking one struct,
    `Refusal`, keeps a `context` field addable later without breaking saga
    code. Nothing extra rides in the outbox entry.
- **The one exception to "a saga never delivers a fact".** A saga's
  business code still emits Commands only (`SagaResponse.commands`). The
  rule that a coordinator refuses a Fact carrying `causation_id` gets
  exactly one exception: a refusal fact, addressed to the exact stream
  its `causation_id` names (domain, root and edition: the stream of the
  saga's triggering event), whose
  `command_id` is the refused command's rather than a derivation.
- **Start rule (B1, adapted; owner's ruling of 2026-10-28, accepted).** Only input types
  (command or fact) the PM declares as starting (`CommandOptions.starts`,
  3; advertised as `ComponentDescriptor.starting_types`, 7) may start an
  instance. Any other input for a correlation with no instance is not
  delivered, decided by the coordinator before the handler by the type URL
  after upcasting: a FACT is skipped silently (answered `APPLIED`, no
  events, nothing dead-lettered or alerted). A COMMAND is refused:
  `FAILED_PRECONDITION` with an `ErrorInfo` reason `COORDINATOR_REASON_PM_NO_INSTANCE`,
  recording nothing (the drafter's proposal, accepted by the owner).
  Reasons: a
  command is refusable, and a silent `APPLIED` would tell the sender a
  command took effect that did not; a saga's refused command yields its
  refusal fact for the saga's source, which decides what an unstarted
  process means for it, by the same mechanism as every other refusal (or,
  with no handler there, it is dead-lettered for a human). The alternative, a silent skip as for a fact, was not taken. A
  PM should declare as starting every input that can arrive first.
  `starts` on an aggregate's entry fails generation; a PM with no starting
  input draws a generator warning (the owner's ruling); a non-PM descriptor listing
  `starting_types` is refused like one with an empty `program_version`.
- **Deduplication and the handler context.** By `command_id` and by fact
  id (a fact's `command_id`, derived from its `fact_origin`), on the PM's
  stream, before the handler runs, as for any domain. One handler context
  carries the input's identity (its `command_id`, its `fact_origin` for a
  fact, its correlation, the instance's root). There is no trigger:
  `EventMeta.triggering_event` (18) is deleted, unreserved, with its index
  and the `find_triggered` lookup, and `EventMeta.causation` keeps one arm,
  `command_id` (13.1 and 13.2 amended; 13.2's "trigger-caused events carry
  no command" has no referent left). `EventConsumer.applies` (3), which
  told a PM's own fold from a trigger, is deleted, unreserved; an `(event)`
  entry naming a PM with a source domain fails generation.
- **Failures.** A failing PM fact handler is a bug: the fact is
  dead-lettered and alerted, a waiting sender answered `PARKED`. A command
  handler failing with anything but a business rejection is a bug too,
  handled as for an aggregate (a saga's command dead-lettered and alerted).
- **Outputs are the PM's own events.** `ProcessManagerHandleResponse.commands`
  (2) is deleted with the message. To act on another domain a PM records
  an event carrying that command's data, and the saga for (the PM's
  domain, that domain) builds the command (14.23, 14.24).
  `ComponentOptions.output_domains` (6) is deleted, unreserved, and
  `output_domain` is SAGA only (ruled).
- **The outbox is polymorphic.** Owner's ruling, 2026-10-28: "leave it; if
  we need an outbox it should be polymorphic". 5.6's transient outbox is
  one transactional outbox naming no component kind: any component whose
  output leaves its own stream stores that output atomically with its
  source checkpoint, dispatches it, then clears it, and redelivery re-sends
  it verbatim. Today the saga is the only user, for its commands and its
  rejection facts (written as a new entry in the transaction that clears
  the refused command's). A PM needs none:
  its only output is its own events, and it consumes no stream, so it has
  no checkpoint.
- **What sagas now do:** carry every event a PM must hear of into the PM,
  as commands, and every PM decision out of it, as commands; and deliver
  any refusal of their commands to their own source domain as a fact,
  passed through or translated. In the
  blackjack example, `TableBuyInSaga` (table -> buy-in: `StartBuyIn`, the
  starting input, and `RecordPlayerSeated`) and `PlayerBuyInSaga` (player
  -> buy-in: `RecordFundsHeld`, `RecordFundsCaptured`) feed the PM;
  `BuyInPlayerSaga` (buy-in -> player: `HoldFunds`, `CaptureFunds`) and
  `BuyInTableSaga` (buy-in -> table: `ConfirmSeat`, `ReleaseSeat`) carry
  its decisions. Two refusals run end to end, one per mode. Pass-through:
  the wallet refuses `HoldFunds` and records nothing, `BuyInPlayerSaga`
  forwards `CommandRefused` packing the wallet's `InsufficientFunds`, the
  buy-in's `on_refused_HoldFunds` unpacks it and records `BuyInFailed`,
  and `BuyInTableSaga` releases the seat. Translate (selected for
  `ConfirmSeat` by the build config): the table refuses `ConfirmSeat` with
  `SeatNotConfirmable`, `BuyInTableSaga`'s callback reads it and returns
  the buy-in fact `SeatConfirmationRefused`, the PM records `BuyInSeatLost`, and
  `BuyInPlayerSaga` releases the hold.
- **Withdrawn with the earlier drafts:** triggers as a PM input and their
  dedup by `find_triggered`; the `cause` oneof; the facts-only PM; sagas
  forwarding facts to a PM, and the saga contract change that allowed it;
  the reaction-origin fact id; the trigger-page proposal (which page of a
  saga's trigger book is the trigger stays open, backlog OB-6).
- **Drafter's choices.**
  - Accepted by the owner on 2026-10-28 (owner's rulings):
    - the correlation names the instance; a failing PM handler is
      dead-lettered and alerted; for B1, the `starts` / `starting_types`
      naming, the upcast type-URL match and the silent skip of a fact;
    - the start rule for a non-starting COMMAND: refused
      (`FAILED_PRECONDITION`, `COORDINATOR_REASON_PM_NO_INSTANCE`), recording nothing;
    - the callback failure rules: only `FAILED_PRECONDITION` reaches the
      callback; a refused command with no callback is dead-lettered and
      alerted; a failing callback is dead-lettered and alerted;
    - the deletions and shapes: `ProcessManagerService`,
      `ProcessManagerCoordinatorService` and their messages (a PM is
      served by `CommandHandlerService`; `process_manager.proto` is
      comment only); `EventMeta.triggering_event`; `EventConsumer.applies`;
      `causation` as a one-arm oneof; `Handling` on commands to a PM, as
      on an aggregate's;
    - the names `on_refused` (the handler prefix), `Refusal { event,
      command, response }`, `RefusalResponse` and `OnRefused`, kept;
      `RefusalCallback`, `RefusalFact`, `refusal_types` and the
      `(on_refused)` option were confirmed too, then replaced by the
      refusal-wiring ruling (below);
    - the refusal wiring (plan ruling 7 and the rulings that refined
      it): the saga builds the fact (so `OnRefused` serves both modes);
      the typed refusal object, packed as an `Any`; pass-through by
      default and translate as the CLI selects, with no proto option; no
      declaration of what a saga sends; the refused command's id as the
      fact's id, and its canonical text as the `external_id`;
    - the names `CommandRefused`, `RefusalResponse` and
      `OnRefusedResponse`;
    - (2026-10-28, later) `CommandRefused` is only `{ command, refusal,
      trigger }`, the reason translate exists; and a refusal fact is
      accepted only by the exact trigger stream, root included;
    - (2026-10-28, final) typed refusal objects named by the `refuses`
      annotation, in `emits`' form, with `emits`-style generation errors
      (an unresolved type, or one from another domain); `RefusalResponse
      { Any refusal; string message }`; the source's `on_refused_<Command>`
      dispatch inferred from its handlers, with no `refusals` declaration;
      and PMs declaring their starting inputs (B1), with a lint warning
      when a PM declares none.
  - Removed by the refusal-wiring rulings: the `(on_refused)` option and
    `RefusalCallback` on fact messages, `RefusalFact`,
    `ComponentDescriptor.refusal_types`, the `"angzarr-refusal:"` prefix
    and its derivation; then `ComponentOptions.sends`, `SagaSend`,
    `refusal_fact` and the exactly-one-path rule and lint; and
    `ComponentOptions.refusals` (inferred instead); then
    `CommandOptions.refused_with`, and `CommandRefused`'s `reason` and
    `message`; then the `<Command>Refusal` naming convention and its
    orphan-name lint (replaced by `refuses`).
  - Still for the owner to confirm:
    - in the example, the refusal objects `InsufficientFunds` and
      `SeatNotConfirmable`, the build config selecting translate for
      `ConfirmSeat`, the command names (`StartBuyIn`, `RecordFundsHeld`,
      `RecordPlayerSeated`, `RecordFundsCaptured`), the saga names
      (`TableBuyInSaga`, `PlayerBuyInSaga`, `BuyInPlayerSaga`,
      `BuyInTableSaga`), `BuyInFailed`, `PHASE_FAILED` and
      `failure_reason`, and stale steps accepted as no-ops rather than
      refused.
- **What PMs were for, and where each warrant now lives.** The
  2026-10-19 `process_manager.proto` warranted a PM by five things; each
  is still served:
  - its own workflow state, not derivable from aggregates: the PM is a
    domain, whose stream and state are its own;
  - status queries ("show all pending fulfillments"): the PM's own
    events, read and projected like any domain's;
  - timeouts and scheduling: facts addressed to the PM (a timer or a
    webhook), never refused;
  - reacting to several domains: sagas from those domains, sending the PM
    commands;
  - tracking the replies to the steps it starts: sagas into its domain for
    the replies, and the refusal facts of its outbound sagas (passed
    through, or translated) for the refusals.
  The cost, in the owner's terms: the workflow's "what to send next"
  moves out of the PM into its outbound sagas, so a PM's events must carry
  enough data for those sagas to build each next command (a saga takes
  everything from the event and never looks anything up). And, in the
  owner's words, "if we want all that in a single process again, we can
  use an annals domain for that": where a workflow's logic should live
  together, the PM and its outbound sagas can be deployed as ONE local
  (annals) domain, a single process in which the saga hops are chained
  calls in one unit of work. That recovers the old single-handler cohesion
  without a special PM shape, because components are deployment-agnostic:
  they assume nothing about distribution (plan ruling 13).
- Why: one input shape for every domain (commands and facts) and one
  output shape for every stateful component (its own events); sagas are
  the one place where one domain's events cross into another; a refusal
  reaches the one domain that asked for the refused step, durably and
  unrefusably, with no side channel and no stateful sender.
- Cost: every cross-domain step is a saga hop each way, and one saga per
  (source domain, PM) pair to deploy; every domain whose events feed a
  domain whose sagas' commands can be refused handles their refusals,
  importing the foreign protos in pass-through mode, and a missing handler
  is found only at run time (a dead letter), since nothing declares what a
  saga sends; a refusal is recorded
  only by the
  source, not by the refusing domain, so the target's stream never shows
  what it turned away.
- Aligns with: the PM-as-domain shape of IDDD (process state in an
  aggregate fed commands by listeners), Akka (an entity with command
  handlers) and EventFlow (sagas as event-sourced aggregates), per the
  pm-inputs survey; and the event-carried-state idiom the owner adopted in
  P1. Diverges knowingly from the frameworks whose sagas (their process
  managers) consume events and send commands themselves. Verified against
  each framework's documentation on 2026-10-28:
  - Axon Framework 4.10: the saga example's event handler calls
    `commandGateway.send(new PrepareShippingCommand(...))` and
    `commandGateway.send(new CreateInvoiceCommand(...))`
    (<https://docs.axoniq.io/axon-framework-reference/4.10/sagas/associations/>).
    Axon Framework 5 has no saga yet ("Sagas do not have a replacement yet
    in Axon Framework 5",
    <https://docs.axoniq.io/axon-framework-reference/5.0/sagas/implementation/>).
  - NServiceBus: a saga "should only interact with its own internal state
    and send or publish messages", and for external work it should "Send
    (command) messages to dedicated message handlers"
    (<https://docs.particular.net/nservicebus/sagas/>).
  - MassTransit: a saga "drives the next steps in the process by
    publishing events or sending commands"
    (<https://masstransit.massient.com/documentation/patterns/saga>).
  The IDDD, Akka and EventFlow alignment is the survey's reading, not
  re-verified for this entry.

> **Amended by 14.36 (pass 14):** a fork is at the sequence its `EditionCreated.parent_sequence` states, at or below main's head for that stream (above it is a conflict), with no implicit "head at write time" rule. On arrival the system layer records the head it read; an origin `ForkStream` states its sequence. The fork point is per stream; no cross-stream snapshot is promised.

> **Amended by 14.168 (ruled 2026-12-16):** a process manager's business process serves `CommandHandlerService` again, as an aggregate's does, but is called on Record only, with each trigger the coordinator wraps as a fact (`RecordTrigger`, or `RecordRefusal` for a refusal of a command it sent); its coordinator still takes events only and serves no Handle or Record to a caller. Its accepted answer carries its outputs (`Accepted.outputs`).

**14.32 Editions are per-stream forks.** Owner rulings, 2026-10-28 (plan
ruling 14, and the rulings on its first draft). Supersedes 6.5's
administrative create and edition record, and EA-3's whole-system
divergence default. Every fork is per stream: there is no global position
and no fork at one (14.35).
- **An edition is a set of per-stream forks.** Creating edition X forks an
  origin stream S = (D, main, R): an `EditionForked { edition,
  parent_sequence, propagated_from, forked_by }` event
  (`types.proto`, the `editions` region) is appended to (D, X, R) at the
  sequence it states, by default S's NEXT sequence (main's head), and at
  most that (14.36). It is the first event of X's version of S, and its
  sequence (the fork sequence) marks main's end and X's start for that
  stream. It is a framework event: no business code ever sees it, and its
  own `command_id` is framework-derived, never that of the command whose
  arrival made it.
- **Read rule, per stream.** (D, X, R) reads main's events below its own
  fork sequence, then X's own events. Main's later events never reach it.
- **The fork travels with the data (ruled).** The owner: "it's not lazy,
  but it is eventually consistent. Edition creation events propagate on
  the same system as data flows". When a SAGA's command in X reaches a
  stream with no fork in X, that arrival is the propagation: the
  coordinator appends the stream's `EditionForked` at the stream's main
  head as it read it (a race with main leaves the fork where it says;
  14.36), with
  `propagated_from` = the fork event of the stream the saga reacted to and
  `forked_by` = the arriving command's id, then handles the command.
  Streams X's activity never touches are never forked; the data flow is
  the only bound. A process manager is a domain: saga commands into it
  carry the fork like any other, and nothing is PM-specific.
- **From outside, refuse until propagated (ruled).** A command or fact that
  is not a saga's, addressed in X to a stream with no fork in X, is refused
  `FAILED_PRECONDITION` with `ErrorInfo` reason `EDITION_NOT_FORKED` (the
  owner accepted the code), writing nothing; `ForkStream` forks such a
  stream explicitly. A query or subscription of an unforked stream reads
  main's version and forks nothing (ruled).
- **No metadata store.** The edition registry is deleted: `Edition`,
  `CreateEditionRequest` and `CreateEdition`. `EditionAdminService`
  (`meta.proto`) is `ForkStream` (append an origin fork; the first creates
  the edition; an already-forked stream is `ALREADY_EXISTS`),
  `ListEditions` (a query over X's own fork events, answered as derived
  `EditionSummary` rows) and `DeleteEdition` (below). An edition is known
  while any fork event of it exists, which is a query over the edition
  stores, cacheable; one never created,
  or deleted, is refused `NOT_FOUND`. Where an edition's rows live is
  configuration. (Store placement, `EditionSummary`, `ALREADY_EXISTS` and
  existence as a cacheable query were accepted by the owner.)
- **Main knows nothing of an edition (the owner's invariant).** "All
  data/messages for the edition should exist in the EDITION's
  stream/data store. The main timeline should have no knowledge of
  edition create or delete." `EditionForked` lives only in the edition's
  streams (D, X, R), in the edition's configured store, and every row of
  X carries X in its key. Nothing is appended to, recorded in, indexed against or read
  from main's streams for an edition's lifecycle, except that a fork reads
  main's head (its fork sequence) and a stream in X reads main's events
  below it. `propagated_from` names a stream in X, never in main;
  `ListEditions` and the existence check query X's own events; X's outbox
  entries, positions and deliveries are X's processing, apart from
  main's. Main's coordinators, projectors and readers behave as if no
  edition existed: creating and deleting an edition leaves main's
  streams, outbox and positions byte-for-byte unchanged.
- **Deletion: sequenced, then every row tagged X removed (the owner's
  rulings).** In the owner's words: "deletion will have a seq number that
  needs to be after the work in flight", "the retries on the timer will
  already be handled by sequencing", "don't create new stuff for it", and
  finally: every row of X carries X in its key, so `DeleteEdition(X)` is
  sequenced after X's in-flight work, then removes every row tagged X
  from X's store(s), its own sequencing included. Nothing remains: no
  tombstone, no per-stream deleted state, no `NOT_FOUND`-after-delete
  state beyond X being unknown again, nothing travelling to forked
  streams, no coordinator querying fork events.
  - **The sequence point needs no marker (the owner's ruling; superseded
    by the amendment below, and there is no commit position, 14.35).**
    `DeleteEdition` takes X's commit position at the call; the removal runs once all of X's work below it has completed (X's outbox
    holds no entry below it, and X's deliveries and subscriptions have
    passed it). That is ordering, not polling; nothing retries. So no
    `EditionDeleted` event is written (and the message is deleted): the
    position the call takes is the sequence. The removal takes every row
    tagged X, including any written after the point.
  - A later saga command in X re-forks its target like any arrival, so X
    reappears in `ListEditions` for the user to delete again.
  - A delete that genuinely fails (rows that cannot be removed) is
    dead-lettered and alerted, like any failed delivery.
  - **Known limitation:** X's work that never completes (for example
    commands of X held in an undeployed saga's outbox) holds the delete
    back; the edition stays visible in `ListEditions` while it waits, and
    the user can act on it there.
- **Withdrawn with the earlier drafts:** eager propagation of a fork from
  the origin along recorded reaction edges, the saga coordinators' edge
  table, the hop limit (8) and fan-out alert (1,000), the 13.3 amendment
  for the edge rows (13.3 stands as it was), on-demand forks for any input,
  `EditionForked.on_demand` (replaced by `forked_by`), the arrival fork's
  re-check of a delete with its `NOT_FOUND`, any retry timer for a
  delete, and the `EditionDeleted` tombstone that travelled the saga
  flows (with its per-stream deleted state and its `propagated_from`).
- **Accepted by the owner:** the shapes, `EditionForked` with `forked_by`,
  and the fork event's own framework-derived command id.
- **Owner's rulings, 2026-10-28 (all the drafter's choices settled):**
  the spec as drafted is approved; `EditionDeleted` is dropped, and the
  delete's sequence point is X's commit position at the call, with no
  marker event (superseded by the amendment below; 14.35); `EditionForked`
  with `forked_by`, the fork event's own framework-derived command id, `EDITION_NOT_FORKED`, store placement by
  configuration, `EditionSummary`, `ALREADY_EXISTS` on an already-forked
  stream, and existence as a cacheable query over fork events are all
  accepted.
- Why: an edition forks only what its activity touches, when the data
  reaches it, at that stream's own point, with no second source of truth
  beside the events, and nothing to bound but the data flow itself.
- Cost: an edition's streams diverge at slightly different moments
  (eventually consistent); a caller
  that wants to address a stream the edition has not reached must fork it
  first; existence checks query the edition stores; a deletion completes
  eventually, in order, and waits on any of X's work that never
  completes.
- Aligns with: copy-on-write branching of event streams (a fork is the
  stream's first event in the branch), and with angzarr's own rule that a
  reaction stays in its trigger's edition.

> **Amended (the owner's later rulings, 2026-10-28): meta-events, and
> deletion as an event.** Where 14.32 above says `EditionForked`, read
> `io.angzarr.v1.meta.EditionCreated`; where it says deletion removes every
> row tagged X in one sequenced operation, read the sequence below. It
> supersedes "Deletion: sequenced, then every row tagged X removed" and its
> "no `EditionDeleted`" sub-ruling.
> - **Framework meta-events have a reserved namespace,**
>   `io.angzarr.v1.meta` (`meta/events.proto`). A meta-event is a real
>   event, appended and stamped like any other with a framework-derived
>   `command_id` of its own; stores and coordinators may recognise one by
>   its type URL and act on it; business handlers never see one. Only the
>   meta-events something needs are defined: `EditionCreated` (the fork
>   event, renamed; the owner: "the fork event is renamed EDITION
>   CREATION") and `EditionDeleted`.
> - **Deletion is an event that exists in its domains** (the owner:
>   "delete edition / EditionDeleted needs to be an EVENT, to propagate via
>   sagas to other domains"; "it needs to exist in its domains"). Per
>   stream of X, in this order: (1) RECORDED: `DeleteEdition` appends
>   `EditionDeleted` to X's origin streams, and each stream the deletion
>   reaches records its own, in its own domain, in sequence after its
>   earlier work; (2) PROPAGATED: the recorded event travels onward through
>   that domain's saga flows to the next domains, like any event
>   (angzarr automates it; annals does it in its in-process chain of
>   committed steps); (3) REMOVED: only after it has propagated onward (its
>   outgoing saga steps and outbox entries for it have completed) are the
>   stream's rows tagged X removed, the `EditionDeleted` event included.
>   Nothing remains. A removal before propagation is a bug.
> - `EditionDeleted { edition, propagated_from, deleted_by }`: the stream's
>   own sequence orders the deletion after its earlier work; the last two
>   mirror `EditionCreated`'s propagation fields.
> - **Known limitation, with no new mechanism:** a stream of X that the
>   deletion cannot reach through the saga flows keeps its rows and stays
>   visible in `ListEditions`, for the user to act on.
> - **After deletion, a later arrival is refused** (the owner, revising
>   the draft's D6): once an edition is deleted, a later arrival in it (a
>   saga command, or a step's position on a removed stream) is refused
>   `NOT_FOUND`, because the edition does not exist; it re-creates neither
>   the stream nor the edition. Only an explicit create (`ForkStream`)
>   brings the name back. This replaces 14.32's "a later saga command in X
>   re-forks its target like any arrival, so X reappears in
>   `ListEditions`". A store knows it from its rows alone (flagged): an
>   edition is DELETED, or being deleted, while any stream of it holds an
>   `EditionDeleted`, and does not exist once no `EditionCreated` of it
>   remains anywhere; an arrival's creation (one with `propagated_from`)
>   and a position on a stream with no rows of the edition are refused in
>   either case.
> - Main is still never written: all of this lives in X.

> **Amended again (the owner's rulings, 2026-10-28): who owns the edition
> lifecycle.** The ROUTER never sees a meta-event; the ANGZARR SYSTEM
> LAYER owns the edition lifecycle (the owner: "edition is the angzarr
> SYSTEM").
> - **The router** is pure business dispatch: domain, process manager and
>   policy handlers; typed refusals and the refusal path; the dedup
>   DECISION; the process manager start rule; and one edition rule, that
>   a policy's commands stay in their trigger's edition.
> - **The angzarr system layer** is ONE shared piece of system code, a
>   transport-free crate in angzarr-core (`angzarr-io/angzarr`; working
>   name `angzarr-system`; placed there by 14.36), which BOTH runtimes
>   (the angzarr-embedded kernel, locally; core's coordinator,
>   distributed) call around the router's
>   business dispatch. It is neither the router nor reimplemented per
>   runtime. It owns everything else of an edition:
>   - **Creation on arrival:** when a policy's command in X arrives at a
>     stream with no rows in X, the system layer writes that stream's
>     `meta.EditionCreated`, then hands the command to the router as an
>     ordinary command in X.
>   - **Refusals, before the router is called** (the system layer's): outside input to an
>     unforked stream, `FAILED_PRECONDITION` reason `EDITION_NOT_FORKED`;
>     an arrival in an edition that is deleted, or being deleted,
>     `NOT_FOUND` reason `EDITION_NOT_FOUND`; a meta-event payload
>     arriving from outside the system layer, `INVALID_ARGUMENT` reason
>     `META_EVENT_FROM_OUTSIDE` (flagged: the name and status). Nothing
>     is written in any of them.
>   - **Deletion's transit:** the system layer writes `meta.EditionDeleted` in
>     X's origin stream(s), then propagates it along the streams its
>     policies reached in X, as its own write in each (recorded
>     in each, propagated onward, then removed); a stream with nothing of X
>     left is skipped, and nothing is created or forked there. It is not
>     carried as a policy command.
>   - **Filtering:** the system layer filters meta-events out of everything
>     policies and handlers see; no business code runs for one.

> **Amended by 14.107 (ruled 2026-11-02):** forks no longer travel with the data: every stream is forked explicitly with ForkStream, and an input in an edition to an unforked stream is refused `ANGZARR_REASON_EDITION_NOT_FORKED`. Deletion is by enumeration of the forks, with no `EditionDeleted` event and no propagation; this revisits the 2026-10-28 ruling that a deletion is an event propagated through the policies, whose premise (forks that propagate) is gone.

**14.33 The stateless event-to-command mapper is a POLICY, not a saga.**
Owner ruling, 2026-10-28. Canon calls a saga stateful: what angzarr has
called a saga (it reacts to one domain's events and builds commands for
another, keeping no state of its own) is a POLICY, and the stateful
coordinator canon calls a saga is angzarr's process manager, a domain
(14.31). A mechanical rename, with no behaviour change:
- `saga.proto` is `policy.proto`; `SagaService` is `PolicyService`,
  `SagaCoordinatorService` `PolicyCoordinatorService`, `SagaResponse`
  `PolicyResponse` (its HTTP binding `/v1/policy/execute`); `Refusal`,
  `OnRefused` and `OnRefusedResponse` keep their names.
- `ComponentKind.COMPONENT_KIND_SAGA` (2) is `COMPONENT_KIND_POLICY`, the
  same number.
- The examples' `sagas.proto` is `policies.proto`, and its `*Saga` state
  messages are `*Policy` (`TablePlayerPolicy`, `BuyInPlayerPolicy`,
  `BuyInTablePolicy`, `TableBuyInPolicy`, `PlayerBuyInPolicy`).
- angzarr-proto's `ids::reaction_command_id` is `ids::policy_command_id`
  ("reaction" stays out of code; the derivation and its namespace are
  unchanged, so every derived id is the same).
- Every comment, field note, region, feature (`policy_refusal.feature`,
  the blackjack framework tier's `policy.feature`, the steps' "a policy")
  and the ports' wording follows. `#[process_manager]` and the PM naming
  stay as they are.
- Earlier entries keep their text: where they say "saga" for the
  stateless mapper, read "policy".
- Why: one word per concept, matching the literature: a saga keeps state
  across steps; this component never does.

> **Amended by 14.91 (ruled 2026-11-02):** a fact is declared by its own option, `(io.angzarr.v1.fact)` (`FactOptions`), never by `CommandOptions.fact`, which is reserved (5). A message is a command or a fact by which option it carries.

**14.34 The proto says whether an input is a command or a fact.** Owner
ruling, 2026-10-28. `CommandOptions.fact` (`options.proto`, field 5, a
bool): unset, the `(command)` message is a COMMAND, which its handler
decides and may refuse; set, it is a FACT, something that already
happened, which its handler records and cannot refuse.
- Why: angzarr-cli's scaffold writes `#[handles_cmd]` or `#[handles_fact]`
  from it, and the generator checks a component's markup against the
  proto (a `#[handles_cmd]` on a fact, or a `#[handles_fact]` on a
  command, fails generation), so the proto is the one statement of it.
- `refuses` on a fact fails generation: a fact cannot be refused.
  `starts` applies to both: a process manager may start from a command or
  from a fact. `emits` applies to both.
- Flagged: a bool rather than an enum (`InputKind { COMMAND, FACT }`): two
  values, with command the default, need no third; an enum would leave
  room for a kind not yet known.
- The examples mark the buy-in's `SeatConfirmationRefused` (its translated
  refusal fact) as a fact. The buy-in example declares no timeout or
  expiry input yet.

**14.35 No global position, ever: ordering is per stream.** Owner ruling,
2026-10-28, hard. angzarr has no global or store-wide position, now or
later: events are ordered within their stream only, and no store keeps an
order across streams.
- **The commit position is removed.** `EventStore::commit_position`,
  `Editions::fork_point`, their dyn twins, `MemoryStore`'s bookkeeping for
  them and the suite's checks of them are deleted from angzarr-ports.
  `ForkStreamRequest.commit_position` (2), `EditionSummary.commit_position`
  (4), `meta.EditionCreated.commit_position` (3) and
  `meta.EditionDeleted.commit_position` (2) are deleted, unreserved (6.6), and `ForkStream` loses its `FAILED_PRECONDITION` for a
  time-based fork.
- **The time-based edition fork is dropped entirely.** An edition is
  per-stream forks only (14.32): the origin at its own head, each stream
  a policy command reaches at its own head on arrival. Scenario C-0638 is
  retired.
- **Set-based validation uses the existing primitives.** A rule that spans
  streams ("usernames are unique") is a process manager's: a domain that
  keeps the state the rule needs and refuses or compensates a breaking
  claim. Reservation domains are a possible future option, seen as added
  complexity that process managers already cover. Dynamic Consistency
  Boundaries are not pursued at this time: DCB needs a globally ordered
  log, which angzarr does not have (`FUTURE.md`, Set-based validation).
- **The 2026-10-27 "commit-order ruling" was never the owner's.** The
  store-wide commit position came in with annals 074f7ff, whose commit
  message asserted an owner ruling the owner did not make; 14.32 took it
  in as its time-based option. Where earlier entries cite that ruling,
  read this one.
- Why: per-stream ordering is what the stores can keep cheaply and
  everywhere, in memory, in SQLite and distributed alike; a store-wide
  order is a single point of contention that nothing in angzarr needs.
- Cost: an edition's streams cannot be forked at one store-wide moment;
  a consistent cross-stream snapshot is not offered.

> **Amended by 14.42 (pass 14):** the policy's coordinator checks every command's root, correlation and edition (and stamps the edition), not the client library. The checks are per triggering page, from `PolicyResponse.reactions`.

> **Amended by 14.86 (ruled 2026-11-02):** `EditionCreated.parent_sequence` is reserved; the event's own sequence is the fork point, so the ports' `StoreError::MalformedCreation` rule (a creation stating another parent sequence) leaves the spec. `ForkStreamRequest.parent_sequence` stays.

**14.36 A policy may name a process manager's root; a fork is where it
says.** Owner rulings, 2026-10-28. Amends 14.30, 14.31 and 14.32.
- **Correlation traces the causal chain.** A policy sends commands to
  foreign aggregates directly, and to process managers; its refusal facts
  go to its own source (14.31). Every command or fact a policy sends, to
  any target, carries its trigger's `correlation_id` unchanged.
- **An aggregate target:** the policy names the aggregate's root, as
  before.
- **A process manager target: naming the root was optional (superseded
  by the amendment below).** As first ruled, a policy could leave a PM
  command's root for the framework to fill with the trigger's
  correlation, or name another by an opt-in callback. The amendment below
  withdraws the optional root, the callback and the default: a policy
  always names the root, for every target.
- **What changes in 14.30 and 14.31.** A PM instance's root is no longer
  always its correlation: one instance may take inputs of several
  correlations, and its events carry each input's correlation, as any
  domain's do. The rule that a `correlation_id` set to anything other than
  the cover's root is malformed is withdrawn for every PM input, a
  client's included: such an input is delivered to the root its cover
  names, keeping its correlation. A `correlation_id` left unset on an
  input to a PM is still given its cover's root (14.31's rule, kept). So
  14.31's "the one
  pipeline rule a PM's coordinator adds to an aggregate's" is gone; the
  start rule (B1) is now the only thing a PM's coordinator adds. 14.30's
  cost, one instance per correlation, no longer holds. Scenario C-0598 is
  retired.
- **Where the shared framework code lives (14.32's second amendment
  amended; owner ruling).** The angzarr system layer (`angzarr-system`,
  the edition lifecycle) and the other shared coordinator crates live in
  angzarr-core (`angzarr-io/angzarr`) as transport-free crates, called by
  both core's coordinator and the angzarr-embedded kernel; they are not in
  angzarr-project. angzarr-project keeps only the contract: the protos,
  angzarr-proto and angzarr-ports.
- **A fork is at the sequence it states (14.32 amended).**
  `meta.EditionCreated.parent_sequence` is the fork point: the creation's
  own sequence, below which (D, X, R) reads main's events. Main's head is
  main's next sequence for that stream (its length). The store accepts a
  creation at any stated sequence at or below main's head, and refuses one
  above it as a conflict (`StoreError::Conflict`), writing nothing. There
  is no implicit "the head at write time" rule: a store never moves a fork
  to the head. A creation whose `parent_sequence` differs from its own
  page's sequence is malformed (`StoreError::MalformedCreation`,
  INVALID_ARGUMENT), writing nothing.
- **On arrival, the system layer records the head it read.** When a
  policy's command arriving in X creates its target's fork, the angzarr
  system layer reads that one stream's main head and writes the
  `EditionCreated` at it, with that `parent_sequence`. Policies never
  handle sequences. A race with main is harmless: if main appends between
  the read and the write, the fork still lands where it says, and the
  edition reads main's events below it only.
- **An origin states its sequence.** `ForkStream` names the sequence to
  fork its stream at: `ForkStreamRequest.parent_sequence` (3), a plain
  `uint64` the caller always states, 0 being a valid fork at the start;
  there is no "head when unset". One above main's head is the store's
  conflict, answered `ABORTED`, the spec's status for a failed
  test-and-set, writing nothing.
- **Per aggregate.** The fork point is per stream (one domain and root, in
  X). Each stream's fork is read and stated on its own, and nothing
  relates two streams' fork points: no cross-stream snapshot is promised
  (14.35).
- Text changed with it: `process_manager.proto` (Stream), `Cover.root`,
  `Cover.edition` and the command identity region and malformed list in
  `types.proto`, `PolicyResponse.commands` (`policy.proto`),
  `EditionCreated.parent_sequence` (`meta/events.proto`),
  `ForkStreamRequest` and the system layer's home (`meta.proto`,
  `meta/events.proto`), angzarr-ports' `EventStore` docs,
  14.32 above, and the site's process manager, editions and edition
  glossary pages. Scenarios C-0656 to C-0665, and C-0628's ForkStream
  now states its sequence; angzarr-ports' checks
  `a_fork_below_mains_head_lands_at_its_stated_sequence`,
  `a_fork_above_mains_head_is_a_conflict` and
  `a_creation_stating_another_parent_sequence_is_malformed`, with the
  new `StoreError::MalformedCreation`.
- Why: a set-based rule ("usernames are unique", 14.35) needs a PM
  instance keyed by what the rule is about, not by whichever workflow
  happened to trigger it, and the causal chain must still be traceable
  through it. A fork's point must be a fact the event states, not a
  property of when the write happened to run, so a race cannot move it.
- Cost: a policy naming a PM root must derive it from its event alone
  (a policy looks nothing up); a PM instance shared across correlations
  is a point of contention for those workflows. A fork below main's head
  is accepted silently, so a stated point that is wrong (too low) is not
  caught by the store.
- Aligns with: MassTransit's saga state machines, whose events may be
  correlated to an instance by a property other than the `CorrelationId`
  (`CorrelateBy`; knowledge, not re-verified); and with copy-on-write
  branching at a stated parent version.

> **Amended (the owner's rulings, 2026-10-28, after reviewing the
> router's tests): a policy always names the root.** In the owner's words:
> "don't differentiate process managers"; "do we need the root callback
> period, or is it unnecessary complexity? the policy is going to always
> have access to set the root"; and, of the default, "Drop it: a policy
> always sets the root". It supersedes 14.36's optional PM root, its
> `root_<Command>` callback and its framework-filled default. The fork
> rules above are unchanged.
> - **A policy names its command's root (`cover.root`) for EVERY target,**
>   aggregate or process manager alike. There is no kind-specific rule:
>   the router never knows the target's kind. A policy command with no
>   root is a policy bug for every target: refused `INTERNAL` with
>   `ErrorInfo` reason `COORDINATOR_REASON_POLICY_COMMAND_NO_ROOT` (extras `domain` and
>   `command_type`), dead-lettered and alerted, never delivered.
> - **No root callback and no default root.** Nothing fills in a root: the
>   trigger's correlation is no longer given to a PM command as its root.
>   14.30's "the root is the correlation" is a convention a policy may
>   follow by writing it (setting the root to its trigger's correlation).
>   C-0657 becomes the one any-target scenario (C-0665 is merged into it
>   and retired); C-0664 is retired. C-0658, C-0659 and C-0660 have the
>   policy set the root directly; C-0601 has its policy set the root to its
>   trigger's correlation. C-0666 pins `COORDINATOR_REASON_POLICY_COMMAND_OTHER_CORRELATION`.
> - **Kept:** every command or fact a policy sends carries its trigger's
>   correlation unchanged, and one carrying another correlation is a
>   policy bug, refused `INTERNAL` with reason
>   `COORDINATOR_REASON_POLICY_COMMAND_OTHER_CORRELATION`, dead-lettered and alerted. A PM
>   input whose correlation differs from its root is admitted (the
>   correlation-equals-root rule stays withdrawn). An unset correlation on
>   a PM input is still given its cover's root (14.31).
> - Why: one rule for every target, and none the router must tell apart
>   by kind; the policy already builds the command from its event, so
>   naming the root is no extra burden, and a callback and a default were
>   two ways to say what the policy can write directly.

> **Amended by 14.39 (pass 14):** `DUPLICATE_UPCASTER_CHAIN` is retired, because the router holds no upcaster chain. So is `DUPLICATE_COMMAND_HANDLER`, whose only condition was an old type that is also a current type. From the router, `ROUTER_REASON_UNKNOWN_COMMAND_TYPE` and `ROUTER_REASON_NO_FACT_HANDLER` carry `type_url` only, the type the router was given. The coordinator answers the caller with `type_url` as sent and `upcast_type_url`.

> **Amended by 14.42 (pass 14):** the reason keys, their owner, status and arg names live in `catalog/reasons.toml` and are generated per language. Classification by status is the coordinator's. Many router keys retire or move to the coordinator (14.42 lists them). A language with only exceptions marks a bug with no cause by a named unclassified error.

> **Amended by 14.44 (2026-10-30):** the reason keys are the enums of `reasons.proto` (`RouterReason`, `HostReason`, `CoordinatorReason`), not a TOML catalog; a key travels as its value's full name, its enum's prefix included (`ROUTER_REASON_DUPLICATE_COMPONENT`), and every enum reserves the retired keys. Every key named in this log before 14.44 is written here with its prefix, except the old reasons of 14.37's inventory and the retired keys, which were only ever answered bare. Nothing is generated per language from a catalog.

> **Amended by 14.107 (ruled 2026-11-02):** the fork on arrival at the main head is gone; ForkStream's stated sequence is the only fork point.

> **Amended by 14.114 (2026-11-24):** a message's args are typed, `Diagnostic { code (1), typed_args (3) }`, and a wrapped cause is a `nested` arg; the flat `map<string, string>` (2) is retired. `ErrorInfo` metadata stays the flat string map.

**14.37 Errors carry a key and an argument map, never rendered English;
the input's acceptance time is delivered.** Owner rulings, 2026-10-28.
Amends 5.11, 14.2, 14.8 and 14.31. In the owner's words: "we should *not*
carry the full english text, but the key and the map".
- **The rule.** Every error angzarr sends is a KEY and an ARGUMENT MAP.
  Text is rendered only where it is displayed (a console, a UI, a client's
  `message()`), from a Fluent catalog keyed by the code. A diagnostic's
  display, in logs, is its code plus its args. No free text crosses any
  boundary: not a gRPC status message, not a dead letter, not a response
  field. One exception, a third-party library's own error text, carried
  verbatim as the arg `ext_err_txt` (owner's rulings, 2026-10-29, late,
  below).
- **Quoting in a display.** In a code-plus-args display, a value that is empty or holds whitespace, `=`, `"` or `\` is written double-quoted, its `"` and `\` backslash-escaped; any other value stays bare, so every line parses back (owner ruling, 2026-10-29).
- **It covers handlers too.** A typed rejection is its refusal message
  (the `Any` of one of the command's `refuses` types): its type is the
  key, its fields the map. Any other rejection carries a diagnostic code
  plus args, its code being the reason. A handler bug carries a diagnostic
  code plus args too: the router answers it `ROUTER_REASON_UNHANDLED_HANDLER_ERROR`, with
  the handler's own code and args as its cause, and what escaped (an
  error's text, a panic's message) stays in the handler's own log. A
  panic's cause is `ROUTER_REASON_HANDLER_PANICKED`.
- **On the wire.** The gRPC status message IS the reason key, and the
  `google.rpc.ErrorInfo` (domain `angzarr.io`) carries the same key as its
  reason and the args as its metadata. Every distinct condition gets its
  own reason key: no two conditions share one and differ only by text. In
  a message, the key and map are `Diagnostic { code (1), args (2) }`
  (`types.proto`, the `diagnostic` region; `args` a `map<string,
  string>`). A wrapped cause is flattened into the args: the cause's code
  under the arg's name, each of its args under `<name>.<arg>` (`cause` =
  `annals-store-sql-io`, `cause.errno` = `10`), in `Diagnostic.args` and
  `ErrorInfo` metadata alike.
- **The router's reason inventory.** Built from angzarr-router's
  `crates/router/src/error.rs` and its call sites (branch `poc/dispatch`),
  reconciled with the router agent's proposal. Conditions that shared a
  reason and differed by English text get their own keys (details in the
  `ErrorInfo` metadata):

  | Old reason | Condition | New key (metadata) |
  |---|---|---|
  | `UNHANDLED_HANDLER_ERROR` | a fold fails on persisted events (`ROUTER_REASON_FOLD_FAILED` text) | `ROUTER_REASON_FOLD_FAILED` (`sequence` and `type_url`, or `first_sequence` and `last_sequence`; `state_type_url`; the fold's own failure as `cause`) |
  | `UNHANDLED_HANDLER_ERROR` | a fold fails on an event the command emitted (`ROUTER_REASON_FOLD_FAILED_EMITTED` text) | `ROUTER_REASON_FOLD_FAILED_EMITTED` (as `ROUTER_REASON_FOLD_FAILED`) |
  | `UNHANDLED_HANDLER_ERROR` | an error escaped a handler, or it panicked | `ROUTER_REASON_UNHANDLED_HANDLER_ERROR` (the handler's code and args as `cause`; `ROUTER_REASON_HANDLER_PANICKED` for a panic) |
  | `NO_HANDLER_REGISTERED` | a command type no handler claims, after upcasting | `ROUTER_REASON_UNKNOWN_COMMAND_TYPE` (`type_url`, `upcast_type_url`) |
  | `NO_HANDLER_REGISTERED` | a dispatch to a kind the business process does not host | `ROUTER_REASON_NO_COMPONENT_OF_KIND` |
  | `NO_HANDLER_REGISTERED` | a policy given a book of a domain it does not consume | `POLICY_SOURCE_OUTSIDE_INPUT_DOMAIN` (`domain`, `expected_domain`) |
  | `NO_FACT_HANDLER` | a fact type no handler claims | `ROUTER_REASON_NO_FACT_HANDLER` (`type_url`, `upcast_type_url`) |
  | `NO_FACT_HANDLER` | a pass-through `CommandRefused` the source has no `on_refused_<Command>` for | `ROUTER_REASON_NO_REFUSAL_HANDLER` (`command_type`) |
  | `DUPLICATE_REGISTRATION` | "a router hosts one component", and "this business process already hosts its one component" (the C ABI's one-at-a-time path): one condition | `ROUTER_REASON_DUPLICATE_COMPONENT` (`component`, `component_kind`) |
  | `DUPLICATE_REGISTRATION` | "a component has one upcaster chain" | `DUPLICATE_UPCASTER_CHAIN` |
  | `MISSING_COMMAND_BOOK` | a `Refusal` with no command | `REFUSAL_WITHOUT_COMMAND` |
  | `MISSING_COMMAND_BOOK` | a `Refusal` with no event | `REFUSAL_WITHOUT_EVENT` |
  | `MALFORMED_REFUSAL_FACT` (`reason` "no fact") | `OnRefusedResponse` holds no fact | `REFUSAL_FACT_MISSING` |
  | `MALFORMED_REFUSAL_FACT` ("set the fact's cover or handling") | the policy set the fact's cover or handling | `COORDINATOR_REASON_REFUSAL_FACT_ADDRESSED` |
  | `MALFORMED_REFUSAL_FACT` ("no page") | the fact has no page | `COORDINATOR_REASON_REFUSAL_FACT_NO_PAGE` |
  | `MALFORMED_REFUSAL_FACT` ("the page is not a Fact") | the page is a Command | `COORDINATOR_REASON_REFUSAL_FACT_NOT_A_FACT` |
  | `MALFORMED_REFUSAL_FACT` ("set the fact's identity") | the policy set the fact's identity | `COORDINATOR_REASON_REFUSAL_FACT_IDENTIFIED` |
  | `MALFORMED_REFUSAL_FACT` ("no refused command") | the refusal carries no refused command | `REFUSAL_WITHOUT_REFUSED_COMMAND` |
  | `MALFORMED_REFUSAL_FACT` ("no command_id") | the refused command carries no `command_id` | `REFUSED_COMMAND_WITHOUT_ID` |
  | `MALFORMED_REFUSAL_FACT` ("no triggering stream") | the refusal carries no triggering stream | `REFUSAL_WITHOUT_TRIGGER_STREAM` |
  | `ANY_DECODE_FAILED` ("failed to decode X", one text per message) | bytes that do not decode as the message expected: one condition | `ROUTER_REASON_ANY_DECODE_FAILED` (`message_type`) |
  | none (empty code; router-ffi) | a host callback's status bytes do not decode | `HOST_STATUS_UNDECODABLE` |
  | none (router-ffi) | a null pointer crosses the C ABI | `NULL_ABI_POINTER` (`argument`) |

  `MALFORMED_REFUSAL_FACT`, `DUPLICATE_REGISTRATION` and
  `NO_HANDLER_REGISTERED` are retired (the last split three ways: an
  unknown type is `ROUTER_REASON_UNKNOWN_COMMAND_TYPE`, the rest `ROUTER_REASON_NO_COMPONENT_OF_KIND`
  and `POLICY_SOURCE_OUTSIDE_INPUT_DOMAIN`; owner ruling, 2026-10-29). The codes that
  were already one per condition keep their key and lose their English
  constant: `COORDINATOR_REASON_MISSING_RULES_VERSION`, `COORDINATOR_REASON_MISSING_STATE_TYPE`,
  `COORDINATOR_REASON_STARTING_TYPES_ON_NON_PM`, `DUPLICATE_COMMAND_HANDLER`,
  `ROUTER_REASON_NO_HANDLERS_REGISTERED`, `MISSING_COMMAND_BOOK`, `MISSING_COMMAND_PAGE`,
  `MISSING_COMMAND_PAYLOAD`, `MISSING_EVENT_BOOK_COVER`,
  `EMPTY_POLICY_SOURCE`, `ROUTER_REASON_PERSISTED_EVENT_CORRUPT`, `COORDINATOR_REASON_CONFLICT_UNRESOLVED`,
  `COORDINATOR_REASON_CONFLICT_OVERLAP`, `ROUTER_REASON_CONFLICT_RESOLUTION_UNSUPPORTED`,
  `COORDINATOR_REASON_POLICY_COMMAND_OUTSIDE_DESTINATION`, `COORDINATOR_REASON_POLICY_COMMAND_OUTSIDE_EDITION`,
  `COORDINATOR_REASON_POLICY_COMMAND_NO_ROOT`, `COORDINATOR_REASON_POLICY_COMMAND_OTHER_CORRELATION`,
  `COORDINATOR_REASON_PM_NO_INSTANCE` and `COORDINATOR_REASON_REFUSAL_FACT_WRONG_STREAM`. The `fold_message`
  metadata entry becomes the fold's `cause`.
- **Proto text fields become key + map.** Removed fields stay unreserved
  (6.6):
  - `RefusalResponse.message` (2) is deleted; `RefusalResponse` is
    `oneof reason { Any refusal = 1; Diagnostic diagnostic = 3; }`, a typed
    refusal or an untyped rejection's diagnostic;
  - `ProjectorFailure.message` (3) is deleted; `ProjectorFailure.diagnostic`
    (4) is added beside `code` (2);
  - `AngzarrDeadLetter.rejection_reason` (3), "Human-readable reason", is
    deleted; `AngzarrDeadLetter.reason` (16, a `Diagnostic`) is added;
  - `EventProcessingFailedDetails.error` (1) is deleted;
    `EventProcessingFailedDetails.failure` (5) is added;
  - `PayloadRetrievalFailedDetails.error` (5) is deleted;
    `PayloadRetrievalFailedDetails.failure` (6) is added;
  - in `dlq_admin.proto`, `StoredDeadLetter.rejection_reason` (5) and
    `details` (7, "free-form debug detail") are deleted and
    `StoredDeadLetter.reason` (15) added; `DeadLetterReplay.detail` (7,
    "Human-readable detail") is deleted and `DeadLetterReplay.reason` (8)
    added.
  - angzarr-ports' `Cause { code, message }` becomes `Cause { code, args }`,
    and `StoreError`'s `Display` is the code then its args, never English.
- **Text fields found and left for the owner** (not errors angzarr
  sends, or a standard's shape): `ProblemDetails.title` and `detail`
  (`dlq_admin.proto`, RFC 7807, human-readable by that standard);
  `sererr.v1.CapturedError.message` and `ExceptionMechanism.description`
  (a captured foreign exception's text, Sentry's shape, for DLQ triage);
  `FactOrigin.description` (an audit label, "Stripe webhook", not an
  error).
- **The input's acceptance time.** `ContextualCommand.recorded_at` (4, a
  `Timestamp`) is stamped by core's coordinator or the angzarr-embedded
  kernel when the input is accepted, so command and fact handlers can read
  it.
- Text changed with it: the `diagnostic` region, `RefusalResponse`,
  `ProjectorFailure`, `ContextualCommand`, the DLQ details and
  `AngzarrDeadLetter` in `types.proto`; the unknown-type refusal in
  `types.proto`, `command_handler.proto` and `upcaster.proto`; the refusal
  wiring in `policy.proto`, the no-path refusal in `options.proto`;
  `StoredDeadLetter` and `DeadLetterReplay` in `dlq_admin.proto`.
  Scenarios C-0539, C-0540, C-0580, C-0165, C-0459, C-0551, C-0293,
  C-0294, C-0444 to C-0446, C-0448, C-0618 and C-0624, and the parity scenarios C-0131, C-0341, C-0344, C-0345,
  C-0349, C-0352, C-0355 and C-0363 assert keys and args instead of text;
  new scenarios C-0667 to C-0677; step rule 18; angzarr-ports'
  `Cause`, its error tests and docs; angzarr-proto's `tests/diagnostics.rs`;
  the site's error recovery, observability, error handling and language
  notes pages, and the snippets that raised English.
- **Owner's rulings, 2026-10-28 (all the drafter's choices settled):**
  the decision as drafted is approved, with these:
  - A typed refusal's wire reason, and so its status message, is
    `ROUTER_REASON_COMMAND_REFUSED`, with `ErrorInfo` metadata `refusal_type` naming the
    object's fully-qualified type and the object in the status details:
    an `ErrorInfo` reason is SCREAMING_SNAKE (AIP-193, knowledge), which a
    type name is not. A catalog keys a typed refusal by its full type name
    with each `.` replaced by `-` (a Fluent id has no dots).
  - `Diagnostic` is one shared message; `args` are strings, as
    `ErrorInfo` metadata is.
  - `RefusalResponse` is a oneof; `StoredDeadLetter.details` is deleted
    outright (the structured detail is the payload's `rejection_details`,
    which `payload_view` renders).
  - A wrapped cause is flattened as `<name>` and `<name>.<arg>`.
  - The events of the write carry `ContextualCommand.recorded_at` as their
    `EventMeta.recorded_at`, which persistence still holds to
    `max(previous, now)` (5.15).
- **Owner's clarifications, 2026-10-29:**
  - In process too, an error's `Display` is its code then its args
    (` name=value` each, a wrapped cause flattened as on the wire), never
    English: English comes only from a catalog keyed by the code, where
    the error is shown.
  - (Superseded by `ext_err_txt`, the late rulings below: "a store
    driver's message text stays in the adapter's local log".)
  - Two classes of error, and the gRPC status decides which: a business
    refusal is FAILED_PRECONDITION, INVALID_ARGUMENT, NOT_FOUND,
    ALREADY_EXISTS, OUT_OF_RANGE or PERMISSION_DENIED (it reaches the
    issuing policy's OnRefused); a bug is INTERNAL, UNKNOWN or DATA_LOSS
    (alerted and dead-lettered); UNAVAILABLE, ABORTED and the like are
    retried. (Superseded by the latest rulings below: four classes.) A handler refuses with a status from the business set and a
    key and args, or fails as a bug with a key and args
    (`ROUTER_REASON_UNHANDLED_HANDLER_ERROR`, its key the `cause`). Supersedes the
    morning's "only FAILED_PRECONDITION is a business refusal".
  - The router's own structural errors on malformed input are bugs, not
    business refusals: `MISSING_COMMAND_BOOK`, `MISSING_COMMAND_PAGE`,
    `MISSING_COMMAND_PAYLOAD`, `ROUTER_REASON_UNKNOWN_COMMAND_TYPE`, `ROUTER_REASON_NO_FACT_HANDLER`,
    `ROUTER_REASON_NO_REFUSAL_HANDLER`, `REFUSAL_WITHOUT_COMMAND`, `REFUSAL_WITHOUT_EVENT`,
    `ROUTER_REASON_ANY_DECODE_FAILED` and every other condition the router answered
    INVALID_ARGUMENT or NOT_FOUND are INTERNAL, alerted and dead-lettered,
    and never reach a policy's OnRefused. INVALID_ARGUMENT and NOT_FOUND
    are a handler's, for a business refusal. (A coordinator's own
    validation of a client's malformed command still answers
    INVALID_ARGUMENT.) Scenarios C-0539, C-0540, C-0670, C-0492 and C-0610
    say INTERNAL.
  - `NO_HANDLER_REGISTERED` is retired (above).
  - The retryable class (UNAVAILABLE, ABORTED, UNIMPLEMENTED and every
    other status outside the business and bug sets) is "retry with
    backoff, cap, then dead letter which will generate visibility": the
    backoff and the cap are configuration, like `on_bug`, and the runtime
    applies them, not the router. UNIMPLEMENTED (a misroute or a stale
    deployment) stays retryable.
  - Following from the classes: C-0617 now says an INVALID_ARGUMENT
    answer reaches the policy's OnRefused (it no longer dead-letters), and
    `command_handler.proto`'s status list (and `policy.proto`'s
    Refusals) state the three classes instead of filing INVALID_ARGUMENT
    under "Terminal (malformed)".
  - A rebuild's applier or batched fold that panics fails the fold like
    one that errs: `ROUTER_REASON_FOLD_FAILED` (`ROUTER_REASON_FOLD_FAILED_EMITTED` for the command's
    own events) with cause `ROUTER_REASON_HANDLER_PANICKED`, the page named when an
    applier panicked and the batch's range when a batched fold did. A
    snapshot loader that panics does the same, naming the snapshot
    (`sequence`, and the snapshot state's `type_url`); one that errs stays
    `ROUTER_REASON_PERSISTED_EVENT_CORRUPT`.
- **Owner's rulings, 2026-10-29 (late):**
  - **`ext_err_txt`.** Where angzarr converts a THIRD-PARTY library's
    error (an SQLite driver's, an I/O error, a tonic transport error, a
    protobuf decode error), the library's own text is carried verbatim as
    the arg `ext_err_txt`, beside the library's numeric code where it has
    one (`cause` = `annals-store-sql-io`, `cause.errno` = `5`,
    `cause.ext_err_txt` = `database is locked`). Supersedes "a store
    driver's message text stays in the adapter's local log". angzarr's own
    errors carry no English, as above. A user handler's text is NOT
    captured: it stays in the handler's own log (C-0669, C-0672).
  - Retry is on by default and configurable: exponential backoff with
    jitter, up to a cap; configuration sets the scale (the base delay and
    its growth factor), the jitter factor and the cap (the attempts, or the
    total time, before giving up). At the cap the input is dead-lettered
    and alerted, and a policy step's position then follows its bug setting
    (`on_policy_bug`: move past the trigger, or stay).
- **Owner's rulings, 2026-10-29 (latest): four classes.** Supersedes the
  late rulings' "a business refusal is one class, fatal" and the proposal
  for a handler's retryable bug. The gRPC status decides the class:
  - **Business, fatal:** FAILED_PRECONDITION, INVALID_ARGUMENT, NOT_FOUND,
    ALREADY_EXISTS, OUT_OF_RANGE, PERMISSION_DENIED. Final: returned to the
    caller, or to the issuing policy's OnRefused; never retried.
  - **Business, immediate return:** ABORTED. "Re-read and re-decide": the
    answer was decided on state that has moved. The framework's conflicts
    (a stale or mismatched `expected_sequence`, a COMMUTATIVE overlap, an
    unresolved conflict window) are this class, and a handler may choose
    it too, with its own key (angzarr-router's
    `CodedError::immediate(key, args)`), going out as ABORTED with that
    key as the reason. It is returned at once to an outside caller: no
    retry, no dead letter; the caller re-reads and decides again. For a
    POLICY step the runtime is the caller: it reloads and re-runs the step
    under the capped backoff (above), then dead-letters it and alerts; the
    policy's position then follows `on_policy_bug`. Never a policy's
    OnRefused. This is the runtime's to do, not the router's. (A queued
    HandleAsync command carrying its caller's own `expected_sequence` has
    no caller to return to: it is dead-lettered with
    SequenceMismatchDetails, as `command_handler.proto` says.)
  - **Bug, fatal:** INTERNAL, UNKNOWN, DATA_LOSS. Dead-lettered and
    alerted at once; never OnRefused.
  - **Bug, retryable:** retried with capped exponential backoff and
    jitter, then dead-lettered and alerted; never OnRefused. A handler
    whose dependency is down PICKS the status, one of UNAVAILABLE,
    DEADLINE_EXCEEDED or RESOURCE_EXHAUSTED (angzarr-router's
    `CodedError::retryable_bug(RetryableStatus, key, args)`), and the bug
    goes out as that status, with the reason `ROUTER_REASON_UNHANDLED_HANDLER_ERROR` and
    the handler's key and args as its `cause` (scenario C-0678).
    UNIMPLEMENTED and every other status outside the three classes above
    are retryable bugs too (the framework's: a misroute, a stale
    deployment).
  - **The retryable statuses are not interchangeable** (the owner's
    words): UNAVAILABLE means resend; DEADLINE_EXCEEDED means resend only
    if the call is idempotent (the work may have happened); RESOURCE_EXHAUSTED
    means wait longer before resending; ABORTED means re-read and
    re-decide. A retry loop honours the difference: angzarr's commands are
    idempotent by `command_id` (deduplication), so a DEADLINE_EXCEEDED
    resend is safe where the command carries its id; RESOURCE_EXHAUSTED
    backs off further than UNAVAILABLE.
  - Text changed with it: `command_handler.proto` (the status codes;
    HandleAsync's later rejection), `policy.proto` (Refusals); C-0617
    gains an ABORTED row; C-0678 (a handler's retryable bug, each status)
    and C-0679 (a handler's immediate-return business error).
- Why: one representation of an error everywhere, that code can branch on
  and any language can render; English on the wire was both a parsing
  temptation and the only thing telling several conditions apart.
- Cost: every client library and the router ship or read a catalog to show
  text; logs show codes, not sentences; a handler can no longer explain a
  rejection in prose to its caller.
- Aligns with: Google's AIP-193 (a machine-readable `ErrorInfo.reason`
  and metadata, with the message for humans; here the message too is the
  key) and Project Fluent's message ids with named arguments (knowledge,
  not re-verified).

> **Amended by 14.163 (ruled 2026-12-14):** at the cap a policy step's position no longer follows its bug setting for every failure. A command or fact whose destination fails it as its own bug, at the retry cap or at the race re-run cap is the destination's failure: the sender moves past its trigger and reports UNDELIVERED. The failure setting, `on_handler_failure` (SKIP, PARK, HALT), governs only the handler's own failures. A component's own INVALID_ARGUMENT or ABORTED is remapped to INTERNAL `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`, `cause.status` the status: only the runtime answers them.

> **Amended by 14.210 (the owner's ruling, 2026-12-23):** `ext_err_txt` is verbatim inside; the outermost layer may adapt it, shortening the longest argument where a gRPC status would not hold it.

**14.38 The blackjack example: a wallet, and a player that decides.**
Owner rulings, 2026-10-28, for the example protos
(`proto/io/angzarr/examples/v1/`), so angzarr-embedded can run blackjack
with a Rust table and a Python player.
- **The wallet.** The aggregate that was "player" is the WALLET (domain
  `wallet`, Rust): identity, funds, holds and captures, loyalty.
  `player.proto` is `wallet.proto`; `PlayerState` is `WalletState`
  (`WalletAggregate`); `RegisterPlayer`, `ImportPlayer`, `PlayerRegistered`
  and `PlayerImported` are `RegisterWallet`, `ImportWallet`,
  `WalletRegistered` and `WalletImported`; `PLAYER_ALREADY_EXISTS` and
  `PLAYER_NOT_FOUND` are `WALLET_ALREADY_EXISTS` and `WALLET_NOT_FOUND`.
  Everything that named it follows: `BuyInPlayerPolicy` and
  `PlayerBuyInPolicy` are `BuyInWalletPolicy` and `WalletBuyInPolicy`; the
  settlement policy `TablePlayerPolicy` (table -> wallet: round results and
  loyalty) is `TableWalletPolicy`; the ledger subscribes to `wallet`, with
  `WalletLedgerRow`, `wallets`, `GetWalletBalance`, `WalletBalanceView`;
  `player.feature` is `wallet.feature`, and the buy-in, refusal and codegen
  scenarios that used the wallet say `wallet`.
- **The player.** A new aggregate, PLAYER (domain `player`, Python), is the
  bot. It has state (it is not a policy) and makes decisions:
  `DecideMove { table_root, round, seat, cards, total, soft, dealer_up,
  can_double, stack, wager }` produces `MoveDecided { table_root, round,
  seat, action }`, `action` a `MoveAction` (`MOVE_ACTION_HIT`, `_STAND`,
  `_DOUBLE_DOWN`). Its state is minimal (`decisions`, `hands_seen`), with
  room for a model's inputs; PyTorch lives here later. It needs no
  registration command: its stream starts at its first `DecideMove`.
- **Two policies (Rust).** `TablePlayerPolicy` (table -> player):
  `TurnStarted` -> `DecideMove`, root `TurnStarted.player_root`.
  `PlayerTablePolicy` (player -> table): `MoveDecided` -> `Hit`, `Stand` or
  `DoubleDown { seat }`, root `MoveDecided.table_root`. Each names its
  target root (14.36).
- **One table event added (drafter's choice, for the owner to confirm):**
  `TurnStarted { round, seat, player_root, hand, dealer_up, can_double,
  stack, wager }`, recorded right after the event that makes a decision
  point (`RoundDealt`, `CardDealt`, `HandStood` or `HandDoubled` whose turn
  names a seat), never once the round settles. Why: the policy takes
  everything from one event, and none carries a decision point whole.
  `RoundDealt` names only the first seat; `CardDealt`, `HandStood` and
  `HandDoubled` give `next_turn` but not that seat's cards (dealt earlier)
  or the up-card; and no turn event carries the seat's `player_root`. It
  carries only what a player may see, never the hole card or the shoe
  (R8's "no peeking").
- **Markers.** `emits` on every command of the wallet, the table, the
  buy-in and the player; `refuses` stays on `HoldFunds` and `ConfirmSeat`;
  `fact` stays on `SeatConfirmationRefused`. `Hit`, `Stand` and
  `DoubleDown` name no `refuses`: the table asks only the seat on turn and
  `can_double` says when doubling is allowed, so a refused move is a bug,
  dead-lettered and alerted (the player defines no `on_refused` handler).
- **Drafter's choices, for the owner to confirm.** A person's wallet and
  player share one root (the table's `player_root`); `TurnStarted` and its
  name; `can_double`, `stack` and `wager` on the turn (so the bot never
  asks for an illegal double); the bot's hand as flat fields rather than
  importing the table's `SeatHand`; `MoveAction` values prefixed; no
  typed refusal for a move; `emits` on every command.
- **Tonight's driver** seats a player with `RequestSeat` then
  `ConfirmSeat` sent directly, with no buy-in deployed, so no wallet funds
  are held or spent and ledger rule L3 does not hold for that table.
- Text changed with it: the example protos, `options.proto`'s refusal
  example, the example and framework feature READMEs, `RULES.md`; new
  scenarios EU-1505 to EU-1510 (`round.feature`) and EU-1600 to EU-1609
  (`bot_play.feature`).
- Why: the demo needs a player that decides, in another language, without
  breaking the money model the wallet owns; a stateless translator on each
  side keeps the table and the bot unaware of each other.
- Cost: one extra table event per decision; a person is two streams (wallet
  and player) under one root; the rename touches every consumer of the old
  `player` types.

> **Amended (the owner's ruling, 2026-10-29):** `MoveDecided` copies from
> `DecideMove` everything the decision used: it is `MoveDecided {
> table_root, round, seat, action, cards (5), total (6), soft (7),
> dealer_up (8) }`, the existing numbers unchanged. Why: the player's state
> is rebuilt from its events only, and `hands_seen` (decisions taken on a
> two-card hand) cannot be counted from an event that does not carry the
> hand; with the inputs on it, each event is a self-describing (state,
> action) row for the model to learn from. Cost: the hand is recorded
> twice, on the table's `TurnStarted` and on the player's `MoveDecided`.

> **Amended by 14.155 (ruled 2026-12-11):** the sidecar has a kind, `COMPONENT_KIND_UPCASTER`, and a descriptor: it serves `ComponentService.Describe` beside `UpcasterService`, answering the descriptor's upcaster arm, and its coordinator checks that description and routes by it. It still has no coordinator of its own and is still part of its component; "no `ComponentKind`, no descriptor" below no longer holds.

**14.39 The coordinator upcasts, through an upcaster sidecar; the router
never sees an old shape.** Owner ruling, 2026-10-29 (plan
`router-call-model`, later rulings). Amends 12.11, 14.1, 14.2, 14.8, 14.22,
14.25, 14.29 and 14.37; replaces 12.11's in-router chain.
- **Who upcasts.** Only the coordinator of the component that owns a
  stream. As before, it upcasts that stream's events on every way out
  (14.25, 14.29): loading for `Handle`, answering queries, and wherever
  stored events reach a subscriber. It now also upcasts the payload of
  every incoming Command and Fact, before it decides anything by the
  payload's type and before dispatch. That covers a process manager's start
  rule (14.31, B1), checked against `ComponentDescriptor.starting_types`,
  and the per-type conflict-resolution configuration. The router (the
  client library) has no upcaster chain and upcasts nothing. Every payload
  and event it is handed is in the current shape.
- **The sidecar.** An upcaster sidecar does the upcasting. It is a process
  of its own that serves `UpcasterService` and gRPC health. It is not the
  business process.
  - In the distributed runtime it is a container beside the component's
    business process and coordinator. Its address is in the coordinator's
    configuration.
  - In angzarr-embedded it is either a child process the host launches the
    way it launches a remote domain, or a Rust upcaster registered with the
    kernel in-process. The kernel calls the Rust upcaster directly, under
    the same contract.
- **Still part of its component.** As 14.22 says, the sidecar serves only
  its component's domain. It has no `ComponentKind`, no descriptor and no
  coordinator of its own, and its one caller is that component's
  coordinator. 14.22's rule that the business process serves
  `UpcasterService` is reversed, and `upcaster.proto` again allows an
  upcaster deployed as a separate binary: the sidecar.
- **One chain, by type URL.** As 12.11 had it, an upcaster's rules are keyed
  by type URL, and the same chain covers events and inputs. The wire is
  unchanged. The coordinator sends an input's payload as a one-page
  `UpcastRequest` whose page carries only `payload`, and takes the payload
  of the page returned.
- **Unknown type after upcasting.** The router refuses a Command (or Fact)
  whose type URL no handler claims: `INTERNAL`, `ROUTER_REASON_UNKNOWN_COMMAND_TYPE` (or
  `ROUTER_REASON_NO_FACT_HANDLER`), with `type_url` the type it was given. The coordinator
  holds both types. It answers the caller with the router's status, but
  `type_url` is now the type as sent and `upcast_type_url` the type the
  sidecar returned. With no rule applied, or no sidecar, the two are the
  same. What the caller sees is unchanged (14.2, 14.8, 14.37). What changes
  is who fills it in. C-0539 and C-0540 are now coordinator scenarios, and
  the router's own refusal is C-0682.
- **Retired with the router's chain:** `DUPLICATE_UPCASTER_CHAIN`, and the
  build-time check that refused an old type that is also a current command
  type (`DUPLICATE_COMMAND_HANDLER`). Nothing holds both sets now.
- **Drafter's choices, confirmed by the owner (2026-10-29):**
  - No sidecar configured: nothing is upcast.
  - A sidecar configured but unreachable or failing: the coordinator
    delivers nothing that needs upcasting, and reports `NOT_SERVING`
    (C-0681). A synchronous caller and a query are answered `UNAVAILABLE`
    (retryable). Queued and reaction deliveries stay queued.
  - A rule the sidecar fails on is a handler bug (5.8).
  - In angzarr-embedded, a launched sidecar is a `[[domain]]` entry with
    `kind = "upcaster"`, naming the domain it upcasts. A registered Rust
    upcaster counts as that domain's sidecar.
  - The wire stays unchanged, an input's payload riding in an `EventPage`.
  - The build-time check for an old type that is also a current type is
    dropped, not moved.
  - No admit RPC for a remote process manager: the coordinator applies the
    start rule itself (14.42; 14.41 for the embedded host).
- **Text changed with it:** the comments of `upcaster.proto`,
  `command_handler.proto`, `component.proto`, `types.proto`, `query.proto`
  and `process_manager.proto`, and the wallet example's comment.
  `handling.feature`: C-0537 to C-0540 move to `upcasting.feature`, new
  C-0682 is the router's refusal naming the type it was given, the
  unknown-type rows of the error table carry `type_url` only, and the
  `DUPLICATE_UPCASTER_CHAIN` row is gone. `upcasting.feature`: the sidecar
  in its background and description, the moved C-0537 to C-0540, and new
  C-0680 (a start rule judged on the upcast type) and C-0681 (a sidecar
  that is down). Also the guide's "Versioning commands", backlog VC-1 and GAP-1,
  FUTURE.md, and the site's upcasting, components and error pages.
- Why: the owner wants the router small enough to write one per language.
  Upcasting is the coordinator's work already for events (14.25), and doing
  inputs in the same place gives one upcaster per component, one call path
  and one deployment. A router that never sees an old shape needs no chain,
  no upcast role in the C ABI, and no upcast-aware start rule.
- Cost: one more process per component that upcasts, and one more network
  hop (a Unix socket in angzarr-embedded) on every load, query, history
  read and input. A sidecar that is down stalls all of them. The coordinator
  also rewrites the router's unknown-type refusal for its caller.
- Aligns with: Axon and Marten run upcasters inside the framework's read
  path, not in handler code. Here that path is the coordinator, and the
  sidecar keeps it domain-blind.

> **Amended (the owner's ruling, 2026-12-16):** the coordinator upcasts a stored snapshot's state too, through the same sidecar and rules, by its type URL, its bytes as stored (`upcasting.md` §3.1; the note under 14.40).

**14.40 The coordinator handles snapshots; the router only folds what it
is given.** Owner ruling, 2026-10-29. Amends 14.1 and 14.12, and the
`ContextualCommand` and `Snapshot` comments.
- **Loading.** The coordinator loads the snapshot it chose (14.1, 14.21,
  the window bound) and drops every page the snapshot covers (sequence
  `<= snapshot.sequence`). It delivers the snapshot's state as the starting
  state, with only the pages after it. No delivery holds a page the
  snapshot covers.
- **Folding.** The router decodes the starting state with the state's own
  codec, the inverse of the state it returns. Then it folds every page it
  is given, in order, without comparing sequences with the snapshot. It has
  no snapshot loader and no covered-page filter. C-0287 is rewritten to
  say the coordinator drops the covered pages.
- **Writing.** The coordinator decides when to write a snapshot. It works
  from the state the router returns on every answer (14.12), applies the
  domain's storage policy, and stamps `sequence` and `program_version`. The
  router never decides.
- **Wire: none.** On a delivery, `EventBook.snapshot` is the starting state.
- **Confirmed by the owner (2026-10-29):** the router has no covered-page
  guard ("snapshots are coordinator work"); one state codec, with no
  snapshot vocabulary, decodes the starting state and encodes the state
  the router returns; `EventBook.snapshot` keeps its name.
- Why: the coordinator already chooses the snapshot and reads the store, so
  dropping covered pages where it reads leaves one place that knows what a
  snapshot covers. It also shrinks the router toward one per language, as
  14.39 does.
- Cost: the router no longer guards against a covered page. A coordinator
  bug that delivers one double-folds it, and nothing refuses it.
- Aligns with: snapshots as caches the event store's reader applies
  (Marten, Eventuous), with the handler folding only events.

> **Amended by 14.42 (pass 14; owner's rulings, 2026-10-29):** the start rule is the kernel's own, not angzarr-router's `admit_rules`, which 14.42 deletes. For a remote process manager the kernel matches the upcast input's type name against the child's descriptor's `starting_types`, with no router call and no admit RPC. `PolicyComponent` has no `component_descriptor`: the descriptor is generated by angzarr-cli and validated by the coordinator. Its refusal callback (`dispatch_refusal`) answers an optional translated payload: present for translate, absent for no translation. The kernel then builds the pass-through `CommandRefused`, addresses every refusal fact and checks the policy's commands. Codegen C-0607 now expects the bare type name `fulfillment.StartFulfillment`.

> **Amended (the owner's ruling, 2026-12-16):** a stored snapshot's state is upcast through the component's existing upcaster registry, keyed by its type URL, its bytes as stored handed as the request's lone_payload before anything decodes it, as an event's payload is; there is no snapshot hook of its own, and a removed field's old data reaches the upcaster. Validity (14.66's checks) judges the upcast state. `upcasting.md` §2 and §3.1 (new), `snapshots.md` §3, `upcaster.proto`'s comments (no wire change); scenario C-1251 (`upcasting.feature`). Amends 14.39 as well.

> **Amended by 14.170 (ruled 2026-12-16):** the state is returned only by a component that declares one (`state`); one that declares none is never snapshotted.

> **Amended by 14.183 (the owner's ruling, 2026-12-22):** a snapshot that is due commits in the same write as the step's events; one that cannot be written fails the step.

**14.41 angzarr-embedded's host applies a remote process manager's start
rule, and carries policy and projector children.** Owner rulings,
2026-10-29 (plan `router-call-model`, and the review of the red tests on
angzarr-embedded `feat/host-admit-policies`). Applies 14.39 to the
embedded host; amends 14.31's start rule text and 14.37's classes for a
projector.
- **The bug.** angzarr-embedded-host's `RemoteCommandHandler` did not
  override angzarr-router's `CommandHandler::admit`, so it got the
  default `admit_rules(arrival, None)`: validation and deduplication, but
  no start rule. A remote process manager's non-starting input with no
  instance reached the child, which started an instance it should not.
- **The host applies the start rule; there is no admit RPC.** Admit is
  coordinator work (14.39). For a child whose descriptor is a
  PROCESS_MANAGER, the remote handler's admit is `admit_rules(arrival,
  Some(starts))`, `starts` matching the arrival's payload against the
  descriptor's `starting_types`; for an aggregate it is `admit_rules(arrival,
  None)`. The payload is the one the coordinator upcast before admitting.
  Nothing in the router's admit needs the child: validation reads the
  arrival's cover and causation, deduplication the events recorded under
  the input's id, the start rule the stream's existence, the body arm and
  the type; editions are the runtime's. The first ruling's admit RPC is
  withdrawn. Wire: none.
- **`starting_types` lists type names.** Fully-qualified names with no
  type URL prefix (`examples.v1.OpenTable`), as angzarr-router's
  `DomainDispatch` advertises them; the coordinator matches the name an
  input's type URL ends in. Text: `ComponentDescriptor.starting_types`
  (`types.proto`), `component.proto`'s refusal rule, and
  `process_manager.proto`'s start rule. No field changes.
- **`[[component]]`, with `kind`.** angzarr-embedded's config table
  `[[domain]]` is renamed `[[component]]` (a policy is not a domain). Its
  `kind` is `"domain"` (the default; an aggregate or a process manager,
  `CommandHandlerService`, which of the two its descriptor says),
  `"policy"` (`PolicyService`), `"projector"` (`ProjectorService`) or
  `"upcaster"` (14.39's sidecar). The host launches, handshakes, describes
  and supervises every kind alike, and refuses at start a child whose
  descriptor's kind disagrees with its `kind`. A policy's source and a
  projector's are the descriptor's one input (`ComponentDescriptor.inputs`).
- **A policy as the router sees it.** angzarr-router gains
  `PolicyComponent`, beside `CommandHandler` and `ProjectorHandler`
  (`name`, `input_domain`, `dispatch`, `dispatch_refusal`,
  `component_descriptor`), which `PolicyDispatch` implements; a remote
  policy implements it over `PolicyService`. The kernel runs either as any
  policy of its source: `Handle` with the one triggering event's book, its
  commands stamped and checked as an in-process policy's are; a business
  refusal of one goes to `OnRefused` with the `Refusal`, and the fact it
  answers is addressed to the trigger's stream.
- **A projector's failures follow 14.37's four classes.** A fatal bug
  (INTERNAL, UNKNOWN, DATA_LOSS) is dead-lettered and alerted at once, not
  retried. A retryable bug (UNAVAILABLE, DEADLINE_EXCEEDED,
  RESOURCE_EXHAUSTED and every status outside the other classes) is retried
  under the capped backoff, then dead-lettered. ABORTED is re-run under the
  same backoff, the runtime being the caller. A projector has no business
  refusal: it records what happened and refuses nothing (`ProjectorService`
  declares no refusals, and the events it is handed are committed), so a
  business status from a projector is its bug, dead-lettered as a fatal
  one. In every case the events stay committed, and the call that committed
  them fails after the commit, naming the projector.
- Red tests: angzarr-embedded `feat/host-admit-policies`,
  `crates/angzarr-embedded-host/src/components.test.rs`; angzarr-router
  `feat/policy-component`, `router.test.rs`.
- Why: the start rule is decided by the type, and after 14.39 the type the
  host holds is current, so no round trip to the child is needed.
  FUTURE.md's first PyTorch spike is a policy, and a Python projector is as
  natural; a host carrying only domains forced them in-process, in Rust.
- Cost: the host holds the descriptor's starting types and matches them by
  name; a start rule that ever needed more than the type (the state, say)
  would need the child again. Two more child kinds to supervise, and a
  projector's retries delay the call that committed. Every embedded config
  renames its tables.

> **Amended by 14.42 (as built, angzarr-embedded `feat/host-admit-policies`
> 91d230a, angzarr-router `feat/policy-component` b71612e):** the start rule
> is the kernel's own code (`Registry::start_rule`), not the router's
> `admit_rules`: membership of the upcast type's name in the descriptor's
> `starting_types`, `COORDINATOR_REASON_PM_NO_INSTANCE` for a command and a silent skip for a
> fact, applied after the router's admit for every process manager.
> `PolicyComponent` carries no `component_descriptor`, and its
> `dispatch_refusal` answers the translated fact's payload or `None` (no
> translation); the kernel builds the pass-through `CommandRefused` and
> addresses every refusal fact. A remote policy's `OnRefused` answer that is
> more than a payload is refused as the policy's bug (C-0685's keys). The
> router hosts a `PolicyDispatch` as before: the trait serves runtimes.

> **Amended by 14.44 (2026-10-30):** the reason keys are the enums of `reasons.proto` (`RouterReason`, `HostReason`, `CoordinatorReason`), not a TOML catalog; a key travels as its value's full name, its enum's prefix included (`ROUTER_REASON_DUPLICATE_COMPONENT`), and every enum reserves the retired keys. Every key named in this log before 14.44 is written here with its prefix, except the old reasons of 14.37's inventory and the retired keys, which were only ever answered bare. Nothing is generated per language from a catalog.

> **Amended by 14.78 (ruled 2026-11-02):** the conflict nonce and its report are gone (decision 46, Q5); a refusal travels in band (`DecideResponse.refused`, Q2); handler answers hold only payloads, so the output-shape refusals are unrepresentable.

**14.42 The router keeps dispatch; everything else is the
coordinator's.** Owner rulings, 2026-10-29 (plan `router-call-model`,
latest rulings). Amends 2.2 (as amended by 14.31), 14.10, 14.24, 14.31,
14.36 and 14.37, and supersedes ADR 0001. It follows 14.39 (upcasting) and
14.40 (snapshots) toward a router small enough to write natively in each
language.
- **A router per language.** Python gets a native router, and the Rust
  router stays as the reference. router-ffi and its `abi.proto` are
  retired, and so is the plan for a generated C ABI. The handler-contract
  tier (`features/handler-contract/`, with its fixtures in `fixture/`) is
  the router's COMPLETE contract, and CI runs it against every router.
  angzarr-router's own conformance features are ported into it (C-0693 to
  C-0714), without the envelope guards that are no longer the router's.
- **What the router does, and nothing else.**
  - It routes by type URL, refusing a type it does not handle:
    `ROUTER_REASON_UNKNOWN_COMMAND_TYPE`, `ROUTER_REASON_NO_FACT_HANDLER`, or `ROUTER_REASON_NO_REFUSAL_HANDLER` for
    a `CommandRefused` with no `on_refused_<Command>`.
  - It folds the starting state and every page it is given (14.40).
  - It runs decide or ingest, and answers the events, the state and the
    program version.
  - It reports a stale command's conflicts (below).
  - It runs a policy's handlers once per page and answers their commands
    grouped by triggering page.
  - It runs a policy's translating callback, or answers that it has none.
  - It runs a projector.
  - It turns whatever escapes business code into a key and its args.
- **Admission.** The router's `admit` is deleted, and there is no admit
  RPC. The coordinator owns all three of admit's jobs:
  - deduplication (pipeline step 3, as before);
  - the refusal fact's stream check (`COORDINATOR_REASON_REFUSAL_FACT_WRONG_STREAM`, input
    validation);
  - a process manager's start rule (`COORDINATOR_REASON_PM_NO_INSTANCE`, or a silent skip for
    a fact), judged against `ComponentDescriptor.starting_types` by the
    type name after upcasting (14.39).

  14.41 applies this in angzarr-embedded's host.
- **Descriptor.** angzarr-cli generates the whole `ComponentDescriptor` at
  build time from the protos, with the build's baked-in version as its
  `program_version`. The business process answers `Describe` with it
  unchanged, and the router holds no descriptor logic. The coordinator
  validates it and refuses, as a readiness failure:
  - an empty version (`COORDINATOR_REASON_MISSING_RULES_VERSION`);
  - starting types on a kind that is not a process manager
    (`COORDINATOR_REASON_STARTING_TYPES_ON_NON_PM`);
  - an aggregate or process manager with no state (`COORDINATOR_REASON_MISSING_STATE_TYPE`);
  - a policy or projector with a state (`COORDINATOR_REASON_STATE_ON_STATELESS_KIND`);
  - a policy with other than exactly one input (`COORDINATOR_REASON_POLICY_INPUT_COUNT`,
    arg `input_count`);
  - a policy with no output domain (`COORDINATOR_REASON_POLICY_NO_OUTPUT_DOMAIN`);
  - an output domain on any other kind (`COORDINATOR_REASON_OUTPUT_DOMAIN_ON_NON_POLICY`).

  **Wire:** `ComponentDescriptor.output_domain` (8), for a policy only.
- **Error catalog.** `catalog/reasons.toml` in angzarr-project lists every
  framework reason key once: who answers it (the router or the
  coordinator), its gRPC status, and its arg names. Each language's
  constants are generated from it, and the catalog lists the retired keys
  so they are never reused. `scripts/check_reasons.py`, part of
  `just contracts`, checks its shape and that no feature or proto names a
  retired key. Classification by status (14.37's four classes) is the
  coordinator's: the router answers a status and a key and never
  classifies.
- **Policy outputs.** The router answers each handled page's commands as
  business code returned them. The new message is
  `PolicyResponse.reactions` (2), each a `PolicyReaction {
  trigger_sequence, commands }`, in page order. The policy's coordinator
  checks every command against four rules, and one failure refuses the
  whole answer as a policy bug: nothing is delivered, and the trigger is
  dead-lettered and alerted. The rules:
  - **Destination:** the cover's domain is the descriptor's output domain
    (`COORDINATOR_REASON_POLICY_COMMAND_OUTSIDE_DESTINATION`).
  - **Edition:** unset, or the trigger's. An unset edition is stamped with
    the trigger's (`COORDINATOR_REASON_POLICY_COMMAND_OUTSIDE_EDITION`).
  - **Root:** named (`COORDINATOR_REASON_POLICY_COMMAND_NO_ROOT`).
  - **Correlation:** unset, or the trigger's
    (`COORDINATOR_REASON_POLICY_COMMAND_OTHER_CORRELATION`).

  A command's index within its reaction is the index its derived id is
  built from. **Wire:** `PolicyResponse.commands` (1) is deleted,
  unreserved (policy 6.6), and `reactions` (2) and `PolicyReaction` are
  added. Grouping by trigger is what tells the coordinator each command's
  causation, so it can check and stamp per trigger.
- **Refusals.** For `OnRefused`, the router runs the translating callback
  for the refused command's type and answers a fact page holding only the
  callback's payload. With no callback it answers an empty
  `OnRefusedResponse`: no translation. The coordinator then:
  - builds the pass-through `CommandRefused` itself, when there is no
    translation;
  - addresses every refusal fact and stamps its identity, as
    `address_refusal_fact` did;
  - refuses, as a policy bug, a translated fact that is more than a
    payload (`COORDINATOR_REASON_REFUSAL_FACT_ADDRESSED`, `COORDINATOR_REASON_REFUSAL_FACT_NO_PAGE`,
    `COORDINATOR_REASON_REFUSAL_FACT_NOT_A_FACT`, `COORDINATOR_REASON_REFUSAL_FACT_IDENTIFIED`; C-0685).

  **Wire:** none (an unset `OnRefusedResponse.fact` now means no
  translation).
- **Envelope guards.** The coordinator builds every delivery well formed,
  and its input validation covers what a client sends. The router guards
  no envelope.
- **Conflicts.** The router no longer discards a stale command's events.
  It reports, and the coordinator judges:
  - **AGGREGATE_HANDLES:** the router reports the nonce the handler passed
    to `resolve_conflicts`, empty if it never called it. The coordinator
    accepts the events only if that is the nonce it delivered
    (`COORDINATOR_REASON_CONFLICT_UNRESOLVED`, ABORTED).
  - **COMMUTATIVE:** the router reports `window = changed(expected, head)`
    and `mine = changed(head, head + events)`. The coordinator applies
    options.proto's Overlap rule (`COORDINATOR_REASON_CONFLICT_OVERLAP`, ABORTED, metadata
    `window_units` and `command_units`).

  Either way a failed judgement persists nothing. The router keeps
  `ROUTER_REASON_CONFLICT_RESOLUTION_UNSUPPORTED` for a COMMUTATIVE delivery to a state
  with no resolver. **Wire:** `CommandHandlerResponse.conflict` (4), a
  `ConflictReport { resolved_nonce, window_units, command_units }`. It is
  field 4, not 3, because the deleted `snapshot_refused` (3, a bool) must
  never decode into it.
- **Panics (C-0669).** In a language with only exceptions (Python), the
  client library exports a named unclassified exception
  (`angzarr_client.UnclassifiedError`). Raising it is a
  bug with no cause (`ROUTER_REASON_UNHANDLED_HANDLER_ERROR`). Any other exception is a
  panic: `ROUTER_REASON_UNHANDLED_HANDLER_ERROR` with cause `ROUTER_REASON_HANDLER_PANICKED`. Rust is
  unchanged: an unclassified error has no cause, and a panic is
  `ROUTER_REASON_HANDLER_PANICKED`.
- **Retired keys** (listed in the catalog):
  - `MISSING_COMMAND_BOOK`, `MISSING_COMMAND_PAGE`,
    `MISSING_COMMAND_PAYLOAD`, `MISSING_EVENT_BOOK_COVER`,
    `EMPTY_POLICY_SOURCE` and `POLICY_SOURCE_OUTSIDE_INPUT_DOMAIN`: the
    envelope guards.
  - `REFUSAL_FACT_MISSING`: an empty answer now means no translation.
  - `REFUSAL_WITHOUT_COMMAND`, `REFUSAL_WITHOUT_EVENT`,
    `REFUSAL_WITHOUT_REFUSED_COMMAND`, `REFUSED_COMMAND_WITHOUT_ID` and
    `REFUSAL_WITHOUT_TRIGGER_STREAM`: the coordinator builds the `Refusal`
    from its own outbox entry.
  - `HOST_STATUS_UNDECODABLE` and `NULL_ABI_POINTER`: router-ffi is gone.
  - `ROUTER_REASON_ANY_DECODE_FAILED` for a `ContextualCommand`'s bytes: the key stays
    for payloads.
- **Moved to the coordinator's or the CLI's tier:**
  - C-0583 to `policy_addressing.feature`.
  - C-0535 and C-0565 to `codegen/descriptor.feature`.
  - The judgement halves of C-0543, C-0544, C-0545, C-0547 and C-0550 to
    new C-0683 and C-0684 in `conflict_resolution.feature`. The router
    scenarios now assert the report.
  - The refusal-fact rows of C-0670 to new C-0685 in
    `policy_refusal.feature`.
  - C-0613 now has the coordinator building the pass-through fact.
- **New:**
  - Router: C-0688 (every page given is folded), C-0689 (reactions by
    triggering page), C-0690 (commands answered unchecked), C-0691 (a
    translated fact's payload alone) and C-0692 (no translation).
  - Coordinator: C-0687 (descriptor validation).
  - CLI: C-0715 and C-0716 (the output domain in the generated
    descriptor).
- **Drafter's choices, confirmed by the owner (2026-10-29):**
  - the catalog's form, a TOML file, and its `READINESS` pseudo-status;
  - the new keys, one per condition as 14.37 requires:
    `COORDINATOR_REASON_STATE_ON_STATELESS_KIND`, `COORDINATOR_REASON_POLICY_INPUT_COUNT`,
    `COORDINATOR_REASON_POLICY_NO_OUTPUT_DOMAIN` and `COORDINATOR_REASON_OUTPUT_DOMAIN_ON_NON_POLICY` (the
    drafted `POLICY_DOMAINS_INVALID`, which covered two conditions, was
    split before it was ever answered);
  - one reaction per handled page, an empty one included, and none for an
    unhandled page;
  - `ROUTER_REASON_UNKNOWN_COMMAND_TYPE` stays in the router. The generated descriptor
    does not list the handled types;
  - Python's unclassified exception is `angzarr_client.UnclassifiedError`;
  - the `PolicyResponse` wire break (field 1 deleted, unreserved) is
    accepted;
  - a stale command's events cross the wire even when the coordinator
    discards them, rather than costing a second round trip.
- Why: the owner wants a native Python router of about 0.9k lines. Every
  rule moved here is generic, with no business code in it, so it belongs
  where it can be written once, in the coordinator. The router keeps only
  what must call business code. The handler-contract tier then holds a
  second router to the first by behaviour, not by sharing a binary.
- Cost:
  - Three wire changes: one breaking (`PolicyResponse`) and two additive.
  - Each coordinator (core and the angzarr-embedded kernel) takes on
    admission, descriptor validation, policy checks, refusal building and
    conflict judgement.
  - A stale command's events cross the wire even when the coordinator will
    discard them.
  - A router bug in a report (a wrong unit set) is no longer caught where
    the units are computed.
- Aligns with: Axon, where the framework, not the handler, owns command
  routing guards, deduplication and saga association. The handler-contract
  tier plays the part of a TCK (a technology compatibility kit), as the
  Reactive Streams TCK does for its implementations.
- **Amendment, 2026-10-31 (owner ruling: generated code is
  hand-replaceable).** A descriptor written by hand is supported: business
  code may write the `ComponentDescriptor` to its documented schema in
  place of angzarr-cli's (client-python's `describe()` builds one), and the
  coordinator validates it exactly as a generated one. The business
  process still answers `Describe` with it unchanged, and the router still
  holds no descriptor logic. The client library's component host checks
  one thing at registration: the descriptor's `program_version` must be the
  version the component's answers report, else it refuses at once,
  `HOST_REASON_DESCRIPTOR_RULES_VERSION_MISMATCH` (14.44, amended; C-0743).
  `types.proto` (`ComponentDescriptor`, its `state`) and `component.proto`
  (`ComponentService`) say so.

> **Amended by 14.170 (ruled 2026-12-16):** a stateful component's descriptor with no state is not refused: it declares none and is never snapshotted; `ANGZARR_REASON_MISSING_STATE_TYPE` is raised by nothing.

**14.43 A purge is guarded by the head its caller read.** Owner rulings,
2026-10-29: angzarr-ports' `Purge` gains an expected-head guard, and the
shape below, guarding by length, was approved with its red tests.
- **The bug.** A purge is a decision made on a read. taskloom's prune reads
  a stream, sees a removal, then purges it. Unguarded, a task re-created
  under the same id between the read and the purge, or a second prune
  racing the first, loses the new task's events.
- **The signature.** `Purge::purge(&self, stream: StreamRef, expected: u64)
  -> Result<u64, StoreError>`. `expected` is the stream's head as read, the
  same length a write's `Append::expected` is checked against. There is no
  "any" form. `Append` has none either, and an unguarded purge is the bug
  itself; a caller that has not read the stream reads its head first. The
  answer is still how many events were removed.
- **A stale head is a conflict.** A purge of a stream not at `expected` is
  refused with `StoreError::Conflict { expected, actual }`, `actual` being
  the head the store found. It removes NOTHING: not the events, the
  snapshot, the command ids or the positions on the stream. The class is a
  write conflict's, business-immediate (ABORTED, `Recovery::Retry`): re-read,
  decide again.
- **An absent stream is at 0.** A purge at 0 removes whatever the stream
  still holds (a snapshot, positions) and answers 0. A purge at more than 0
  is a conflict, and that is how the second of two prunes that read the
  same head learns that the first got there before it.
- **Editions.** A purge of an edition stream is allowed, guarded by its
  head as read: main's events below its fork, then its own (14.32). It
  removes only the stream's own rows, never main's, and afterwards the
  stream reads as main's again. A purge does not replace
  `Editions::remove_deleted`.
- **Positions go only when the purge lands.** They are removed in the same
  atomic step as the events, or not at all.
- Tests: angzarr-project `spec/20261019-draft`, `rust/angzarr-ports`
  (`contract.rs`'s `purge` section: `a_purge_at_the_streams_head_removes_it`,
  `a_purge_at_a_stale_head_is_a_conflict_and_removes_nothing`,
  `a_purge_of_an_absent_stream_is_at_zero`,
  `a_purge_removes_positions_only_when_it_lands`,
  `a_purge_of_a_forked_stream_is_guarded_by_its_head_as_read`; `tests/meta.rs`'s
  bugs `PurgeIgnoresTheHead`, `RefusedPurgeTakesPositions` and
  `PurgeGuardsByMain`). angzarr-embedded `feat/purge-expected-head` runs the
  same section on `SqliteStore`.
- **Known limit: ABA.** A head is a length, so the guard cannot tell a
  stream from one that was purged and re-created to the same length in
  between: a purge at that length deletes the new stream. Closing it would
  need the guard to carry the last event's identity as well; the owner
  chose the length alone.
- Open: a purge of main does nothing to the edition streams forked from
  it, which read main's events below their forks, so a forked stream loses
  that history. Whether it should do something is not decided.
- Why: the ruling. It is the same optimistic check that every write makes,
  applied to the one destructive call that lacked it.
- Cost: every caller passes a head, so a caller that held none now makes a
  read first. A purge that loses a race is retried, not merged.

> **Amended by 14.192 (the owner's ruling, 2026-12-22):** the purge of a stream editions were forked from is refused while any of them exists, each edition and its fork point named.

**14.44 The reason keys are proto enums, one per owner, under buf's
standard names.** Owner rulings, 2026-10-30. Amends 14.37 and 14.42.
- **The ruling.** `catalog/reasons.toml`, its gate
  `scripts/check_reasons.py` and the `check-reasons` recipe are deleted.
  The framework's reason keys are three enums in
  `proto/io/angzarr/v1/reasons.proto`, one per component that answers them:
  - `RouterReason`: the client library's router, in every language.
  - `HostReason`: the client library's component host, in every language
    (`parity/client/hosting.feature`): `HOST_REASON_UPCASTER_WITH_COMPONENT`
    and `HOST_REASON_NO_COMPONENTS_REGISTERED` (added by the owner), each a
    refusal to start.
  - `CoordinatorReason`: core's coordinator and the angzarr-embedded
    kernel.

  Each value's comment gives the status it travels with and its args;
  "Readiness" replaces the catalog's `READINESS` pseudo-status. There are no
  custom options. angzarr-proto compiles and embeds the file.
- **The wire strings change.** A key travels as its value's FULL name, the
  enum's prefix included: the gRPC status message, the `ErrorInfo` reason
  and `Diagnostic.code` were `DUPLICATE_COMPONENT` and are now
  `ROUTER_REASON_DUPLICATE_COMPONENT`, never a number. The enums follow
  buf's standard lint with no exception: `ENUM_VALUE_PREFIX` and
  `ENUM_ZERO_VALUE_SUFFIX` leave `buf.yaml`'s `except` list, with no
  per-file exception either: the blackjack example's `Suit` values become
  `SUIT_CLUBS`, `SUIT_DIAMONDS`, `SUIT_HEARTS` and `SUIT_SPADES`, each
  keeping its number (owner ruling, 2026-10-30), so a stored `Card`
  decodes as before and only the JSON names change. The owner
  accepted the change over keeping bare names behind a lint exception: the
  enums lint as any proto does, and a key names its owner. Every feature,
  proto comment, guide, site page, backlog line and decision in this repo
  that named a key now names it prefixed; where this log quotes an old
  reason (14.37's inventory) or a retired key, it stays bare, as it was
  answered. No message carries these enums as a field: the numbers are
  bookkeeping, and renumbering one breaks nothing on the wire. Each
  language reads the name off its generated enum (prost's
  `as_str_name()`, Python's `RouterReason.Name(...)`), and each Fluent
  catalog's message ids change with the keys.
- **Retired keys are `reserved`.** Every enum reserves every key 14.37,
  14.39 and 14.42 retired, under its own prefix
  (`ROUTER_REASON_MISSING_COMMAND_BOOK`), so protoc refuses a value that
  brings one back in any of them. This departs from 6.6's "deleted,
  unreserved" deliberately: a reservation here guards a meaning, not stored
  bytes, so it starts the day a key retires. The catalog's retired list had
  missed 14.37's three (`MALFORMED_REFUSAL_FACT`, `DUPLICATE_REGISTRATION`,
  `NO_HANDLER_REGISTERED`); the enums reserve them too.
- **The prose check stays, smaller.** `just contracts` runs
  `check-reason-names`, a grep of the features, the protos and the site
  docs that refuses a retired key, bare or prefixed, and a live key without
  its prefix. protoc's `reserved` stops a retired key returning as a
  value; it cannot see a scenario or a doc page naming one, and that is
  what the old scan was for. The grep now also covers the site docs, where
  it found three stale rows, and every file under `features/`, not only
  `.feature` files, where it found a fixture comment naming one.
- Why: nothing consumed the constants generated from the TOML (angzarr-cli
  `poc/local-wiring`'s `angzarr reasons`); angzarr-router's `error::codes`,
  angzarr-embedded's `next::reasons` and client-python's
  `router/errors.py` each wrote the keys by hand; the one live check was a
  router test comparing names. The TOML was a fourth format beside proto,
  Gherkin and Fluent, with its own parser in each consumer. The protos are
  already every language's shared input, and protoc already generates
  each language's enum.
- Cost:
  - Every wire string changes, so every router, coordinator, client
    library, Fluent catalog and test that names a key changes with it, in
    one coordinated step.
  - Keys are longer, and the prefix repeats the owner in every log line.
  - A new key is a proto change (and an angzarr-proto release), not a
    one-line TOML entry.
  - Tag numbers must be kept, though nothing reads them.
  - A status and args live in comments, checked by nothing; a consumer
    that needs them typed would need custom options.
  - The retired list is written three times, once per enum
    (angzarr-proto's `tests/reasons.rs` holds them equal).
- Aligns with: buf's standard style guide for enum values. Diverges from
  Google's own reasons (`google.api.ErrorReason`), whose value names, used
  as `ErrorInfo.reason`, carry no prefix.
- **Amended, 2026-10-30 (owner ruling).** `ROUTER_REASON_DUPLICATE_COMPONENT`
  has two arg pairs: the router answers `component`, `component_kind`; the
  client library's component host, refusing a second component, answers
  `registered`, `refused`, naming the component already registered and the
  one refused (C-0579 in `parity/client/hosting.feature`). Its value
  comment in `reasons.proto` says so.
- **Amended, 2026-10-31 (owner ruling: every refusal carries a spec
  key).** `HostReason` gains `HOST_REASON_DESCRIPTOR_RULES_VERSION_MISMATCH`
  (INTERNAL; args `component`, `described`, `reported`): the component
  host refuses, at registration, a descriptor whose `program_version`
  (`described`) is not the version its component's answers report
  (`reported`), so nothing the coordinator would refuse is served
  (14.42, amended; C-0743). client-python raised it under a client-local
  code, `DESCRIPTOR_RULES_VERSION_MISMATCH`. Its
  `DESCRIPTOR_RESOLUTION_UNSPECIFIED` is no host refusal and gets no key
  here: `describe()`, the client library's descriptor builder, raises it
  for an UNSPECIFIED conflict resolution before any host is involved.

> **Superseded by 14.92 (ruled 2026-11-02; the owner's decision 47):** the coordinator has no conflict-resolution concept. A client's expected sequence is data for its handler; `COORDINATOR_REASON_EXPECTED_SEQUENCE_STALE` is retired. The race re-run on the new head stays.

> **Amended by 14.104 (ruled 2026-11-02):** keys are named by LAYER, not by owner: one enum per layer, `ANGZARR_REASON_*` (core: the router's, the component host's and the coordinator's keys, merged into `AngzarrReason`), `EMBEDDED_REASON_*` and `DISTRIBUTED_REASON_*`. Which component raises a key is in its comment, not its string.

**14.45 A stale expected sequence is STRICT's key; a command that loses
a race at its write is re-run or re-delivered.** Owner ruling, 2026-10-30,
amended twice the same day (below). Follows 14.35, 14.37, 14.42 and 14.44.
- **The key.** `CoordinatorReason` gains
  `COORDINATOR_REASON_EXPECTED_SEQUENCE_STALE`: ABORTED, args `expected`
  (the command's `CommandBook.handling.expected_sequence`) and `actual` (the
  stream's head, its `next_sequence`). Its class is business, immediate
  return (14.37): a direct client gets ABORTED and decides; a policy step is
  re-run under the retry cap. Until now a stale command under STRICT was
  ABORTED with no key at all.
- **STRICT alone answers it.** A STRICT command whose expected sequence is
  not the head gets the key, however that is found: at load, before
  business code (C-0717), or at the write, by losing a same-stream race to
  another write that lands between its load and its append (C-0718). A
  command whose sender named the head it decided against is never re-run
  under STRICT.
- **AGGREGATE_HANDLES and COMMUTATIVE follow their own rules.** A moved
  stream is never answered the key: the window is delivered and the
  resolution's rule decides (the nonce, `COORDINATOR_REASON_CONFLICT_UNRESOLVED`;
  unit overlap, `COORDINATOR_REASON_CONFLICT_OVERLAP`; 14.42; C-0721). If
  another write to the same stream lands after the window is delivered and
  before the command's append, the coordinator re-delivers the widened
  window (expected sequence to the new head, a fresh nonce) and the rule
  decides again on it (C-0722, C-0723). Re-deliveries are capped by 14.37's
  retry cap; at the cap the command is dead-lettered and alerted, as any
  exhausted retry is, nothing is persisted, and a waiting caller is
  answered `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED` (14.46; C-0724).
- **Without an expected sequence, a lost race is retried.** The
  coordinator stamps such a command with the head it loads, and if another
  write to the same stream lands before its append, it re-runs the command
  on the new head, under the race re-run cap (14.46); the command is never
  answered the key (C-0719). That
  is optimistic concurrency, per stream only (14.35): a write to another
  stream is never a conflict (C-0720).
- The proto prose agrees: `reasons.proto`'s value comment, `types.proto`'s
  `ConflictResolution` region and `Handling.expected_sequence`, and
  `command_handler.proto`'s status codes and `Handle`;
  `features/coordinator-contract/conflict_resolution.feature` carries
  C-0717 to C-0724.
- Why: the ruling. A stale sequence was the one framework conflict without
  a key, so a caller could not tell it from a handler's own ABORTED; and
  the prose said a stamped command "can never be stale" without saying what
  happens when it loses a race at the write.
- Cost: every coordinator (core's and angzarr-embedded's) answers the key,
  re-runs a stamped command and re-delivers an AGGREGATE_HANDLES or
  COMMUTATIVE one that loses a race; either invokes business code again,
  so a handler sees the same command more than once.
- **Amendments, 2026-10-30.** (1) Owner correction, "strict only on
  expected seq"; "aggregate handles and commutative should follow their
  rules": the key, first given at the write under every resolution, became
  STRICT's alone (C-0718 narrowed to STRICT; C-0721 added). (2) Owner
  ruling: a race lost at the write under AGGREGATE_HANDLES or COMMUTATIVE
  re-delivers the widened window under the retry cap, closing what (1)
  left open (C-0722 to C-0724). (3) 14.46: the caller's key at the cap,
  and the race re-run cap for a stamped re-run.

> **Amended by 14.47 (2026-10-30):** the key means only "behind the
> head". An expected sequence ahead of the head is malformed under every
> resolution, INVALID_ARGUMENT `COORDINATOR_REASON_EXPECTED_SEQUENCE_AHEAD`;
> C-0717 loses its ahead example.

> **Amended by 14.84 and corrected by 14.85 (ruled 2026-11-02):** the race re-run cap is at least 1 (no cap-0 opt-out, `COORDINATOR_REASON_STORE_CONFLICT` reserved); and, to the owner's ruling of 2026-10-31, a caller waiting on Handle or HandleSync at either cap is answered `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED` and nothing is dead-lettered.

**14.46 A caller waiting at a retry cap gets its own key; a stamped re-run
has its own cap.** Owner rulings, 2026-10-30. Follows 14.37 and 14.45.
- **The key.** `CoordinatorReason` gains
  `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`: INTERNAL, args `attempts` (how
  many times business code ran) and `cap` (the configured limit reached:
  a count, or a total time where a cap is configured as one). The
  coordinator answers it to a caller waiting on `Handle` or `HandleSync`
  (a client, or a policy coordinator delivering a reaction command in
  DECISION or SIMPLE mode) when it gave up on that command at a cap: the
  command is dead-lettered and alerted and nothing is persisted. No
  `cause`: every path that answers it ends in a lost write race, which
  carries no key.
- **Where a caller is waiting.** The coordinator's own retries of a command
  in flight, both bounded by a write race: an AGGREGATE_HANDLES or
  COMMUTATIVE re-delivery of the widened window, at 14.37's retry cap
  (C-0724), and a stamped command's re-run on the new head, at the race
  re-run cap (C-0725). 14.37's other retries have no caller waiting: a
  retryable bug is retried by a framework retry loop (reaction delivery,
  the transient outbox, asynchronous commands, projector retries) that is
  itself the caller, and an ABORTED policy step is re-run by its runtime;
  both dead-letter as before and answer no one. `HandleAsync` has no
  caller to answer either.
- **Why INTERNAL.** 14.37's status decides the class, and the class decides
  what the caller does next. At the cap the retries are spent and the dead
  letter holds the command; 14.37 says a cap ends in a dead letter and an
  alert, a policy step's position then following `on_policy_bug`. Bug,
  fatal (INTERNAL) is the one class whose caller does exactly that: never
  retries, never reaches OnRefused, and a policy step follows
  `on_policy_bug`. ABORTED was the other candidate (the cause is
  contention: "re-read and re-decide"), but 14.37 defines ABORTED as
  returned "at once ... no retry, no dead letter", and a policy runtime
  answered ABORTED re-runs the step, re-sending a command already
  dead-lettered. A retryable status (RESOURCE_EXHAUSTED) has the same
  flaw. A business status would reach OnRefused, which no framework
  failure does.
- **The race re-run cap.** A command without an expected sequence that
  loses a same-stream race is re-run on the new head (14.45, C-0719) at
  most to the race re-run cap, separate from 14.37's retry cap: a count of
  runs of business code, the first included, default 10. It is coordinator
  configuration, like the retry cap (`command_handler.proto`, status
  codes). Re-runs are not immediate: between runs the coordinator waits
  with 14.37's exponential backoff and jitter (the same scale and jitter
  factor as the retry cap's), so racing writers spread out instead of
  colliding again. Why 10: a re-run happens only when another write lands
  in the gap between a load and its append, so ten losses in a row mean a
  stream too hot for more re-runs to win, and each re-run invokes business
  code again; 10 is the client library's default retry attempts (C-0127).
  At the cap the command is dead-lettered and alerted, nothing is
  persisted, and a waiting caller is answered the key (C-0725).
- **A fact at the cap is parked.** A fact (a timeout, a webhook) is always
  stamped with the head (`types.proto`, Fact), so a lost race re-runs it
  under the race re-run cap like any stamped command. Facts are never
  refused, so a fact that reaches the cap is never answered the key: it
  is dead-lettered and alerted, nothing is persisted, and its sender is
  answered "accepted, parked" (OK, `Outcome.delivery` PARKED, no events),
  as for a fact whose ingest handler fails (C-0726). The key is the
  answer to a command alone.
- **The dead letter's reason.** A command or fact dead-lettered at either
  cap records `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`, with the same
  args (`attempts`, `cap`), as its `AngzarrDeadLetter.reason`, whether or
  not a caller was waiting.
- The proto prose agrees: `reasons.proto`'s value comment,
  `command_handler.proto`'s status codes and `Handle`, `types.proto`'s
  `ConflictResolution` region, `Handling.expected_sequence`, the
  pipeline's race line and `AngzarrDeadLetter.reason`;
  `conflict_resolution.feature` pins the key in C-0724 and adds C-0725
  and C-0726.
- Why: the rulings. A caller waiting at a cap had no answer, and a stamped
  re-run had no bound.
- Cost: every coordinator counts re-runs per command, backs off between
  them, and answers the key (a fact, PARKED); one more setting to
  configure.
- **Amendment, 2026-10-30.** Owner rulings: the race re-run cap's default
  is 10 (no longer proposed) and its re-runs back off with jitter; a fact
  at the cap is parked, never answered the key (C-0726); and, the
  coordinator deciding for consistency, a dead letter at either cap
  records the key as its reason.
- **Amendment, 2026-10-30 (cap 0).** A race re-run cap of 0 is the opt-out for a consumer that owns its retries: a lost race is never re-run, and never parked or dead-lettered by the coordinator, whatever the retry cap says; it goes back to its caller at once as the store's retryable conflict, and a policy step's position holds at its trigger, moving past only after a dead letter (14.37), so the next catch-up runs it again (C-0740 command, C-0741 fact, C-0742 policy step).
  The proto prose agrees: `command_handler.proto`'s status codes,
  `types.proto`'s `ConflictResolution` region and `reasons.proto`'s
  `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`. C-0742's policy uses the
  coordinator tier's generic vocabulary (`"payment"` to `"order"`).
- **Amendment, 2026-10-31 (cap 0, keyed).** The store's conflict a lost
  race goes back as at a cap of 0 is UNAVAILABLE
  `COORDINATOR_REASON_STORE_CONFLICT`, args `expected` and `actual`
  (14.51).

> **Superseded by 14.92 (ruled 2026-11-02; the owner's decision 47):** the coordinator has no conflict-resolution concept. The coordinator does not interpret an expected sequence; `COORDINATOR_REASON_EXPECTED_SEQUENCE_AHEAD` is retired.

> **Amended by 14.163 (ruled 2026-12-14):** "Why INTERNAL" no longer holds for a policy step: a command an event handler sent that reaches the race re-run cap is the destination's failure, so the sender moves past its trigger whatever its failure setting and reports UNDELIVERED, never following `on_policy_bug`.

**14.47 An expected sequence ahead of the head is malformed, under every
resolution.** Owner ruling, 2026-10-30. Amends 14.45; follows 14.37 and
14.44.
- **The key.** `CoordinatorReason` gains
  `COORDINATOR_REASON_EXPECTED_SEQUENCE_AHEAD`: INVALID_ARGUMENT, args
  `expected` (the command's `CommandBook.handling.expected_sequence`) and
  `head` (the stream's head, its `next_sequence`). Its class is business,
  fatal (14.37): malformed input, never retried.
- **Every resolution.** A command whose expected sequence is greater than
  the head (expects 7, head at 3) names a state the stream never held.
  There is nothing to resolve and no window to deliver, so STRICT,
  AGGREGATE_HANDLES and COMMUTATIVE alike refuse it with the key when it
  is loaded (pipeline step 4, before business code): business code is
  not invoked and nothing is persisted (C-0727). A head only moves
  forward, so a command is never found ahead at its write.
- **Deduplication first.** The check needs the head, so it runs after the
  load and after deduplication (pipeline steps 3 and 4): a command whose
  command_id the stream already holds is answered DUPLICATE with its
  stored events whatever its expected sequence, ahead included, and is
  never answered the key (C-0728). A retry of an applied command is
  answered as its first delivery was, as for a stale one (14.45).
- **An asynchronous command.** `HandleAsync` validates before enqueueing
  (step 1), and the check needs the head, so an ahead command is accepted
  there and refused when it is processed, with no caller to answer. A
  `HandleAsync` command refused by any business, fatal key, this one
  included, is dead-lettered with that key and its args as its
  `AngzarrDeadLetter.reason`, and alerted, never retried (C-0729).
- **The stale key narrows.** `COORDINATOR_REASON_EXPECTED_SEQUENCE_STALE`
  now means only "behind the head", under STRICT (14.45). C-0162, which
  answered a STRICT command ahead of the stream ABORTED, is retired, and
  C-0717 loses its ahead example.
- The proto prose agrees: `reasons.proto`'s value comments (both keys),
  `types.proto`'s `ConflictResolution` region, `Handling.expected_sequence`
  and the pipeline, and `command_handler.proto`'s status codes and
  `Handle` and `HandleAsync`, and `AngzarrDeadLetter.reason`;
  `conflict_resolution.feature` adds C-0727 to C-0729. angzarr-proto's
  `tests/reasons.rs` pins the key.
- Why: the ruling. Ahead is not contention: re-reading cannot make it
  succeed, so ABORTED ("re-read and re-decide") sent a caller into a loop,
  and under AGGREGATE_HANDLES and COMMUTATIVE the window
  (expected .. head-1) was undefined.
- Cost: every coordinator compares the expected sequence with the head in
  both directions and answers a second key; a caller that sent an ahead
  sequence and treated ABORTED as retryable now gets a final refusal.
- **Amendment, 2026-10-30.** Owner confirmations: deduplication runs
  before the ahead check, so a retry of an applied command answers
  DUPLICATE whatever its expected sequence (C-0728); and a `HandleAsync`
  command refused by any business, fatal key, this one included, is
  dead-lettered with that key as its reason and alerted (C-0729).

> **Superseded by 14.78 (ruled 2026-11-02):** a dead letter is its reason, `retry_count` and, for a typed refusal, the refusal object; the `rejection_details` variants and their mapping are retired.

**14.48 Every dead letter carries the details variant its reason
chooses.** Owner rulings, 2026-10-30, amended the same day (below).
Follows 14.37, 14.45, 14.46 and 14.47.
- **The rule.** Every dead letter carries exactly one
  `rejection_details` variant (`dead_letter_queue.feature`), and its
  reason chooses which. The mapping is written once, on
  `AngzarrDeadLetter.rejection_details` in `types.proto`; this entry and
  the features refer to it.
- **The sequence keys carry `SequenceMismatchDetails`.**
  `COORDINATOR_REASON_EXPECTED_SEQUENCE_STALE` maps its args `expected`
  and `actual` to `expected_sequence` and `actual_sequence`;
  `COORDINATOR_REASON_EXPECTED_SEQUENCE_AHEAD` maps `expected` and `head`
  (the head is the stream's `next_sequence`, which `actual_sequence`
  holds). The conflict keys (`COORDINATOR_REASON_CONFLICT_UNRESOLVED`,
  `COORDINATOR_REASON_CONFLICT_OVERLAP`), and a handler's own ABORTED
  key, reach a dead letter only on an asynchronous command carrying its
  caller's expected sequence, which `command_handler.proto` (status codes)
  already dead-letters with `SequenceMismatchDetails`.
- **A typed refusal carries `CommandRefusedDetails`.** A new variant,
  `command_refused` (17): `refusal_type` (1) and the refusal object as a
  `google.protobuf.Any` (2), kept whole for an asynchronous command
  refused `ROUTER_REASON_COMMAND_REFUSED`. A new variant rather than an
  `Any` added to the processing variant: a refusal is the handler's
  answer, not a failure, so `retry_count`, `is_transient` and
  `stack_trace` would mean nothing beside it, and the admin API's
  `RejectionType` (`REJECTION_TYPE_COMMAND_REFUSED`, 4) can filter
  refusals apart from bugs. A typed refusal always travels as that key,
  so a handler's own business key (an untyped Diagnostic) stays with the
  processing variant.
- **Every other key carries `ProcessingFailedDetails`**, its `failure`
  the reason's Diagnostic: `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`
  (`retry_count` the retries, `attempts` less the first run, as
  `ProcessingFailedDetails.retry_count` counts them (14.49);
  `is_transient` true, with or without an
  expected sequence: `expected_sequence` is the command's
  `handling.expected_sequence`, which a stamped command or a fact does not
  carry), an untyped business, fatal refusal of an asynchronous command
  (`COORDINATOR_REASON_PM_NO_INSTANCE`, a handler's own key; `retry_count`
  0, `is_transient` false), every fatal bug, a failed edition removal,
  and a retryable bug at its cap. A claim-checked payload that cannot be
  retrieved keeps `PayloadRetrievalFailedDetails`.
- **The rename.** `EventProcessingFailedDetails` is renamed
  `ProcessingFailedDetails`, its oneof field `event_processing_failed`
  `processing_failed`, and `REJECTION_TYPE_EVENT_PROCESSING_FAILED`
  `REJECTION_TYPE_PROCESSING_FAILED`, since it now carries commands and
  removals too. Every field number and enum number is unchanged, so the
  binary wire is compatible; the generated types, the JSON field name and
  the enum's name (the string `dlq_entries.rejection_type` stores) change.
- **Keys for the two dead letters that had none.**
  `COORDINATOR_REASON_POLICY_COMMAND_WITH_HANDLING` (INTERNAL; args
  `domain`, `command_type`): a reaction command carrying Handling, refused
  by the policy's coordinator or, reaching its destination, dead-lettered
  there as a reactor bug (C-0552). None of the four
  `COORDINATOR_REASON_POLICY_COMMAND_*` keys matched: they name the
  destination, edition, root and correlation checks.
  `COORDINATOR_REASON_EDITION_REMOVAL_FAILED` (INTERNAL; args `edition`,
  `attempts`, `cause`): a deleted edition's rows in one stream could not
  be removed (C-0641). Its payload is the new arm
  `failed_edition_removal` (18), an `EventBook`: the stream as its cover,
  its `meta.EditionDeleted` as the one page (`meta/events.proto` imports
  `types.proto`, so the meta message cannot be named here). Replay
  attempts the removal again.
- **Every dead letter is keyed: the policy's remaining reaction checks
  get keys.** A policy's reaction that fails the identity or Fact checks
  (`PolicyResponse.reactions`) dead-lettered its trigger with no key. No
  existing key matched exactly (the `COORDINATOR_REASON_REFUSAL_FACT_*`
  keys are for the facts `OnRefused` answers, not reactions), so three
  are added, each INTERNAL and a fatal bug, mapped to
  `ProcessingFailedDetails`:
  `COORDINATOR_REASON_POLICY_COMMAND_OTHER_IDENTITY` (args `domain`,
  `command_type`, `field`): a command_id or causation_id other than the
  stamp, `field` naming which;
  `COORDINATOR_REASON_POLICY_COMMAND_IS_FACT` (args `domain`,
  `command_type`, the Fact's payload type): a reaction that is a Fact;
  `COORDINATOR_REASON_POLICY_COMMAND_FACT_ORIGIN` (args `domain`,
  `command_type`): a reaction Command carrying `fact_origin`, refused by
  the policy's coordinator or, reaching its destination, dead-lettered
  there as a reactor bug, as `..._WITH_HANDLING` is. C-0734 and C-0735
  pin them.
- **A retryable bug at its cap records its own key**, as last answered,
  never `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`, which stays the key for
  write races only (14.46); the `AngzarrDeadLetter.reason` comment and the
  key's value comment say so.
- **Never a dead letter's reason:** the readiness keys, the `HostReason`
  keys, `ROUTER_REASON_NO_HANDLERS_REGISTERED`,
  `ROUTER_REASON_DUPLICATE_COMPONENT` and `ROUTER_REASON_HANDLER_PANICKED`
  (only ever a cause).
- **Compensation leaves the feature.** Compensation is no longer part of
  the contract (RM-2): `dead_letter_queue.feature` drops its compensation
  sources and the `compensation_delivery_failed` variant the proto never
  had, and retires C-0448; the DLQ glossary page drops
  `CompensationDeliveryFailedDetails`.
- `dead_letter_queue.feature` adds C-0730 (an asynchronous command ahead),
  C-0731 (an asynchronous STRICT command behind), C-0732 (a retry cap,
  stamped and AGGREGATE_HANDLES) and C-0733 (a typed refusal's object
  kept); C-0552 and C-0641 pin their new keys, and
  `policy_addressing.feature`'s C-0734 and C-0735 the three reaction
  keys. angzarr-proto's `tests/diagnostics.rs` pins the variants' numbers
  (13 kept, 17, 18) and `tests/reasons.rs` the five keys.
- Why: the rulings. The feature promised exactly one variant without
  saying which, so two coordinators could dead-letter the same refusal
  differently, and the admin API's `RejectionType` filter would split them.
- Cost: every coordinator fills the details for each key as mapped;
  readers of the renamed types and JSON field update.
- **Amendment, 2026-10-30.** Owner rulings on the first draft's open
  points: the typed refusal is kept (`CommandRefusedDetails`); the
  processing variant is renamed; the reactor-bug command and the failed
  edition removal get keys (and the removal a payload arm); a retryable
  bug at its cap records its own key; the compensation text is removed
  and C-0448 retired. Then the rule "every dead letter is keyed": the
  policy's identity, Fact and fact-origin checks on its reactions get
  their three keys.

**14.49 Four keys for limits and conditions any coordinator may enforce.**
Owner rulings, 2026-10-30. Follows 14.37, 14.44, 14.46 and 14.48. Keys
angzarr-embedded answered under codes of its own get spec keys, each a
condition any coordinator (the step limit: any router) may enforce; one
that does not enforce it never answers it.
- **`COORDINATOR_REASON_POLICY_COMMAND_UNKNOWN_DOMAIN`**: INTERNAL, bug,
  fatal; args `domain`, `command_type`. A policy's reaction command for a
  domain its coordinator cannot route (no component of it registered, no
  coordinator for it known elsewhere), found when the reactions are
  checked, after the destination check: never delivered, its trigger
  dead-lettered with the key (`processing_failed`, `retry_count` 0,
  `is_transient` false) and alerted (C-0736). A client's command for an
  unknown domain stays the client's malformed input.
- **`COORDINATOR_REASON_HANDLER_UNAVAILABLE`**: UNAVAILABLE, bug,
  retryable; args `domain`, `cause` (the transport's failure). The business
  process handling the domain could not be reached: nothing ran, nothing
  was written, and UNAVAILABLE means resend, under the retry cap. At the
  cap the input is dead-lettered with THIS key, as last answered (14.48,
  amended: a retryable bug at its cap records its own key, never
  `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`), `processing_failed` with
  `is_transient` true, and alerted (C-0738). A business process that is
  reached and answers its own retryable bug stays
  `ROUTER_REASON_UNHANDLED_HANDLER_ERROR` (C-0678).
- **`COORDINATOR_REASON_CHAIN_TOO_DEEP`** (a limit): INTERNAL, bug, fatal;
  arg `limit`. Where a coordinator follows the chain of reactions from the
  input a caller sent (that input at depth 0), a reaction deeper than its
  chain depth limit (configuration) is not delivered, and the trigger
  whose reaction it was is dead-lettered with the key and alerted (C-0737).
- **`ROUTER_REASON_TOO_MANY_STEPS`** (a limit): INTERNAL, bug, fatal; arg
  `limit`. Where a client library lets a decision continue in follow-on
  steps (one decision, committed together), a decision that ran more steps
  than the router's step limit keeps nothing and fails as a handler's bug
  does (C-0739).
- **Why these statuses (14.37's four classes).** The status decides the
  class, and the class what the caller does next. The two limits and the
  unknown domain are deterministic: the same input runs as deep, as long,
  or to the same missing domain again, so a retryable status
  (RESOURCE_EXHAUSTED, the gRPC status for a limit, means "wait longer
  before resending") would only re-run business code to the cap for the
  same answer, and ABORTED would have a policy runtime re-run the step. A
  business status (OUT_OF_RANGE, FAILED_PRECONDITION) would reach the
  issuing policy's OnRefused, whose compensating reaction, for a chain too
  deep, deepens the very chain; and none of the three is a handler's
  answer. Bug, fatal (INTERNAL) dead-letters and alerts at once, which a
  policy cycle, a step that never settles and a policy wired to a domain
  the deployment does not host all need: an operator's fix. An unreachable
  business process is the one transient condition: resending can succeed
  once it is back, so UNAVAILABLE ("resend"), a retryable bug.
- **`retry_count` is the retries.** `ProcessingFailedDetails.retry_count`
  counts "retry attempts before DLQ routing": the retries after the first
  attempt, 0 for an input tried once. 14.48's mapping on
  `AngzarrDeadLetter.rejection_details` said "the attempts made" and "arg
  attempts", which count the first; it now says the retries (`attempts`
  less the first run, or the first removal), and C-0732 and C-0444, three
  attempts, assert `retry_count` 2. The field's comment says so.
- The proto prose agrees: `reasons.proto`'s value comments,
  `types.proto`'s `rejection_details` mapping and `retry_count`;
  `policy_addressing.feature` adds C-0736 and C-0737,
  `dead_letter_queue.feature` C-0738 and C-0739;
  `scripts/check_reason_keys.py` pins the four keys.
- Why: the rulings. angzarr-embedded dead-lettered these under its own
  codes (`REMOTE_HANDLER_UNAVAILABLE`, `ANGZARR_EMBEDDED_TOO_MANY_STEPS`,
  `angzarr-embedded-next-chain-too-deep`), so two coordinators keyed the
  same condition differently, against "every dead letter is keyed" (14.48).
- Cost: every coordinator that enforces a limit answers its key; readers of
  `retry_count` that took it for the attempts count one fewer.

> **Amended by 14.78, 14.82 and 14.87 (ruled 2026-11-02):** sources are derived from the events named, not declared; a refusal is one message per reason, not a code enum; a component has one required name, with no per-kind default formulas.

> **Amended by 14.104 (ruled 2026-11-02):** `ROUTER_REASON_TOO_MANY_STEPS` is retired with the step cap (C-0739 retired): `Emit` is the one return type, with no step cap. A step that always continues never terminates, a handler bug with no framework guard.

**14.50 Generation reads cardinality, sources, names and refusal codes from
the proto; the host config is strict.** Owner rulings, 2026-10-31 (the
overnight generator and app-generation rulings). Follows 14.31, 14.37 and
14.38.
- **Emits cardinality.** REVERSED by 14.75: there is no cardinality; every
  handling returns a list of events. As first ruled:
  `CommandOptions.emits_cardinality` (field 6, enum
  `EmitsCardinality`): `EMITS_CARDINALITY_ONE` (the default, and what
  unset means), `EMITS_CARDINALITY_OPTIONAL`, `EMITS_CARDINALITY_MANY`.
  ONE is one event of each emits type, a fixed tuple; OPTIONAL is that or
  nothing; MANY is any number of events of the emits types. It applies to
  commands and facts; with no emits only MANY is accepted. The generator
  types the handler's result from it, so a repeat that emits nothing, or
  a variable subset, needs no hand edit. table.proto marks RequestSeat,
  ConfirmSeat and ReleaseSeat OPTIONAL and DealRound, Hit, Stand and
  DoubleDown MANY.
- **A projector's sources are a list.** `ComponentOptions.input_domains`
  (field 8), PROJECTOR only: one projector, one handler, many source
  domains. Every (event) entry naming the projector sets a domain from the
  list; `input_domain` alone means a one-entry list; both together, a
  duplicate, a listed domain no entry names, or the field on another kind
  fails generation. A policy keeps exactly one source. The ledger lists
  `table` and `wallet`.
- **Names come from the proto.** `ComponentOptions.component_name` (field
  9) is the component's name in an application: the host config's
  `[[component]]`, the generated registration and hand-written code all
  take it from one public helper. Unset, it defaults by kind: an
  aggregate's domain; `pmg-` + a process manager's domain; `policy-` +
  input_domain + `-` + output_domain (unique, one policy per pair);
  `projector-` + the anchor message name in kebab case. `name` (field 4)
  stays the code base name. The blackjack policies and pmg-buy-in take the
  defaults; the ledger declares `projector-wallet-table-ledger`.
- **Rejection codes are a typed refusal.** A domain's codes are one refusal
  message with a nested `Reason` enum (`REASON_` + the code) and one
  optional field per argument, named in each refusing command's
  `refuses`; the ErrorInfo.reason on the wire is the value's name without
  the prefix. The generated diagnostic key is the generator's, from the
  refusal's full name and reason, its args the set fields, and a public
  helper reproduces it. table.proto declares `TableRefused` with its
  eighteen codes, named by every command but ConfirmSeat (which keeps
  `SeatNotConfirmable`) and ReleaseSeat (which never refuses).
- **A command may refuse several types.** `refuses` was always repeated;
  the generator lifts its one-refusal-per-command limit, and the handler
  returns any of them.
- **An outside event consumer is a reference.** An (event) entry naming a
  component outside the descriptor set being generated is skipped, not
  refused, so one domain's protos generate alone; `angzarr lint app`
  reports a component an application lists but does not have.
- **The host config is strict.** `kind` is required on every
  `[[component]]` (no `domain` default; existing configs add it); unknown
  keys and values are refused, with the key path in the error; every
  component is listed, in-process policies and projectors too, and the
  generated main registers what the config lists.
- Why: the generator wrote names, result types and refusals the examples
  then hand-edited (examples-rust's `HAND-EDIT` markers); each now comes
  from the proto, so hand-written and generated code agree.
- Open: TableRefused carries codes of two status classes (five are
  INVALID_ARGUMENT), while a typed refusal is a business rejection,
  FAILED_PRECONDITION (the refusals region of options.proto). Nothing in
  the markup carries a code's class yet; until a ruling, the client
  library reports FAILED_PRECONDITION and table.proto's comments record
  the intended class. (Settled by 14.52: a per-value status option.)
- Cost: configs without `kind`, or with keys the host does not know, stop
  loading; generators read three new options.

> **Amended by 14.84 (ruled 2026-11-02):** `COORDINATOR_REASON_STORE_CONFLICT` is retired with the race re-run cap of 0.

**14.51 A retryable failure carries a key, for when the retry fails.**
Owner rulings, 2026-10-31 (morning). Follows 14.37, 14.46 (cap 0), 14.48
and 14.49. In the owner's words: "retryables need to carry a spec key in
the event that the retry fails."
- **The rule.** Every failure a coordinator retries, or hands back for its
  caller to retry (14.37's bug, retryable class: UNAVAILABLE,
  DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED, UNIMPLEMENTED and every other
  status outside the other three classes), is answered under a reason key
  of its own. When the retries are spent, whoever gives up reports that
  key: the coordinator as the dead letter's reason (14.48, amended: as
  last answered), a caller that owns its retries as its final answer.
  Never a bare status. `reasons.proto`'s header and
  `command_handler.proto`'s status codes say so.
- **`COORDINATOR_REASON_STORE_CONFLICT`**: UNAVAILABLE, bug, retryable;
  args `expected` (the head the coordinator stamped) and `actual` (the
  stream's head). The answer for a stamped command or fact that loses a
  same-stream race at its write under a race re-run cap of 0 (14.46,
  amended): handed back at once, with no wait, never re-run, parked,
  dead-lettered or alerted; a policy step's position holds at its trigger.
  UNAVAILABLE (resend) because nothing was written and a resend, starting
  at deduplication, is safe; not ABORTED, which 14.37 keeps for "re-read
  and re-decide" answers a caller decides on, while here the coordinator
  re-reads for the caller on the resend. Never answered at a cap above 0
  (there, a re-run, then `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`), and
  never under STRICT (`COORDINATOR_REASON_EXPECTED_SEQUENCE_STALE`).
  C-0740 to C-0742 assert the status, key and args (step rule 18).
- **The audit.** Every retryable path the spec describes, and the key it
  carries:

  | Path | Status | Key | At the cap |
  |---|---|---|---|
  | a handler's retryable bug (C-0678) | the status it picks | `ROUTER_REASON_UNHANDLED_HANDLER_ERROR`, its key the `cause` | dead-lettered with it (14.48) |
  | a misrouted dispatch (a policy to an aggregate's process) | UNIMPLEMENTED | `ROUTER_REASON_NO_COMPONENT_OF_KIND` | dead-lettered with it |
  | a business process that cannot be reached | UNAVAILABLE | `COORDINATOR_REASON_HANDLER_UNAVAILABLE` (14.49) | dead-lettered with it (C-0738) |
  | a policy step answered ABORTED | ABORTED | the conflict's own key | dead-lettered with it (14.48) |
  | a lost race at cap 0 | UNAVAILABLE | **new** `COORDINATOR_REASON_STORE_CONFLICT` | never: the caller retries (C-0740 to C-0742) |
  | the event store fails to answer | UNAVAILABLE | **new** `COORDINATOR_REASON_STORE_UNAVAILABLE` (`cause`) | dead-lettered with it (C-0744) |
  | an upcaster sidecar down (14.39) | UNAVAILABLE | **new** `COORDINATOR_REASON_UPCASTER_UNAVAILABLE` (`domain`, `cause`) | never: queued work waits (C-0681) |
  | no descriptor held | UNAVAILABLE | **new** `COORDINATOR_REASON_COMPONENT_NOT_REGISTERED` (`domain`) | never: queued work waits (C-0562) |
  | a command sent to a standalone query server | UNIMPLEMENTED | **new** `COORDINATOR_REASON_COMMANDS_NOT_SERVED` (`domain`) | never: nothing is queued (C-0588) |
  | a claim-checked payload that cannot be retrieved | UNAVAILABLE | **new** `COORDINATOR_REASON_PAYLOAD_UNAVAILABLE` (`uri`, `cause`) | dead-lettered with it, `payload_retrieval_failed` (C-0447) |
  | a projector's retryable failure (C-0677) | the projector's | its own code (`ProjectorFailure.diagnostic`) | as the projector's failure |

  The race re-runs above a cap of 0 already end in
  `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED` (14.46). A coordinator that
  cannot reach its upcaster, or holds no descriptor, was answering a bare
  UNAVAILABLE, and a store's own failure and an unretrievable payload had
  no key at all: the dead letter at the cap had nothing to record.
- **Drafter's choices, confirmed by the owner (2026-10-31):**
  - The store's failure and the payload's are keyed by the coordinator,
    the store's or payload store's own code and args its `cause`
    (angzarr-ports' `StoreError::Unavailable` cause, `annals-store-sql-io`
    and the like), so the key is the same whatever the adapter.
  - The query server's misroute stays UNIMPLEMENTED, as before, keyed
    `COORDINATOR_REASON_COMMANDS_NOT_SERVED` rather than moved to a
    business status.
- The proto prose agrees: `reasons.proto`'s header and six value comments
  (and `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED`'s), `command_handler.proto`'s
  status codes, `types.proto`'s `ConflictResolution` region and the
  `rejection_details` mapping, `upcaster.proto`'s Failure,
  `component.proto`'s Registration and `query.proto`'s header. Scenarios
  C-0740 to C-0742, C-0681, C-0562, C-0588 and C-0447 assert the keys;
  `dead_letter_queue.feature` adds C-0744; `scripts/check_reason_keys.py`
  pins the six keys.
- Why: the ruling. A retry that fails leaves its giver-up holding only a
  status, which tells neither an operator nor a catalog what failed.
- Cost: every coordinator answers six more keys; a consumer that owns its
  retries (a race re-run cap of 0) reports the key it was handed.

> **Amended by 14.82 (ruled 2026-11-02):** the status is marked on the refusal MESSAGE (`refusal_status`, now a MessageOptions extension, 50104).

> **Amended by 14.111 (ruled 2026-11-16):** `RefusalStatus` also holds `REFUSAL_STATUS_ABORTED` (10), whose class is 14.37's immediate return.

> **Amended by 14.105 (ruled 2026-11-02):** a synchronous projector's failure (C-0677) is answered as `ANGZARR_REASON_SYNC_PROJECTION_FAILED` (UNAVAILABLE), its own key the cause, never a `ProjectorFailure` entry.

> **Amended by 14.164 (ruled 2026-12-15):** `ANGZARR_REASON_STORE_UNAVAILABLE` is the store's transient and unwritable failures only; a connection lost for good is `ANGZARR_REASON_STORE_LOST` (UNAVAILABLE, liveness) and a damaged store `ANGZARR_REASON_STORE_DAMAGED` (DATA_LOSS).

**14.52 A refusal code's status is marked on its Reason value.** Owner
ruling, 2026-10-31 (morning). Settles 14.50's Open point; follows 14.37.
- **The option.** `options.proto` adds
  `extend google.protobuf.EnumValueOptions { RefusalStatus refusal_status
  = 50108; }` and the enum `RefusalStatus`, holding the six business
  statuses of 14.37 and nothing else: `REFUSAL_STATUS_INVALID_ARGUMENT`
  (3), `_NOT_FOUND` (5), `_ALREADY_EXISTS` (6), `_PERMISSION_DENIED` (7),
  `_FAILED_PRECONDITION` (9), `_OUT_OF_RANGE` (11), and
  `REFUSAL_STATUS_UNSPECIFIED` (0), which means FAILED_PRECONDITION, the
  default. A typed refusal's code is refused under its value's status, its
  ErrorInfo.reason the value's name without the prefix (14.50); the
  generated refusal and the public helper a hand-written handler uses
  read the same option. Generation fails on the option anywhere but a
  non-zero value of the nested `Reason` of a message some command's
  `refuses` names (C-0746).
- **Why this shape.**
  - On `EnumValueOptions`, a scalar: the status is a property of one
    code, so it sits on that code's value, beside its comment; a
    command-level or message-level table would repeat every code's name
    and could drift from the enum.
  - A closed enum, not `google.rpc.Code`: only a business status may be
    marked, since a refusal reaches the issuing policy's OnRefused, which a
    bug (INTERNAL) or a retryable status (UNAVAILABLE, ABORTED) never may.
    With `google.rpc.Code` every generator would need a rule refusing the
    other eleven codes; here they cannot be written. It also keeps
    `google/rpc/code.proto` out of `options.proto`'s imports.
  - Numbered as `google.rpc.Code`: the status is the value's number, so
    a generator converts by a cast, with no table to keep in step.
  - A scalar, not an options message: one fact to carry; a message can
    replace it later only by a new extension number, which is acceptable
    for a speculative need.
- **The table.** table.proto marks its five INVALID_ARGUMENT codes, as
  examples-rust reported them before the generated table (`rejection.rs`'s
  `status()`, examples-rust ec88f59): `REASON_INVALID_TABLE_CONFIG`,
  `REASON_SEAT_OUT_OF_RANGE`, `REASON_BUY_IN_OUT_OF_RANGE`,
  `REASON_BET_OUT_OF_RANGE`, `REASON_BET_NOT_EVEN`; the other thirteen
  stay FAILED_PRECONDITION, unmarked.
- The proto prose agrees: `options.proto`'s new `refusal_status` region
  and its refusals region; table.proto's header and `TableRefused`.
  `component_options.feature` adds C-0745 and C-0746.
- Why: the ruling. A refusal message carried codes of two statuses with
  nothing in the markup to tell them apart, so the generated table
  reported every code FAILED_PRECONDITION.
- Cost: every generator reads one more option; a client library's typed
  refusal takes its status from the code rather than a constant.

**14.53 There is no wildcard projector domain.** Owner ruling,
2026-10-31 (architecture review, Q4). Retires the `"*"` domain that
C-0714 asserted (ported from angzarr-router's conformance features, 14.42).
- **The rule.** A projector lists every domain it reads, in
  `input_domains` or `input_domain` (14.50), or through its (event)
  entries. No domain name means "every domain", and a delivery from a
  domain the projector does not list folds nothing (C-0713).
- **Retired:** C-0714 (a projector declaring the `"*"` domain folds every
  domain). Its ID is not reused. The parity constant `WILDCARD_DOMAIN` is
  gone from C-0097's list of exported domain constants.
- The proto prose agrees: `options.proto`'s `input_domains` says every
  source is named. `projector_dispatch.feature`'s description records the
  retirement.
- Why: the ruling. angzarr-embedded refused a `"*"` projector at
  start-up while the handler-contract and client-python's router accepted
  it; the spec takes the explicit form rather than adding a wildcard to
  every router and host.
- Cost: a cross-domain projector names every domain it reads, and is
  edited when a domain is added. client-python drops `WILDCARD_DOMAIN` and
  the `"*"` path of `ProjectorDispatch` and `describe()`.

**14.54 `buf breaking` gates the spec.** Owner ruling, 2026-10-31
(architecture review, Q6). The trigger 6.6 (D6) and backlog GAP-3 named,
"the first production event any store keeps", has fired: taskloom has
kept its events in angzarr-embedded's SQLite store since 2026-10-31.
- **The gate.** `just proto-breaking` (buf.yaml's `WIRE_JSON` rules)
  compares the protos against their merge base with the spec draft (the
  justfile's `DRAFT_BRANCH`), so a branch answers only for what it
  changed. It runs in `just contracts`, the Contracts workflow, and the
  pre-push hook (`push-check`), for each pushed commit: refused on a
  protected branch (the default and the dated drafts), a warning on any
  other, the rule red tests follow.
- **From now on** a removed field, enum value or message reserves its
  number and name in the same change (6.6), and an incompatible change is
  a new message version plus an upcaster (14.39), never an edit in place.
  Stored data is no longer wiped across schema changes.
- Nothing is reserved by this entry: nothing was removed between the first
  stored event and the gate.
- Why: the ruling. Stored events must keep decoding; a wire break found
  at review is found too late.
- Cost: every proto change is held to compatibility; the gate needs the
  draft fetched, and docker, as proto-lint does. GAP-3 is closed.

> **Amended by 14.101 (ruled 2026-11-02):** the coordinator owns every descriptor check: `HOST_REASON_PROJECTOR_NO_INPUT_DOMAIN` is retired, and an empty projector source is `COORDINATOR_REASON_NO_INPUT_DOMAIN`, one rule with the policy's.

**14.55 A projector naming no source domain is refused.** Owner ruling,
2026-10-31. Follows 14.53 and 14.44.
- **The rule.** A projector whose descriptor names no input domain (its
  `inputs` empty; no `input_domains`, `input_domain` or (event) entry
  naming one) is refused at registration, before anything is served, and
  nothing is registered. With no wildcard domain (14.53) it would fold
  nothing.
- **`HOST_REASON_PROJECTOR_NO_INPUT_DOMAIN`**: INTERNAL, a refusal to
  start raised as the language's configuration error; args `component`.
  In `HostReason` because the component host refuses it where it
  registers the component, as it refuses
  `HOST_REASON_DESCRIPTOR_RULES_VERSION_MISMATCH` (14.44, amended). A
  client whose `describe()` builds the descriptor from the dispatch table
  refuses such a table there with the same key. angzarr-embedded's host,
  which refuses a child projector describing no input, answers it too.
- C-0747 in `parity/client/hosting.feature` asserts the key and arg;
  `scripts/check_reason_keys.py` pins it. The proto prose agrees:
  `reasons.proto`'s value comment and `options.proto`'s `input_domains`.
- Why: the ruling. angzarr-embedded refused such a projector at start-up
  under a local error with no key, while client-python's router folded
  every book for a table given no domains: a wildcard by omission.
- Cost: every client library's host and descriptor builder refuse one
  more case under one more key.

**14.56 A response of another program version is refused under a key.**
Owner ruling, 2026-10-31. Follows 14.37 and 14.51.
- **The rule.** `command_handler.proto` already has the coordinator
  refuse a CommandHandlerResponse whose `rules_version` differs from the
  version registered for its component, and persist nothing. The refusal
  now carries a key.
- **`COORDINATOR_REASON_RULES_VERSION_MISMATCH`**: INTERNAL, bug, fatal;
  args `component`, `registered` (the descriptor's `program_version`) and
  `reported` (the response's, an empty one included). A caller of Handle
  or HandleSync is answered it; an asynchronous or reaction delivery is
  dead-lettered with it as its reason (14.48) and alerted.
- C-0748 in `program_version.feature` asserts the status, key and args;
  C-0558 and C-0559 keep the refusal's consequences.
  `scripts/check_reason_keys.py` pins the key. The proto prose agrees:
  `reasons.proto`'s value comment and `command_handler.proto`'s Handle.
- Why: the ruling. The refusal was answered as a bare INTERNAL, which
  tells neither an operator nor a catalog what failed.
- Cost: every coordinator answers one more key; angzarr-embedded is
  re-keyed to it later.

**14.57 The protos are BSD-3-Clause; the rest of the spec stays AGPL.**
Owner ruling, 2026-10-31: "BSD wherever linked". User business logic must
never be bound by the AGPL: anything a user's process links is
BSD-3-Clause, and only what runs beside it, never linked, stays AGPL.
- **The protos.** Every client library and in-process host compiles
  `proto/` into the user's process, so `proto/io/angzarr/` is
  BSD-3-Clause, under `proto/LICENSE` (the text and holder of
  angzarr-embedded's). The vendored third-party protos keep their own
  licences: `proto/google/api/` (Google's, Apache-2.0) and
  `proto/sererr/v1/` (sererr's, BSD-3-Clause or MIT).
- **Everything else stays AGPL-3.0**: the features, the parity suite,
  the docs, the site and the scripts. The client libraries run the
  features as their tests and ship none of them in a library: client-java
  and client-csharp copy them into test resources only, and
  client-python's sdist includes only `angzarr-project/proto/`. One
  exception to check: client-rust's Cargo.toml sets no `include`, so a
  `cargo publish` would package the whole angzarr-project submodule,
  features included, as data in the crate.
- The README's licence section says so, one sentence each.
- Why: the ruling.
- Cost: two licences in one repository, split by directory.

**14.58 Linked code is dual licensed, Apache-2.0 OR BSD-3-Clause.** Owner
ruling, 2026-10-31. Amends 14.57.
- **The rule.** Everything 14.57's "BSD wherever linked" made BSD-3-Clause
  is `Apache-2.0 OR BSD-3-Clause`, at the user's option: here,
  `proto/io/angzarr/`, under `proto/LICENSE-APACHE` and
  `proto/LICENSE-BSD` (the BSD text 14.57 added, renamed). The vendored
  third-party protos keep their own licences, and everything else stays
  AGPL-3.0, as 14.57 has it.
- The README's licence section says so.
- Why: the ruling.
- Cost: two licence texts under `proto/`.

> **Amended by 14.112 (2026-11-20):** the whole repository is `Apache-2.0 OR BSD-3-Clause`; nothing stays AGPL.

> **Amended by 14.80 (ruled 2026-11-02):** there is no handshake line; readiness is grpc.health SERVING on the path the host chose.

**14.59 The child-process launch protocol is in the spec.** Admitted by
the owner, 2026-10-31, as architecture-fixes A1 (review S4: "orchestrate
those fixes"); the drafter's text follows angzarr-embedded wherever the
two copies disagreed, as the admission directs. Follows FUTURE.md's "gRPC
over a local socket".
- **The rule.** How a host launches a business process written in another
  language as a child, and how the two find each other, is normative in
  `docs/design/child-protocol.md`: the socket path the host chooses, in
  `ANGZARR_SOCKET`; the one stdout line `angzarr-handshake v1
  unix:<absolute path>`, its grammar, and how a reader classifies a line
  by its first word (not a handshake, skipped; a handshake; malformed,
  refused); stdout before and after it; readiness, the overall server
  SERVING on grpc.health.v1 before the line is written; shutdown on
  stdin's end of file or SIGTERM, the host's stdin, SIGTERM, SIGKILL
  steps; and who removes the socket file.
- **`HOST_REASON_HANDSHAKE_MALFORMED`**: INTERNAL, a refusal to start;
  args `line`, the line as read, its line ending removed. Answered by
  whatever reads a child's handshake: a host that launches children, and a
  client's handshake parser. It replaces angzarr-embedded's
  `angzarr-embedded-host-handshake-malformed` and client-python's bare
  `HANDSHAKE_MALFORMED`. `scripts/check_reason_keys.py` pins it.
- **`parity/client/child.feature`**, C-0749 to C-0756: run by every client
  that provides a child shim against it (the handshake-line outlines by
  any reader of the line).
- **Where the two copies disagreed, angzarr-embedded's behaviour is the
  norm:**
  - Lines before the handshake: embedded skips any line whose first word is
    not `angzarr-handshake`; client-python promised nothing would precede
    it. The norm: a child SHOULD write nothing first, MAY write such lines,
    and a host skips them. client-python's child, which writes nothing,
    conforms already.
  - Stdout after the handshake: embedded drains it onto its own stderr;
    client-python's child closes it. The norm: never protocol; the host
    drains it onto its stderr, and the child MAY write there or close it.
    Both conform.
  - A longer first word (`angzarr-handshaker ...`) and any line not
    starting `angzarr-handshake`, the empty line included: embedded says
    not a handshake, client-python's `parse_handshake` refused it as
    malformed. The norm is embedded's.
  - A CR LF line ending: embedded removes it; client-python's parser kept
    the CR in the path. The norm removes it.
- **Not ruled here:** a key for a handshake that never arrives, or a child
  whose stdout closes first (the host's own failures); the host watching
  every child's health after the handshake; a language-neutral
  conformance probe. These are S4's host-side half.
- Why: the contract every non-Rust client must implement lived only in
  angzarr-embedded's rustdoc and a hand copy in client-python, which
  already disagreed (review S4; layering F3, polyglot 1).
- Cost: a client providing a child shim runs one more feature, and
  angzarr-embedded's host is held to the text where it differs (its
  malformed key, and readiness it does not check yet).

**14.60 A framework key is its own code, its args and English are the
spec's.** Admitted by the owner, 2026-10-31, as architecture-fixes C2
(review K5 and layering F4: "spec keys as the codes"). Amends 14.37's
catalog rule and 14.44.
- **The rule.** A condition the spec keys (RouterReason, HostReason,
  CoordinatorReason) is answered under that key, verbatim, everywhere:
  on the wire, as before, and as every runtime's in-process diagnostic
  code, which no runtime renames to a code of its own. Crate-prefixed
  codes stay for conditions the spec does not key.
- **Args on the value.** Each live key's args are named by a custom
  option on its value, `(io.angzarr.v1.reason) = { args: [...] }`
  (`ReasonOptions`, extending `EnumValueOptions` at 50109, after
  `refusal_status`'s 50108), `{}` for a key with none, so a key whose
  args were never declared is told apart. The value comments no longer
  list args. A key whose answerers give different args
  (ROUTER_REASON_DUPLICATE_COMPONENT: the router's component and
  component_kind, the host's registered and refused) declares every
  name, and an answer gives none it does not declare. Each language
  generates its arg-name constants from the option; none types them by
  hand.
- **One catalog.** `proto/io/angzarr/v1/reasons.en-US.ftl` holds the
  English for every live key, one message each, naming only args every
  answer of its key gives and never its `cause` (a wrapped key renders
  as its own message). It is language-neutral data that every runtime
  embeds, so it sits under `proto/io/angzarr/`, beside reasons.proto,
  where 14.58 puts what a user's process links.
- **The gate.** `just check-reason-keys` refuses a live key without the
  option, an arg that is not snake_case or is declared twice, and a
  catalog with a key missing, a message for no live key, a message
  twice, or a variable its key does not declare.
- Why: one condition had two names (the key and a runtime's code) with
  translation tables between them, its arg names were prose re-typed in
  three places, and no catalog held a spec key (review K5, F4).
- Cost: buf-compatible (an option added, no field or value changed);
  every runtime's codes for spec conditions change to the keys, and
  its own catalog drops their messages.

**14.61 A policy and a projector read the event's whole context.** Admitted
by the owner, 2026-10-31, as architecture-fixes D3 (review polyglot 4:
"handlers get the full context", the owner's hard rule).
- **The rule.** A policy's handler and a projector's fold are given the
  event as delivered with all of its context: its book's cover, the page's
  sequence, and the page's whole `EventMeta`, its causation (the producing
  command's id), correlation, fact origin, program version and
  `recorded_at`, none withheld. A runtime may wrap them in a typed
  context, but every field is reachable from it, and the same fields are
  reachable in every language. A binding whose policy or projector API
  passes the event alone (or the event and its cover) offers the
  context-taking form as its default or only one.
- **`context.feature`**, C-0757 (a policy) and C-0758 (a projector): the
  handler reads back every field of the metadata its event was delivered
  with. Every router binds both.
- Why: an aggregate's handler got its whole command context, but a
  policy's and a projector's were curated in Rust (no causation, fact
  origin or program version) and defaulted away in Python (`(event, cover)`
  and `(projection, event)`), so one component ported between languages
  saw different facts.
- Cost: none on the wire; bindings whose default form dropped the context
  change their signature.

> **Amended by 14.80 (ruled 2026-11-02):** the three handshake keys are reserved; `HOST_REASON_CHILD_NOT_SERVING` covers a child not SERVING within the host's time limit.

**14.62 The host's failures with a child are spec keys; the socket path
is UTF-8.** Ruled by the owner, 2026-11-01: "seven host keys plus UTF-8".
Amends 14.59.
- **The keys.** The failures angzarr-embedded's host coded under codes of
  its own when a child breaks the launch protocol are HostReason keys,
  their args on the `(reason)` option and their English in
  `reasons.en-US.ftl` (14.60), named in `docs/design/child-protocol.md`,
  section 7:
  - `HOST_REASON_HANDSHAKE_TIMEOUT`, INTERNAL, args `timeout_ms`: no
    handshake within the host's time limit;
  - `HOST_REASON_HANDSHAKE_CLOSED`, INTERNAL, no args: the child's stdout
    ended first;
  - `HOST_REASON_CHILD_NOT_SERVING`, INTERNAL, args `component`, `status`:
    health other than SERVING once it had handshaken;
  - `HOST_REASON_CHILD_EXIT_STATUS`, INTERNAL, args `component`,
    `exit_code`: a nonzero exit on its stdin's end;
  - `HOST_REASON_CHILD_NOT_EXITED`, INTERNAL, args `component`, `ended`:
    no exit by itself within its grace;
  - `HOST_REASON_PROBE_INPUT`, INVALID_ARGUMENT, args `component`, `kind`:
    a conformance probe given an input its child does not handle.

  The arg names are embedded's, but for its `domain`, which is the
  component's name in the host's configuration: `component`, as every
  other HostReason key names it. They replace embedded's
  `angzarr-embedded-host-handshake-timeout`, `-handshake-closed`,
  `-not-serving`, `-exit-status`, `-not-exited` and `-probe-input`.
  `scripts/check_reason_keys.py` pins all six.
- **The socket path is UTF-8.** The handshake's ABNF holds the path to
  UTF-8 (RFC 3629), and `ANGZARR_SOCKET` with it: a host chooses a UTF-8
  path, and a child given one that is not writes no handshake and exits
  with a status other than 0.
- **A path that is not UTF-8 is `HOST_REASON_HANDSHAKE_MALFORMED`**, not a
  key of its own; the seventh code, embedded's
  `angzarr-embedded-host-handshake-path-not-utf8`, is retired with no
  successor. Why: the ruling makes such a line a malformed handshake, and
  section 2's rule 3 already keys every line that starts
  `angzarr-handshake` and does not match the grammar, so a reader
  classifies by the grammar alone, with no check after it; a reader that
  holds lines as text (client-python's `parse_handshake`) has no second
  condition to tell apart; and `line` already holds the path, so nothing
  a path key's arg would carry is lost. A line that is not UTF-8 is given
  as `line` with each byte outside printable ASCII, and each backslash,
  written `\xhh`.
- **`parity/client/child.feature`**, C-0759 to C-0762: a UTF-8 path of any
  characters is named; one that is not UTF-8 is malformed, given back
  escaped; a line that is not UTF-8 and does not start
  `angzarr-handshake` is not a handshake; a child given a socket path that
  is not UTF-8 fails to start.
- Why: the ruling. The host's own failures were the one part of the
  launch protocol's refusals no other host could answer alike (14.59's
  "not ruled here"), and a path's encoding was left to each reader.
- Cost: buf-compatible (six values added); embedded's codes for these
  conditions change to the keys, and a child shim that wrote any path it
  was given checks it is UTF-8.

**14.63 A host checks every child's health and restarts an unhealthy
one.** Ruled by the owner, 2026-11-01: "supervision". Fills in 14.59's
"not ruled here" on what a host does with a child's health after its
handshake.
- **The rule.** `docs/design/child-protocol.md`, section 8: every check
  interval a host sends each child a grpc.health.v1 `Check` for the
  overall server, with a deadline, which finds a child wedged with its
  watch still SERVING. A child is unhealthy while its health is seen other
  than SERVING (a check answered otherwise, failed or past its deadline, or
  its watch reporting otherwise), and sent no new call meanwhile; one
  unhealthy for its whole grace is restarted, judged when its health is
  next seen; past the host's restart limit it stays down, every call to it
  failing retryably (`COORDINATOR_REASON_HANDLER_UNAVAILABLE`), as a call
  to a child that is not running does.
- **In flight.** A call in flight on a child the host stops fails
  retryably, and the host never sends it again: a restart neither loses
  nor duplicates a command; its caller decides whether to retry.
- **Configuration** is the host's: angzarr-embedded's `angzarr.yaml`
  gains `supervision.health_check_interval_ms`,
  `health_check_deadline_ms`, `unhealthy_grace_ms` and
  `unhealthy_restart_limit`, each with a default, at the config's
  `schema_version` 2. A child that exits by itself is restarted as the
  host chooses, outside the limit.
- **`parity/host/supervision.feature`**, C-0763 to C-0768: the first
  host-tier scenarios, run by every host with its clock in the test's
  hands; no client binds them.
- Why: the ruling. A watch alone misses a child that is wedged but whose
  health service still answers, and a host that only withdrew an
  unhealthy child's calls left it down for good.
- Cost: none on the wire; a host keeps a timer per child, and a child's
  health service answers a `Check` every interval.

> **Amended by 14.164 (ruled 2026-12-15):** a host supervises a child by its named statuses, never `""`: it watches `angzarr-liveness` and `angzarr-readiness`, keeping the periodic Check of liveness as the wedge probe; readiness failed withdraws calls and never restarts; liveness failed for the grace restarts, after a failure threshold of consecutive failures and with an exponential restart backoff; liveness is ignored during a stop the host started; NOT_FOUND or UNIMPLEMENTED is a misconfiguration.

**14.64 The protos are four packages: core, the component contract, and a
package per transport.** Ruled by the owner, 2026-11-01: "split the angzarr
protos into four packages". Restores 1.12, and amends 14.60's one catalog.
- **The packages, and their direction.** `transport.distributed ->
  component -> core` and `transport.embedded -> component -> core`; the
  transports never import each other, and core imports nothing of angzarr's
  other packages and no sererr. A file imports only what it uses, so the
  direction is carried by the crates (each transport's crate depends on the
  component crate) where a transport's file names nothing of component.
  - **Core, `io.angzarr.v1`** (keeps its name): messages only, what a
    Rust-only embedded application with no gRPC needs. Its crate,
    angzarr-proto, is again a prost-only wasm32 leaf with no `grpc` feature
    (1.12).
  - **The component contract, `io.angzarr.component.v1`**: the handler-side
    services only, nothing tied to how they are reached. angzarr-embedded's
    host imports it for its non-Rust children; the distributed layer
    imports it to call remote handlers.
  - **`io.angzarr.transport.embedded.v1`**: the local-process transport,
    the child launch protocol's constants and its keys.
  - **`io.angzarr.transport.distributed.v1`**: the distributed transport,
    its services and their messages, its envelopes and its keys.
- **The cut.** Every message, enum and service, and its package:

  | Item | Package |
  |---|---|
  | `UUID`, `Cover`, `ConflictResolution`, `StateOptions`, `EventPage`, `EventRef`, `FactOrigin`, `Diagnostic`, `CommandRefused`, `RefusalResponse`, `EventMeta`, `Snapshot`, `EventBook`, `Projection`, `Handling`, `CommandPage`, `Command`, `Fact`, `CommandBook`, `Outcome` (stripped), `DeliveryOutcome`, `ContextualCommand`, `SequenceMismatchDetails`, `CommandRefusedDetails`, `ProcessingFailedDetails` (stripped), `AngzarrDeadLetter` (stripped), `Target`, `ComponentKind`, `ComponentDescriptor`, `StateDescriptor` (types.proto) | core |
  | `CommandHandlerResponse`, `ConflictReport` (command_handler.proto; the router and the kernel use them in process) | core |
  | `PolicyResponse`, `PolicyReaction`, `Refusal`, `OnRefusedResponse` (policy.proto; the router uses them in process) | core |
  | `UpcastRequest`, `UpcastResponse` (upcaster.proto; the kernel upcasts in process) | core |
  | `EditionSummary` (meta.proto; angzarr-ports' `list_editions`) | core |
  | `meta.EditionCreated`, `meta.EditionDeleted` (meta/events.proto) | core (`io.angzarr.v1.meta`) |
  | `ComponentOptions`, `CommandOptions`, `EmitsCardinality`, `EventConsumer`, `ConflictUnit`, `RefusalStatus` and the options (options.proto) | core |
  | `ReasonOptions`, `RouterReason`, `HostReason`, `CoordinatorReason` (reasons.proto) | core |
  | `CommandHandlerService`, `PolicyService`, `ProjectorService`, `UpcasterService`, `ComponentService` | component |
  | `DescribeRequest` (no runtime uses it in process) | component |
  | `ChildProtocol` and its `(child_protocol)` file option (child_protocol.proto) | transport.embedded |
  | `HostReason` (the child's keys; reasons.proto) | transport.embedded |
  | `CommandHandlerCoordinatorService` (DECISION, ASYNC and SIMPLE), `CommandResponse`, `SyncOutcome`, `ProjectorFailure` (command_handler.proto) | transport.distributed |
  | `PolicyCoordinatorService` (policy.proto), `ProjectorCoordinatorService` (projector.proto) | transport.distributed |
  | `EventQueryService`, `Query`, `CorrelationQuery`, `TemporalQuery`, `SequenceRange`, `SequenceSet` (query.proto) | transport.distributed |
  | `EventStreamService`, `EventStreamFilter` (stream.proto) | transport.distributed |
  | `EditionAdminService`, `ForkStreamRequest`, `ListEditionsRequest`, `ListEditionsResponse`, `DeleteEditionRequest` (meta.proto) | transport.distributed |
  | `DlqAdminService` and every message and enum of dlq_admin.proto, folded in from `io.angzarr.status.v1` | transport.distributed |
  | `CloudEvent`, `CloudEventsResponse` (cloudevents.proto) | transport.distributed |
  | `BusEnvelope`, `ClaimCheck`, `PayloadStorageType`, `PayloadReference` (bus.proto) | transport.distributed |
  | `DeadLetterEnvelope`, `PayloadRetrievalFailedDetails` (dead_letter.proto) | transport.distributed |
  | `CoordinatorReason` (the distribution-only keys; reasons.proto) | transport.distributed |

  A file whose every item moved went with them: `component.proto`,
  `projector.proto`, `query.proto`, `stream.proto`, `cloudevents.proto` and
  `status/v1/dlq_admin.proto`. A file that keeps core messages keeps the
  prose every runtime follows (the command modes, the pipeline and the
  status codes in `command_handler.proto`; policies, refusals and the outbox
  in `policy.proto`; the upcaster's rules in `upcaster.proto`; editions in
  `meta.proto`), and its services moved beside the files that cite it.
- **Strip and wrap.** A distribution-only field leaves core, its number and
  name reserved, and the transport's envelope wraps the core message; no
  field is added back to core.
  - `Outcome.projections` (2) and `projector_failures` (3) move to
    `SyncOutcome`, which wraps `Outcome`; `CommandResponse.outcome` is a
    `SyncOutcome`.
  - `ProcessingFailedDetails.stack_trace` (4) moves to
    `DeadLetterEnvelope.stack_trace`, `AngzarrDeadLetter.metadata` (8) to
    `DeadLetterEnvelope.metadata`, and the `payload_retrieval_failed` arm
    (14) to `DeadLetterEnvelope.payload_retrieval_failed`; a dead letter
    for an unretrievable payload carries `processing_failed`, as every
    other retryable failure at its cap does (C-0447 says so).
  - `PayloadReference` and `PayloadStorageType` ride the new `BusEnvelope`
    and its `ClaimCheck`s (the protos had no bus envelope before).
  - Kept in core, though their comments read as transport: `Cover.edition`
    (editions are the system layer's, in every runtime),
    `CommandPage.causation_id` (the kernel's checks read it),
    `ContextualCommand.conflict_nonce` and `recorded_at` (stamped by
    whichever runtime handles the command). Their comments now say so.
- **A key lives in the package whose code raises it.** A moved key keeps
  its string: each transport's enum keeps core's name and prefix
  (`io.angzarr.transport.embedded.v1.HostReason`,
  `io.angzarr.transport.distributed.v1.CoordinatorReason`), and core's
  enum reserves the moved names and numbers. A key's string stays unique
  across every package, since it is what travels.
  - **To transport.embedded:** `HOST_REASON_HANDSHAKE_MALFORMED`,
    `_HANDSHAKE_TIMEOUT`, `_HANDSHAKE_CLOSED`, `_CHILD_NOT_SERVING`,
    `_CHILD_EXIT_STATUS`, `_CHILD_NOT_EXITED`, `_PROBE_INPUT`
    (angzarr-embedded's host, and a client's handshake parser).
  - **To transport.distributed:** `COORDINATOR_REASON_COMPONENT_NOT_REGISTERED`
    (registration by a coordinator's Describe pull),
    `_COMMANDS_NOT_SERVED` (a standalone query server) and
    `_PAYLOAD_UNAVAILABLE` (the claim check): no runtime but a distributed
    coordinator raises them. None was renamed.
  - **Stay in core:** every `RouterReason` key; `HostReason`'s
    `UPCASTER_WITH_COMPONENT`, `NO_COMPONENTS_REGISTERED`,
    `DESCRIPTOR_RULES_VERSION_MISMATCH` and `PROJECTOR_NO_INPUT_DOMAIN`
    (configuration and composition, which a Rust-only application can hit);
    and every other `CoordinatorReason` key, the kernel's as much as
    core's coordinator's, `EDITION_REMOVAL_FAILED` among them (the system
    layer removes an edition's rows in every runtime).
- **One catalog per package.** Each `reasons.proto` has its
  `reasons.en-US.ftl` beside it, holding exactly its keys, so a runtime
  embeds the English of the packages it links and no more (a Rust-only
  application carries no transport's text), and each crate exports its own
  `REASONS_EN_US`. `just check-reason-keys` holds each file and its
  catalog to 14.44's and 14.60's rules, every moved key reserved in core and
  live in its transport; `just check-reason-names` reads all three files.
- **Declared constants are a file option.** proto3 has no constants, an
  enum value holds no string, and the spec declared none before, so the
  child protocol's constants (`angzarr-handshake`, `v1`, `unix:`,
  `ANGZARR_SOCKET`, the 107-byte path limit) are a `ChildProtocol` message
  set as `child_protocol.proto`'s `(child_protocol)` option (FileOptions
  50110): the idiom the spec already uses for data a generator reads off the
  descriptor ((component), (state), (reason)).
- **The DLQ admin is folded in** (`io.angzarr.status.v1` becomes
  `io.angzarr.transport.distributed.v1`, its file moved whole, every
  message and number unchanged): only a distributed deployment keeps an
  admin store of dead letters, and a fifth package for one service would sit
  outside the four the ruling names. `StoredDeadLetter.payload` holds a
  `DeadLetterEnvelope`.
- **The crates** (angzarr-core, beside angzarr-proto, each `Apache-2.0 OR
  BSD-3-Clause`): `angzarr-proto` (core, prost only, wasm32),
  `angzarr-proto-component` (the services' tonic stubs, always: they are
  the crate's whole reason to exist), `angzarr-proto-transport-embedded`
  (the constants and its keys, prost only) and
  `angzarr-proto-transport-distributed` (its messages and the services'
  tonic stubs).
- Why: the ruling. A Rust-only application linked tonic's codegen, sererr
  and the coordinator's services through one package, and a key or a field
  only a distributed coordinator raises or sets read as every runtime's.
- Cost: buf-compatible for core (every removed field and value reserved);
  every moved service's gRPC method path changes
  (`/io.angzarr.v1.CommandHandlerService/Handle` becomes
  `/io.angzarr.component.v1.CommandHandlerService/Handle`), so a host and
  its children move in lockstep; the moved messages' full names and type
  URLs change; `CommandResponse.outcome` is a `SyncOutcome`. No stored data
  changes meaning: core keeps its name, and no runtime ever set a stripped
  field.

> **Amended by 14.104 (ruled 2026-11-02):** each package's keys are one enum, prefixed by its layer: core's `AngzarrReason`, the embedded transport's `EmbeddedReason`, the distributed transport's `DistributedReason`. A moved key's string is now its layer's.

> **Amended by 14.105 (ruled 2026-11-02):** `CommandResponse`, `SyncOutcome` and core's `Outcome` are deleted: Handle and Deliver answer `CommandResult { events; delivery }`, HandleSync `CommandSyncResult { events; delivery; projections }`, in the distributed transport; `DeliveryOutcome` stays in core.

**14.65 A key declares its status, a key of one stream names it, and the
keys a runtime lacked are added.** Ruled by the owner, 2026-11-01, on the 2026-10-31 run's
decisions 11 ("add `stream` to the coordinator keys that concern a single
stream"), 27 ("declare it on the option"), 26 (C-0590: "add a key and
refuse the answer as a handler bug"; C-0633: "add `EDITION_NOT_FORKED` and
check it before the handler runs") and 21 ("unify on the spec keys").
Amends 14.60.
- **The status is on the option.** `ReasonOptions.status`, a
  `ReasonStatus` (core's reasons.proto), set on every live key of every
  package's reasons.proto; a value's number is its `google.rpc.Code`
  number, and `REASON_STATUS_READINESS` (100, no code) marks a readiness
  refusal, which never travels as a status. The key's comment keeps only
  what the status alone cannot say (a retryable bug's picked status,
  C-0678). `just check-reason-keys` refuses a live key with no status.
  Each language's generated tables carry it beside the args (Rust's
  `status()` on each key enum, Python's `reason_args.STATUS`), and a
  runtime raises a spec key under its generated status, never one typed by
  hand.
- **`stream`.** A coordinator key that concerns one stream declares a
  `stream` arg, the stream's text: its domain, `/`, its root as canonical
  lowercase UUID text, then `@` and its edition when it is in one
  (reasons.proto's header). They are `CONFLICT_UNRESOLVED`,
  `CONFLICT_OVERLAP`, `PM_NO_INSTANCE`, `EXPECTED_SEQUENCE_STALE`,
  `RETRY_CAP_EXHAUSTED`, `EXPECTED_SEQUENCE_AHEAD`,
  `EDITION_REMOVAL_FAILED`, `HANDLER_UNAVAILABLE`, `STORE_CONFLICT`,
  `RULES_VERSION_MISMATCH` and the two keys below, each `stream` first; the
  catalog names it. A key about a reaction command (`POLICY_COMMAND_*`), a
  refusal fact, a component's readiness or a store or sidecar as a whole
  concerns no one stream and names none. Adding an arg breaks nothing on
  the wire.
- **`COORDINATOR_REASON_EVENTS_NOT_ITS_STREAM`** (38; INTERNAL; `stream`,
  `event_stream`). A domain's or process manager's answer whose events book
  names another stream (another edition included) is refused before any
  write and dead-lettered as a handler bug (C-0590).
- **`COORDINATOR_REASON_EDITION_NOT_FORKED`** (39; FAILED_PRECONDITION;
  `stream`, `edition`). An outside input to a stream not forked in its
  edition is refused when it is loaded, before business code runs, by the
  store's Editions capability (C-0633, C-0654), where the scenarios named
  an unprefixed key reasons.proto did not hold.
- **One misconfiguration validator, on the spec's keys** (the 2026-10-31
  run's decision 21: "unify on the spec keys"). A runtime holds every
  component it registers, in process or a child's descriptor alike, to one
  set of rules, each refusal under a spec key: the descriptor rules'
  `COORDINATOR_REASON_*` readiness keys, `ROUTER_REASON_DUPLICATE_COMPONENT`
  for a name registered twice, and `HOST_REASON_PROJECTOR_NO_INPUT_DOMAIN`.
  The gaps it found are keys: `HOST_REASON_UPCASTER_UNKNOWN_DOMAIN` (12;
  `domain`), `HOST_REASON_UPCASTER_OTHER_DOMAIN` (13; `domain`,
  `upcaster`), `HOST_REASON_RESOLUTION_UNSUPPORTED` (14; `component`,
  `resolution`, `command_type`), `HOST_REASON_REMOTE_SOURCE` (15;
  `component`, `domain`), `HOST_REASON_STATE_TYPE_MISMATCH` (16;
  `component`, `type_url`, `state_type_url`), each INTERNAL, a refusal to
  start; and
  `COORDINATOR_REASON_STATE_RESOLUTIONS_INVALID` (40; `component`;
  readiness), a state listing a value that is no resolution or lacking the
  implicit base.
- Why: the rulings. An operator lost the stream a kernel error named once
  its code became the spec's key (14.60), a status lived only in prose,
  and two scenarios named behaviour no key carried.
- Cost: a new arg on ten keys (none removed); every runtime's raised
  statuses now come from the generated table.

> **Amended by 14.104 (ruled 2026-11-02):** a key's status is `google.rpc.Code` itself (vendored `google/rpc/code.proto`); `ReasonStatus` is deleted. `RefusalStatus` stays, the business-only subset for refusals.

> **Amended by 14.157 (ruled 2026-12-12):** the validator's reach is every misconfiguration, and only that: something wrong in what a host or its configuration declares, found before what it declares serves, refused under a spec key by every runtime, and by `angzarr lint app` for the same condition before the build. A start that fails for the machine around the host (a configuration file it cannot read, a launch program not found, a socket directory not private to its owner, a store whose migrations are pending or newer than the build) is no misconfiguration, and keeps its implementation's code.

> **Amended by 14.186 (the owner's rulings, 2026-12-22):** `ANGZARR_REASON_REMOTE_SOURCE` (key 16) no longer refuses every handler of a remote source: a policy, a projector or a reactor whose host gives its hub the other coordinator's stream is served. A process manager stays refused.

**14.66 The E2 divergences, settled.** Ruled by the owner, 2026-11-01, on
the 2026-10-31 run's decision 26, group by group. Amends 14.32 (the main
timeline's spellings), 14.40 (snapshot selection) and 14.42 (COMMUTATIVE's
delivery).
- **The head-of-stream shortcut is normative (C-0149).** A COMMUTATIVE
  command at the head has no window and nothing to compare: it is
  delivered as STRICT (`Handling.conflict_resolution` STRICT, no nonce)
  and handled as STRICT handles it (types.proto, ConflictResolution and
  `ContextualCommand.conflict_nonce`). The runtimes already did.
- **The main timeline is unset only (C-0409).** An empty edition is
  malformed, and `"angzarr"` names an edition like any other, as
  types.proto's `Cover.edition` says; the scenario that read `""`,
  `"angzarr"` and unset as one timeline is rewritten to the rule.
- **No edition override (C-0140).** policy.proto's PolicyResponse holds: a
  policy's command into any other edition than its trigger's is refused
  `COORDINATOR_REASON_POLICY_COMMAND_OUTSIDE_EDITION`, a policy bug; the
  scenario that had the coordinator override it is rewritten to the rule.
- **No snapshot patterns (C-0527 to C-0530 retired).** A snapshot passes
  the default rule (types.proto, the snapshot region) or is not offered; no
  domain configures accept or reject patterns, and no pattern is refused
  at load, since none is read. The scenario IDs stay reserved.
- **Kept as the spec says**, the runtimes moving to it: a policy command to
  a domain no coordinator can route dead-letters its triggering event, not
  the command (C-0736); a fact whose handler fails is parked and answered
  OK, PARKED (C-0599); a failing policy handler is retried under the retry
  policy before it is dead-lettered (C-0444); a translating refusal
  callback that fails is dead-lettered (C-0619); a dead letter's
  `occurred_at` is the runtime's clock, the source of `recorded_at`, in
  UTC. The codegen tier's five errors are refused and its warnings are
  `lint app`'s (C-0582, C-0604 to C-0606, C-0626; C-0514 to C-0517,
  C-0611).
- Why: the rulings. Each scenario and its runtime now say one thing.
- Cost: a domain that configured snapshot patterns (none does) loses them;
  nothing on the wire changes.

**14.67 A component's restart count clears after a healthy window.**
Ruled by the owner, 2026-11-01, on the 2026-10-31 run's decision 24:
"reset after a healthy window". Amends 14.63.
- **The rule** (`docs/design/child-protocol.md`, section 8): a host counts
  a component's restarts for its child's health against its restart limit
  until the child has been healthy for the whole reset window, unbroken;
  then the count clears. A child seen unhealthy within the window starts
  it over.
- **Configuration** is the host's: angzarr-embedded's `angzarr.yaml` gains
  `supervision.unhealthy_reset_ms` (default 600000, 10 minutes) at the
  config's `schema_version` 3; a version-2, version-1 or unstamped file
  reads with the default.
- **`parity/host/supervision.feature`**, C-0769 and C-0770.
- Why: the ruling. A long-running host otherwise gave up, in time, on a
  child that wedges only now and then.
- Cost: none on the wire.

**14.68 A projector's and a saga's driver keeps the record of what it
processed; a purge never touches it.** Ruled by the owner, 2026-11-01, on
the 2026-10-31 run's decision 20: "a stored capability on the projector
coordinators (distributed) or in embedded's driving machinery. Embedded's
may be in memory only, but the same capability must exist. Purge doesn't
own the projector's record", clarified "projectors and sagas do get to
track state of what they've processed". Amends 14.43 (a purge removed the
positions on its stream).
- **The record.** A projector's driver, and a policy's (a saga's: a
  process manager is composed of policies, 14.31), keeps every stream its
  handler has seen and where it is on each, its next sequence. It is one
  capability, angzarr-ports' `Processed` (the record read, and a stream
  forgotten), whatever keeps it: a distributed coordinator stores it
  durably, angzarr-embedded's catch-up may hold it in memory or in the
  store. Positions are written as ever, in a write.
- **A purge never touches it.** A purge removes a stream, its snapshot, its
  command ids and the dead letters about it; the positions on it stay.
- **A stream gone.** A driver compares its record with the store's
  listing of streams (`ListStreams`); a stream it holds that the store no
  longer lists is gone. It hands its handler the stream's gone book (its
  cover, no page, `next_sequence` 0: what a projector already took as
  gone), then forgets the stream. A purge made while no driver ran is found
  so at the next one, which the positions a purge removed could not tell.
- **A stream purged and written again** before a driver runs is still
  listed. A driver holding a position past its head hands it from its
  start; one written again to at least the old position (the purge's known
  ABA limit, 14.43) is not told apart by a stored record.
- **`features/coordinator-contract/processed_state.feature`**, C-0771 to
  C-0774.
- Why: the ruling. A purge made while no catch-up ran was undetectable,
  since the purge deleted the very position that said the stream existed.
- Cost: the positions of a purged stream stay until its driver forgets it;
  a store's `ListPositions` becomes `Processed`.

> **Amended (owner ruling 2026-11-25): a purge keeps the stream and appends a tombstone.** "A stream gone" and "the gone book" above are superseded. A purge deletes a stream's events (an edition stream's own events, never its fork), its snapshot, command ids and dead letters, and appends ONE tombstone event (angzarr-ports' `StreamClosed`, an ordinary event) at the stream's next sequence: sequence numbers never restart, a later write continues after it, and the stream stays listed; a stream whose last event is a tombstone is destroyed. A stream is dense from 0 or from its latest tombstone. Readers receive the tombstone as an ordinary event: a projector is handed it (no gone book), an aggregate's state is the default again after it, a policy is not called for it. A repeat purge deletes the events after the last tombstone and appends a new one only if it deleted any; old tombstones stay. The record (the positions) is never forgotten for a purge: sequences do not restart, so it stays true. Editions: a purge of an edition stream tombstones the edition at its next sequence and keeps its fork; a reader of it reads main's events below the fork, the fork and the tombstone, and a fold restarts from the default state there. `features/coordinator-contract/processed_state.feature`: C-0772 and C-0773 rewritten; C-0880 to C-0882 added.

> **Amended (owner ruling 2026-12-11): the tombstone is the spec's message.** The tombstone a purge appends is `io.angzarr.v1.StreamClosed` (`proto/io/angzarr/v1/types.proto`, region `tombstone`), no longer angzarr-ports' own `angzarr.ports.v1.StreamClosed`, so a store holding one exports like any other row and crosses a proto generation by JSONL (14.130, A17).

> **Amended by 14.174 (the owner's ruling, 2026-12-18): every handler is handed the tombstone.** "A policy is not called for it" above is superseded: every event handler (a projector, a policy, a process manager, a reactor) is handed the tombstone at its sequence through the one delivery path, as a meta-event on the list every handler always receives. Business code decides what a deleted stream means; a handler whose code names no tombstone arm has the generator's, which answers nothing. A purge deletes the stream's command ids with its events (as above), so deduplication lasts as long as the stream's history. `processed_state.feature`: C-0773 rewritten. The tombstone is on the meta-event list (`event-receivers.md` §2.2), beside the types a handler names; nothing else is handed unnamed.

> **Amended by 14.174 (the owner's rulings, 2026-12-18): a purge wipes its stream and spends its root.** The 2026-11-25 amendment's "keeps the stream", "a later write continues after it", "a repeat purge … old tombstones stay", "the record is never forgotten for a purge" and its editions sentence are superseded. A purge appends its `StreamClosed` and propagates it to every handler; once propagated, it wipes the stream: every event, the purge event and earlier tombstones, snapshots and the state cache, command ids, dead letters about its events, outbox entries its events caused, and every handler's position on it. One `StreamClosed` is left at sequence 0, the stream's only record, terminal, never handed as a trigger of its own; it keeps the purge event's EventMeta and records its EventRef (`StreamClosed.purge_event`), the start of the cause-linked chain that answers what the purge reached. The root is the stream's incarnation: it is spent, every input to it refused FAILED_PRECONDITION `ANGZARR_REASON_STREAM_PURGED` before its expected sequence is judged, and a new life is a new root. In a named edition the wipe takes the edition's stream, its fork included, and leaves the residual in that edition; main's stream is untouched. Distributed, it wipes once the next hop in the chain has durably accepted the purge event (the owner's ruling, a hop-by-hop handoff), what that leaves a handler not yet past it OPEN until the distributed runtime resumes; angzarr-embedded wipes only once every event handler has confirmed the purge event, a parked or halted one included (a divergence, `bus-interface.md` §12 item 9). `bus-interface.md` §7; `processed_state.feature` rewritten to it.

> **Amended by 14.91 (ruled 2026-11-02):** "what its destination declares" is the destination's `(command)` or `(fact)` option; the policy's output and a ReactionDelivery carry `oneof body { command; fact }`, not a payload and a flag.

> **Amended by 14.172 (ruled 2026-12-20):** a projector declaring `keeps_position` keeps its record itself, in its own database, in the transaction that writes its view; its driver keeps none and asks it (`ProjectorService.Positions`).

> **Amended by 14.191 (the owner's rulings, 2026-12-22):** the purge is one write and waits for nothing; a handler not yet past the purge event is handed it later, from the tombstone.

**14.69 A policy emits what its destination declares.** Ruled by the
owner, 2026-11-01, on the 2026-10-31 run's decision 28, as re-ruled ("a
policy emits what the destination declares. Facts: the destination's
declared fact types are emitted as facts, with no refusal path. Commands:
command types stay refusable, and a refused command returns as a fact to
the policy's source stream"), and on the design's questions
(`policy-facts.plan.md`, section 7). Amends 14.31 (the one exception to
"a policy never delivers a fact"), 14.32 (the arrival rule), 14.33's
translation into commands and 14.42 (a policy's output checks); decision
26's C-0139 rewrite is this one's.
- **The arm.** For a type its destination declares a fact
  (`CommandOptions.fact`), a policy emits a Fact, which is recorded and
  never refused; for a command type, a Command, refusable as ever, its
  refusal path unchanged. The policy's generated code reads the
  declaration; business code never picks the arm. One reaction
  (`PolicyReaction`) holds both, in the order returned.
- **Identity** (ruling 1: "the same id as a reaction command
  (policy_command_id), with external_id as its canonical text and the
  trigger's causation. Commands and facts share one index space"). A
  type turned from command to fact keeps its id, so a re-run across the
  change is answered DUPLICATE. The coordinator stamps the fact's
  `fact_origin`; business code that sets one on either arm is a policy
  bug, `COORDINATOR_REASON_POLICY_COMMAND_FACT_ORIGIN` (reworded).
  `COORDINATOR_REASON_POLICY_COMMAND_IS_FACT` (26) is retired, its name
  and number reserved.
- **The arm unchecked at the source** (ruling 2: "a mismatched arm is
  refused by the destination's router as a bug and dead-lettered. No
  descriptor change"): `ROUTER_REASON_NO_FACT_HANDLER` or
  `ROUTER_REASON_UNKNOWN_COMMAND_TYPE`, at the destination.
- **Two kinds of causation-bearing fact** (ruling 3: "told apart by
  payload, with no marker. The exact-stream check applies only to
  CommandRefused"). A Fact with a `causation_id` is a policy's output,
  accepted only from the runtime that delivers it, its `command_id` taken
  as stamped; the receiver holds a `CommandRefused` to its trigger's exact
  stream, and a translated refusal fact's address stays its issuing
  coordinator's (14.42).
- **Delivery.** A policy's fact whose handler fails is dead-lettered and
  alerted at its destination and answered OK, PARKED, which completes the
  policy's step (C-0599's rule). A policy's fact in edition X forks the
  stream it reaches on arrival, as its command does (14.32, "a policy's
  command or fact"). C-0139: a policy's facts and commands keep the source
  edition; a policy still emits no event.
- **A same-domain policy** (ruling 8: "allowed, as long as a policy never
  addresses its trigger's exact stream"): a policy may address its own
  domain at another root (C-0780).
- **A fact for a process manager with no instance** (ruling 10: "a fact for
  a missing PM instance (non-starting) is DEAD-LETTERED, like a command.
  This amends C-0593's silent skip"): dead-lettered with
  `COORDINATOR_REASON_PM_NO_INSTANCE` and alerted, recording nothing;
  never refused, so its sender is answered OK, PARKED.
- **Scenarios.** `features/coordinator-contract/policy_facts.feature`,
  C-0775 to C-0780; C-0781 (`edition_forks.feature`); C-0782 and C-0610
  rewritten (`fact_flow.feature`); C-0139 rewritten; C-0593 rewritten;
  C-0734's Fact row now the fact-origin key; C-0783 (handler-contract
  `handling.feature`, the router passing a reaction's facts through).
  C-0184, C-0188, C-0189 and C-0493 stay retired.
- Why: the rulings. A process manager is composed of policies (14.31): a
  step whose destination cannot refuse it (a reply recorded, an undo) is
  a fact, so it needs no refusal path and compensation cannot loop.
- Cost: no wire change. A fact type's validation moves into its fact
  handler, which flags with an event; a non-starting fact for an absent
  process manager instance now reaches a human.

> **Superseded by 14.78 and 14.88 (ruled 2026-11-02):** `PolicyReaction` is deleted, and the exception mechanism (`proto/breaking.exception` and its `just proto-breaking` logic) is removed.

**14.70 `PolicyReaction.commands` is `outputs`: the gate's one
exception.** Ruled by the owner, 2026-11-02, on the escalation of 14.69's
implementation: "One-off gate exception, full rename". Amends 14.54 (the
gate) and 14.69 (which kept the name).
- **The rename.** `PolicyReaction.commands` (2) is `outputs`, name and JSON
  name; its number and its wire bytes are unchanged. It holds a reaction's
  commands and facts alike (14.69), so it is named for both. No store keeps
  a `PolicyReaction`: it is a policy's answer to its coordinator, never
  stored ("no stored data exists", the owner).
- **The exception.** `buf breaking` (14.54) refuses the JSON name's change.
  `proto/breaking.exception` records exactly one exception: the commit that
  renames the field, and buf's two findings for it (the field's name and
  its `json_name`). `just proto-breaking` lets those two findings, and
  nothing else, through while that commit is in what it checks and not yet
  in its base; a further finding, or one of the two missing, fails it as
  before. Once the commit is on the draft, everything forked after it has
  it in its base, so nothing is excepted again.
- **Not an allowlist.** The file names one commit, never a list: a later
  exception is a decision of its own that replaces it, and the gate stays
  strict for every other change.
- Why: the ruling. The gate guards stored data, and none holds this field;
  a name that says only "commands" misreads a reaction that carries facts.
- Cost: JSON readers of a `PolicyReaction` (none stored, none outside the
  framework's own runtimes) read `outputs`; every runtime and generator
  renames its accessor.

**14.71 A policy never addresses its trigger's own stream.** Ruled by the
owner, 2026-11-02, on the escalation of 14.69's implementation: "Enforce:
new key, rewrite C-0737". Enforces 14.69's ruling 8 ("allowed, as long as
a policy never addresses its trigger's exact stream").
- **The rule.** A policy's command or fact whose cover names its trigger's
  domain and root, on the main timeline or in the trigger's edition (the
  edition rule stamps every output with the trigger's, so no other
  edition reaches this check), is a policy bug: the policy's coordinator
  refuses the whole answer, delivers nothing, and dead-letters the
  trigger, as for every other output check (`PolicyResponse.reactions`).
  Its own domain at another root stays allowed (C-0780).
- **`COORDINATOR_REASON_POLICY_TARGETS_ITS_TRIGGER`** (41; INTERNAL; args
  `stream`, the trigger's stream text per 14.65's single-stream rule, and
  `command_type`). Checked after the edition rule.
- **Scenarios.** C-0784 (`policy_facts.feature`: a command and a fact on
  the main timeline, a command in an edition). C-0737's chain now
  addresses another order at each depth; it tested the depth limit, and
  its same-order chain is refused by this rule at depth 1.
- Why: the ruling. A policy that answers its own trigger's stream is an
  aggregate deciding through a side door, and with a refusal path, a loop
  on its own stream.
- Cost: one more check per output, in each coordinator.

> **Amended by 14.100 (ruled 2026-11-02):** a fact that cannot be recorded is dead-lettered and its sender answered INTERNAL `COORDINATOR_REASON_FACT_DEAD_LETTERED` (non-retryable), never OK PARKED; `DELIVERY_OUTCOME_PARKED` is removed.

> **Extended by 14.110 (ruled 2026-11-07):** a fact handler's whole failure surface is a `Bug`: a classified bug keeps its code, args and retryable status on the wire, an unclassified one is the unhandled-handler-error reason with no cause, and the type holds no refusal.

> **Amended by 14.184 (the owner's ruling, 2026-12-22):** the rule is a policy's alone: a reactor, whose outputs 14.173 has checked as a policy's, may send commands and facts to its trigger's own stream.

> **Clarified (2026-12-22; no ruling changes the rule for a command):** a refusal callback's FACT may name the trigger's own stream, since a compensation is a fact of the source aggregate addressed to the trigger's root (`policies.md` §3; C-0608). Its command may not, the purge meta-event included: the rule holds for it as for React's.

**14.72 A fact its business process answers with a rejection is
dead-lettered.** Ruled by the owner, 2026-11-02, on the escalation of
14.69's implementation ("2 should dead-letter"), overturning that
implementation's reading that such a fact's step simply fails.
- **The rule.** A fact is never refused, so a business process that
  answers one with a business status (a rejection: FAILED_PRECONDITION and
  the rest of 14.37's business statuses) has a bug. The coordinator
  dead-letters the fact (rejected_command), under the key and args the
  process answered, and alerts, as for any input it cannot deliver; the
  sender is answered OK, PARKED, with no events. A policy's fact so parked
  is its step done (14.69), and nothing takes the refusal path: no
  OnRefused, no refusal fact.
- **Scenarios.** C-0785 (`policy_facts.feature`, a policy's fact) and
  C-0786 (`fact_flow.feature`, a client's).
- Why: the ruling. Only a command is refused (14.31); a rejection for a
  fact is no answer a sender can act on.
- Cost: none on the wire.

> **Amended by 14.91 (ruled 2026-11-02):** the arm the generator emits is `Output.body`'s `command` or `fact` arm, read from the destination's `(command)` or `(fact)` option.

**14.73 The generator emits each policy output's arm, and refusal handlers
only where a command declares `refuses`.** Ruled by the owner: decision 28
of the 2026-10-31 run, as re-ruled 2026-11-01 (14.69: "the policy's
generated code reads the declaration; business code never picks the
arm"), and decision 3 of that run's report, 2026-11-01 ("only commands that
declare `refuses`"). Amends 14.31's generated pass-through handlers.
- **The arm.** A policy's generated code, in every language, sends each
  output its reaction returns in the arm its destination's
  `(command).fact` declares: a Fact for a fact type, a Command otherwise.
  A reaction returns any input of its destination, command or fact, and
  never names the arm.
- **Refusal handlers.** A domain's generated `on_refused_<command>` (a
  stub in the scaffold, and its registration in the dispatch) exists only
  for a command its policies send whose `(command).refuses` names a type:
  one with no typed refusal has nothing for a handler to read, and its
  refusal, if any, is dead-lettered as one with no handler
  (`ROUTER_REASON_NO_REFUSAL_HANDLER`). A fact has no refusal at all.
- **Scenarios.** C-0794 and C-0795 (`codegen/component_options.feature`).
- Why: the rulings. A reaction that picked its own arm could contradict
  its destination; a handler for a refusal no command types was noise
  (one per command a policy's target takes).
- Cost: a domain that wants a command's refusal handed to it names a
  `refuses` type for that command.
- Amended by 14.76: every command a policy sends names a `refuses` type, and
  a generated policy always translates, so a generated policy never passes
  a refusal through.

> **Amended by 14.83 (ruled 2026-11-02):** an undo's target must be a fact, and a registration whose undo targets a command is refused; `CompensationFailed` and the `UndoTargetsCommand` warning are gone, and decision 38 is moot.

**14.74 A process manager's compensation is code, kept by its client
library.** Ruled by the owner, 2026-11-01, on decision 28's design
(`policy-facts.plan.md`, section 7: ruling 5, "a code-level step/undo
pairing plus a `rollback(state, reason)` helper per language, with its
journal in the PM's own events, kept equal across languages by
handler-contract scenarios"; ruling 6, "a refused undo makes the PM record
CompensationFailed"), and on the scaffold design's Q10 (2026-11-02: "the
client library's step registration checks each undo's target against the
descriptor at startup"). Cites 2.2 (no compensation channel) and 2.3 (no
`undoes` or `compensates` annotation): nothing of it is in proto.
- **A step** pairs, in code, the PM event that records it done (its
  reply, folded into the state: the journal is the PM's own events) with
  its undo: an event of the PM's own, built from the step's record, that
  the PM's outbound policy turns into what the step's destination
  declares, a fact where it can (14.69).
- **Rollback.** `rollback(state, reason)` returns the PM's failed event,
  then the undo of each completed step, newest first: one handling, the
  PM's events (a list, as every handling's, 14.75). The failed event's fold marks the
  PM rolled back.
- **A late reply.** A reply for a step that arrives after the rollback is
  recorded and undone at once: the tooling returns the step's record, then
  its undo.
- **An undo that may be refused.** Which event undoes which step is known
  only in code, so the client library checks it when the step is
  registered, at startup, against the descriptor: an undo whose target its
  destination declares a command, not a fact, is warned of (a warning,
  not a refusal: some undos really can be refused). A refused undo's
  refusal reaching the PM records CompensationFailed for its step.
- **Per language.** angzarr-embedded's markup (Rust) and client-python
  each offer the pairing and the helper; the handler-contract tier's
  `compensation.feature` (C-0787 to C-0793, C-0796) is bound by both, so they
  agree.
- **Not in it.** Deadlines (ruling 7): a timeout stays an outside fact
  addressed to the PM.
- **CompensationFailed is the alert.** Ruled by the owner, 2026-11-02
  (decision 38, option (a)), settling ruling 6's "is dead-lettered and
  alerted": a refused undo's refusal reaching the PM records
  CompensationFailed on the PM's own stream, its handling succeeds, and
  the refusal is not dead-lettered. A human learns of it by watching that
  event, through a projector or subscriber. C-0793 pins the event,
  C-0796 that the handling succeeds and nothing is dead-lettered.
  - Why: a handling either commits events or is dead-lettered, never both.
  - Cost: a refused undo does not show in the dead-letter queue; whoever
    must hear of it watches CompensationFailed.
  - Revisit: only for a kernel side record, an outbox-like alert table
    that one handling could write beside its events. Not ruled.
- Why: the rulings. Temporal's `Saga` and MassTransit's routing slips keep
  the same journal; here it is the PM's own events, so a rebuild replays
  it, and an undo that is a fact cannot loop.
- Cost: a PM author declares each step's undo in code; the generator
  checks nothing of it.

**14.75 Every handling returns a list of events; there is no emits
cardinality.** Ruled by the owner, 2026-11-02 (the 2026-10-31 run's
decision 45: "why the heck is emit cardinality a thing at all? it should
return an array/list/vector of events, always. that can be empty, singular,
or many"). Reverses 14.50's emits-cardinality bullet; supersedes that run's
decision 43 (no OPTIONAL annotations needed).
- **The rule.** A command handler and a fact handler, in every language the
  generator writes, return a list of the component's events: empty, one or
  many. A command's `emits` types that list when it names them; with none,
  any of the component's events. A command may still refuse, as before.
- **The option.** `CommandOptions.emits_cardinality` (field 6) is removed,
  its number and name `reserved`, and the enum `EmitsCardinality` deleted.
  table.proto drops its seven uses. `buf breaking` (14.54) passes: its
  WIRE_JSON rules accept a field removed with its number and name
  reserved, and an enum's deletion, so no exception (14.70) is needed.
- **The wire is unchanged.** A handling was always a list on the wire
  (`EventBook.pages`); the cardinality only typed the generated handler.
  No runtime read it.
- **Facts may record nothing.** A fact whose effect is already recorded, or
  that is stale for its stream, records nothing (an empty list), where it
  used to record an event of no effect. The blackjack wallet's repeated
  capture, release, round result and award (EU-1418, EU-1421, EU-1434,
  EU-1435) and a hold never placed (EU-1419) record nothing; so does the
  buy-in for another buy-in's news (EU-1557).
- **Scenarios.** C-0797 (`codegen/component_options.feature`).
- Why: the ruling. A handling's events are a list on the wire; a second
  declaration of how many, which a repeat or a variable subset contradicts,
  bought only a compile-time check.
- Cost: the compile-time "exactly these events" check on a handler that
  always emits one is lost, and every handler's signature changes in both
  languages.

> **Amended by 14.78 and 14.89 (ruled 2026-11-02):** the domain-side refusal handler is gone; a policy has ONE refusal callback over its target's refusal messages, handling the refusals of the commands it sends, every other arm a Bug.

> **Amended by 14.99 (ruled 2026-11-02):** the rule that every command of a policy-targeted domain names a `refuses` type is DROPPED: with typed refusals only (14.95), an empty `refuses` means the command cannot refuse, so every sent command has a path by construction.

> **Amended by 14.104 (ruled 2026-11-02):** in every client library a command handler returns an `Emit` (`Emit::of(events)`, optionally `.then(step)`); the wire is still the one list.

**14.76 Every command a policy sends has a refusal path, and a generated
policy always translates.** Ruled by the owner, 2026-11-02 (the 2026-10-31
run's decision 42, on item S's escalations S-2 and S-4: "all commands must
declare a refusal path"; "the compensation *must* execute to tell the
source domain of the business failure"). Amends 14.73 and 14.31's refusal
modes; rewrites C-0612, C-0623 and C-0795.
- **Every sent command declares `refuses`.** Nothing declares what a policy
  sends (14.31), and a policy may send any command of its target, so every
  command (not fact) of a domain some policy targets names at least one
  `refuses` type. One that names none is a coded generation and lint
  error naming the policy and the command.
- **The source takes a fact.** A policy's refusal callback answers a fact
  of its source, so a policy whose target has a command and whose source
  takes no fact is a coded generation and lint error.
- **The policy's callback is required.** A generated policy's interface has
  `<command>_refused` for every command of its target, required in every
  language: in Rust a trait method with no default (a missing one does not
  compile), in Python an abstract method of the generated base class. It
  returns the source's fact choice or a Bug (Rust `Result<<Source>Fact,
  Bug>`), and cannot decline: a refusal of a command the policy never sends
  is answered with a Bug.
- **The domain's handler may still decline.** A source domain's generated
  `on_refused_<command>` (14.73) is unchanged and may decline. A generated
  policy never passes a refusal through, so for its commands the handler
  is not reached; it stays for a policy written by hand, for which
  pass-through stays the protocol's (PolicyService.OnRefused).
- **NO_REFUSAL_HANDLER.** `ROUTER_REASON_NO_REFUSAL_HANDLER` is unreachable
  for the commands a generated policy sends; it stays for a hand-written
  policy's pass-through.
- **The CLI's switch.** `--translate <policy>:<command>=<fact>` no longer
  selects a mode: it names the source fact the scaffolded callback
  returns.
- **The examples.** DecideMove refuses with DecideMoveRefused, translated
  into the table's RecordMoveUndecided; Hit, Stand and DoubleDown's
  TableRefused is translated into the player's RecordMoveRefused; HoldFunds'
  InsufficientFunds into the buy-in's FundsHoldRefused (EU-1562); the
  wallet's client commands refuse with WalletRefused.
- **Scenarios.** C-0612, C-0623 and C-0795 rewritten; C-0798 and C-0799
  (`codegen/component_options.feature`).
- Why: the rulings. A refusal that nothing handles leaves the business
  process that sent the command unaware it failed; a compensation must run.
- Cost: every command of a targeted domain names a refusal type; each
  generated policy implements a callback per target command, the ones it
  never sends answering a Bug.

**14.77 The blackjack buy-in compensates as 14.74 shapes it.** Ruled by the
owner, 2026-11-02 (the 2026-10-31 run's decision 44, option (a)).
- **Failed events trigger nothing.** BuyInFailed (the wallet refused
  HoldFunds) and BuyInSeatLost (the table refused ConfirmSeat) are the
  rollback's failed events, folded by the PM alone.
- **Undo events.** SeatReleaseDue (policy-buy-in-table sends ReleaseSeat)
  undoes the held seat, recorded by BuyInStarted; HoldReleaseDue
  (policy-buy-in-wallet sends ReleaseHold) undoes the held funds, recorded
  by BuyInFundsHeld. Both undos are facts.
- **CompensationFailed** is the PM's alert for a refused undo (14.74,
  decision 38 (a)); both undos are facts, so the buy-in never records it
  today.
- **A late hold.** Funds held after the buy-in failed are recorded as
  BuyInLateFundsHeld, distinct from BuyInFundsHeld, which would ask the
  table to confirm the seat, and undone at once with HoldReleaseDue
  (EU-1611).
- **The refusals' facts.** FundsHoldRefused (new, from 14.76) and
  SeatConfirmationRefused each roll the buy-in back.
- **Scenarios.** EU-1562, EU-1610 and EU-1611 (blackjack-framework
  `process_manager.feature`) are bound by examples-rust, its buy-in rebuilt
  on angzarr-embedded's `Compensation`.
- Why: the ruling; the example shows 14.74's tooling end to end.
- Cost: no wire change beyond new messages; BuyInFailed and BuyInSeatLost
  no longer feed a policy.

## Decision 46 and the rulings audit (ruled 2026-11-02)

> **Ruled 2026-11-02.** Entries 14.78 to 14.109 were drafted on branch
> `review/proto-layers-46` and reviewed by the owner (review guide
> `proto-layers-review.md`, session inept-sixth-stick). The owner
> approved the branch on 2026-11-02; it was cut as `spec/20261102-draft`,
> the new proto-breaking baseline, and these entries were promoted from
> DRAFT to ruled.

> **Amended by 14.95 (ruled 2026-11-02):** Q2 is REVERSED: errors travel as gRPC statuses. Decide and Ingest answer success only; a refusal is a business status with its typed object in the details, a re-run ABORTED, a bug its error status. `COORDINATOR_REASON_ANSWER_NO_RESULT` is retired, and refusals are typed only.

> **Amended by 14.118 (ruled 2026-12-09):** the handler layer is removed; `io.angzarr.handler.v1`'s messages move into `io.angzarr.component.v1`.

**14.78 The handler layer: handlers get the books and return only
what they decide.** From decision 46 ("we need to wrap things by
layers/more proto ...") and its rulings Q1-Q3, Q5-Q7, #2-#5 (2026-11-02).
- **A new package, `io.angzarr.handler.v1` (Q1).** Dependency: component
  -> handler -> core. A request carries the full angzarr context
  read-only, the books (the owner: "ensure that the business logic inputs
  carry the angzarr metadata as well (command books, event books)"). A
  response carries only what business code decides: payloads, the
  post-decision state, the program version, a conflict report, a refusal.
- **Messages.** `DecideRequest { CommandBook command; EventBook history;
  recorded_at }` -> `DecideResponse { oneof result { Decided decided;
  Refusal refused; Diagnostic aborted }; program_version }` (Q2: in band;
  REVERSED by 14.95: success only, errors as gRPC statuses);
  `IngestRequest` -> `IngestResponse`; `ReactRequest { EventBook trigger }`
  (one page, one call per trigger, Q3) -> `ReactResponse { repeated Output
  { root, payload, fact } }`; `TranslateRequest { trigger, command,
  Refusal }` -> `TranslateResponse { Any fact }`; `ProjectRequest` ->
  `ProjectResponse { Any projection }`; `UpcastRequest` ->
  `UpcastResponse { repeated Any payloads }`.
- **Services retyped under new RPC names:** Decide, Ingest, React,
  Translate, Project, UpcastPayloads; `PolicyCoordinatorService.Execute`
  becomes `ExecuteStamped`. The old RPCs are deleted, never retyped.
- **Core trimmed.** ContextualCommand, CommandHandlerResponse,
  ConflictReport, PolicyResponse, PolicyReaction, Refusal,
  OnRefusedResponse, RefusalResponse, CommandRefused, UpcastRequest,
  UpcastResponse and Target are deleted; none was stored.
- **Q5** (superseded by 14.92: there is no conflict concept at all). The
  conflict nonce and any acknowledgement go (the owner: "drop the entire
  thing. if a second call is happening, we don't need it").
  AGGREGATE_HANDLES's handler decides on the window and nothing is
  reported; COMMUTATIVE still reports its two unit sets.
  `COORDINATOR_REASON_CONFLICT_UNRESOLVED` is retired.
- **#2, #3.** `ComponentOptions` and `ComponentDescriptor` are a `oneof
  kind` with per-kind messages (old fields reserved). A policy's and a
  projector's sources are derived from the events they name;
  `EventConsumer.domain` is an override for an event whose owner is outside
  the descriptor set only.
- **#4.** A dead letter is its payload, `reason`, `retry_count` (19) and,
  for a typed refusal, `refusal` (20). `rejection_details` (12, 13, 17),
  its three messages and `RejectionType` are retired;
  `StoredDeadLetter.rejection_type` (6) is reserved and the admin filter
  keys on `reason_code`. Q7: old rows rely on the stored-data waiver.
- **#5.** One refusal path: pass-through, `CommandRefused` and the source
  domain's refusal dispatch are removed. Q6:
  `ROUTER_REASON_NO_REFUSAL_HANDLER` stays, re-scoped to the policy's
  router.
- **Reason keys.** Retired, reserved by name and number: CONFLICT_UNRESOLVED,
  REFUSAL_FACT_WRONG_STREAM, POLICY_COMMAND_OUTSIDE_DESTINATION,
  _OUTSIDE_EDITION, _OTHER_CORRELATION, _OTHER_IDENTITY,
  REFUSAL_FACT_ADDRESSED, _NO_PAGE, _NOT_A_FACT, _IDENTIFIED,
  EVENTS_NOT_ITS_STREAM, STARTING_TYPES_ON_NON_PM, STATE_ON_STATELESS_KIND,
  OUTPUT_DOMAIN_ON_NON_POLICY, POLICY_INPUT_COUNT (all
  `COORDINATOR_REASON_`). New: POLICY_NO_INPUT_DOMAIN, DESCRIPTOR_NO_KIND,
  ANSWER_NO_RESULT.
- Why: the rulings. A message that holds only what a handler decides makes
  each "refuse what the type allows" check unrepresentable.
- Cost: every runtime's handler dispatch and every coordinator change;
  the features named in the review guide are falsified and wait on review.

> **Superseded by 14.119 (ruled 2026-12-09):** no `ReactionDelivery` and no `Deliver`; commands travel in `CommandBook` and facts in reference books, each page carrying a provenance oneof.

> **Amended by 14.179 (the owner's rulings, 2026-12-18):** an output names its destination stream by a Cover (`Output.cover`, `IngestedFact.cover`), the one field of a response the coordinator stamps: its root is business code's, and its aggregate and edition the coordinator's, replacing whatever is set.

**14.79 A reaction is a ReactionDelivery; Handling is the
Command's and origin the Fact's.** Decision 46, Q4 (a), as its own commit.
- `ReactionDelivery { cover, payload, fact, command_id, correlation_id,
  causation, component }`, through the framework-only
  `CommandHandlerCoordinatorService.Deliver`, answered as Handle.
- `Command { payload, handling }`, `Fact { payload, origin }`;
  `CommandBook.handling` (6), `CommandPage.causation_id` (10) and
  `.fact_origin` (11) reserved. A client's book cannot carry a causation,
  so the PERMISSION_DENIED check for one goes.
- `AngzarrDeadLetter.rejected_reaction` (21); `DecideRequest` and
  `IngestRequest` gain `causation`; `TranslateRequest.command` and
  `ExecuteResponse.outputs` are ReactionDeliveries.
- `COORDINATOR_REASON_POLICY_COMMAND_WITH_HANDLING` and `_FACT_ORIGIN`
  retired.
- Cost: old dead-letter rows of reaction commands lose their Handling,
  origin and causation (the waiver); a reaction is always delivered in
  DECISION mode.

**14.80 No child handshake line.** The owner's ruling F1. The host
chooses the socket path, so readiness is grpc.health SERVING on it, within
the host's time limit. `HOST_REASON_HANDSHAKE_MALFORMED`, `_TIMEOUT` and
`_CLOSED` are reserved; `HOST_REASON_CHILD_NOT_SERVING` covers a child not
SERVING in time (arg `timeout_ms` added). `ChildProtocol`'s handshake
constants are reserved. `docs/design/child-protocol.md` follows. Amends
14.59 and 14.62.

> **Superseded by 14.92 (ruled 2026-11-02):** there is no resolution for a state to declare.

> **Amended by 14.122 (ruled 2026-12-09):** the modes are restored, chosen per command in its `(command)` option, STRICT when unset; the `(state)` option is dropped.

> **Amended by 14.164 (ruled 2026-12-15):** a child's readiness is its `angzarr-readiness` service SERVING on the host's path, not its overall server; `HOST_REASON_CHILD_NOT_SERVING`, `EMBEDDED_REASON_CHILD_NOT_SERVING` by 14.104, reports that status.

**14.81 The state declares the conflict resolution.** The owner's
ruling F2. COMMUTATIVE where the state's `(state)` option lists it, STRICT
otherwise; nothing overrides it. `Handling.conflict_resolution` (2) is
reserved; the per-command-type and per-component configuration and the
override permission are gone from the text.
`ROUTER_REASON_CONFLICT_RESOLUTION_UNSUPPORTED` and
`HOST_REASON_RESOLUTION_UNSUPPORTED` are retired. Open: no state now
reaches AGGREGATE_HANDLES. Amends 3.3 and 12.7.

**14.82 One message per refusal.** The owner's ruling F3. Each
refusal is its own message, named in the `refuses` of each command that
refuses with it, with its status as a MESSAGE option (`refusal_status`
moves to MessageOptions, number 50104; 50111 is angzarr-build's
`choice`) and one wire key (COMMAND_REFUSED plus its
type). TableRefused's 18 codes and WalletRefused's 6 become messages.
Amends 14.50 and 14.52.

**14.83 An undo's target must be a fact.** The owner's ruling F4.
A compensation whose undo targets a command is refused at registration.
`CompensationFailed` (buy_in.proto, the compensation fixture) and the
`UndoTargetsCommand` warning are gone. Decision 38 (how a human hears of a
refused undo) is moot: no undo can be refused. Amends 14.74 and 14.77.

**14.84 The race re-run cap is at least 1.** The owner's ruling F5.
The cap-0 opt-out is retired and `COORDINATOR_REASON_STORE_CONFLICT`
reserved; a configuration of 0 is refused when it is loaded. C-0740 to
C-0742 retire. Amends 14.46 and 14.51.

**14.85 A sync command writes no dead letter at the retry cap.**
Corrects 14.46 to the owner's ruling of 2026-10-31 ("Sync commands write no
dead letter at the retry cap"): a caller waiting on Handle or HandleSync is
answered `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED` and nothing is
dead-lettered; work with no caller waiting is dead-lettered and alerted.

**14.86 The parent is authoritative; a fork is its own event's
sequence.** The owner's ruling F7 ("the parent should never have any
concept of forks/branches. It is authoritative, period.").
`EditionCreated.parent_sequence` (2) is reserved, and the ports'
`MalformedCreation` rule leaves the spec (14.36).
`ForkStreamRequest.parent_sequence` stays.

**14.87 One required component name.** The owner's ruling F8.
`ComponentOptions.name` (4) is reserved; `component_name` (9) is the one
name, required, with no per-kind default formula. The example protos write
each component's current name once. Amends 14.50.

**14.88 F9's four items.** The owner's ruling F9: the breaking-gate
exception mechanism is removed (amends 14.70); a non-SemVer
`program_version` is refused at registration
(`COORDINATOR_REASON_RULES_VERSION_NOT_SEMVER`), dropping the
string-equality fallback; a readiness marker replaces
`REASON_STATUS_READINESS` (100, reserved; the marker became a oneof arm in
14.91);
`ROUTER_REASON_DUPLICATE_COMPONENT` has one owner, the router, and one arg
set (`registered`, `refused`). taskloom's `defers`/`initial` item is
taskloom code and is not here.

> **Reversed in part by 14.104 (ruled 2026-11-02):** the SemVer refusal (item 2) is REVERSED: a non-SemVer `program_version` is accepted at registration, and snapshots of a non-SemVer version are offered by exact string equality, as angzarr-embedded does. `COORDINATOR_REASON_RULES_VERSION_NOT_SEMVER` is retired. The other three items stand.

> **Amended by 14.126 (ruled 2026-12-09):** event handlers that send commands declare `sends`; the refusal callback's type is narrowed to the sent commands' refusals.

**14.89 Ingest answers ingested or aborted; one refusal callback
per policy; a refused move stands the hand.** Owner rulings, 2026-11-02.
- `IngestResponse` is `oneof { Ingested ingested; Diagnostic aborted }`;
  an abort is a bug, dead-lettered per 14.72. There is no refusal arm.
- A policy has ONE refusal callback over a choice of its target's refusal
  messages. Its author handles the refusals of the commands it sends, and
  every other arm answers a Bug (the owner: "it only needs the
  reversal/compensation for the commands its sending, not every possible
  command"). There is no `sends` declaration (2026-10-28 stands). Amends
  14.76.
- Blackjack: a refused DecideMove makes the table stand the hand
  (RecordMoveUndecided emits HandStood and what follows), so the round
  always completes. (Removed by 14.100: a player always decides, so
  RecordMoveUndecided, MoveUndecided and this rule are gone.)

> **Amended by 14.125 (ruled 2026-12-09):** the scheduler is a domain; alarms are set and cancelled by commands and fire a fact into the requesting domain.

> **Amended by 14.185 (the owner's ruling, 2026-12-22):** a command replayed from its dead letter after its trigger's stream was wiped, and refused, does not reach the refusal callback: the refusal is the replay's outcome (`dlq-admin.md` §4).

**14.90 The scheduler's time facts.** The owner's direction,
2026-11-02 ("external, firing facts (datetime reached) into the domains
that asked for them"; "we'll want proto for those time facts").
`io.angzarr.scheduler.v1`: `ArmAlarm { target, alarm_id, at }`,
`CancelAlarm { alarm_id }`, and the fact `AlarmReached { alarm_id, at }`,
whose `fact_origin.external_id` is derived from (target stream, alarm_id,
at) so a repeated delivery deduplicates. One scheduler stream per target
stream (D5 Q5); the target re-checks. Supersedes FUTURE.md's timer sketch
where they differ.

> **Amended (the owner's ruling, 2026-12-16):** the time fact is named in the imperative, as every fact is: `AlarmReached` is `RecordAlarm` (`scheduler.proto`, same fields and numbers; `scheduler.md`; FUTURE.md). A message rename is a wire break for its type URL; pre-release, with no reservation (14.100), carried by `spec/20261216-draft`'s baseline. No event is renamed: the scheduler declares none in this contract, and what a target records is its own.

**14.91 No boolean switches: a kind is a type, a oneof or its own
option.** The owner's review of the draft, 2026-11-02: "stop using boolean
switches. bool fact is anathema. fact should be their own message type";
"if something needs to carry commands OR facts, have it be a oneof";
"usually, bools are the wrong choice to begin with. they're almost always
better served with an enum at this level of programming"; and "blackjacks
bools are fine, as they implement fixed rules".
- **A fact is its own declaration.** `CommandOptions.fact` (5) is reserved;
  a fact carries `(io.angzarr.v1.fact)` = `FactOptions { component; emits }`
  (MessageOptions 50112). A command keeps `(command)` with `refuses`. Every
  example and the compensation fixture are re-annotated. Amends 14.34,
  14.69 and 14.73.
- **Starting inputs are listed by the PM.** `CommandOptions.starts` (3) is
  reserved; `ProcessManagerDecl.starting_types` lists them, and the
  descriptor's `starting_types` is copied from it.
- **Command OR fact is a oneof.** `io.angzarr.handler.v1.Output` and
  `ReactionDelivery` carry `oneof body { Any command; Any fact }` in place of
  a payload and `bool fact`. (`CommandPage` already had its oneof.)
- **Conflict units** (superseded by 14.92: `ConflictUnit` is deleted). `ConflictUnit`'s `descend`, `ordered` and
  `whole_state` switches (and `element_key`) are reserved for `oneof unit {
  Natural natural; Descend inner_fields; Keyed keyed; WholeState wildcard
  }`, with `Keyed { element_key; oneof order { order_ignored |
  order_is_state }; oneof element { whole | inner_fields } }`.
- **Reason surfaces.** `ReasonOptions.status` (2) is reserved for `oneof
  surfaces { ReasonStatus grpc_status; Readiness readiness }`; the
  `readiness` bool of 14.88 is gone.
- **Shapes, not flags.** `DeleteDeadLetterOk.deleted` (1) becomes `oneof
  outcome { removed | no_entry }`; the ledger's `WalletBalanceView.found`
  becomes `oneof result { balance | not_seen }` and `LedgerView.balanced` the
  enum `LedgerState` (BALANCED, IN_FLIGHT, UNBALANCED); both superseded by
  14.96, which splits the ledger and drops `LedgerState`.
- **Kept bools**, each data with two states only: blackjack's (the owner),
  the wallet's `registered` and `loyalty_enrolled`, the compensation
  fixture's `failed`, and the vendored `sererr` and `google.api` messages.

> **Amended by 14.93 (ruled 2026-11-02):** the framework writes one staleness refusal, `io.angzarr.handler.v1.ExpectedSequenceMismatch`, which a handler raises; consequence (3) of 14.92 ("no framework staleness refusal") is reversed.

> **Amended by 14.94 (ruled 2026-11-02):** the coordinator checks one thing of staleness: a set expected sequence other than the loaded head is refused `ExpectedSequenceMismatch` before the handler runs. The rest of 14.92 stands.

> **Reversed by 14.122 (ruled 2026-12-09):** the three conflict modes are restored, per command, with COMMUTATIVE as declared event-type pairs.

**14.92 The coordinator has no conflict concept.** The owner's
decision 47, 2026-11-02: "does the coordinator need to care, at all, about
conflicts, or should we just delegate it?" ... "and let the business logic
handle it". Supersedes F2 (14.81), Q5 (14.78) and the review guide's
ConflictReport variants A/B; amends 3.3, 6.7, 8.1, 12.7, 14.42, 14.45, 14.47
and 14.66.
- **Removed:** `ConflictResolution` (STRICT, COMMUTATIVE, AGGREGATE_HANDLES);
  `StateOptions` and the `(state)` option (50106); `ConflictUnit` and the
  `(conflict)` option (FieldOptions 50107), with the 14.91 oneof built for
  it; `ConflictReport` and `Decided.conflict`; the conflict window and its
  snapshot bound; `StateDescriptor.options` (2, reserved);
  `Handling.conflict_resolution` (already reserved).
- **Reason keys retired:** `COORDINATOR_REASON_CONFLICT_OVERLAP` (2),
  `_EXPECTED_SEQUENCE_STALE` (20), `_EXPECTED_SEQUENCE_AHEAD` (22),
  `_STATE_RESOLUTIONS_INVALID` (40).
- **What stays, and why it is not conflict handling:** the store's
  per-stream optimistic append at the head the coordinator loaded, and the
  coordinator re-running a lost race on the new head under the race re-run
  cap (the kernel owns retries), so the handler always decides on current
  state. A handler cannot see concurrent writers, so write atomicity cannot
  be delegated to it.
- **A client's expected sequence** stays as DATA in the command the handler
  receives (`Handling.expected_sequence`); the coordinator does not
  interpret, stamp or refuse on it. A handler that cares compares it with
  its state and refuses with its own typed refusal. (A reading put to the
  owner for confirmation in the review guide.)
- **Not part of this proto draft:** embedded's `Catalog::supports` check and
  `Malformed::{Unknown,Unsupported}ConflictResolution`, which go with the
  implementation.

> **Amended by 14.94 (ruled 2026-11-02):** the check is the COORDINATOR's; the message moves to core, and no command lists it in `refuses` (the widened own-domain rule is reverted).

> **Superseded by 14.122 (ruled 2026-12-09):** staleness is a status, `EXPECTED_SEQUENCE_MISMATCH` (ABORTED), not a refusal.

**14.93 The framework's one refusal: ExpectedSequenceMismatch.**
The owner, on 14.92's consequence 3: "framework needs a staleness refusal
written". Amends 14.92.
- `io.angzarr.handler.v1.ExpectedSequenceMismatch { uint64 expected = 1;
  uint64 head = 2; }`, marked `(refusal_status) =
  REFUSAL_STATUS_FAILED_PRECONDITION`. Its wire key is
  `ROUTER_REASON_COMMAND_REFUSED`, refusal_type its full name, as any typed
  refusal's.
- **In the handler package:** it is what a handler answers (a
  `Refusal.typed` in `DecideResponse.refused`), and only handlers raise it;
  core is the coordinator's records, and the coordinator never raises it.
- **The handler raises it,** comparing `Handling.expected_sequence` with
  `history.next_sequence`. The coordinator still does not interpret the
  expected sequence (14.92).
- **Declared like any refusal:** a command that may be refused so lists it
  in `refuses`; the own-domain rule for `refuses` admits this one framework
  message. No implicit "every command may return it" rule.
- **Behind and ahead are one refusal:** either way the client decided against
  a version that is not the head, and its remedy is the same (re-read).

> **Amended by 14.120 and 14.122 (ruled 2026-12-09):** staleness is answered ABORTED `EXPECTED_SEQUENCE_MISMATCH`, a status, not a refusal; a lost race with an explicit expected sequence goes back to the caller.

**14.94 The staleness check is the coordinator's.** The owner's
ruling, 2026-11-02. Amends 14.92 and 14.93.
- **The check.** When a command's `Handling.expected_sequence` is set and
  differs from the head the coordinator loaded, the coordinator refuses
  with `io.angzarr.v1.ExpectedSequenceMismatch { expected, head }`
  (FAILED_PRECONDITION) BEFORE calling the handler. Behind and ahead are
  one refusal. It is pipeline step 4, after deduplication: a retry of an
  applied command is still DUPLICATE.
- **No modes.** Decision 47's other removals stand: no resolution, no
  window, no units, no report. A command without an expected sequence is
  decided on the current state.
- **Race re-runs.** A command with an expected sequence that loses a race
  at its write is re-run, finds the head moved, and is refused; one without
  re-runs on the new head as before.
- **Core, not the handler package.** The coordinator raises it. On the wire
  it is a typed refusal (`ROUTER_REASON_COMMAND_REFUSED`, refusal_type its
  name); a HandleAsync command so refused is dead-lettered with it as
  `AngzarrDeadLetter.refusal`.
- **Not declared.** No command lists it in `refuses`; the own-domain rule
  for `refuses` is back to as it was.

> **Reversed by 14.124 (ruled 2026-12-09):** a business refusal is an OK answer, `refused { typed refusal }`; statuses carry only non-business outcomes; `refusal_status` is removed. Facts no longer arrive in a CommandBook (14.119).

**14.95 Errors travel as gRPC statuses; refusals are typed
only.** The owner's review, 2026-11-02: "grpc should carry the error (both
retryable and not)". REVERSES decision 46's Q2 (14.78); amends 14.37's
untyped rejection, 14.52's default status and 14.89's Ingest oneof.
- **Success only.** `DecideResponse { Decided decided; rules_version }` and
  `IngestResponse { Ingested ingested; rules_version }`: no result oneofs,
  no `aborted` arms. `COORDINATOR_REASON_ANSWER_NO_RESULT` (44) is retired
  and reserved.
- **Every other outcome is a gRPC status** (AIP-193, 14.37): a refusal is
  the business status its message declares, with a `google.rpc.ErrorInfo`
  (`ROUTER_REASON_COMMAND_REFUSED`, `refusal_type`) and the typed refusal
  in the status details; a re-run is ABORTED under the handler's own key; a
  bug is its error status. Any error from Ingest is a bug (14.72).
- **Typed refusals only.** The untyped `Diagnostic` refusal is gone: a
  command whose `refuses` names nothing cannot refuse.
- **Every refusal declares its status.** `REFUSAL_STATUS_UNSPECIFIED` no
  longer means FAILED_PRECONDITION: generation fails for a refusal message
  that sets no `refusal_status`. The example refusals now declare it.
- **`Refusal`** stays only as `TranslateRequest.refusal`: `{ RefusalStatus
  status; Any typed }`, read off the target's status by the policy's
  coordinator.
- **Facts keep arriving in a CommandBook** (the owner's call; no change).

**14.96 Upcasts keyed by sequence; projectors per stream; the
examples' ledger split.** The owner's review round 2, 2026-11-02.
- **Upcaster.** `UpcastResponse { repeated Upcasted pages }`, `Upcasted {
  uint64 sequence; Any payload }`, matched to the request's pages by
  sequence, never by position. A command's or a fact's one page is sent and
  answered keyed 0 (it has no stream sequence).
- **Projector contract.** A multi-source projector receives each stream's
  run independently, in any order across streams; there is no cross-stream
  order. The one `Any` projection, edition-keyed read models and
  `ProjectRequest`'s `EventBook` are unchanged.
- **The owner's wording**, in the projector protos, options.proto and the
  site's projector page: multi-domain projectors should be rare and are
  not substitutes for process managers or business logic; the capability
  exists for system capabilities such as the timekeeping module, global
  logging and the like.
- **Examples use no multi-domain projector** (the owner: "our examples
  should *not* use multi domain projectors"). The ledger
  (projector-wallet-table-ledger) is split into projector-wallet-ledger
  (WalletLedgerProjection: bankrolls, holds, loyalty, recent results) and
  projector-table-ledger (TableLedgerProjection: stacks, wagers, house
  result, chips in and out), each sourcing its own domain only, with
  `WalletLedgerQueryService` and `TableLedgerQueryService`. `LedgerState`
  (14.91), the in-flight transfer pairing and invariant L4 leave the
  projector's contract; L4 money conservation becomes an end-to-end test
  assertion over both read models once a run settles.

**14.97 An upcast keys a lone payload by NoSequence; a projector's
run is marked only after its affirmative answer.** The owner's review round
3, 2026-11-02. Amends 14.96 and 14.68.
- **Upcaster.** `Upcasted { oneof key { uint64 sequence; NoSequence
  no_sequence }; Any payload }`, `NoSequence` "a lone command or fact
  payload, which has no stream sequence" (the owner: "Single is not the
  appropriate name. NO_SEQ or something similar"). The request is `oneof
  input { UpcastPages pages; Any lone_payload }`. The sequence-0 convention
  of 14.96 is gone.
- **Projector delivery.** The owner: "coordinator should not mark as done
  until business logic responds with an affirmative". The coordinator
  records a run's position only after the projector's affirmative
  `ProjectResponse`; an error status or no answer leaves it unmarked and
  the run is redelivered. A run whose read-model write landed but whose
  mark did not is delivered again, and the projector skips what it applied,
  by (stream, sequence), which the request carries.
- **The ledgers.** "The table ledger balances" (round.feature, table.feature)
  is rule L2, the table's own chips: a table-ledger assertion, not e2e.

> **Amended by 14.110 (ruled 2026-11-07), handler side only:** the handler attribute is two, `#[handles_cmd]` and `#[handles_fact]`, and a fact handler has its own return type. The wire half (one `HandleInput` RPC, one request and response, one coordinator for both) is unaffected.

> **Reversed by 14.121 (ruled 2026-12-09):** two verbs, `Handle` for commands and `Record` for facts; easy conversion is no longer a design goal.

> **Amended by 14.172 (ruled 2026-12-20):** a projector declaring `keeps_position` records its own position in the write of its view; the coordinator records none for it, and an error from it means its position did not move.

**14.98 One verb for commands and facts: HandleInput.** The
owner's review round 4, 2026-11-02: "I want fact and command to use the
same verb for Handle or similar. moving from a fact to a command should be
relatively simple to do". Amends decision 46's Q3 (14.78); React stays per
trigger event.
- **One RPC.** `CommandHandlerService.HandleInput(HandleRequest) ->
  HandleResponse` replaces Decide and Ingest. Named HandleInput, not
  Handle: Handle is the service's deleted RPC, and retyping it is a wire
  break buf refuses.
- **`HandleRequest { CommandBook input; EventBook history; recorded_at;
  causation }`**: the input book's page holds the command or the fact arm.
  **`HandleResponse { repeated Any events; Any state; program_version }`.**
  `DecideRequest`, `DecideResponse`, `Decided`, `IngestRequest`,
  `IngestResponse` and `Ingested` (all new on this branch) are gone.
- **Only a command's handling may refuse** (a gRPC status, 14.95); a fact's
  never does, and any error for a fact is a bug (14.72).
- **One attribute,** `#[handles]`, replacing `#[handles_cmd]` and
  `#[handles_fact]`: the message's option, (command) or (fact), is the
  declaration. Converting a message between the two changes only its
  option; the generated handler's signature then gains or loses the
  refusal return at compile time.

**14.99 No rule that a sent command name a refusal; skipped
references warn; string type references are deliberate.** The owner's
review round 4, 2026-11-02.
- **14.76's rule dropped.** An empty `refuses` means the command cannot
  refuse (typed only, 14.95), so a sent command always has a path. The
  example's `DecideMoveRefused` existed only for that rule and is removed;
  `DecideMove` refuses nothing. The table's `RecordMoveUndecided` and
  `MoveUndecided` become unreachable, kept pending the owner's call.
- **Skipped references warn.** A consumer component outside the generated
  set is still a reference, but generation warns for each, by name:
  cross-domain references, which generally should not exist, are flagged
  so they get checked.
- **Strings name types, deliberately.** Protobuf options cannot hold a
  type reference; generation resolves every name and fails on an unknown
  one.

> **Amended by 14.120 and 14.130 (ruled 2026-12-09):** a failed fact is answered an infrastructure status, senders SHOULD retry, and angzarr never dead-letters a fact; the renumber happens once, at the end of the review, and from 1.0 removed numbers are reserved.

**14.100 The rewrite holds no reservations; a dead-lettered fact's
sender is answered non-retryable.** The owner's review round 5, 2026-11-02.
- **No reservations** (the owner: "when we rewrite this, we're removing all
  the held integers/reservations for removed items"). Every `reserved`
  statement and every comment about a removed field is gone from the
  protos. Fields are renumbered contiguously from 1 in declaration order,
  per message, and enum values contiguously from 0, except RefusalStatus and
  ReasonStatus, whose numbers are google.rpc.Codes by design. Extensions are
  50100 component, 50101 command, 50102 fact, 50103 event, 50104
  refusal_status, 50105 reason, 50106 child_protocol. This log keeps what
  was removed and why; the protos do not.
- **Freed names reused:** `CommandHandlerService.Handle` (was HandleInput),
  `PolicyCoordinatorService.Execute` (was ExecuteStamped),
  `UpcasterService.Upcast` (was UpcastPayloads).
- **The wire break is deliberate.** `just proto-breaking` fails against
  the draft and is not bypassed; the rewrite needs a new buf baseline, the
  owner's call. Existing stores cross it by an export and import, probably
  to JSONL (the owner).
- **A dead-lettered fact** (its handler failed, or it hit the race re-run
  cap) is answered INTERNAL `COORDINATOR_REASON_FACT_DEAD_LETTERED` (args
  stream, cause), non-retryable (the owner: "non-retryable. if retrying
  senders repark, it's a logic bug. they shouldn't be retrying").
  `DELIVERY_OUTCOME_PARKED` is removed. Amends 14.72 and 14.46.
- **`Handling` stays** (the owner).
- **A player always decides:** `RecordMoveUndecided`, `MoveUndecided` and
  the stand-the-hand rule (14.89) are removed.

**14.101 A dead letter's why is a oneof; one replay, as is; the
descriptor names domains and types by name.** The owner's rulings, review
round 5, 2026-11-02.
- **Why.** `AngzarrDeadLetter` holds `oneof why { Any refusal; Diagnostic
  reason }`. A typed refusal of an asynchronous command is the refusal arm,
  its key implied (`ROUTER_REASON_COMMAND_REFUSED`), its type the Any's type
  URL, its args its fields; every other failure is the reason arm. The
  "refusal iff reason is COMMAND_REFUSED" rule and the duplicate
  `refusal_type` arg go. `StoredDeadLetter` mirrors the oneof; the admin
  filter takes `reason_code` (a refusal entry's implied key) and
  `refusal_type`. `retry_count` stays.
- **One replay, as is.** The `FRESH_SEQUENCE` mode, and with it the
  `ReplayMode` enum and its three fields, are removed; a replayed stale
  command is refused again, which is correct.
- **Descriptor domains.** `AggregateDescriptor` and
  `ProcessManagerDescriptor` carry a required `domain`, copied from the
  declaration; empty is the new readiness key
  `COORDINATOR_REASON_DESCRIPTOR_NO_DOMAIN`. After F8 the name no longer
  implies the domain.
- **Names, not type URLs.** `StateDescriptor.type_url` becomes `type_name`,
  the state's fully-qualified name; the snapshot rule compares it with the
  name the state's type URL ends in. `Any.type_url` is unchanged.
- **The coordinator owns every descriptor check.**
  `HOST_REASON_PROJECTOR_NO_INPUT_DOMAIN` is retired;
  `COORDINATOR_REASON_POLICY_NO_INPUT_DOMAIN` becomes
  `COORDINATOR_REASON_NO_INPUT_DOMAIN` (args component, component_kind), one
  rule for a policy's and a projector's empty source. Amends 14.55.
- `ComponentKind` stays as the bare tag.

**14.102 EventMeta's cause mirrors the input; one neutral refusal
key; live-key checkers; the coordinator owns every descriptor check.** The
owner's review round 6, 2026-11-02.
- **EventMeta.causation** is `oneof { CommandCause command; FactCause fact
  }`, `CommandCause { command_id }`, `FactCause { command_id; origin }`,
  mirroring CommandPage's Command|Fact. The separate `fact` field and its
  "set iff a Fact" rule go; the deduplication index reads command_id from
  whichever arm is set.
- **A neutral refusal key.** `ROUTER_REASON_COMMAND_REFUSED` becomes
  `ANGZARR_REASON_COMMAND_REFUSED`, in a new core enum `AngzarrReason` (keys
  raised by more than one component): the router raises it for a handler's
  refusal, the coordinator for its `ExpectedSequenceMismatch`, and it is a
  dead letter's implied refusal key.
- **The program_version divergence**, verified against angzarr-embedded
  origin/main 06c59a9: its production (the build version), its check of
  every answer and its full stamping match the spec. It still differs in
  two points, which the note on `EventMeta.program_version` now states,
  pending the owner's review: it accepts a non-SemVer version at
  registration (14.88 refuses it), and it offers a snapshot by exact
  equality when either version is not SemVer (14.88 has no equality
  fallback). annals-divergence.md's "author's short label" description is
  stale.
- **Reason checkers validate live keys only** (the owner dropped the
  retired-key check): `check-reason-keys` and `check-reason-names` no longer
  require or read reservations, and their retired-key tables are gone.
- **The coordinator owns every descriptor check.**
  `HOST_REASON_DESCRIPTOR_RULES_VERSION_MISMATCH` and
  `HOST_REASON_STATE_TYPE_MISMATCH` are retired; the coordinator's
  equivalents are `COORDINATOR_REASON_RULES_VERSION_MISMATCH` (existing) and
  the new `COORDINATOR_REASON_STATE_TYPE_MISMATCH` (an answer whose state is
  not the registered type).
- **The baseline:** a new dated draft branch cut from the approved commit,
  with the justfile's `DRAFT_BRANCH` pointed at it, when the owner
  approves.

> **Amended by 14.104 (ruled 2026-11-02):** the program_version divergence is closed, by the spec moving to angzarr-embedded's rule (14.88's SemVer refusal reversed); the note on `EventMeta.program_version` is dropped.

**14.103 Narrative is not proto.** The owner: "If its
narrative/normative text, why is it proto?"
- The four core protos that defined nothing are deleted:
  `io/angzarr/v1/command_handler.proto`, `policy.proto`,
  `process_manager.proto` and `upcaster.proto`. Their normative text, as it
  stood after 14.102, is `docs/design/command-handling.md`,
  `docs/design/policies.md`, `docs/design/process-managers.md` and
  `docs/design/upcasting.md`, in child-protocol.md's style, with numbered
  sections. Every reference points at the docs, by section. The policy
  text is approved in substance (the late-caught skewed arm and
  `on_policy_bug` stay).
- **The comment rule from now on:** a proto comment says what a field or
  message IS; behaviour, pipelines and rules go in the design docs. Applied
  to the moved text; the other protos are flagged for review, not churned.

> **Amended by 14.110 (ruled 2026-11-07):** `Emit` is the return type of a command handler; a fact handler returns `FactEmit` with `Bug` as its only failure. The one decision and the absence of a step cap hold for both.

**14.104 Keys by layer; statuses are google.rpc.Code; Emit with no
step cap; the SemVer refusal reversed.** The owner's review round 7, from
the reasons review, 2026-11-02.
- **Key prefixes by LAYER, not role.** Core's keys are one enum,
  AngzarrReason in package io.angzarr.v1, prefixed `ANGZARR_REASON_`: RouterReason,
  HostReason, CoordinatorReason and 14.102's AngzarrReason are merged into
  it. The embedded transport's are `EmbeddedReason`, `EMBEDDED_REASON_*`;
  the distributed transport's `DistributedReason`, `DISTRIBUTED_REASON_*`.
  Each key's comment opens with the component that raises it ("Raised by
  the router.", "... the component host ...", "... the coordinator."); the
  role is not in the string. Every key keeps its suffix, so the rename is
  the prefix only. The reasons header no longer says "the key also names
  its owner".
- **Why one merged enum, not four enums sharing a prefix.** buf's
  ENUM_VALUE_PREFIX requires every value to carry ITS enum's name as its
  prefix, so `RouterReason` with `ANGZARR_REASON_*` values fails lint, and
  the repo keeps STANDARD lint with no exception. Protobuf also scopes enum
  values as siblings of their enum, so four enums in `io.angzarr.v1` could
  not each have their own `ANGZARR_REASON_UNSPECIFIED`. One enum per layer
  is the only clean form.
- **A key's status is `google.rpc.Code`.** `ReasonOptions.grpc_status` is
  `google.rpc.Code` directly, from `google/rpc/code.proto`, vendored
  verbatim beside `google/api` (the protos build with protoc as well as
  buf, and `just proto-docs` runs protoc-gen-doc on the tree; buf resolves
  the vendored file from the module, with no dependency or network). buf
  lint ignores the vendored `google` tree, Google's files and not
  angzarr's. `ReasonStatus` is deleted; `OK` is no key's status.
  `RefusalStatus` stays, the business-only subset a refusal declares.
- **`Emit` is the one return type, with no step cap.** The owner: "emit,
  optional, no step cap. the step cap is accidental complexity". Every
  command handler, in every client library, returns
  `Emit::of(events)`, optionally `.then(step)`; the wire stays one event
  list. `ROUTER_REASON_TOO_MANY_STEPS` and all step-cap text are removed,
  and C-0739 is retired. A step must be idempotent on its own result. The
  accepted cost: a step that always continues never terminates, a handler
  bug with no framework guard (`docs/design/command-handling.md` §9).
- **The SemVer refusal is reversed** (14.88's item 2). A non-SemVer
  `program_version` is accepted at registration, and snapshots of a
  non-SemVer version are offered by exact string equality of the versions
  as recorded, as angzarr-embedded does
  (`crates/angzarr-embedded/src/catalog.rs`, `compatible`).
  `COORDINATOR_REASON_RULES_VERSION_NOT_SEMVER` is retired, the
  divergence note on `EventMeta.program_version` is dropped, and
  `annals-divergence.md` lists `program_version` where the runtimes agree.
- **Old to new, for clients and the importer:** every old key string maps
  to its new one by prefix (`ROUTER_REASON_`, `HOST_REASON_` and
  `COORDINATOR_REASON_` of core to `ANGZARR_REASON_`; the embedded
  transport's `HOST_REASON_` to `EMBEDDED_REASON_`; the distributed
  transport's `COORDINATOR_REASON_` to `DISTRIBUTED_REASON_`), except the
  two retired keys, which map to nothing. The prefix alone does not say
  which: core's `HOST_REASON_` keys and the embedded transport's differ, so
  the map is this table, key by key. A stored dead letter's
  `Diagnostic.code`, a stored `StoredDeadLetter.reason_code` and a
  catalog's message ids are rewritten by it.
  (`ANGZARR_REASON_COMMAND_REFUSED` keeps its string.)

  | Old key | New key |
  |---|---|
  | `ROUTER_REASON_UNHANDLED_HANDLER_ERROR` | `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR` |
  | `ROUTER_REASON_HANDLER_PANICKED` | `ANGZARR_REASON_HANDLER_PANICKED` |
  | `ROUTER_REASON_FOLD_FAILED` | `ANGZARR_REASON_FOLD_FAILED` |
  | `ROUTER_REASON_FOLD_FAILED_EMITTED` | `ANGZARR_REASON_FOLD_FAILED_EMITTED` |
  | `ROUTER_REASON_PERSISTED_EVENT_CORRUPT` | `ANGZARR_REASON_PERSISTED_EVENT_CORRUPT` |
  | `ROUTER_REASON_ANY_DECODE_FAILED` | `ANGZARR_REASON_ANY_DECODE_FAILED` |
  | `ROUTER_REASON_UNKNOWN_COMMAND_TYPE` | `ANGZARR_REASON_UNKNOWN_COMMAND_TYPE` |
  | `ROUTER_REASON_NO_FACT_HANDLER` | `ANGZARR_REASON_NO_FACT_HANDLER` |
  | `ROUTER_REASON_NO_REFUSAL_HANDLER` | `ANGZARR_REASON_NO_REFUSAL_HANDLER` |
  | `ROUTER_REASON_NO_COMPONENT_OF_KIND` | `ANGZARR_REASON_NO_COMPONENT_OF_KIND` |
  | `ROUTER_REASON_NO_HANDLERS_REGISTERED` | `ANGZARR_REASON_NO_HANDLERS_REGISTERED` |
  | `ROUTER_REASON_DUPLICATE_COMPONENT` | `ANGZARR_REASON_DUPLICATE_COMPONENT` |
  | `HOST_REASON_UPCASTER_WITH_COMPONENT` | `ANGZARR_REASON_UPCASTER_WITH_COMPONENT` |
  | `HOST_REASON_NO_COMPONENTS_REGISTERED` | `ANGZARR_REASON_NO_COMPONENTS_REGISTERED` |
  | `HOST_REASON_UPCASTER_UNKNOWN_DOMAIN` | `ANGZARR_REASON_UPCASTER_UNKNOWN_DOMAIN` |
  | `HOST_REASON_UPCASTER_OTHER_DOMAIN` | `ANGZARR_REASON_UPCASTER_OTHER_DOMAIN` |
  | `HOST_REASON_REMOTE_SOURCE` | `ANGZARR_REASON_REMOTE_SOURCE` |
  | `COORDINATOR_REASON_PM_NO_INSTANCE` | `ANGZARR_REASON_PM_NO_INSTANCE` |
  | `COORDINATOR_REASON_POLICY_COMMAND_NO_ROOT` | `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT` |
  | `COORDINATOR_REASON_MISSING_RULES_VERSION` | `ANGZARR_REASON_MISSING_PROGRAM_VERSION` |
  | `COORDINATOR_REASON_MISSING_STATE_TYPE` | `ANGZARR_REASON_MISSING_STATE_TYPE` |
  | `COORDINATOR_REASON_POLICY_NO_OUTPUT_DOMAIN` | `ANGZARR_REASON_POLICY_NO_OUTPUT_DOMAIN` |
  | `COORDINATOR_REASON_RETRY_CAP_EXHAUSTED` | `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` |
  | `COORDINATOR_REASON_EDITION_REMOVAL_FAILED` | `ANGZARR_REASON_EDITION_REMOVAL_FAILED` |
  | `COORDINATOR_REASON_POLICY_COMMAND_UNKNOWN_DOMAIN` | `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_DOMAIN` |
  | `COORDINATOR_REASON_HANDLER_UNAVAILABLE` | `ANGZARR_REASON_HANDLER_UNAVAILABLE` |
  | `COORDINATOR_REASON_CHAIN_TOO_DEEP` | `ANGZARR_REASON_CHAIN_TOO_DEEP` |
  | `COORDINATOR_REASON_STORE_UNAVAILABLE` | `ANGZARR_REASON_STORE_UNAVAILABLE` |
  | `COORDINATOR_REASON_UPCASTER_UNAVAILABLE` | `ANGZARR_REASON_UPCASTER_UNAVAILABLE` |
  | `COORDINATOR_REASON_RULES_VERSION_MISMATCH` | `ANGZARR_REASON_PROGRAM_VERSION_MISMATCH` |
  | `COORDINATOR_REASON_EDITION_NOT_FORKED` | `ANGZARR_REASON_EDITION_NOT_FORKED` |
  | `COORDINATOR_REASON_POLICY_TARGETS_ITS_TRIGGER` | `ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER` |
  | `COORDINATOR_REASON_NO_INPUT_DOMAIN` | `ANGZARR_REASON_NO_INPUT_DOMAIN` |
  | `COORDINATOR_REASON_DESCRIPTOR_NO_KIND` | `ANGZARR_REASON_DESCRIPTOR_NO_KIND` |
  | `COORDINATOR_REASON_FACT_DEAD_LETTERED` | `ANGZARR_REASON_FACT_DEAD_LETTERED` |
  | `COORDINATOR_REASON_DESCRIPTOR_NO_DOMAIN` | `ANGZARR_REASON_DESCRIPTOR_NO_DOMAIN` |
  | `COORDINATOR_REASON_STATE_TYPE_MISMATCH` | `ANGZARR_REASON_STATE_TYPE_MISMATCH` |
  | `HOST_REASON_CHILD_NOT_SERVING` | `EMBEDDED_REASON_CHILD_NOT_SERVING` |
  | `HOST_REASON_CHILD_EXIT_STATUS` | `EMBEDDED_REASON_CHILD_EXIT_STATUS` |
  | `HOST_REASON_CHILD_NOT_EXITED` | `EMBEDDED_REASON_CHILD_NOT_EXITED` |
  | `HOST_REASON_PROBE_INPUT` | `EMBEDDED_REASON_PROBE_INPUT` |
  | `COORDINATOR_REASON_COMPONENT_NOT_REGISTERED` | `DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED` |
  | `COORDINATOR_REASON_COMMANDS_NOT_SERVED` | `DISTRIBUTED_REASON_COMMANDS_NOT_SERVED` |
  | `COORDINATOR_REASON_PAYLOAD_UNAVAILABLE` | `DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE` |
  | `ROUTER_REASON_TOO_MANY_STEPS` | retired (no step cap) |
  | `COORDINATOR_REASON_RULES_VERSION_NOT_SEMVER` | retired (14.88's refusal reversed) |

**14.105 One response per command RPC; a failed synchronous
projector is a retryable error.** The owner's review round 8, from the
distributed command_handler review, 2026-11-02 (distributed returns within
the month, so these protos are live).
- **HandleSync stays, with no partial answer.** A synchronous projector
  that fails after the decision commits fails the call with UNAVAILABLE
  `ANGZARR_REASON_SYNC_PROJECTION_FAILED` (raised by the coordinator; args
  `stream`, `projector`, `cause`; `stream` because the key concerns one
  stream, 14.65). The decision stays committed. The caller's retry with the
  same command_id deduplicates (DUPLICATE), answers the same events and
  waits on the synchronous projectors again. Never a dead letter's reason.
  `ProjectorFailure` is deleted, and HandleSync's text no longer says a
  projector failure never turns the answer into an error (reverses 5.11).
- **One response per RPC.** `Handle` and `Deliver` answer `CommandResult
  { EventBook events; DeliveryOutcome delivery }`; `HandleSync` answers
  `CommandSyncResult { EventBook events; DeliveryOutcome delivery;
  repeated Projection projections }`, both in the distributed transport.
  Named so they do not collide with the handler layer's
  `io.angzarr.handler.v1.HandleResponse` (which keeps its name, with
  `HandleRequest`): they are the RESULT of a command (or a fact) as its
  caller sees it, events and delivery, where the handler layer's is a
  handler's response; one stem, `Command…Result`, pairs the two, the sync
  one adding the projections. (The owner's first names in the round were
  `HandleResponse` and `HandleSyncResponse`.)
  `CommandResponse`, `SyncOutcome` and core's `Outcome` wrapper are
  deleted; `DeliveryOutcome` (APPLIED, DUPLICATE) stays in core, and the
  embedded kernel answers the same pair, events and delivery. The
  projector coordinator's HandleSync names the key its failure becomes.
- **14.104's Emit covers command and fact handlers** (an aggregate's or a
  process manager's), confirmed by the owner (a fact handler's is
  `FactEmit`, 14.110); policies and projectors
  return no events and are outside it.
- **`EventStreamService.Subscribe` takes a target and catches up.**
  `SubscribeRequest { oneof target { StreamFrom stream; CorrelationFrom
  correlation } }`, replacing `EventStreamFilter`.
  (Amended by 14.106: the start is an inclusive `from_sequence`, and a
  cursor carries `next_sequence`.)
  `StreamFrom { Cover cover; optional uint64 after_sequence }`: every page
  of the stream after `after_sequence` (from 0 when unset), then live, in
  stream order, with no gap and no duplicate; a reconnect resumes from the
  last sequence seen. `CorrelationFrom { UUID correlation_id; repeated
  StreamCursor seen; optional string edition }`, `StreamCursor { Cover
  cover; uint64 sequence }`: every page of the correlation in every domain
  after each listed stream's cursor (from 0 for a stream not listed), then
  live. Order is per stream only; there is no cross-stream order and no
  store-wide position: the resume point is a set of per-stream positions.
  A subscriber builds `seen` from the cover and last page sequence of each
  EventBook it received, the highest per cover. Edition rules as before:
  `cover.edition`, or the correlation's optional edition. REST/SSE: GET
  `/v1/stream/{domain}/{root}` for a stream; POST
  `/v1/stream/correlations/{correlation_id}` with the request as body for
  a correlation, since `seen` cannot travel in a query string.
- **`GetEventBook` and `GetEvents` both stay** (owner).
- **`GetAggregateRoots` is `ListStreams`**, route `/v1/query/streams`: it
  lists every stream (domain, edition, root), not only aggregates'.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** `Subscribe` is live only: no `after_sequence`, no `seen`, no catch-up.

**14.106 DLQ admin answers plain results; subscriptions start at
an inclusive sequence.** The owner's review round 9, 2026-11-02.
- **DlqAdminService returns plain results.** `ListDeadLetters` answers
  `ListDeadLettersResponse { entries; next_page_token }`; `GetDeadLetter`
  answers the `StoredDeadLetter` itself (AIP-131); `ReplayDeadLetter`
  answers `ReplayDeadLetterResponse { correlation_id; replayed_at; replay
  }`; `DeleteDeadLetter` answers `DeleteDeadLetterResponse { oneof outcome
  { removed; no_entry } }` (the delete outcome is data, and stays). Every
  `oneof state { ok; degraded }` envelope, its `checked_at` and `source`,
  the `…Ok` messages and `ProblemDetails` are deleted.
- **Failures are gRPC statuses with keys.** New distributed keys:
  `DISTRIBUTED_REASON_DEAD_LETTER_STORE_UNAVAILABLE` (UNAVAILABLE, arg
  `cause`), `DISTRIBUTED_REASON_DEAD_LETTER_NOT_FOUND` (NOT_FOUND, arg `id`;
  Get and Replay), `DISTRIBUTED_REASON_DEAD_LETTER_QUERY_INVALID`
  (INVALID_ARGUMENT, arg `field`: a filter or page token that does not
  parse). `ANGZARR_REASON_STORE_UNAVAILABLE` is the event store's, so the
  admin store has its own. An HTTP gateway may map statuses to
  `application/problem+json` at the edge; that is the gateway's concern.
- **`StoredDeadLetter.payload_view` is dropped**; a console decodes
  `payload` with descriptors. `replays` is renumbered 11.
- **A subscription starts at an inclusive sequence** (amends 14.105):
  `StreamFrom.from_sequence` (`uint64`, not optional; 0 is the start, a
  resume is the last sequence seen + 1, as `SequenceRange.lower`), and
  `StreamCursor.next_sequence`, the next sequence to deliver. A subscriber
  builds `seen` from each stream's last received sequence + 1.
- **A correlation subscription over HTTP is POST/SSE** (accepted); a
  browser's `EventSource` is GET-only, so a browser uses a fetch-based SSE
  reader.
- **Meta-events are a type.** `EventPage`'s payload is `oneof body {
  google.protobuf.Any event = 1; MetaEvent meta_event = 4 }` (the arm is
  `meta_event`, since `EventPage.meta` is already the page's EventMeta).
  `MetaEvent { oneof kind { EditionCreated created; EditionDeleted deleted
  } }`, with both meta-events, moves into core's types.proto (the
  `meta_events` region): EventPage is core's, and meta/events.proto
  imported types.proto, so the only acyclic place is beside it.
  meta/events.proto and the `io.angzarr.v1.meta` package are deleted; the
  `/io.angzarr.v1.meta.*` type-URL convention and every "recognise by type
  URL" text go. The client library hands business code only the event
  arm. No input carries a meta-event (CommandPage has no meta arm), so
  "a meta-event from outside" is unrepresentable and its refusal text
  goes. The propagation and deletion text moves to
  `docs/design/edition-meta-events.md` (14.103's comment rule).
- **EditionCreated** is `oneof source { OriginFork origin; PropagatedFork
  propagated }`, `OriginFork {}`, `PropagatedFork { EventRef from; UUID
  forked_by }`, replacing the presence-coded `propagated_from` and
  `forked_by`; its `edition` field is dropped (the page's cover names it).
- **`ForkStreamRequest.parent_sequence` is `fork_sequence`.**
- **"annals" is angzarr-embedded** in the protos and the living docs
  (types.proto, annals-divergence.md's text, idempotency.md,
  audit-meta-followups.md's index, the state-and-conflicts guide); the
  historical log entries keep it.

> **Amended by 14.129 (ruled 2026-12-09):** editions END, never deleted: `EditionEnded` is written into each fork, and the admin RPC is `EndEdition`.

> **Amended (the owner's rulings, 2026-12-18):** every admin call answers the spec's messages, angzarr-embedded's internal admin API included, so `DlqAdminService`'s messages carry all the API answers. `DeadLetterReplay.why` gains the arm `google.protobuf.Any transport = 9`, the letter's why's transport arm (14.107): a failed replay's why is the why of the letter it raised again, which may be a transport's. `StoredDeadLetter` gains `root = 13` (`io.angzarr.v1.UUID`, the stream's root beside `aggregate`), `optional uint64 sequence = 14` (the event the letter is about; unset for a letter about an input, which its payload's `command_id` or `fact_id` places) and `parks = 15` (`io.angzarr.v1.Cover`, the stream the letter parks while it is in that stream's park mark; unset when it parks none; 14.168). Why: an embedded admin answering Rust copies of these messages (a replay whose why had no arm in the spec, a kept letter carrying its root, place and park the spec did not) is a second wire, which the rule that every binary communication is gRPC in the spec forbids; the copies are deleted. A release's catch-up is no part of an answer: the release runs, and what it hands is the handler's, not the call's. Consequences: `dlq_admin.proto`, additive; `dlq-admin.md` §2 and §4. No scenario added, rewritten or retired.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** a subscription has no start: `from_sequence`, `seen` and `StreamCursor` are gone.

**14.107 Explicit forks only; deletion by enumeration; one why
for a transport; minimal envelopes.** The owner's review round 10,
2026-11-02.
- **What editions are for.** An edition's main use is operations research
  and experimenting; it is not restricted to that and may hold real data.
  It is a deliberately crafted system, so explicit creation is the rule:
  whoever builds one decides which streams it holds (the owner: "there's no
  real reason they shouldn't be used for more, but the explicit creation is
  absolutely permissable because they're crafted systems").
- **No automatic propagation.** The owner: "propagation of an edition
  without edition created should be an error". A command or fact in
  edition X, from a client or a policy, to a stream with no
  `EditionCreated` in X is refused FAILED_PRECONDITION
  `ANGZARR_REASON_EDITION_NOT_FORKED` (reused); a policy's reaction so
  refused is dead-lettered as any failed delivery. Every stream is forked
  explicitly with ForkStream. The propagation path, `PropagatedFork`,
  `OriginFork`, `forked_by` and the source oneof are deleted:
  `EditionCreated {}` is empty, the page's sequence its fork point and its
  cover its edition. `EditionSummary.origins` is `forks` (every fork; the
  count is its length, so `forked_streams` goes).
- **Deletion by enumeration.** DeleteEdition finds X's forked streams by
  their `EditionCreated` events, as ListEditions does, and removes each
  stream's rows directly. `EditionDeleted`, its propagation and the system
  layer's deletion machinery are deleted; `MetaEvent`'s oneof keeps one
  arm, `created` (kept a oneof, so a later meta-event is an arm, not a
  reshape). A later arrival in a deleted X is refused by the same
  not-forked rule. A per-stream removal can still fail, so
  `failed_edition_removal` stays, now the stream's `Cover` (there is no
  deletion event to carry). This revisits the 2026-10-28 deletion ruling
  ("EditionDeleted needs to be an EVENT, to propagate via policies"): its
  premise, forks that propagate through the policies, is gone.
- **Envelopes.** `PayloadStorageType` is dropped (the URI scheme says it;
  `PayloadReference` renumbered 1-4). `PayloadRetrievalFailedDetails` is
  `PayloadRetrievalFailed { PayloadReference reference; Diagnostic failure
  }`, and it is the dead letter's why: core's `AngzarrDeadLetter.why` gains
  a third arm, `google.protobuf.Any transport`, a transport's own why, its
  key implied by its type (`DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE` for
  this one); `StoredDeadLetter.why` mirrors it. Why core and not the
  envelope: core cannot name a distributed type, and a why on the envelope
  beside core's would give one dead letter two whys, the "set iff reason"
  rule this removes. `DeadLetterEnvelope.metadata` is dropped.
- **`PolicyCoordinatorService.Execute`'s text** no longer says the policy's
  configuration sets how outputs are delivered: there is one way.
- **`ReplayDeadLetterResponse.replayed_at` is dropped** (the replay's own
  `replayed_at` says it).
- **Kept by the owner:** the `meta_event` arm name and the two extra DLQ
  keys of 14.106.
- **HandleSync names its projectors.** `HandleSync(HandleSyncRequest {
  CommandBook command; repeated string projectors })`: the registered
  names of the projectors to wait for, a call-level choice; no projector
  carries a synchronous mode. The list is required (an empty one would be
  a second path to Handle): empty is INVALID_ARGUMENT
  `ANGZARR_REASON_SYNC_NO_PROJECTORS`; a named projector not subscribed to
  the command's domain, an unknown name included, is INVALID_ARGUMENT
  `ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED` (args `domain`,
  `projector`); both before anything runs. A name listed twice is waited
  for once. `CommandSyncResult.projections` are the named projectors'.
- **No edition sink ban.** An edition's projected CloudEvents publish to
  the configured sinks like main's; the ban text in the projector protos
  and cloudevents.proto is removed.

**14.108 The official CloudEvents format; an exact type match; a
portable socket path.** The owner's CloudEvents rulings (sent in round 10)
and review round 11, 2026-11-02.
- **The CloudEvents Protobuf Format is adopted.** `io.cloudevents.v1`
  (`CloudEvent`, its nested `CloudEventAttributeValue`, `CloudEventBatch`)
  is vendored verbatim at `proto/io/cloudevents/v1/cloudevents.proto` from
  github.com/cloudevents/spec `cloudevents/formats/cloudevents.proto`
  (commit bad81171bd3d1c0343ef43b4b2ad4ffca9dc2012), Apache-2.0, and buf
  lint ignores it as it does `google/`. Its package and options build
  under buf unchanged. angzarr's own `CloudEvent` is deleted;
  `CloudEventsResponse` is `repeated io.cloudevents.v1.CloudEvent events`.
  The former defaults are text: the framework fills `id`, `source`,
  `subject`, `type`, `spec_version`, `time` and the `correlationid`
  extension attribute when the projector leaves them empty, with the
  edition segments as before.
- **An exact type match.** External publishing triggers only when
  `projection.type_url` names exactly
  `io.angzarr.transport.distributed.v1.CloudEventsResponse` (its full name
  after the last "/", as every type URL is read); the "message name after
  any prefix" rule is removed.
- **`ChildProtocol.max_socket_path_bytes` is 103**, the portable minimum:
  macOS and the BSDs give `sun_path` 104 bytes, less its NUL (Linux would
  allow 107). child-protocol.md §1 says why.
- **14.107's `AngzarrDeadLetter.why` `Any transport` arm is accepted** as
  is.

> **Reversed in part by 14.120 (ruled 2026-12-09):** angzarr never dead-letters a fact; the sender retries. The comment rule is refined by 14.131.

**14.109 A fact at the race re-run cap stays dead-lettered; the
protos hold no behaviour prose.** The owner's final items before approving
the branch, 2026-11-02.
- **Facts differ from commands at the cap.** A fact that loses a race at
  every write until the race re-run cap is dead-lettered and its sender,
  waiting or not, answered INTERNAL `ANGZARR_REASON_FACT_DEAD_LETTERED`
  (as 14.100); a command with a waiting caller is answered
  `ANGZARR_REASON_RETRY_CAP_EXHAUSTED` and is not dead-lettered (14.85).
  command-handling.md §4 states the difference. Closes the guide's open
  point 11.
- **14.103's comment rule applied to every proto.** The behaviour prose of
  types.proto, options.proto, reasons.proto (core and both transports),
  the component and handler protos, the distributed transport's protos,
  core meta.proto, scheduler.proto and child_protocol.proto moves to
  `docs/design/`: new identity-and-streams.md, pipeline.md, snapshots.md,
  diagnostics.md, dead-letters.md, component-descriptors.md,
  component-options.md, reason-keys.md, distributed-transport.md,
  queries-and-subscriptions.md, dlq-admin.md, cloudevents.md,
  handler-contract.md, component-registration.md, projectors.md and
  scheduler.md; extended command-handling.md, edition-meta-events.md,
  policies.md, upcasting.md and child-protocol.md. Only comments change:
  every declaration, option literal and region marker is unchanged.
  References are re-pointed to the docs by section.

**14.110 Facts are a separate handler kind: FactEmit, Bug, two
attributes.** The owner's ruling, 2026-11-07. Amends 14.98 (handler side
only) and 14.104, extends 14.72.
- **Two return types.** A command handler returns
  `Result<Emit<S>, Refuses<..>>`; a fact handler returns
  `Result<FactEmit<S>, Bug>`. `Emit` keeps its name. `FactEmit` carries a
  fact's events and continuation steps exactly as `Emit` does: one
  decision, every step's events in order, no step cap, each step idempotent
  on its own result.
- **A fact never refuses.** `Bug` is a classified bug: a bug code, args and
  a retryable status, with no refusal, no typed refusal and no re-run. A
  refusal cannot be expressed in a fact's steps because the type cannot
  hold one. An unclassified bug still maps to
  `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR` with no cause (14.72); a
  classified one keeps its code, args and status on the wire.
- **Two attributes.** `#[handles_cmd]` (commands) and `#[handles_fact]`
  (facts). The kind is the attribute, not read from the return type.
  Generation emits the matching attribute and signature from the
  message's `(command)` or `(fact)` option; a `(fact)` message handled by
  `handles_cmd`, or a `(command)` message handled by `handles_fact`, is a
  generation failure.
- **Explicit conversion only.** `Bug::from_error(e)` and the `.bug()`
  result extension convert an ordinary error; there is no blanket `From`.
  A refusal passed through them is demoted to a bug whose cause is the
  refusal's key.
- **14.98 and 14.104, restated.** The wire stays one verb for both kinds
  (14.98's `HandleInput`, request and response, unchanged). Only the
  handler attribute and return types split. 14.104's one-decision,
  no-step-cap semantics apply to `Emit` and `FactEmit` alike.
- **Scenarios.** C-0648, C-0864 (the two attributes), C-0851 (a fact
  returns `FactEmit`), C-0878 (a fact step is idempotent on its own
  result), C-0875 (`Bug::from_error` demotes a refusal), C-0876 (a fact
  step cannot return a refusal), C-0877 (a kind and attribute that
  disagree fail generation; replaces the retired C-0650). C-0845 and the
  fact-decode row of C-0670 are unchanged.
- Why: a fact is recorded, never refused; a type that cannot hold a
  refusal makes that a property of the signature, not of a runtime check.
- Cost: two attributes where there was one; converting a message between
  `(command)` and `(fact)` changes its option, its attribute and its
  handler's signature.

> **Superseded by 14.124 (ruled 2026-12-09):** the `refusal_status` option is removed; refusals are OK answers.

**14.111 A typed refusal may declare ABORTED.** The value is the owner's
ruling, 2026-11-16 (ctxloom's step 10b, question 3). How the kernel treats
it (below) is the implementing agent's reading of 14.37, confirmed by the
owner on 2026-11-18. Amends 14.52 and 14.82; follows 14.37.
- **The value.** `RefusalStatus` gains `REFUSAL_STATUS_ABORTED = 10`, its
  google.rpc.Code number, beside the six business-fatal statuses. A
  refusal message may declare it as its `(refusal_status)`; the generated
  refusal and the public helper read it as they read the others.
- **The class is the status's.** 14.37 holds: the status alone decides.
  An ABORTED refusal is "re-read and re-decide": returned at once to an
  outside caller, its typed refusal in the details as any refusal's is;
  a policy step refused with it is reloaded and run again under the
  capped backoff, then dead-lettered and alerted, never handed to the
  policy's Translate. A fact's handling still never refuses (14.72).
- **Why.** A caller that acted on a version it read (an etag) and finds it
  moved is told to re-read, with the typed refusal naming what moved;
  FAILED_PRECONDITION would tell it the state forbids the request.
- **Scenarios.** C-0617 gains the row of a typed refusal declaring ABORTED.

**14.112 (typed Diagnostic args)** was renumbered 14.114; see 14.114 at the end of this log.

**14.113 Wire formats are versioned by package; a store records the version that wrote it.**
Owner ruling, 2026-11-26. Amends 14.54 and 14.88. Design:
[wire-versioning.md](../wire-versioning.md). (The typed-args decision that
shared 14.112 with the licence was renumbered 14.114.)
- **The rule.** "The wire formats should have versions per format ... ship
  all supported/historical supported versions and map their old version to
  the deserialization, deserialize to the old version, and write the new."
  Every wire break gets a NEW proto package (`io.angzarr.v1` -> `v2`); each
  old package is kept FROZEN in the build, byte for byte.
- **The packages.** `io.angzarr.v0` is created as the frozen copy of the
  stored set (`EventPage`, `EventMeta`, `Snapshot`, `Cover` and what they
  contain) as angzarr 4d7ef35 / angzarr-project 9999733 wrote it, before
  `io.angzarr.v1` was renumbered in place at 3c301452 / c4b87ed. `v1` is the
  current package. A new package copies the whole stored set, so every
  version's decoder stands alone. Transient RPC messages are not stored and
  need no old copy.
- **The reader.** A reader decodes a row as the package its `wire` ordinal
  names and maps it, step by step, to the current types
  (`angzarr_proto::wire`); every write is current. Order of choice: the
  store's stamp (newer than the build: refused at open), then each row's
  ordinal, then, for a store with no stamp, shape detection of its rows, once,
  then refusal.
- **The stamp.** A store keeps `wire_stamp(oldest, newest)` and a `wire`
  column on each event and snapshot row. The store adapter writes the
  ordinal in the write's own transaction; nothing else writes it.
  An unstamped store (every store written before migration 0009, taskloom's
  27 among them) is detected by the shape of its rows when it is first
  opened by a build that has 0009, backed up first, stamped in the same
  transaction; a row of no known shape refuses the open and leaves the store
  as it was.
- **The gate.** `just contracts` refuses (a) any breaking change in a
  non-frozen package, against an absolute baseline (`proto/WIRE_BASELINE`)
  as well as the merge base, and (b) ANY change to a frozen package, by a
  digest manifest (`proto/FROZEN`) that can only grow.
- **Why.** A package's number said nothing once its fields moved under it:
  27 taskloom stores, written in the old numbering, decode under the new one
  wrongly or not at all, and nothing recorded which numbering a store was
  written in. The package is the unit of a break, and the store records it.
- **Cost.** A decoder per historical package stays compiled in until a
  later decision retires it; a store holds mixed versions after a
  legacy store is written to; the first open of an unstamped store scans
  every row once; a legacy store with pending outbox or dead-letter rows is
  refused until they are cleared (open question, see the design, section 4).
- **Scenarios.** C-0883 to C-0893 (`wire_versioning.feature`).

> **Amended (the owner's ruling, 2026-12-16):** the gate's (a) also refuses a removed or renamed message, enum, service or RPC: a type name is wire, since `Any` carries it in its `type_url`, and `WIRE_JSON` holds no delete rule (a rename, a delete and an add, passed it). `proto/buf.yaml`'s `breaking.use` is `WIRE_JSON` with `PACKAGE_MESSAGE_NO_DELETE`, `PACKAGE_ENUM_NO_DELETE`, `PACKAGE_SERVICE_NO_DELETE` and `RPC_NO_DELETE`; such a break is admitted only by moving the baseline with a dated draft. `wire-versioning.md` §5.

## Corrections

Facts the earlier passes or the design note got wrong:

- **C1. Facts-as-commands is not Event Modeling's translation pattern.**
  Event Modeling's translation brings external information in as events,
  read through views by a translator that then issues commands. The real
  analogue for "external facts ingested idempotently into a stream" is
  **Equinox's ingesters**, together with the inbox pattern in Wolverine and
  NServiceBus. (Plan item 4 and decision 1.7 originally cited Event
  Modeling.)
- **C2. KurrentDB has `MultiStreamAppend`** (25.1 and later). Known gap 8
  previously said KurrentDB has "no multi-stream transactions". The
  comparison is corrected in the [backlog](backlog.md)
  (GAP-2).
- **C3. Axon has no "decision commands" versus "notification commands"
  distinction.** Its command handlers are uniform. The site page
  `components/commands-vs-facts.md` claims otherwise, and must lose that
  section (backlog DOC-3).

> **Amended by 14.181 (the owner's ruling, 2026-12-22):** a row holding a reactor's kept state, a `Snapshot`, carries the `wire` stamp too; the outbox and dead letters stay without one (`wire-versioning.md` §3 and §4).

**14.112 The whole repository is Apache-2.0 OR BSD-3-Clause.** Owner ruling,
2026-11-20. Amends 14.57 and 14.58.
- **The rule.** The spec, docs site, protos, contracts and build images are
  `Apache-2.0 OR BSD-3-Clause`, at the user's option, under the root
  `LICENSE-APACHE` and `LICENSE-BSD` (the AGPL `LICENSE` is gone).
  `proto/` keeps identical copies for the buf module. The vendored
  third-party protos keep their own licences.
- No outside contributors exist (owner confirmed), so no consent is needed.
- The README, `site/package.json` and the pitch page say so.

**14.114 A Diagnostic's args are typed, and a wrapped cause is nested.**
Owner rulings, 2026-11-24. Amends 14.37.
- **The shape.** `Diagnostic { code (1); reserved 2 / "args"; repeated
  DiagnosticArg typed_args (3) }` and `DiagnosticArg { name (1); oneof value
  { string text (2); sint64 int (3); uint64 uint (4); Diagnostic nested
  (5) } }`. The args are a list, in the diagnostic's own order, so one
  value has one byte form.
- **Old bytes are dropped.** A reader of data written with the map (field
  2, no `typed_args`) yields the code with no args. There is no legacy
  decode path; new writers write only `typed_args`.
- **Typing goes only where real args exist.** angzarr-embedded writes a
  `coded_diagnostic::Diagnostic`'s args one to one (Str as `text`, Int as
  `int`, Uint as `uint`, Nested as `nested`, an argless cause still
  `nested`) and reads them back the same way; both conversions are public
  there (`DiagnosticToWire::to_wire`, `WireDiagnosticExt::to_report`). The
  router's and the coordinators' errors (`CodedError`, `Coded`) hold only
  string extras, so they write them as `text` args, unchanged in meaning.
  `ErrorInfo.metadata` stays a flat string map.
- **Flattening is for text.** A dead-letter line, `ErrorInfo` metadata and
  a fold failure's `cause` extras are the text pairs of 14.37's
  flattening (`Diagnostic.flat_args`): a number as its decimal text, a
  nested cause as its code under the arg's name and its own args under
  `<name>.<arg>`, recursively.
- **Why.** A cause flattened into names with dots loses its type and its
  boundary: a number cannot be told from text, a cause with no args cannot
  be told from a string, and a reader must re-parse `<name>.` markers. A
  consumer (a run layer recording why a step failed) reads the structure
  back as the error that produced it.
- **Cost.** A wire break for `Diagnostic` (field 2 retired); every reader
  of `.args` moves to `typed_args` or `flat_args`.

> **Superseded by 14.134 (ruled 2026-12-09):** Follow is removed; Subscribe is the broker-free fallback.

**14.116 Follow is bidirectional; its credit is an unsent bound refilled by flow control; it answers bare event books.**
Owner rulings, 2026-12-08, on follow-credit.md's questions. Design:
[follow-credit.md](../follow-credit.md). (14.115 is the claim-check
decision, on its own branch.)
- **The wire.** `rpc Follow(stream FollowUpstream) returns (stream
  io.angzarr.v1.EventBook)`; `FollowUpstream { oneof item { FollowRequest
  open; Heartbeat heartbeat } }`, `open` first and once, `Heartbeat {}`.
  `FollowRequest` gains `present` (14.117). Bidirectional from its first
  release, because presence needs an upstream heartbeat that crosses
  HTTP/2-terminating proxies (14.117); `tail.proto` was never released, so
  nothing breaks. Downstream is bare `EventBook`s, committed books and
  notice books alike; the owner: "all notices are packed into event books,
  just like events". No envelope.
- **Credit.** `FollowRequest.credit` is the number of books the writer may
  hold unsent for a follower, and nothing else; the per-join lease is
  deleted. HTTP/2 flow control is the refill: a follower that keeps up is
  never dropped; one that stops reading fills its channel and is dropped
  `RESOURCE_EXHAUSTED`, losslessly. The follower does not read while it
  holds `credit` unhandled pushed books.
- **The drop's key.** `DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW` (args
  `credit`, `name`; `RESOURCE_EXHAUSTED`), in the distributed
  `reasons.proto`: the ending means a follower that stopped reading, so the
  earlier credit-exhausted code is not reused for it.
- **The bound.** `credit` books plus the HTTP/2 window (and a proxy's
  buffers) in bytes, accepted; the window is the deployment's knob. The
  writer's own part is exact, which is what protects its memory.
- **Why.** The writer keeps no position (the follower catches up from its
  own marks), so a grant could say only "send more", which the
  connection already says. The lease made a healthy follower rejoin every
  `credit` books, each rejoin a Follow, a `ListStreams` per domain, a head
  read per stream and a fill. Grants could later ride `FollowUpstream` as
  a new arm without a break; flow control was chosen anyway, needing no
  writer state and no message. Not a `Grant` RPC: a capability to bind,
  routing affinity, a round trip per refill.
- **Cost.** No gRPC-Web or HTTP transcoding for Follow (Subscribe is the
  browser path); the bound past the writer is not one number.
- **Aligns with.** KurrentDB catch-up subscriptions and Kafka's fetch
  (client-held positions, flow control as backpressure); diverges, by
  design, from acked subscriptions whose server keeps the position.

> **Superseded by 14.134 (ruled 2026-12-09):** presence is not core and not events; `notices` come out of `EventBook`.

**14.117 Presence is a notice: transient, packed into event books, never persisted.**
Owner rulings, 2026-12-08, on notices.md's questions, working out the owner's direction
that a holder going up or down is an angzarr notice and not an event.
Design: [notices.md](../notices.md).
- **The messages.** Core's `types.proto`, beside `EventBook` (a separate
  file would cycle): `Notice { oneof kind { PresenceRoster roster;
  PresenceUp up; PresenceDown down } }`; `PresenceUp { subject;
  presence_id; holder; since }`; `PresenceDown { subject; presence_id;
  holder; end }`; `PresenceRoster { incarnation; present; state }`;
  enums `RosterState` (SETTLED, SETTLING) and `PresenceEnd` (ENDED,
  LAPSED, DROPPED, REVOKED, RELEASED). `EventBook` gains `repeated Notice
  notices = 5`, additive in `v1` (EventBook is outside the stored set).
- **Notice books.** The owner: "notices should be in the event books, if
  we need a new subscribe, it'll roll into the next version". A book with
  notices has no pages and no snapshot; its cover is the subject (a
  roster's, the domain alone). Four rules: never stored (every
  book-to-write path refuses one; a load never fills the field; checked by
  conformance), never placed (the receiving edge splits notice books off
  before the bus and hands them to `Registry::notices`), never replayed or
  forked, relays strip them. Accepted cost: the type no longer separates
  stored books from wire-only ones, so these rules are held by tests and
  conformance, not types. Subscribe carries notice books as they are.
- **Enforcement of "never stored" (ask B).** At the book-to-write paths
  (the store-transfer importer, any relay that writes) plus a conformance
  test. The store port takes pages only, so no store adapter gets a
  refusal of its own.
- **Correlation subscriptions (ask A).** They get no notices and no roster
  for now; only stream subscriptions (`StreamFrom`) do, until a use
  appears.
- **Scope and holding.** Per stream, filtered exactly as that stream's
  books. A Follow holds the covers in `FollowRequest.present` while it
  lives, gated by ownership and the `Present` operation. Presence is
  counted per subject; Up and Down carry the holder's name and Down its
  cause, so every reader permitted to read the stream sees the holder's
  identity.
- **Liveness.** An application-level `Heartbeat` on Follow's upstream,
  because presence must work through HTTP/2-terminating proxies, which
  answer PING themselves. Defaults, configurable: a heartbeat every 5 s, a
  lapse after 5 s more, a 15 s grace before Down; about 25 s in all. A
  rejoin inside the grace is invisible.
- **Reconnect.** Rosters first on every join, then changes; losing the
  call means unknown, not down; the roster replaces; after a writer
  restart rosters are SETTLING for one grace, then SETTLED.
- **Embedded.** One presence board per writer process, in angzarr-bus,
  shared by Follow, Subscribe and the kernel: `App::present`,
  `Registry::notices(domains, handler)` (its own registration, not a
  projector). An in-process holder cannot lapse (a tagged divergence).
  One board per writer process is a stated limit.
- **Why not an event.** A presence is true only while a call lives; a
  Down has no reliable writer; transport noise would run the pipeline and
  be retained forever; projectors never write; replays and forks would
  re-project false liveness; liveness is one process's observation and a
  stream is global.
- **Aligns with.** ZooKeeper's ephemeral nodes and Phoenix Presence
  (state on join, then diffs); from knowledge, not re-verified.

> **Note by 14.167 (ruled 2026-12-16):** the finding that an HTTP/2-terminating proxy answers PING itself, and so an application-level heartbeat is needed, stands: it is why the liveness API's `keepalive` mechanism is only for paths with no such proxy, and why its `heartbeat` mechanism exists (`liveness.md`). The Follow `Heartbeat` itself went with 14.134.

## The 2026-12-09 review (ruled 2026-12-09)

> **Ruled 2026-12-09.** Entries 14.118 to 14.134 are the owner's rulings
> of 2026-12-09, given item by item in a review of `review-packet.md`
> (items A1-A26 on decisions 14.78 to 14.109, B1-B10 on the 2026-10-16/17
> RPC removals, C1-C7 on Follow and notices, 14.116 and 14.117) and then of
> `conflict-modes-review.md` (decisions a1 to g3). Both reviews are fully
> ruled. The owner: "this review is absolutely going to be wire breaking".
> These entries record the rulings; the proto, feature and design-doc
> changes that carry them out come separately.

**14.118 The handler layer is removed; one event-handler interface;
process managers take events only, from many sources.** The owner's
rulings A1, the review's general rulings and the conflict-modes
review's e1 (the outbox), 2026-12-09. Reverses 14.78's
Q1 (the `io.angzarr.handler.v1` package); amends 14.31 (a PM's inputs) and
14.96 (projector sources).
- **No handler layer.** `io.angzarr.handler.v1` and the crate
  `angzarr-proto-handler` are removed entirely. Their messages move into
  `io.angzarr.component.v1`, beside the services that use them. Core
  `io.angzarr.v1` stays the shared data types.
- **One event-handler interface.** Anything handling an event has the same
  interface: policies, projectors and process managers all take one
  stream's `EventBook` (one or more pages). Each output names the event that
  caused it, so batching keeps derived ids and refusal callbacks working.
- **Every event handler may subscribe to more than one source.** Process
  managers handle events from multiple inputs; projectors already derive
  their sources from the events they name (`ProjectorDecl`).
- **Process managers handle EVENTS ONLY; they never take commands.**
  Deadlines arrive as events from a domain the scheduler fired a fact into
  (14.125); explicit starts and manual control go as commands to a domain
  whose events the PM subscribes to; refusals of commands a PM sent come
  back through the same refusal callback (`Translate`) policies use. A PM's
  `starting_types` are events.
- **A PM's outputs use the TRANSACTIONAL OUTBOX:** written atomically with
  the PM's own append (one component, its own store), published after; a
  re-run finds the stored outputs instead of re-deciding. This goes into
  the position-tracker and outbox design (audit findings B2, B3).
- A generic control domain is a future item (task `unstaffed-manifesto`),
  deferred until the PM-as-event-handler spec change lands.

> **Amended by 14.168 (ruled 2026-12-16):** a process manager's coordinator receives events as every event handler's does, but its business process is not called through an event-handler interface of its own: each event is wrapped as an always-accepted fact (`RecordTrigger`) and run through the aggregate pipeline's fact path (`CommandHandlerService.Record`). `ProcessManagerService` is gone. Its outputs are `Accepted.outputs`, written with its events and its source positions in one outbox write.

> **Amended by 14.194 (the owner's rulings, 2026-12-22 and 2026-12-23):** a transactional outbox is not required: a process manager's outputs are taken before its own events are recorded, or are written with them where its host composes a message outbox.

**14.119 One provenance oneof; commands and facts travel in separate
books.** The owner's rulings A2, A7 (facts), A22 (Deliver) and the
conflict-modes review's e1, 2026-12-09. Reverses 14.79 (ReactionDelivery
and `Deliver`) and 14.95's "facts keep arriving in a CommandBook"; amends
14.102.
- **No `ReactionDelivery`.** Event-handler outputs travel in the same books
  as a client's inputs, process managers' outputs included.
- **Commands in `CommandBook`, facts in REFERENCE BOOKS.** Both carry a
  provenance oneof; only commands carry `Handling`.
  - A command page's provenance: `{ client { optional Handling }; produced
    { causation, component, depth } }`. `Handling` (the expected sequence)
    exists only in the `client` arm, so a reaction cannot carry one: a
    shape, not a run-time check.
  - A fact page's provenance: `{ external FactOrigin; produced }`.
  - The page's id (`command_id`) is derived from whichever arm is set.
  - `produced.causation` is an `EventRef` (with its sub, 14.123);
    `depth` is the causation depth (14.126).
- **`Deliver` is removed.** `Handle` and `Record` (and their sync forms,
  14.121) accept either provenance. Who may claim `produced` is not the
  coordinator's concern ("enforcement isn't its concern"); it belongs to
  the deployment and auth layer.
- **A risk the deployment doc must name.** A forged `produced` provenance
  reproduces a real policy's derived command id and can pre-empt its output
  (deduplication answers DUPLICATE). Enforcement stays the deployment's.
- **Sequence and kind are independent.** Refusability defines a command; a
  refusable reaction is a command without a sequence; an unrefusable one
  should be a fact (14.126's warning catches it). Commands may still leave
  the sequence unset; most unset-sequence writes will be facts.
- **The causation moves out of the request** (into the page's provenance).

**14.120 Lost races, the caps and failed facts.** The owner's ruling A7,
2026-12-09, reconciled with the restored conflict modes by the
conflict-modes review (14.122). Amends 14.85 and 14.94; reverses 14.100's
non-retryable fact answer and 14.109's dead-lettered fact.
- **An explicit expected sequence goes back to the caller.** A lost race on
  a command with an explicit expected sequence is answered to the caller
  (ABORTED), not re-run on the new head; re-running on the new head is only
  for an unspecified sequence, and for the widened windows of 14.122.
- **At the cap, the outcome follows the delivery mode,** not "attended": a
  caller waiting for acceptance gets the response; fire-and-forget goes to
  the dead-letter queue.
- **Facts: senders SHOULD retry.** A fact cannot be refused structurally,
  so a failure means infrastructure trouble, answered with an
  infrastructure status.
- **Facts are never dead-lettered by angzarr,** even when they keep
  failing. The caller keeps the state and notices something is wrong;
  angzarr keeps no state about facts that did not process. It must LOG
  enough to diagnose each failure.
- **14.84 kept:** the race re-run cap is at least 1.

> **Amended by 14.195 (the owner's ruling, 2026-12-22):** a command or fact an event handler sent is dead-lettered only at a time limit its host set; until then it is sent again. A client's asynchronous command still goes to the dead-letter queue at the cap.

**14.121 Two verbs: Handle for commands, Record for facts; one RPC per
mode.** The owner's rulings A15, A22 and B6, 2026-12-09. Reverses 14.98
(one verb, `HandleInput`) and its goal that "moving from a fact to a
command should be relatively simple"; amends 14.105, 14.107 and 14.110's
"the wire stays one verb".
- **`Handle(command)`** answers accepted or refused; **`Record(fact)`**
  answers accepted only, so a refused fact is unrepresentable (14.91's
  reasoning carried to the RPC).
- **Easy conversion is not a design goal.** A fact and a command are
  different things; changing one into the other is a deliberate redesign.
- **One coordinator RPC per mode.** Commands: `Handle`, `HandleAsync`,
  `HandleSync`. Facts: `Record` and `RecordSync` only, with no async form:
  senders retry facts (14.120), which needs the sender to learn the
  outcome.
- **Sync stays separate RPCs,** not collapsed into a field. One answer
  shape (with 14.124's accepted | refused oneof); a synchronous projector
  failing after the commit fails the whole call UNAVAILABLE; projector
  names are required. Contract: a retry with the same id re-runs the wait.
- `causation` leaves the request; it lives in the page's provenance
  (14.119).

**14.122 The three conflict modes are restored, chosen per command and
enforced by the generator.** The owner's ruling A4 and the conflict-modes
review's a1, d1, d2, e1, e2, f1, f2, f3, f5 and g2, 2026-12-09. Reverses
14.92; amends 14.81 (the state no longer chooses), 14.93 and 14.94 (staleness
is a status, not a refusal) and 14.78's Q5.
- **The modes:** STRICT, AGGREGATE_HANDLES, COMMUTATIVE. 14.92's record
  gives no reason beyond "the handler always decides on current state".
  The old design's weak points are fixed, not copied: AGGREGATE_HANDLES
  lost its safety check with the nonce (14.78 Q5); COMMUTATIVE trusted a
  disjointness report the client library computed; `changed()` needed
  codegen in every language.
- **Selection (a1, f2, f3).** Each command names its mode in its
  `(command)` option (`conflict`, an enum); unset is STRICT, including a
  command that sends an expected sequence and names no mode (no system
  merges by default). With no expected sequence at all, the command
  appends, or re-runs, at the head (14.120). The `(state)` option is
  DROPPED: mode is per command, pairs are on events.
- **AGGREGATE_HANDLES is kept honest by its signature (a1).** Its generated
  handler takes a `Window` and can only return through `window.resolve(..)`;
  forgetting the window does not compile (Python: a library run-time check,
  an INTERNAL bug). No nonce, nothing on the wire. Only authors who choose
  AGGREGATE_HANDLES see a `Window`.
- **COMMUTATIVE is declared event-type pairs.** An event's proto options
  list the event types it commutes with. On a stale COMMUTATIVE command the
  coordinator calls `Handle` once, at the head, and accepts only if every
  (window event, command event) pair is declared commuting; an undeclared
  pair is a conflict, back to the caller (14.120). One implementation, in
  the coordinator: no fold, no `Replay`, no state markers, no schema, no
  per-language code. Precedent: NEventStore's `ConflictDetector`; deciding
  at the head with every pair declared is safer than NEventStore, which
  commits stale-decided events and treats different types as
  non-conflicting by default. To spare implementors, angzarr ships a prompt
  suggestion for an LLM to write the pair declarations. Not re-running
  `Handle` at the expected sequence and at the head and comparing the
  events (B2's first form), because it lets lost updates through: a blind
  "set X" decides identically at both yet overwrites the window's write.
  Not a fold or state diff, because of author complexity and because it
  "invites disparate implementations".
- **Aggregates only (e1, e2).** PMs take events only (14.118); the
  generator refuses modes or pairs on a PM. A process manager NEVER
  attaches an expected sequence to a destination: no system supports it,
  every expected-version mechanism (Axon `@TargetAggregateVersion`,
  Marten/Wolverine `Version`, ETag `If-Match`) is user-facing, and a PM's
  view of the destination is stale by construction. Conditions on the
  destination are its business rules, enforced by refusal. Reopened only on
  a real case.
- **Snapshots and the window cap (d1).** Nothing folds to the expected
  sequence any more, so the snapshot-at-or-below-E-1 bound, `ReadSnapshot
  { at_or_below }` and K-snapshot retention are dropped; loading is the
  normal newest snapshot plus tail for every mode. A window longer than N
  events is treated as stale (ABORTED, back to the caller); N is
  configuration, not proto, default 1000.
- **The head and races (d2).** An empty window is still a window; there is
  no mode change at the head. A lost race at the append widens the window:
  COMMUTATIVE re-runs `Handle` at the new head and re-checks pairs;
  AGGREGATE_HANDLES is re-called with the widened `Window`; STRICT with an
  explicit expected sequence goes back to the caller ABORTED (14.120). One
  cap, the race re-run cap; at the cap the outcome follows 14.120's
  delivery mode.
- **Keys (f1, g2).** Three reason keys, all ABORTED, none reusing a
  retired number: `EXPECTED_SEQUENCE_MISMATCH { expected, actual }` for
  stale, ahead and over the window cap alike (no separate "ahead" key: the
  caller's remedy is the same); `CONFLICT_NOT_COMMUTATIVE { window event
  types, command event types }`; `RACE_CAP_EXHAUSTED` (exists). The split
  is transient race against genuine conflict, as Axon and NEventStore have
  it.
- **Accepted merges are traced, not stored (f5).** An accepted stale
  COMMUTATIVE command is recorded in traces and logs only (mode, expected
  sequence, head, matched pairs); nothing on the event.
- **Dropped as superseded:** b1, b2, c1 (unit diffing, a state schema,
  per-language `changed()`), f4 (14.91's marker arms), f6 (a declared read
  set: `Handle` decides at the head), g1 (the `(conflict)` extension
  number), g3 (separate staleness refusals: staleness is a status, 14.124)
  and g2's schema keys.
- **Carried to the restoring change:** features, the guide and ONE example
  domain using COMMUTATIVE pairs, in the same commit, every embedded
  scenario bound or tagged; and a fix of the stale nonce comment in
  angzarr's `angzarr-embedded/src/decorated.test.rs`.

> **Amended by 14.196 (the owner's ruling, 2026-12-23):** e2 is replaced: a command an event handler sends MAY state an expected sequence (`Output.expected_sequence`), judged by the command's own mode. A mismatch comes back to the handler's refusal callback as `TargetMoved`; the command is never sent again with the same number.

**14.123 Upcasting may split an event; every event handler's contract.**
The owner's ruling A14, 2026-12-09. Amends 14.96 and 14.97.
- **Splits.** An upcast may SPLIT one event into several. Every event's
  identity is (sequence, sub); stored events are sub 0. The first
  sub-event (n, 0) also carries the sub-event COUNT; sub and count are
  absent on unsplit events (zero wire cost). The sub goes into `EventRef`
  and derived command ids, else two halves' outputs collide and one is
  deduplicated away.
- **One book.** All sub-events of a split travel in the SAME event book,
  consecutive and in sub order: bus delivery is not strictly ordered, and
  the book's page list is what guarantees it. A book with (n, 0) but not
  all its subs is malformed and refused.
- **Positions stay at the plain sequence;** n is passed only when all its
  subs are handled.
- **Precedent:** none found for a sub-sequence; Axon 5's `split(...)` gives
  the halves new identities; Young calls split and merge dangerous
  because of identifiers.
- **14.97's projector contract, generalised to every event handler:** no
  cross-stream order; a position is marked only after the handler answers
  success.
- **Merges are deferred.** The planned design is the merged event at the
  last sequence and no-ops at the others, which the coordinator filters but
  advances past. Any merge design must first solve the batch-boundary
  problem (a merge group split across books, snapshots or resume points).
- **Examples:** keep the ledger split (wallet, table), and ADD one
  deliberate multi-source example, a process manager.

**14.124 Business refusals are answers, not errors.** The owner's rulings
A13 and A5's follow-ups, 2026-12-09. Reverses 14.95; amends 14.82 and
14.102; supersedes 14.111.
- **The answer.** A handler's or a command's answer is OK with a response
  oneof: `accepted { events }` | `refused { typed refusal }`, the refusal
  being one arm of the command's refusal union (below). HTTP gateways
  answer a refusal 200 with the refusal body.
- **Statuses carry only non-business outcomes:** infrastructure trouble,
  bugs (an undeclared refusal included, INTERNAL), bad requests, a lost race
  on an explicit expected sequence (ABORTED, 14.120) and fact failures (an
  infrastructure status; the sender retries).
- **The split.** A status means "no business answer": generic handling,
  a retry may apply. An OK body means "the business answered": a refusal is
  final, never retried.
- **`refusal_status` is removed** (with it 14.111's ABORTED refusal
  status). Refusal callbacks (14.126) read the response body.
- **14.82 kept:** one message per refusal, no enum. Codegen emits a
  per-command refusal union, so clients match exhaustively; a refusal a
  command does not declare in `refuses` is a bug the coordinator reports
  (INTERNAL).
- **`ANGZARR_REASON_COMMAND_REFUSED` is removed** (A19): refusals are OK
  bodies, and the live-key checkers confirm no use.
- **Refusal metrics.** The coordinator emits its own (per command and
  refusal type), since status metrics no longer show refusals.
- Why: Wlaschin's split of domain errors from infrastructure errors;
  AIP-193's status model fits resource APIs, not deciding on current
  state.

**14.125 Scheduling is a domain.** The owner's ruling A11, 2026-12-09.
Amends 14.90.
- **The scheduler is a DOMAIN,** deployed with the application. A domain
  asks it for a timer or alarm with a COMMAND (set or cancel), which the
  scheduler may refuse (for example, a due time already past). Aggregates
  send no commands, so the request comes from a policy or PM reacting to
  the domain's event, listed in its `sends` (14.126).
- **Holding alarms.** The scheduler domain's projector (or procedure) holds
  armed alarms in a database or a cron implementation file. Triggering uses
  an existing scheduling artifact, not a hand-rolled timer wheel. The
  owner's lean: apalis, behind an adapter port so backends are pluggable;
  its licence, persistence and wasm32 story for embedded are unverified.
- **Firing.** When an alarm triggers, the scheduler fires a FACT only into
  the requesting domain, identified by (alarm, due) so a repeat lands once.
  The domain's standard fact handler may discard it (for example, a late
  alarm). Subscribers see only the events the domain records in response.
  PMs react to the event the domain records after the fact.
- **Each firing logs** a jaunty message with lyrics related to the time it
  fired, drawn from a lyrics compilation the owner states angzarr has
  permission to use; lyrics come from that compilation only, never written
  or recalled by an agent.
- Not coordinator-generated PM timers: proposed and rejected.

**14.126 Event handlers declare what they send; cycles are found at
generation and measured at run time.** The owner's rulings A10, A16, A21
and A12's check, 2026-12-09. Reverses the 2026-10-28 "no `sends`" ruling
(14.31, restated in 14.89); amends 14.99 and 14.104.
- **`sends`, in proto.** Each event handler that sends commands (policies
  and PMs) lists the commands and facts it emits, and keeps ONE refusal
  callback. Codegen narrows the callback's type to exactly the refusals of
  the sent commands, so matching is exhaustive with no hand-written bug
  branch. The coordinator refuses an unlisted output as a bug. Codegen
  checks `FactOptions.emits` against `sends`. Why removed originally:
  overhead and a wish for flexibility. Why back: codegen makes it cheap,
  and it lets codegen generate and validate a unified set of response
  types.
- **14.99 kept,** with an addition: no must-refuse rule (the narrowed
  callback enforces refusal handling by type); an empty `refuses` means
  cannot refuse; codegen warns by name on references outside the generated
  set; type references stay strings. NEW: codegen warns that a command with
  an empty `refuses` is "never refused: should this be a fact?" (a warning,
  not an error: an explicit-sequence "set" command is legitimate).
- **14.104 kept, all five items** (one reason enum per layer;
  `google.rpc.Code`; `Emit` optional with NO step cap; the SemVer reversal).
- **Cycles.** Codegen builds the component graph from `sends` and the
  subscriptions and WARNS on cycles (a warning, not an error: game loops
  are legitimate cycles). The provenance carries a causation depth (parent
  + 1), which the coordinator emits as a metric (alertable). The provenance
  carries NO data hash, and there is NO run-time "identical repeat" cycle
  detection: cycles are caught only by the static check, and runaways show
  in the depth metric.

**14.127 EventMeta's causation carries the input's provenance.** The
owner's ruling A19, 2026-12-09. Amends 14.102.
- 14.102 kept: `EventMeta.causation` is `oneof { CommandCause | FactCause
  }`. Both causes carry the input's id PLUS its provenance (external
  `FactOrigin` | produced { causation `EventRef` with its sub, component
  }), giving a full causation chain in the store.
- `FactCause.command_id` is `fact_id`.
- The coordinator owns its own descriptor checks; the router owns the
  cross-component `DUPLICATE_COMPONENT` (14.132).

**14.128 Subscribe catches up, then the coordinator swaps to the bus.**
The owner's ruling A23, 2026-12-09. Amends 14.105 and 14.106.
- **Kept:** Subscribe catches up from a resume point (one stream from a
  sequence, or one correlation with per-stream cursors); there is no
  store-wide position (no cross-stream order, 14.123). `GetEventBook` and
  `GetEvents` stay. `ListStreams` gains a DOMAIN FILTER. Subscribe gains a
  domain target (14.134).
- **The coordinator is the caller.** It catches an event handler up from
  the store (`ListStreams` + Subscribe), then SWAPS to the bus, integrating
  the catch-up with the bus-delivered standard mechanisms
  (per-(handler, stream) positions, at-least-once, marked only on success).
- **Invisible to business logic:** catch-up and live deliver the same
  `EventBook`s through the same interface.
- **Handover without gap or duplicate:** start the bus feed first, catch up
  to the head, drop anything at or below the stream's position.
- This feeds the held position-tracker design (R10).

> **Amended by 14.166 (ruled 2026-12-16):** the coordinator runs no catch-up pass at a start, a serve or a reconnect: an event receiver catches a stream up when an event of it arrives, reading it from its position first (`bus-interface.md` §16.4's fill). `ListStreams` answers each stream's head (`StreamHead`), for the coordinator's diagnostic of behind streams and its catch-up on request (`ReadinessAdminService.ListBehindStreams` and `CatchUp`), never for a start.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** `Subscribe` catches nothing up: it is sent what commits once it is open, and no stream is listed for it.

**14.129 Editions end; they are never deleted.** The owner's rulings A25
and B3, 2026-12-09. Amends 14.107 (deletion by enumeration, `EditionDeleted`
deleted).
- **Kept (14.86, 14.106, 14.107):** the parent is authoritative and knows
  nothing of forks; a fork point is the fork's own `EditionCreated`; a
  page's body is `oneof { event | MetaEvent }`; no automatic propagation
  (an unforked stream in an edition is `EDITION_NOT_FORKED`, an error
  status under 14.124).
- **`EditionEnded` comes back** as a `MetaEvent`, written into each fork
  when the edition ends: it is how event handlers (projectors and others)
  learn the edition is over. "Deleted" is not used: editions END
  (append-only, working in the default no-purge build). The admin RPC is
  `EndEdition`, not `DeleteEdition`.
- **Future, for data cleanup:** purging ended editions (and their
  `EditionEnded`s) under the `purge` feature.
- **What-ifs (B3).** No speculative or no-persist RPCs. Editions are the
  CHAIN what-if (fork, commands, `EndEdition`). A single-command what-if,
  and tests, call the business-logic component's pure `Handle` and discard
  the result. A possible tooling helper, not spec: compute the streams a
  command can reach (from `sends` and subscriptions) so a cross-domain
  what-if can fork them up front.

**14.130 The pre-1.0 renumber happens once.** The owner's ruling A17,
2026-12-09. Amends 14.100.
- **14.100 kept:** no reservations; contiguous renumbering before 1.0.
- **Once, at the end.** This review's renumber happens ONCE, at the end,
  as a single break crossed by one JSONL export and import (JSON uses
  names, which survive renumbering); never piecemeal.
- **From 1.0,** removed field numbers are reserved (standard protobuf
  practice).
- **Known risk:** an old store read by a renumbered binary misreads
  silently; the only guard before 1.0 is export before upgrade.

**14.131 Comments state the contract, briefly.** The owner's ruling A20,
2026-12-09. Refines 14.103 and 14.109's comment rule.
- No narrative in proto. A proto comment says what the thing is plus a
  SHORT statement of any contract a caller relies on (may be slightly more
  than one line, never long), with a link to the design doc. Anything
  longer-form goes in markdown in the repository (`docs/design/*.md`).

**14.132 Items kept, with their additions.** The owner's rulings A3, A6,
A8, A9, A12, A18, A24 and A26, 2026-12-09.
- **A3 (14.80):** child readiness is grpc.health SERVING on the
  host-chosen socket, with no handshake line.
- **A6 (14.83), reworded "a compensation is a fact":** it is never
  refused. "An undo may only target a fact" was confused wording.
- **A8 (14.87):** one required `component_name`, no per-kind default
  formula. Generation also refuses two components with the same name in
  one application.
- **A9 (14.88):** no breaking-gate exception file (deliberate breaks move
  the baseline); `program_version` is any string, compared exactly (the
  SemVer refusal stays reversed, 14.104); standard gRPC codes for
  readiness; `DUPLICATE_COMPONENT` is owned by the router at run time,
  beside A8's generation check.
- **A12 (14.91):** no boolean switches. A fact is its own declaration
  (`(fact)` / `FactOptions`); PMs declare `starting_types` (events,
  14.118); command or fact is a oneof, the split now moving up to
  `CommandBook` against the reference book (14.119). The owner called
  facts as their own type a good update to the state of the art.
- **A18 (14.101, 14.107 part):** a dead letter's `why` is `oneof { refusal
  | Diagnostic reason | transport }`; replay is "as is" only (an
  explicit-sequence race loser replays and loses again: resubmit instead,
  14.120); descriptors require `domain`; state is named by `type_name`;
  `PayloadStorageType` and envelope metadata stay cut.
- **A24 (14.106 part, 14.107 part):** DLQ admin answers plain results;
  failures are statuses. `DEAD_LETTER_STORE_UNAVAILABLE`,
  `DEAD_LETTER_NOT_FOUND` and `DEAD_LETTER_QUERY_INVALID` MOVE from
  `DistributedReason` to core `AngzarrReason` (embedded serves DLQ admin
  too).
- **A26 (14.108):** the official CloudEvents proto (`io.cloudevents.v1`,
  Apache-2.0) is vendored, keeping its licence header plus a provenance
  note (upstream repository and version); publishing triggers only on the
  exact full type name `CloudEventsResponse`; the child socket path is at
  most 103 bytes (portable `sun_path`).

**14.133 The 2026-10-16/17 RPC removals are ratified.** The owner's
rulings B1-B10, 2026-12-09, B1, B2, B3, B4 and B6 each ruled one at a time.
- **B1:** facts-as-commands (1.7) is reversed by 14.119, 14.121 and
  14.132's A12. There is NO raw-write path ("a determined operator can do
  it, but we're not going to support it"). Repairs: a fixed handler and a
  repair fact through `Record`; broken stored events: upcasters (14.123);
  bulk moves: offline JSONL export and import (14.130).
- **B2:** `Replay` stays deleted; it is not needed (COMMUTATIVE, 14.122).
- **B3:** no speculative RPCs (14.129).
- **B4:** the compensation channel stays removed (no `HandleCompensation`,
  no `undoes`/`compensates` options, no `SagaCompensationFailed` or
  escalation). The SENDER decides compensation; refusals go to the sender's
  refusal callback (14.126, 14.132's A6).
- **B6:** one coordinator RPC per mode (14.121).
- **Superseded or ratified:** B5 (request wrappers; 14.118), B7 (the
  projector's `HandleAsync` rename; 14.118's one event-handler interface),
  B8 (`Synchronize` removed; `GetCorrelatedEvents` and edition admin kept),
  B9 (the handler's answer; 14.118, 14.121, 14.124). B10: pass 6's "all
  decided by the user" covered only D1-D11; the removals are ratified by
  this review instead.

> **Amended by 14.135 (ruled 2026-12-09):** the in-process bus is parked; NATS (JetStream) is THE bus for embedded, in-process and cross-process alike.

**14.134 Follow is removed: NATS is the default cross-process transport
for embedded, Subscribe the broker-free fallback; presence is not core.**
The owner's rulings C1-C7, 2026-12-09. Supersedes 14.116 and 14.117.
- **C1.** NATS is the DOCUMENTED DEFAULT for multi-process embedded (an
  angzarr-embedded decision, not a ctxloom-specific one), chosen with
  hesitation about requiring a third party. The in-process
  bus stays the default (wasm-safe, no dependency); NATS is an opt-in bus
  adapter crate implementing angzarr-bus's transport port and passing its
  contract suites. A minimal `Subscribe` is the broker-free FALLBACK and
  the browser path: it gains a domain target; catch-up then live (14.128);
  no presence; no credit protocol beyond HTTP/2 flow control. Follow and
  its duplicate `ListStreams` are removed.
- **Presence is not events** (the owner's ruling), and not core: where
  NATS is used, NATS KV with a TTL. `notices` come out of `EventBook`.
- **Superseded by C1:** C2 (credit and drop: Subscribe keeps HTTP/2 flow
  control and the lossless slow-subscriber drop, no credit protocol), C3
  (notices out of `EventBook`; presence non-event and non-core), C5, C6
  (14.116 and 14.117) and C7's questions 1-6.
- **C4, C7-8.** The unreviewed merge is NOT accepted after the fact; it is
  superseded by C1. `angzarr-proto-transport-tail` is DELETED.
  `angzarr-store-remote` is RESHAPED into the broker-free `Subscribe`
  fallback client (licence group B, owner-ruled). The new NATS adapter
  crate (for example `angzarr-bus-nats`) is group B; its `licences.tsv`
  row comes before its code.
- **C7-7.** angzarr's `docs/design/remote-tail.md` and this repository's
  `follow-credit.md` are deleted in the same change that removes Follow;
  ONE new design doc in this repository's `docs/design/` covers
  cross-process delivery in embedded (NATS default, Subscribe fallback,
  14.128's catch-up and swap, presence non-core, running `nats-server`).
- **Deployment.** The owner confirms the ctxloom daemon's supervisor can
  run `nats-server`, so ctxloom uses the NATS default.

> **Note by 14.167 (ruled 2026-12-16):** angzarr's one liveness API is `liveness.md`, its application-level heartbeat one of its mechanisms (a lease renewed by its holder and expired by its watcher). Presence where NATS is the bus stays NATS KV's TTL, a broker's own lease, not that mechanism; presence and admin registrations stay out of events.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** `Subscribe` is live only; history is `GetEvents`'.

**14.135 The in-process bus is parked; embedded's bus is NATS.** The
owner's later ruling, 2026-12-09. Amends 14.134's "the in-process bus
stays the default".
- **NATS (JetStream) is THE bus for embedded**, in-process and
  cross-process alike, for now. The in-process bus is parked, not developed
  further.
- **Subscribe stays** (with its domain target) the broker-free catch-up
  path and the browser path (14.128).
- **The bus interface stays clean and broker-neutral:** angzarr-bus's
  transport port must keep fitting NATS, an in-process bus, Kafka,
  RabbitMQ and the like, so another adapter can be added without changing
  the port. Only the NATS adapter is built for now.
- **wasm32:** embedded's core stays wasm-clean behind the transport port;
  the NATS adapter is a native-only crate the application wires in. The
  wasm gate keeps proving the core compiles; a wasm application has no bus
  until one is needed.
- **Tests:** for now a test fixture spawns a pinned `nats-server` binary
  (one per test process, random port, temporary JetStream directory),
  fetched by a `just` recipe and installed at the same pin in CI. This is
  not the long-term approach; it stands until a better one is ruled.

> **Amended by 14.171 (ruled 2026-12-16):** the in-process bus is not parked: it is one of embedded's three configurations (sync inline, driven; async in-process, served; NATS, served), and with NATS the demonstration that a host switches transports with one configuration call. The port stays broker-neutral and typed: a byte transport encodes and decodes inside it, through a codec generated per application. "No bus wired, no processing" goes: a runtime with event receivers has a hub, and a wasm application runs them driven.

**14.136 A process manager's own events are caused by an event:
EventMeta.causation's event arm, EventCause.** The owner's ruling and its
follow-ups, 2026-12-10. Amends 14.102 and 14.127 (an event's causation is
its producing input) for process managers, which take events only
(14.118).
- **A third arm.** `EventMeta.causation` gains `EventCause event = 6`,
  additive against spec/20261209-draft: a oneof's arms share EventMeta's
  numbers, and 3 to 5 are its other fields.
- **No duplicated data.** `EventCause { Produced produced = 1; }`: its
  `produced.causation` (an EventRef) names the causing event's stream and
  sequence, part included; `component` is the process manager's name and
  `depth` the causing event's depth + 1. It carries no input id: a process
  manager is deduplicated by its position on the source stream.
- **Each event names its page.** A process manager's answer gives each of
  its events the Sequence of the handed page that caused it, as a policy
  Output's `cause` does (14.118): `ProcessManagerResponse.causes`, one per
  event, in order. The coordinator stamps each event's EventCause from it,
  so the pages of one process manager write share correlation,
  recorded_at and program_version but not their cause.
- **Translate.** An event a process manager answers from its refusal
  callback is caused by the event that caused the refused command.
- Scenarios C-1077 and C-1062; `docs/design/identity-and-streams.md`
  §5.4, `docs/design/process-managers.md` §2.

> **Amended by 14.168 (ruled 2026-12-16):** a process manager's events name no cause in its answer: each Record wraps one trigger, which the coordinator stamps as every event's EventCause. `ProcessManagerResponse.causes` and the pairing of 14.141 are gone.

**14.137 The refusal callback RPC is ReactToRefusal.** The owner's ruling,
2026-12-10. "Translate" did not say refusal: the RPC hands a policy or a
process manager the typed refusal its command received.
- `PolicyService` and `ProcessManagerService`'s `Translate` is
  `ReactToRefusal`; `TranslateRequest`, `TranslateResponse` and
  `ProcessManagerTranslateRequest` are `ReactToRefusalRequest`,
  `ReactToRefusalResponse` and `ProcessManagerReactToRefusalRequest`.
  Field numbers are unchanged, so buf's WIRE_JSON check passes; the gRPC
  method paths change, so a caller of the old name is answered
  UNIMPLEMENTED.
- No reason key or option was named for it.

> **Amended by 14.168 (ruled 2026-12-16):** `ProcessManagerService` and `ProcessManagerReactToRefusalRequest` are gone; a refusal of a process manager's command is wrapped as the fact `RecordRefusal` and recorded through `CommandHandlerService.Record`. `PolicyService.ReactToRefusal` is unchanged.

> **Amended by 14.196 (the owner's ruling, 2026-12-22):** the RPC is `HandleRefusal`; `ReactToRefusal` is deprecated and never called.

**14.138 The CQRS principles the primer states.** The owner's rulings
P1 to P7, 2026-12-10 (research: the CQRS principles gap review).
- **P1, intent plus result.** Every event is named in the past tense for
  what happened and carries its intent fields plus the resulting value of
  each attribute it changed (`FundsDeposited { amount, bankroll_after }`);
  never the whole state, never private fields. A consumer applies a result
  only if the stream sequence is newer than the one it holds. Anything
  leaving the system carries state plus a version. Held by guidance and an
  LLM review prompt (`docs/guide/state-and-conflicts.md` §10), not a
  generator gate. Why: duplicate delivery is then harmless, and intent
  keeps commuting pairs judgeable.
- **P2, system availability.** System availability overrides component
  reliability. Aggregates never read projections: what lives in the
  angzarr system reaches them as events, facts or command context. An
  outside read is bounded (a timeout and a fast fallback: refuse or
  UNAVAILABLE).
- **P3, delivery.** Four principles: delivery is at least once; the store
  is the log, so nothing is written to two places; a projector
  deduplicates by (stream, sequence) in the same write as its read model;
  an outbound side effect is keyed by the event id.
- **P4, integration events.** No raw aggregate event leaves the system;
  what goes outside comes from a projector (or other internal event
  reader) whose business code maps events to its own versioned integration
  events, state plus version. CloudEvents is one transport, not the only
  one. Inside, aggregates talk through policies.
- **P5 and P6.** Process managers take events only and send through an
  outbox; policies are stateless. History is ended, superseded or
  shredded, never deleted; crypto-shredding is the erasure approach, to
  land before personal data is stored.
- **P7.** Per-stream order only, deduplication forever; additive event
  evolution, tolerant readers, upcasters; causation and correlation;
  commands name an intent; the aggregate is the consistency boundary, a
  rule across streams a process manager's; outbound side effects keyed by
  event id; deterministic handlers; temporal queries rest on an immutable
  per-stream history. Read models are GENERALLY disposable: a projection
  over a very long history may be impractical to rebuild, and salvaging it
  is the projector's business logic. A bounded context holds several
  aggregates (Evans; Vernon).
- Applied in the site's primer, Patterns Reference, glossary, component
  and feature pages, FUTURE.md, `cloudevents.md` and the developer guide.

**14.139 "Domain" is "aggregate", cut as spec/20261210-draft.** The owner's
ruling, 2026-12-10 ("we rename now"). Angzarr's "domain" was DDD's
aggregate type, one named aggregate with its own streams; readers who know
DDD read "domain" as the whole business or a bounded context.
- **The wire.** `Cover.domain` is `Cover.aggregate`; `AggregateDecl`,
  `ProcessManagerDecl`, `EventConsumer`, the aggregate and process-manager
  descriptors, the upcaster request, `ListStreamsRequest` and the DLQ
  admin request carry `aggregate`; `input_domains` and `output_domain` are
  `input_aggregates` and `output_aggregate`; `DomainFrom` is
  `AggregateFrom` (`SubscribeRequest.aggregate`), the HTTP paths following.
  Field numbers are unchanged, so the wire bytes are; JSON names change.
- **Reason keys,** numbers kept: `UPCASTER_UNKNOWN_DOMAIN`,
  `UPCASTER_OTHER_DOMAIN`, `POLICY_NO_OUTPUT_DOMAIN`,
  `POLICY_COMMAND_UNKNOWN_DOMAIN`, `NO_INPUT_DOMAIN` and
  `DESCRIPTOR_NO_DOMAIN` end in `_AGGREGATE`; every `domain` arg is
  `aggregate`.
- **Names and words.** Component names stay `agg-{aggregate}`; policies
  are named over aggregates. The label is `angzarr.io/aggregate`, the DLQ
  topic `angzarr.dlq.{aggregate}`. Plain-English and DDD "domain" (the
  business, domain logic, DDD domain events) keeps its word; the glossary
  says a DDD domain is the whole business, a bounded context one model's
  boundary holding several aggregates, an angzarr aggregate DDD's
  aggregate type, and a root an aggregate instance. The frozen
  `io.angzarr.v0` keeps `domain`. Client-library names (`DomainClient` and
  its constants) and other repositories' module names are theirs to move.
- **The break.** JSON names change, which `buf breaking` (WIRE_JSON)
  refuses, so this and 14.140 to 14.142 are one deliberate break: the
  baseline moves with a new dated draft, `spec/20261210-draft`
  (`wire-versioning.md` §5). Earlier entries of this log keep the word
  they were written with.

**14.140 A policy's ReactToRefusal answers React's shape.** The owner's
ruling, 2026-12-10. Amends 14.89 and 14.126 and the one-fact refusal path
(decision 46 #5).
- `PolicyService.ReactToRefusal` returns `ReactResponse`: outputs,
  commands or facts, to any aggregate the policy's sends lists, each a
  root, a payload and its cause (the triggering event). They are checked,
  addressed (by the aggregate their type's declaration names) and stamped
  as React's: a derived id, the trigger's edition and correlation,
  produced provenance. `ReactToRefusalResponse` is gone.
- A compensation back to the source is an output like any other, so the
  source's fact must be in the policy's sends. React still sends to the
  one destination; generation narrows React's return to the destination's
  sends entries and the refusal callback's to all of them. A source
  taking no fact no longer fails generation (C-0799 retired).
- Scenarios C-0979, C-0833, C-0980, C-0616, C-1076, C-0971, C-0608,
  C-1042, C-1043 and C-1078; `policies.md` §2 to §6.

> **Amended by 14.180 (the owner's ruling, 2026-12-18):** React is no longer narrowed to a destination's sends entries: a policy declares no destination, and React and the refusal callback each answer any entry of its sends. C-1078 reworded.

> **Amended by 14.196 (the owner's ruling, 2026-12-22):** the RPC is `HandleRefusal`, its answer `HandleRefusalResponse`: outputs and an optional state, which a policy leaves unset.

**14.141 A process manager's answer pairs each event with its cause; a
bad cause is a bug.** The owner's ruling, 2026-12-10. Amends 14.136.
- `ProcessManagerResponse.events` is a list of `ProcessManagerEvent {
  event, cause }`: each event carries its own cause, as an Output does.
  The parallel `causes` list is gone: the owner rejected the positional
  coupling.
- `ANGZARR_REASON_CAUSE_NOT_IN_BOOK` (47; INTERNAL; args `component`,
  `stream`, `sequence`): an answered event or output whose cause is unset
  or names a page the handed book does not hold. A policy's Output had the
  same gap and takes the same key. Malformed output is the handler's bug:
  nothing appended, nothing sent, the book dead-lettered and alerted, and
  the trigger follows the handler-failure rule (C-0978). Scenarios C-1079
  (a process manager) and C-1080 (a policy).

> **Amended by 14.168 (ruled 2026-12-16):** `ProcessManagerEvent` is gone: one Record has one trigger, the cause of each of its events. ANGZARR_REASON_CAUSE_NOT_IN_BOOK holds for a process manager's outputs (`Accepted.outputs`), whose cause must be its trigger.

**14.142 Aggregate subscriptions span editions; editions fork from
editions.** The owner's rulings R4 and its addendum, 2026-12-10. Amends
14.107 and 14.128.
- A Subscribe to an aggregate with no edition covers EVERY edition,
  main and each named one, including editions forked after the
  subscription opened; each book's cover names its edition. An edition's
  stream delivers its own pages, from its EditionCreated; the coordinator
  starts delivering it when it records or sees that EditionCreated
  (C-1081).
- `AggregateFrom.edition` (a `OneEdition`, name unset for main) subscribes
  to one edition only, each stream read as the edition reads it (C-0955).
- An edition's timeline is its ancestors' history up to each fork point,
  then its own. `ForkStreamRequest.parent` forks a stream from another
  edition that holds it (unset is main; one that does not is refused
  ANGZARR_REASON_EDITION_NOT_FORKED), and `EditionCreated.parent` records
  it. Reads and one-edition subscriptions walk back through the ancestors
  (C-1082, C-1083, C-1084). `queries-and-subscriptions.md` §6,
  `edition-meta-events.md` §1 and §5.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** an aggregate or an edition is followed live only: an edition's stream is sent from its EditionCreated where that commits after the subscription opened, and no ancestor is walked.

**14.143 A denied caller is PERMISSION_DENIED.** The owner's ruling R5,
2026-12-10. EndEdition and ListStreams answer a caller not allowed the
call PERMISSION_DENIED, as every other denial; ListStreams never answers a
denied caller an empty list (C-1085, C-1086).

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** a subscription names no stream but its one target; a root the caller may not see is still refused, and a wider target leaves out what the caller may not see.

**14.144 An ended edition's stream may be purged.** The owner's ruling R6,
2026-12-10. In the build variants with purge, an ended edition's stream is
purged as any stream is; its EditionEnded is no bar (C-1087). The default
build has no purge.

**14.145 A refusal callback's outputs take their ids from the refused
command.** The owner's ruling "Output IDs", 2026-12-10. Amends 14.140 and
the refusal outputs of 14.141's process managers.
- The index-th output a refusal callback (a policy's or a process
  manager's ReactToRefusal) answers has the id UUIDv5 under
  ANGZARR_COMMAND_NAMESPACE of (the refused command's id, the component,
  the index), not of (trigger, component, index). Under the trigger, the
  callback's output i and React's output i of the same trigger shared one
  id, so a compensation to a stream React's output had reached was
  answered DUPLICATE and never recorded.
- Causation is unchanged: EventCause and produced provenance still name
  the trigger event. No wire change.
- `identity-and-streams.md` §3.3 and §7.4, `policies.md` §4,
  `process-managers.md` §5; scenarios C-0980 and C-1088.

**14.146 Every answer is checked against its declarations; the descriptor
is always generated.** The owner's ruling "Run-time declaration checks",
2026-12-10 (research `runtime-declaration-checks.md`). Amends 14.42,
14.75, 14.102 and 14.124.
- The coordinator checks every answer against the registered descriptor,
  per command and per fact, always, with no setting that turns a check
  off: what is configurable is the reaction (the existing bug setting),
  never the detection. Not a development mode, because an undeclared event
  is stored forever while a refused input can be sent again after a fix.
- `ANGZARR_REASON_UNDECLARED_EVENT` (48; INTERNAL; args `component`,
  `input_type`, `event_type`): an event a command's or a fact's emits
  does not list, or one that is not a process manager's own.
  `ANGZARR_REASON_UNDECLARED_REFUSAL` and `ANGZARR_REASON_UNDECLARED_OUTPUT`
  stay: three keys, one behaviour, the component's existing fatal-bug
  path (a waiting caller answered, an input nobody waits for
  dead-lettered and alerted, as `ANGZARR_REASON_FOLD_FAILED_EMITTED`; an
  event handler's book by the bug rule, C-0978).
- `emits` is required, as `refuses` and `sends` are: empty means the input
  records no events, never "any of the aggregate's events".
- Additive descriptor fields: `CommandDescriptor.emits`, `FactDescriptor`
  and `AggregateDescriptor.facts`, `ProcessManagerDescriptor.events` (its
  own events, the events it folds); `AggregateDescriptor.events` lists
  every event of the aggregate, those it folds and those its commands and
  facts emit, not only the commuting ones. No wire break.
- Following R9, the descriptor is always the generated one: the spec no
  longer lets business code write its own. Hand-written code registers
  against its component's generated descriptor.
- The answer's program version is compared before any declaration, so an
  answer from another build is `ANGZARR_REASON_PROGRAM_VERSION_MISMATCH`,
  never an undeclared answer.
- Scenarios C-1089 to C-1094, C-1034, C-1035 and C-0716;
  `component-descriptors.md` §2 to §4, `component-options.md` §6 and §7,
  `reason-keys.md` §10.21 and §10.31.

**14.147 A fact its destination cannot record is parked, not stalled.**
The owner's ruling "Fact stall", 2026-12-10. Amends 14.120; the second
exception to "facts are never dropped", beside Q4's ended edition.
- A well-formed fact an event handler sent, which its destination cannot
  record because of the destination's own bug (a fatal bug status under
  any key but the fact's own badness: an undeclared event, a fold that
  fails, a handler error), is retried under the retry policy. When the
  retries run out it is dead-lettered on the destination's side
  (`angzarr.dlq.{destination aggregate}`, payload `rejected_fact`, reason
  as last answered, source_component the destination aggregate) and
  alerted, and the sender's position moves on: its trigger is not
  dead-lettered and its bug setting does not apply.
- The fact is parked, not lost: a replay after the fix re-sends it through
  Record with its fact_id and provenance, and it is recorded (APPLIED, or
  DUPLICATE if it already was).
- Not the Q9 case: a malformed fact, or one no handler takes, is still
  rejected at Record as the sender's bug. Infrastructure trouble, an
  unforked stream and a lost race leave the fact retried without end, as
  before: nothing in the destination needs a fix.
- Wire: `AngzarrDeadLetter.rejected_fact` (10, a ReferenceBook),
  additive. Scenarios C-1095, C-1096, C-1097; `command-handling.md` §3,
  `dead-letters.md` §1, §2, §6 and §7, `dlq-admin.md` §4.

> **Amended by 14.195 (the owner's ruling, 2026-12-22):** with no time limit set by its host, a fact is sent again for as long as it takes, the destination's bug included; the letter and the sender's going on are what happens at that limit.

**14.148 No cause stalls a fact's sender for ever.** The owner's ruling
"Fact stall, all causes", 2026-12-10. Amends 14.120 and 14.147.
- Every well-formed fact an event handler sent that cannot be recorded is
  eventually dead-lettered as rejected_fact and alerted, and the sender's
  position moves on. Only the bound differs by cause:
  - the destination's bug (14.147): the short bound, the retry policy's
    cap;
  - a transient cause, an unreachable destination (UNAVAILABLE and the
    other retryable statuses), a lost race at the race re-run cap, or a
    stream not forked in the edition (EDITION_NOT_FORKED): a LONGER
    bound, delayed retries with growing backoff and jitter up to a
    maximum delay, until the fact retry window has passed, as
    NServiceBus's delayed retries follow its immediate ones. An outage
    that ends within it costs only the delay, with no dead letter.
- Both bounds are the sending event handler's configuration in its
  coordinator, beside on_policy_bug, each with a default; a transient
  window no longer than the short bound's is refused at start. No wire
  field.
- A transient dead letter names the sending handler as source_component;
  a bug's names the destination aggregate. A redrive re-sends the fact
  through Record and records it once the destination is reachable or the
  stream forked.
- Unchanged: a client's fact is never dead-lettered; a fact to an ended
  edition is skipped (Q4); a malformed fact is the sender's bug (Q9).
- Scenarios C-1098 and C-1099, with C-0977 and C-1051 amended;
  `command-handling.md` §3 and §4.

> **Amended by 14.195 (the owner's ruling, 2026-12-22):** there are not two bounds: a sender goes past a fact only at the one time limit its host set, and by default there is none.

**14.149 The fact retry window's defaults.** The owner's ruling,
2026-12-10. Completes 14.148: the window is 24 hours by default, and the
delay between attempts grows to at most 15 minutes by default. Confirmed
with it: a window no longer than the short bound takes is refused when
the coordinator starts, and a transient dead letter names the sending
handler as its source_component. `command-handling.md` §3.

> **Amended by 14.195 (the owner's ruling, 2026-12-22):** there is no 24-hour window and no 15-minute delay: no time limit by default, and the waits grow to at most 120 seconds.

**14.150 A root field names an input's stream; roots are typed.** The
owner's ruling R9 detail, 2026-12-10: `rooted_by` moves into the proto.
- `(io.angzarr.v1.root)`, a bool FieldOptions extension (50112), marks the
  one field of a command or fact that names its stream. A `string` field
  is a natural key, the root `compute_root(the type's aggregate, key)`;
  an `io.angzarr.v1.UUID` field is the root itself. Another type, a
  repeated or map field, a oneof member, two marks, or a mark off a
  command or fact fails generation. A bool, not a message: the field's
  own type carries the kind, so the mark needs nothing else.
- Typed roots: generated senders derive a rooted type's root from its
  field and take no root; an unrooted type takes a typed root of its
  aggregate, never bytes. Output.root and Cover.root stay on the wire,
  filled by generated code.
- The coordinator checks every input of a rooted type, whoever sent it,
  after upcasting and before business code:
  `ANGZARR_REASON_NOT_ITS_STREAM` (49; INVALID_ARGUMENT; args `stream`,
  `input_type`, `key`). Business-blind, it reads the field by number, so
  `CommandDescriptor.root` and `FactDescriptor.root` carry a `RootField
  {number, kind}`. The check is the coordinator's, not the router's
  (14.102), so it holds for every language and for hand-written code.
- Additive. Scenarios C-1100 to C-1107; `component-options.md` §15.

> **Amended by 14.179 (the owner's rulings, 2026-12-18):** `Output.root` is replaced by `Output.cover` (a Cover, field 5; 1 reserved); generated code fills its root.

> **Amended by 14.180 (the owner's ruling, 2026-12-18):** the (root) field is kept; its role is to fill the Cover's root in generated code and to let the coordinator check that a payload agrees with the stamped Cover.

**14.151 A failing refusal callback dead-letters the refused command it
was handed, one core message.** The owner's rulings, 2026-12-10. Amends
14.89, 14.118 and 14.140.
- When an event handler's ReactToRefusal fails (an error status,
  ANGZARR_REASON_NO_REFUSAL_HANDLER among them) or answers what fails the
  coordinator's checks, the dead letter carries what it was handed: the
  trigger's book, the refused command as sent and the typed refusal. A
  redrive hands it back to the same component through ReactToRefusal, so
  exactly the callback that failed runs again. Its outputs' ids derive
  from the refused command's (14.145), so a redrive sends nothing twice.
- The causes in its answer are still checked against the trigger's book
  (14.141); only the letter's body changes. Neither the trigger's book
  alone (which cannot re-run the callback) nor the refused command alone
  (which re-sends the command, not the callback) is enough.
- One message, in core: `io.angzarr.v1.RefusedCommand` (trigger 1,
  command 2, refusal 3, instance 4). Named for what it is, a refused
  command with its refusal and its cause, not for the call that hands it
  (it is also a letter's body) and not a "Book" (it is no stream's
  book). `PolicyService.ReactToRefusal` takes it directly, and
  `AngzarrDeadLetter.rejected_refusal` (11) holds it.
  `io.angzarr.component.v1.ReactToRefusalRequest` is gone: no copy is
  kept by hand.
- A process manager's failing callback leaves the same letter.
  `RefusedCommand.instance` names the instance's stream, set only for a
  process manager. `ProcessManagerReactToRefusalRequest` stays as a thin
  wrapper, `refused` now the RefusedCommand, because its `history` and
  `recorded_at` are read for the call and not kept: a redrive loads the
  instance's stream afresh rather than replaying a stale history.
- The break. Changing PolicyService.ReactToRefusal's request type and
  ProcessManagerReactToRefusalRequest.refused's type breaks the component
  package's wire, which `buf breaking` refuses. It is allowed before the
  first release, by the owner, and crosses as a deliberate break: the
  baseline moves with a new dated draft (`wire-versioning.md` §5). The
  dead letter's variant is additive.
- Aligns with: NServiceBus, which moves the failed message itself, whole
  with its headers, to the error queue, and whose ServiceControl retry
  sends it back to the endpoint that failed; and MassTransit, which
  moves the faulted message as it was received to the endpoint's
  `_error` queue, to be moved back to its input queue. In both, the
  letter is the input of the handler that failed, so a redrive re-runs
  that handler and nothing else.
- Cost: one more payload variant for every dead-letter consumer to
  handle; a component-package break.
- Scenarios C-1108 and C-1109; `dead-letters.md` §2, §4 and §7,
  `dlq-admin.md` §4, `policies.md` §3, §4 and §6, `process-managers.md`
  §5 and §6, `reason-keys.md` §8.9 and §10.30.

> **Amended by 14.168 (ruled 2026-12-16):** a process manager's letter is the same RefusedCommand, but its redrive is recorded through `CommandHandlerService.Record` as `RecordRefusal`, the instance's stream loaded afresh by the aggregate pipeline; `ProcessManagerReactToRefusalRequest` is gone. A failing refusal callback under PARK parks the trigger's stream in the position store, whatever the letter's key.

> **Amended by 14.196 (the owner's rulings, 2026-12-22 and 2026-12-23):** the callback is `HandleRefusal`; what it was handed may be a target moved past the expected sequence, in the refusal's place.

> **Amended by 14.204 (the owner's rulings, 2026-12-23):** a callback that fails for a command sent directly leaves a letter of the event, `rejected_events`.

**14.152 A process manager's instance stream not forked in the trigger's
edition is a transient cause.** The owner's ruling, 2026-12-10. Amends
14.107 and 14.136 for process managers; applies 14.148.
- A process manager's instance stream is in the trigger's edition
  (`process-managers.md` §3). In a named edition it must be forked there,
  as any stream an event handler reaches: the step for a trigger in an
  edition the instance's stream has no EditionCreated in is refused
  FAILED_PRECONDITION ANGZARR_REASON_EDITION_NOT_FORKED before business
  code runs. Nothing is appended and nothing is sent.
- Not a new instance in the edition, which would start one the edition's
  owner never forked; not the bug path, because the stream may yet be
  forked. It is the transient cause 14.148 gives a fact sent to a stream
  not forked: the step is retried with backoff, holding the process
  manager's position on the source stream, and at the longer bound the
  trigger is dead-lettered as rejected_events with that reason, alerted,
  and the position moves past it. A redrive hands the trigger back once
  the stream is forked.
- Why: one rule for every stream an event handler reaches in an edition
  (14.107), and one treatment of a cause that heals when an operator
  acts (14.148).
- Cost: a process manager's step can hold its position for the length of
  the fact retry window (14.149), delaying that source stream's later
  events for it.
- Aligns with: 14.148's NServiceBus delayed retries, applied to the
  process manager's own step.
- Scenario C-1110; `process-managers.md` §3 and §6,
  `edition-meta-events.md` §2.

> **Amended by 14.195 (the owner's ruling, 2026-12-22):** the wait for the fork has no bound unless the process manager's host sets a time limit.

**14.153 A generation may be of policies alone; their ends are references
and must resolve.** The owner's ruling, 2026-12-11 (scant-fang). Applies
14.50 and 14.99.
- An application split into one generation per aggregate generates its
  cross-aggregate policies in a generation of their own, whose descriptor
  set holds both ends' protos. It emits each policy's interface, choices,
  markers, adapter and registration, and nothing of any aggregate, process
  manager or projector it reads: those are references, generated by their
  own generations.
- In such a generation, a policy whose source or output_aggregate no
  aggregate or process manager of the descriptor set owns fails generation.
  The policy is in the set, so 14.50's skip does not apply.
- Not the target's generation: a pair of aggregates with policies each
  way would then depend on each other.
- Aligns with: Axon Framework, whose event handlers and sagas bind to
  message types, never to aggregate classes, and send through an injected
  CommandGateway; and Wolverine, whose host opts each handler assembly in
  from an allow list. In both, reactors live outside the aggregates'
  modules and are coupled to them through message contracts only.
- `component-options.md` §8 and §14.

**14.154 A command, a fact and a refusal are declared in their aggregate's
own package.** The owner's ruling, 2026-12-11. Applies 14.91 and 14.95.
- A message carrying (command) or (fact), and every message a command's
  refuses names, is declared in the .proto package of the anchor message
  of the aggregate it belongs to. Generation fails on one declared in any
  other package, naming the message, its package and its aggregate's
  package.
- Why: an aggregate's commands, facts and refusals are its own contract,
  and a language that maps a package to a module generates them, with the
  aggregate's command and refusal choices that name them, in that
  aggregate's module. One declared elsewhere would split one aggregate's
  contract across modules that version and break separately (14.113).
- It makes §11's "a message of the command's own aggregate" precise: a
  refusal of the aggregate's own package.
- Not resolving such a message across packages: generation would then
  emit an aggregate's own choices naming types of a module that depends on
  the aggregate's, a cycle in a language whose modules may not have one.
- Aligns with: buf's PACKAGE_DIRECTORY_MATCH and PACKAGE_SAME_* lint
  rules, which hold one package to one directory and one set of options,
  so a package is a unit generated together; and Axon Framework's
  guidance to keep a bounded context's core API (its commands, events and
  queries) in one module of its own.
- Scenario C-1111; `component-options.md` §6, §7, §11 and §14.

> **Amended by 14.170 (ruled 2026-12-16):** the rule is unchanged; its wording is made precise: "the anchor message of the aggregate" is the marker where an aggregate declares its state apart (`AggregateDecl.state`), never the state, whose package may be any.

**14.155 An upcaster describes its rules; the coordinator checks them and
routes by them.** The owner's ruling, 2026-12-11: "upcaster should have a
description rpc, coordinator calls it on startup and then routes
appropriately." Amends 14.39 (the sidecar's "no `ComponentKind`, no
descriptor"), 14.78 (the descriptor's kinds) and 14.146 (the descriptor
is always generated).
- **The description.** The upcaster sidecar serves
  `ComponentService.Describe` beside `UpcasterService`, answering a
  `ComponentDescriptor` whose kind is a new arm, `UpcasterDescriptor
  upcaster = 7`, of a new kind, `COMPONENT_KIND_UPCASTER = 5` (the owner,
  on the draft: a first-class kind, not an arm with none): its component's name, its own build's program_version, the
  aggregate it upcasts for and its rules, each an `UpcastRule { from_type;
  repeated to_types }` (to_types several for a split, 14.123), every type
  a fully-qualified name (14.101). What serves the upcaster (the client
  library's host, or the embedded kernel for a Rust upcaster) builds it from
  the rules registered with it; nothing generates it from protos, because
  an upcaster's rules are code and no option declares them, so 14.146's
  "always generated" is of the dispatch kinds only.
- **At start-up and on every reconnect,** the coordinator describes the
  sidecar as it does its business process, and checks the description
  against the component's registered descriptor whenever either is
  described. Refused, as readiness keys: an empty program_version
  (`ANGZARR_REASON_MISSING_PROGRAM_VERSION`); no kind, or another kind than
  `COMPONENT_KIND_UPCASTER` (`ANGZARR_REASON_DESCRIPTOR_NO_KIND`); no
  aggregate (`ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE`); an upcaster of
  another component or aggregate (`ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT`);
  a rule taking a current type (`ANGZARR_REASON_UPCAST_FROM_CURRENT_TYPE`);
  two rules taking one type (`ANGZARR_REASON_UPCAST_RULE_DUPLICATE`); a
  chain not ending in current types: a rule producing nothing, a produced
  type neither current nor taken by a rule, or a cycle
  (`ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT`). A business process answering
  `COMPONENT_KIND_UPCASTER` is refused `ANGZARR_REASON_DESCRIPTOR_NO_KIND`.
- **The keys.** A kind the coordinator does not take from the peer that
  answered (an upcaster from a business process, any other kind from a
  sidecar) is `ANGZARR_REASON_DESCRIPTOR_NO_KIND`, widened from "an arm
  this coordinator does not know": with a real kind, the mismatch is that
  key's, and no key of its own was kept for it. An upcaster with no
  aggregate is `ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE`, its
  component_kind arg now nameable. `ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT`
  stays, narrowed to another component or aggregate: no existing key
  compares a descriptor with another one's.
  Current types: an aggregate's events, commands and facts; a process
  manager's own events. Until it holds a checked description, the sidecar
  counts as unreachable (14.39, 14.51).
- **Routing.** The owner, adding to the ruling the same day: "we'll need
  it to be able to state what it can cast to and from, so coordinator
  only uses it when it's valuable." Each rule states the type it casts
  FROM and the types it casts TO. The coordinator calls the sidecar ONLY
  for a page or input whose type is a declared from_type; every other page
  skips the call entirely, passing as stored, and every other input as
  sent. One from_type per rule: several old types are several rules, and
  a rule taking several (a merge) is deferred with merges (14.123).
  14.96's keying by sequence is what lets a request carry a subset of a
  book's pages.
- **At run time,** an answer of a type the requested type's chain does not
  end in (the type sent unchanged among them) is a rule bug, the
  upcaster's, as a mis-keyed answer is (upcasting.md §5): no key of its
  own.
- **`COMPONENT_KIND_UPCASTER` is a first-class kind** (appended, value 5):
  one value per arm, so every language derives the tag as for the others,
  and a reason's component_kind arg can name it. It changes no other
  part of 14.39: an upcaster is part of its component, with no
  coordinator of its own; its descriptor registers nothing; and it is
  never a dead letter's source, since its rule bug is its component's.
- **Not a new rpc on `UpcasterService`:** Describe is already the one way a
  coordinator learns what it talks to, with its whole lifecycle (pulled
  on connect and reconnect, checked by the coordinator alone, a readiness
  refusal, logged, alerted after the grace period), served by the client
  library's host. A second rpc would repeat that lifecycle for one kind.
  The coordinator holds each peer to its kind: a business process never
  answers `COMPONENT_KIND_UPCASTER`, a sidecar only it.
- **Why.** Without it the coordinator cannot know which types a sidecar
  takes, so every page went to it, and nothing could check a sidecar's
  chain against the aggregate's current types: an in-process registry
  could, a sidecar could not.
- Aligns with: Axon Framework's upcaster chain, whose each upcaster says
  whether it can upcast a given type (`canUpcast`) before it is asked, so
  only matching entries pass through it; and Marten's upcasters, each
  registered for the one old event type it transforms and the type it
  produces.
- Scenarios C-1112 to C-1118, and C-0687's new example;
  `upcasting.md` §1, §2, §3, §5, §6 and §8,
  `component-descriptors.md` §1, §3 and §4,
  `component-registration.md` §1, §2, §6 and §8, `reason-keys.md` §10.15,
  §10.16 and §10.33 to §10.36.

**14.156 A component sheds a call it has no room for and takes none once
stopping; a passed deadline is keyed.** The owner's rulings of
2026-12-10 (shed, not block), 2026-12-11 (the busy key) and 2026-12-12
(the stopped and deadline keys; Q11, cancellation; Q16, stopping).
Follows 14.37, 14.49 and 14.51. Three core keys, appended to
AngzarrReason as 54 to 56, so the embedded runtime's component tasks fail
exactly as a distributed coordinator does.
- **A component whose inbox is full sheds the call:
  `ANGZARR_REASON_COMPONENT_BUSY`.** A component's coordinator holds a
  bounded number of calls waiting to start. A call that finds no room is
  answered at once, never queued and never blocked:
  `ANGZARR_REASON_COMPONENT_BUSY` (54; UNAVAILABLE; args `component`, the
  component's registered name). Nothing ran and nothing was written. Bug,
  retryable (decision 14.37): the caller resends under its retry cap with
  backoff and jitter; at the cap a policy's or a process manager's input
  is dead-lettered with this key and its args (decision 14.51), never
  `ANGZARR_REASON_RETRY_CAP_EXHAUSTED`. The embedded runtime answers it
  from a component task's inbox; a distributed coordinator answers it
  when its concurrency limit sheds a call, so a client sees the same
  failure whichever runtime serves it. Event delivery from the bus never
  answers it: a full subscription does not pull. en-US: `{ $component }
  is busy; try again`.
- **A component that has stopped, or is stopping, takes no new call:
  `ANGZARR_REASON_COMPONENT_STOPPED`** (55; UNAVAILABLE; args
  `component`, the component's registered name). The owner's ruling Q16:
  the calls already accepted into the inbox when stop is requested are
  served before the component stops; only a call arriving after stop was
  requested is answered this key. Nothing ran and nothing was written.
  Bug, retryable (decision 14.37), resent and dead-lettered as
  `ANGZARR_REASON_COMPONENT_BUSY` is. The embedded runtime answers it from
  a component task that is stopping or has stopped; a distributed
  coordinator, to a call arriving once its own stop is requested. A
  running coordinator that cannot reach its business process answers
  `ANGZARR_REASON_HANDLER_UNAVAILABLE`, never this. en-US: `{ $component }
  has stopped taking calls; try again`.
- **A caller whose own deadline passed before an answer:
  `ANGZARR_REASON_DEADLINE_PASSED`** (56; DEADLINE_EXCEEDED; args
  `deadline`, the instant the deadline fell, as RFC 3339 text in UTC with
  a trailing `Z`). The gRPC server answers it when it cuts a call at its
  `grpc-timeout`, and a client library maps its own timeout to it, so
  every runtime gives the same keyed answer, never a bare
  DEADLINE_EXCEEDED (decision 14.51). en-US: `the call's deadline,
  { $deadline }, passed before it was answered`.
- **Cancellation, the owner's ruling Q11.** A call dropped or timed out
  cancels its handler only before its store write begins, and then
  nothing is written. Once the write has begun, the step completes and
  its answer is discarded: the input may be applied although its caller
  was answered `ANGZARR_REASON_DEADLINE_PASSED`, or nothing at all.
- **Not `ANGZARR_REASON_HANDLER_UNAVAILABLE`.** That key is the
  coordinator's own timeout on business code (or a business process it
  cannot reach), and travels UNAVAILABLE: the coordinator gave up on what
  it called. `ANGZARR_REASON_DEADLINE_PASSED` is the caller's own
  deadline, wherever the call was when it passed (waiting in an inbox,
  loading, in business code or writing), and travels DEADLINE_EXCEEDED:
  the caller gave up. Whichever comes first is the answer.
- **`ANGZARR_REASON_DEADLINE_PASSED` is retryable, by its status.** 14.37:
  the status alone decides the class, and DEADLINE_EXCEEDED is a
  retryable bug; its rule that DEADLINE_EXCEEDED means resend only if the
  call is idempotent, since the work may have happened, is what Q11 makes
  exact (the write never began, or it completed). An input is idempotent
  by its id: a resend under the same command_id (a client's own, reused)
  or fact_id (always derived) is answered DUPLICATE when the write landed
  and decided afresh when it did not (`command-handling.md` §2). 14.51:
  it is a key of its own, so whoever gives up when the retries are spent
  reports it, a caller that owns its retries as its last answer, a
  coordinator as the dead letter's reason.
- **Why.** Shed, not block: a blocked caller holds its connection and
  spends its own deadline waiting on a queue it cannot see, and blocked
  callers pile up behind a full component without bound; answered at
  once, the caller decides when to resend. Serve what was accepted (Q16): a stop loses no call it took.
  Complete a begun write (Q11): no store promises a write abandoned
  half-way, and the deduplicated resend recovers the discarded answer.
  One key per condition: a client of either runtime sees the same key,
  never a bare status or a runtime's own code.
- Aligns with: gRPC, whose server's graceful shutdown lets the calls in
  progress finish and rejects new ones (grpc-java's `Server.shutdown()`),
  and whose deadline is the caller's, sent as `grpc-timeout` and ended
  DEADLINE_EXCEEDED on both sides; Netflix's concurrency-limits library,
  whose gRPC server interceptor rejects a call over its limit at once,
  UNAVAILABLE, rather than queue it; and idempotency keys (Stripe's API),
  where a client that timed out resends under the same key and is given
  the first result.
- Scenarios C-1119 to C-1125, with C-0206 amended (a client's own
  timeout); `reason-keys.md` §10.8 and §10.37 to §10.39, `pipeline.md`
  §2; `scripts/check_reason_keys.py` pins the three keys, their statuses
  and their args.

**14.157 Every misconfiguration is refused under a spec key.** The
owner's ruling, 2026-12-12: every misconfiguration is refused under a
spec reason key, as 14.65 already says; no runtime keeps a code of its
own for one, a misconfiguration only a host meets included; and the
owner's rulings on its escalations, the same day. Follows 14.64 (a key
lives in the package whose code raises it), 14.65 (one misconfiguration
validator, on the spec's keys; amended here) and 14.155 (a kind a
coordinator does not take is `ANGZARR_REASON_DESCRIPTOR_NO_KIND`).
Forty-two core keys, appended to AngzarrReason as 57 to 98, and four of
the local-process transport's, appended to EmbeddedReason as 5 to 8;
existing keys answer the cases they already name.
- **What a misconfiguration is** (ruled). Something wrong in what a host,
  or its configuration, DECLARES (its components and their wiring, its
  registrations, its listeners, its executor, its children's launch),
  found before what it declares serves: what the operator or the
  application's author fixes, never a retry and never the caller. A
  failure of the machine around the host is environment, not one, and
  keeps its implementation's code unless a key is ruled for it: a
  configuration file that cannot be read (I/O), a launch program that is
  not found or cannot be spawned, a socket directory that is not private
  to its owner, a socket already in use, a store whose migrations are
  pending or newer than the build, a Describe that fails, an executor
  that shuts down while the runtime starts. 14.65's validator is amended
  to say so: it is not every start failure (`child-protocol.md` §7;
  `reason-keys.md` §2).
- **The same key at build as at start** (ruled). A build tool that finds
  a condition in an application's configuration and protos before the
  build (`angzarr lint app`, angzarr-codegen's application lint, and
  angzarr-build, which reports what the generator refuses) answers the key
  a runtime's host answers for the same condition at start, so a build
  log, a host's refusal and an alert name it alike. A refusal that wraps
  the lints answers each under its own key. A build tool's refusal of its
  own invocation is not one: where it writes (Cargo's `OUT_DIR`), a file
  it must not overwrite, which proto roots it reads or which packages it
  takes from another crate are the build script's arguments to one
  language's tool, which no host declares and no runtime meets, and they
  keep that tool's codes; so do its compilers' refusals (protoc, prost,
  buf, uv), which ride as their text.
- **A key even where no wire caller sees one.** 14.65: every runtime
  refuses a misconfiguration the same way, so a host, a deployment tool
  or an operator's alert keys off one name whichever runtime, or
  language, refused it, and reads its English from the spec's catalog.
  Most of these never travel as a gRPC status: each is a refusal to
  register, subscribe, bind, start or build, returned to the code that
  asked.
  The key is still the refusal's whole identity, its code and args
  (decision 14.37), and a code of the crate's own would be one more name
  for a tool to learn per runtime.
- **The status: INTERNAL, bug, fatal** (decision 14.37), as the component
  host's refusals to start are (`reason-keys.md` §9) and as
  `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE` is (14.49: a
  deployment is fixed by its operator, not by a retry). Nothing of what is
  refused runs.
- **The layer (14.64).** What a Rust-only application can hit is core's:
  the registry, the bus, the executor, the configuration of in-process
  components, the coordinators' gRPC server and a client's credential.
  Launching a child is the local-process transport's, EmbeddedReason,
  pinned exactly as 14.62's four were, now eight.
- **Registration** (the coordinator's registry; where a runtime registers
  a component in process by its generated descriptor, the component host
  too):
  - `ANGZARR_REASON_UNDO_TARGETS_COMMAND` (57; `step`, `command_type`): a
    process manager's step whose undo sends a command its destination may
    refuse, where an undo is a fact (14.74, 14.83), refused by the client
    library's process-manager tooling when the step is registered (C-0792).
  - `ANGZARR_REASON_COMPONENT_NOT_DECLARED` (58; `component`): a component
    registered by a name no generated descriptor declares.
  - `ANGZARR_REASON_DESCRIPTOR_UNDECODABLE` (59; `component`,
    `ext_err_txt`): a generated descriptor whose bytes do not decode. Not
    `ANGZARR_REASON_ANY_DECODE_FAILED`: that key is the router's, for a
    payload, and its English sends the sender a payload of its type; this
    one is the build's to generate again.
  - `ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT` (60; `component`,
    `component_kind`): a component known before its descriptor is read
    (registered in process by its type or its name; a host's child, by
    its configuration and its first description) given or answering the
    descriptor of another component of its kind: another aggregate,
    output aggregate or sources than its code reads or sends to, or a
    restarted child's other name or routing. 14.155 kept
    `ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT` because "no existing key
    compares a descriptor with another one's"; this is that comparison
    for a business component.
- **A restarted child is held to its first description** (ruled). The
  embedded runtime takes a component's shape (its name, kind and routing)
  only when it starts: its kernel routes by it for good. A restarted child
  describing another kind is refused `ANGZARR_REASON_DESCRIPTOR_NO_KIND`,
  and one describing another component of its kind (another name, or a
  policy's, projector's or process manager's other routing)
  `ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT`; the child is stopped and
  the component stays registered as its first child described it (C-1128).
  A distributed coordinator instead takes a reconnected business process's
  new description: "Each successful answer replaces the descriptor the
  coordinator held, so a business process restarted on a new build is
  re-described before it is delivered to" (`component-registration.md`
  §4; 14.10: "each successful answer replaces the held descriptors";
  C-0563). It holds the answer to `component-descriptors.md` §4's rules,
  so an upcaster's kind from a business process is still refused
  (14.155), but never compares it with the descriptor it held (C-1127).
  That is a divergence, which the embedded runtime tags on C-1127.
- **The coordinator** (AGGREGATE_NOT_REGISTERED ruled a misconfiguration:
  the host's own code asks for an aggregate it never registered):
  - `ANGZARR_REASON_POSITIONS_NOT_ATOMIC` (61; `component`): a policy or
    process manager subscribed with positions not written in its outputs'
    write (kept in memory): a position kept apart sends its outputs twice,
    or loses them, after a crash (`bus-interface.md` §17). Every runtime
    with a bus subscription: §17's distributed parity.
  - `ANGZARR_REASON_STORE_NO_OUTBOX` (62; `component`): a component whose
    outputs go through the outbox (a process manager, 14.118) over a store
    that keeps none, refused at start and at every call over that store.
  - `ANGZARR_REASON_AGGREGATE_NOT_REGISTERED` (63; `aggregate`): a read or
    step of an aggregate the host's own code asks of its coordinator, by
    the aggregate's type, while it is not registered. Not a caller's input
    for an unknown aggregate (that caller's malformed input), and not
    `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE` (a policy's output).
- **The runtime's host** (what starts a runtime in a process):
  - `ANGZARR_REASON_NO_EXECUTOR` (64; no args): a runtime given no
    executor for its tasks, and none around it to take (ruled: a launcher
    started outside any runtime is this key too). angzarr starts no
    runtime, thread or task of its own, so every runtime's host hands it
    one: angzarr-embedded's application and child launcher, and a
    distributed coordinator's process alike.
  - `ANGZARR_REASON_CONFIG_INVALID` (65; `path`, `cause`): a configuration
    that does not load. The reader's own error rides as the `cause`, as a
    store's rides `ANGZARR_REASON_STORE_UNAVAILABLE`: the refusal is the
    key; the reader names where. A file that cannot be read is an I/O
    failure.
  - `ANGZARR_REASON_CONFIGURED_NOT_REGISTERED` (66) and
    `ANGZARR_REASON_REGISTERED_NOT_CONFIGURED` (67; each `component`,
    `component_kind`): the configuration and the registry held to each
    other at start, both ways.
  - `ANGZARR_REASON_EXPOSED_NOT_AGGREGATE` (68; `component`,
    `component_kind`): a component exposed to callers that is not an
    aggregate, which alone takes calls from outside.
  - `ANGZARR_REASON_INPUT_AGGREGATE_ABSENT` (75) and
    `ANGZARR_REASON_OUTPUT_AGGREGATE_ABSENT` (76; each `component`,
    `aggregate`): a policy the configuration lists whose input aggregate,
    or output aggregate, no component the configuration lists has (the
    output also not declared elsewhere): it would never run, or nothing
    could route its outputs. Found by `angzarr lint app` before the build,
    and keyed for a host that checks so at start. No existing key fits:
    `ANGZARR_REASON_REMOTE_SOURCE` is an input declared elsewhere, not
    absent; `ANGZARR_REASON_NO_INPUT_AGGREGATE` a descriptor naming none;
    and `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE`, the same wiring
    met at one reaction's output, names that output (`aggregate`,
    `command_type`) as its dead letter needs, where this names the
    declaration the operator fixes; one key keeps one arg set (14.88).
- **The coordinators' gRPC server**, in either runtime, refusing to bind:
  `ANGZARR_REASON_LISTENER_NOT_LOOPBACK` (69; `address`), a listener
  declared loopback on an address that is not, so no request from the
  network arrives as loopback; `ANGZARR_REASON_LISTENER_TLS_ON_UNIX_SOCKET`
  (70; `path`); `ANGZARR_REASON_LISTENER_TLS_INVALID` (71; `ext_err_txt`),
  a TLS configuration its library refuses;
  `ANGZARR_REASON_LISTENER_AGE_GRACE_ZERO` (72; no args), a maximum
  connection age with no grace for the calls in flight;
  `ANGZARR_REASON_LISTENER_SOCKET_NO_DIRECTORY` (73; `path`). A live
  listener on the path, or a file there that is no socket, is the
  system's state, not one of these.
- **A client's credential:** `ANGZARR_REASON_BEARER_NOT_TEXT` (74; no
  args: a secret is never in a key), a bearer secret an `authorization`
  header cannot carry, refused when the client is built.
- **Launching a child** (EmbeddedReason, whatever runs a child process,
  before any child starts): `EMBEDDED_REASON_LANGUAGE_NOT_LOADED` (5;
  `component`, `language`, `loaded`), `EMBEDDED_REASON_NO_LAUNCH` (6;
  `component`, `language`), a language with no default launch command
  and none given; `EMBEDDED_REASON_LAUNCH_EMPTY` (7; `component`), a
  launch command with no program; `EMBEDDED_REASON_SOCKET_DIR_TOO_LONG`
  (8; `socket_dir`, `max_bytes`), a socket directory too long for a
  socket name in it to fit the protocol's 103-byte limit
  (`child-protocol.md` §1). `child-protocol.md` §7's "a host's other
  failures are its own" now holds for what is no misconfiguration only.
- **Reused, the meaning the same:**
  - `ANGZARR_REASON_DESCRIPTOR_NO_KIND` for a component registered in
    process as one kind and given another kind's descriptor, for a child
    described as another kind than its configuration names, and for a
    restarted child described as another kind than its first: 14.155
    made a real kind its coordinator does not take from what answered this
    key's, keeping none of its own; a registration that names the kind is
    what answered. The registered and described kinds are not args (ruled
    acceptable, as 14.155 accepted it): the operator reads them from the
    registration and the descriptor.
  - `ANGZARR_REASON_DUPLICATE_COMPONENT` for two components listed under
    one name in a runtime's configuration, naming it as both `registered`
    and `refused`: 14.65 already keys a name registered twice so, and a
    name listed twice is the same name for two components; `angzarr lint
    app` answers it for a name the configuration lists twice. Its English
    now reads for a runtime's name as well as a router's one component.
  - `ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE` for an upcaster a
    configuration lists with no aggregate to upcast (`component_kind`
    COMPONENT_KIND_UPCASTER): "a { $component_kind } names no aggregate",
    whether a descriptor or a configuration says so.
  - `ANGZARR_REASON_UPCASTER_UNKNOWN_AGGREGATE` for an upcaster a
    configuration lists for an aggregate not registered there: §9.3's
    condition exactly, "an upcaster given for an aggregate which no
    component here handles".
- **The build tools' lints, on the host's keys** (ruled; angzarr-codegen's
  application lint, run by `angzarr lint app`, scaffolding and
  angzarr-build): a component the configuration lists that no protos
  declare is `ANGZARR_REASON_COMPONENT_NOT_DECLARED`; a name listed twice
  `ANGZARR_REASON_DUPLICATE_COMPONENT`; an aggregate or process manager
  the protos declare that the configuration does not list
  `ANGZARR_REASON_REGISTERED_NOT_CONFIGURED` (the protos declare what the
  host would register); an `expose` on what is not an aggregate
  `ANGZARR_REASON_EXPOSED_NOT_AGGREGATE`; a language with no launch, and
  none given, `EMBEDDED_REASON_NO_LAUNCH`; a launch with no program
  `EMBEDDED_REASON_LAUNCH_EMPTY`; a configuration that does not load
  `ANGZARR_REASON_CONFIG_INVALID` (the same reader the host loads it
  with); a policy's absent input or output aggregate, the two keys above.
  The kind a lint names beside a component that is not the key's arg is
  dropped, as the kinds are for DESCRIPTOR_NO_KIND.
- **The protos' own refusals, keyed** (ruled). The protos are a
  component's declarations, so what the generator refuses in them
  (`component-options.md` §14: angzarr-codegen's markup refusals, answered
  by `angzarr lint`, generation and angzarr-build) is a misconfiguration,
  under the key a runtime answers for the same condition: a policy
  declaring no output_aggregate is
  `ANGZARR_REASON_POLICY_NO_OUTPUT_AGGREGATE`; one component_name for two
  components `ANGZARR_REASON_DUPLICATE_COMPONENT` (the name as both
  args); a component with no kind arm `ANGZARR_REASON_DESCRIPTOR_NO_KIND`;
  in a generation of policies alone, a source or output aggregate no
  component owns `ANGZARR_REASON_INPUT_AGGREGATE_ABSENT` or
  `ANGZARR_REASON_OUTPUT_AGGREGATE_ABSENT`. A condition no runtime meets,
  or one only part of an existing key fits, has a key of its own for the
  exact condition (`reason-keys.md` §13; each INTERNAL):
  - `ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED` (77; `message`,
    `type_name`): a declaration naming a type the protos do not declare as
    what it takes (an input's component, an emitted event, a refusal).
    Not `ANGZARR_REASON_COMPONENT_NOT_DECLARED`, whose `component` is a
    component name a registration or configuration gives; this names a
    message by its type name, and the declaration that names it.
  - `ANGZARR_REASON_ROOT_FIELD_UNUSABLE` (78; `message`, `field`): a
    (root) mark no root derives from (C-1102's one condition: the field's
    type, a second mark, a mark on what is no input).
  - `ANGZARR_REASON_COMPONENT_NAME_INVALID` (79; `message`,
    `component_name`): an empty or ill-formed component_name.
  - `ANGZARR_REASON_EVENT_HANDLER_NO_EVENT` (80; `component`,
    `component_kind`): an event handler naming no event. Only part of
    `ANGZARR_REASON_NO_INPUT_AGGREGATE` fits: that key is a descriptor's
    empty sources, a policy's or a projector's only, where this is the
    declaration they derive from, a process manager's too.
  - `ANGZARR_REASON_OVERRIDE_ON_OWNED_EVENT` (81; `event_type`,
    `component`, `aggregate`), `ANGZARR_REASON_EVENT_FOLDED_TWICE` (82;
    `event_type`, `first`, `second`) and
    `ANGZARR_REASON_EVENT_SOURCE_UNKNOWN` (83; `component`, `event_type`):
    an event's owner, which no descriptor names.
  - `ANGZARR_REASON_STARTING_TYPE_NOT_HANDLED` (84; `component`,
    `starting_type`) and `ANGZARR_REASON_INPUT_FOR_PROCESS_MANAGER` (85;
    `message`, `component`, `input_kind`): a process manager takes events
    only.
  - `ANGZARR_REASON_COMMAND_AND_FACT` (86; `message`).
  - `ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE` (87; `message`, `package`,
    `aggregate_package`): a command, fact or refusal outside its
    aggregate's package (14.154), a refusal of another aggregate
    included, since another aggregate's message is in another package.
  - `ANGZARR_REASON_SENDS_NOT_INPUT` (88; `component`, `output_type`): a
    sends entry the handler may not send. Not
    `ANGZARR_REASON_UNDECLARED_OUTPUT`, an answer's output missing from
    the sends.
  - `ANGZARR_REASON_COMMUTING_NOT_OWN_EVENT` (89; `event_type`,
    `other_type`), `ANGZARR_REASON_COMMUTING_ONE_SIDED` (90; `event_type`,
    `other_type`, `declaration`) and
    `ANGZARR_REASON_COMMUTING_ON_PROCESS_MANAGER` (91; `event_type`,
    `component`): the commuting rules (14.122; Q8).
- **The generator's proto-shape refusals, keyed** (ruled). A refusal of
  the names and types the generated code derives from the protos is a
  refusal of what was declared, so each is keyed as the markup's are
  (`reason-keys.md` §13.16 to §13.22; each INTERNAL):
  - `ANGZARR_REASON_GENERATED_NAME_TAKEN` (92; `name`, `first`,
    `second`): two declarations for which the generated code takes one
    name: two types, a type and a name generated for another (a oneof's
    choice, an id type, a command's refusal choice, a component's
    interface), or two policies' generated items. One condition however
    the name arises, so one key.
  - `ANGZARR_REASON_NAME_RESERVED` (93; `message`, `name`): a generated
    name the runtime's own types hold. Not GENERATED_NAME_TAKEN: no
    second declaration takes it.
  - `ANGZARR_REASON_FLATTEN_FIELD_UNUSABLE` (94; `message`, `field`): a
    flattened JSON field that is no singular message field written as an
    object (angzarr-build's io.angzarr.codegen.v1 json_flatten).
  - `ANGZARR_REASON_WELL_KNOWN_TYPE_UNMAPPED` (95; `message`, `field`,
    `type_name`): a well-known type the generated code does not map.
  - `ANGZARR_REASON_ENUM_ZERO_NOT_UNSPECIFIED` (96; `enum_name`,
    `value`).
  - `ANGZARR_REASON_STATE_NAME_WITHOUT_SUFFIX` (97; `message`,
    `suggested_name`): a state message not ending in State, whose
    interface would take its name.
  - `ANGZARR_REASON_HANDLER_KIND_MISMATCH` (98; `message`, `input_kind`,
    `handler_kind`): a hand-written handler routed as the other kind than
    its message's option (14.110), found by the scaffold completing it
    (C-0877).
  What the generator refuses that is no declaration keeps its
  implementation's code: a descriptor set protoc could not have written
  (protoc's or the tool's failure, not the protos'); a build script's or
  scaffold's request (a file not in the set, a package with no Rust path
  mapped, a component to scaffold the protos do not declare, snapshots
  asked of a component with no state), which is the request's fault, the
  declarations being as they are; and a hand-written file with no
  implementation for the scaffold to complete, which is the code's
  state.
- **A refusal that wraps another** (a host's descriptor refused by the
  registry; a build that failed for its lints) is answered under the key
  it wraps, each lint under its own, never a code of the wrapper's own:
  the key names the misconfiguration, and the wrapper only says where it
  was met.
- **Why.** The ruling. Under a crate's own code a misconfiguration had a
  different name in each runtime and none in the spec, so a tool or an
  alert could key off it in one runtime only, and some had no English in
  any catalog.
- Aligns with: Kubernetes' API server, which answers an object it will not
  admit with one Status of reason `Invalid` whose causes each name a field
  and a cause type (`FieldValueRequired`, `FieldValueNotSupported`), the
  same for every client and every tool; and Spring Boot's failure
  analysers, which turn a failed start (a port already bound, a bean it
  cannot wire) into one described failure and the action that fixes it.
- Cost: none on the wire (keys are added, none renamed or removed); every
  runtime's misconfiguration codes move to these keys, and their args to
  the keys' names.
- Scenarios C-0792 amended (the key named), C-1126 (a child of another
  kind), C-1127 (a distributed coordinator takes a reconnected business
  process's new routing) and C-1128 (an embedded host refuses a restarted
  child describing another component); the codegen tier's refusals name
  their keys (C-0582, C-0626, C-0627, C-0855, C-0857, C-0859, C-0865,
  C-0877, C-0879, C-1037, C-1039 to C-1041, C-1043, C-1049, C-1050,
  C-1070, C-1102, C-1111); 14.65 amended (the boundary); `reason-keys.md` §1, §2,
  §8.12, §9.3, §9.6, §10, §10.5, §10.15, §10.16, §10.40 to §10.58, §11,
  §11.5 to §11.8 and §13, `child-protocol.md` §1, §7 and §8,
  `bus-interface.md` §17, `component-descriptors.md` §4,
  `component-options.md` §14; `scripts/check_reason_keys.py` pins the
  forty-six keys, their statuses and args, and EmbeddedReason's eight
  exactly.

**14.158 No gap sweep; a failed publish is retried, then reported.** The
owner's ruling, 2026-12-13. Decides `bus-interface.md`'s Choice D.
- There is no gap sweep. The bus takes every event published after its
  commit; nothing reads the store on a timer for what no transport
  delivered, in any transport.
- A publish of committed events that fails is retried a bounded number of
  times, each after the host's backoff and waited out on the host's
  `Wait`, then reported once: an error log, and the metric
  `angzarr.publish_failed` with the attributes `aggregate` and `reason`.
  The commit stands; nothing is dead-lettered.
- A stream's last unpublished event is published with that stream's next
  event, or at the next serve or restart, when the hub catches up from the
  store. Nothing is lost: the events are in the store.
- Not a periodic sweep, because it would end-run a slow or backed-up bus.
- A transactional outbox for event publishing is the direction
  (`FUTURE.md`), not decided.
- No wire change. `bus-interface.md` §2.1, §15.2, §15.3, §15.6, §15.10,
  §16.4, §16.7 and §16.10; `cross-process-delivery.md` §3.

> **Amended by 14.166 (ruled 2026-12-16):** a stream's last unpublished event reaches its receivers with that stream's next event, or at a catch-up an operator triggers; never at a serve or a restart, which catch nothing up.
>
> **Amended by the owner's amendment of 14.166 (ruled 2026-12-16):** a served receiver is handed it at its next serve's start too, which reads what changed since its saved change-feed cursor (and nothing more).

> **Amended by 14.199 (the owner's rulings, 2026-12-22 and 2026-12-23):** a publish is never given up. The publisher keeps the place of the last event it sent and resumes there, in order, reporting once when the wait begins; a serve's start reads no change feed.

**14.159 Readiness is a set of conditions beside health: behind,
degraded, undelivered.** The owner's ruling, 2026-12-14. Gives the hub's
caught-up signal (angzarr core's `angzarr_bus::CaughtUp`) its spec
backing, and amends 14.80 and `component-registration.md` §8 by a second
status beside grpc.health, whose meaning is unchanged. A read model
missing events must not look healthy: a stream whose event was
dead-lettered and passed is current but incomplete, and its letters are
the exact record of what is missing.
- **A set, not one state.** Every projector, policy and process manager
  reports the set of the conditions that hold for it, each independent of
  the others:
  - *behind*: its catch-up pass has not finished (a stream of its scope
    the store held past its position when its subscription attached is
    not yet handed up to that head), or one of its streams is held;
  - *degraded*: at least one letter it failed on as the receiver is
    unreplayed;
  - *undelivered*: at least one letter for a command or fact it sent,
    which its destination could not take, is unreplayed.

  An empty set is caught up: caught up is never a member. There is no
  precedence: a handler behind and holding a letter it failed on reports
  both, behind and degraded. Live events committed after the pass add no
  condition: no broker can say a consumer is behind it
  (`bus-interface.md` §2.1).
- **What counts as unreplayed.** A letter counts from the moment it is
  kept, a letter written while its handler is still catching up
  included, until a replay of it is recorded APPLIED or DUPLICATE, or
  DeleteDeadLetter removes it. A replay PENDING or FAILED leaves it
  counting. Replaying or deleting every one of a kind clears its
  condition.
- **Receiver and sender: degraded and undelivered.** Degraded is failing
  as a receiver: a rejected_events or rejected_refusal letter counts
  against its source_component. Undelivered is failing as a sender, a
  different term: a command or fact a policy or process manager sent that
  its destination could not take. A letter is attributed to its sender by
  what it records (`dead-letters.md` §2): a rejected_command or
  rejected_fact whose page's provenance is `produced` counts against
  `Produced.component`, the sending handler's registered name, whatever
  its source_component (the destination aggregate, for the destination's
  bug). A client's command (`client` provenance) counts against no
  component.
- **Aggregates report no condition.** A refusal is an answer, and a
  command's bug fails its caller (or, asynchronous, is the sender's
  letter). An aggregate's set is empty and its counts zero, whatever
  letters name it.
- **Held streams are behind, and named.** A stream whose position stays
  at a failure (a retryable failure under a retry policy with no cap, a
  letter under `OnPolicyBug::Stay` or a process manager's like setting, a
  missing sequence at the cap) makes its handler behind, and the
  readiness names the stream, so a host tells stuck from busy.
- **The surface.** grpc.health.v1 stays the primary signal, unchanged in
  meaning: a component that is serving reports SERVING (§8 of
  `component-registration.md`, §2 of `child-protocol.md`), whatever its
  conditions, behind included. Beside it, each component has a second
  status of angzarr's own, core's `ComponentReadiness`
  (`io/angzarr/v1/types.proto`, additive): its name and kind, its
  conditions (`repeated ReadinessCondition`: BEHIND, DEGRADED,
  UNDELIVERED), the count of unreplayed letters as receiver, the count of
  undelivered outputs as sender, and the held streams. The counts travel
  whatever the conditions. The runtime hands its host each component's
  `ComponentReadiness`, read now or woken at a change, as the hub's
  caught-up signal is; how the host exposes it further is the host's.
- **Replay and delete are the DLQ admin's in every runtime**: the
  service is served by every runtime that keeps dead letters,
  angzarr-embedded included (14.132; `dlq-admin.md` §1), so clearing
  degraded and undelivered is the same operation embedded and
  distributed.
- Cost: a host deciding "current?" checks for the absence of BEHIND,
  and "complete?" for the absence of DEGRADED; no one value answers
  both. Every runtime keeps a per-component count of its unreplayed
  letters, by receiver and by sender, and the held streams; the hub's
  caught-up signal is no longer a set of names, and a stream given up at
  the retry cap and held for an operator makes its handler behind. The
  implementation's mapping of caught up onto SERVING changes: a behind
  component reports SERVING, its BEHIND in its readiness.
- Aligns with: Kubernetes' pod and node conditions, a set of independent
  conditions rather than one phase; Axon Framework's tracking event
  processors, whose status per segment reports caught up and an error
  state apart; EventStoreDB's persistent subscriptions, which report their
  parked messages beside their position; Kafka's consumer lag, read
  beside the dead-letter topic's depth.
- Consequences: no wire break (a message and an enum are added to core).
  `bus-interface.md` §2.3 (new), `component-registration.md` §8,
  `child-protocol.md` §2, `dead-letters.md` §8 (new), `diagnostics.md`
  §7, `projectors.md` §6; scenarios C-1129 to C-1139
  (`readiness.feature`). angzarr core's `CaughtUp` takes the conditions,
  the counts and the held streams. A distributed RPC that answers a
  coordinator's `ComponentReadiness` is not part of this decision.

> **Amended by 14.161 (ruled 2026-12-14):** BEHIND is a condition of a served handler only; a handler run inline never reports it, and its position held at a failure reports DEGRADED, the stream named.

> **Amended by 14.163 (ruled 2026-12-14):** a fourth condition, HALTED (`READINESS_CONDITION_HALTED`), for a handler halted under its failure setting or past its park bound, beside BEHIND when served and DEGRADED when inline; a stream parked under PARK is a held stream.

> **Amended by 14.164 (ruled 2026-12-15):** grpc.health.v1 is two named statuses, `angzarr-liveness` (restart) and `angzarr-readiness` (drain, on the runtime's own conditions, core's `RuntimeReadiness`), and `""`, NOT_SERVING when either is; a component's conditions touch none of them.

> **Amended by 14.166 (ruled 2026-12-16):** BEHIND is dropped (`READINESS_CONDITION_BEHIND` removed): no condition says a handler is caught up, and a probe never consults the read service. A held stream is DEGRADED in every mode, its stream named; staleness is answered by the readiness admin's ListBehindStreams, when asked.

> **Amended by 14.199 (the owner's ruling, 2026-12-23):** a held stream is a `HeldStream`: its Cover, the code of what holds it and whether it is parked (`ComponentReadiness.held`, 9); `held_streams` (6) is never set.

> **Amended by 14.203 (the owner's rulings, 2026-12-23):** a fifth condition, DISCONNECTED, for a handler in another process whose connection is down.

**14.160 A payload that does not decode is one key, never retried; an
undecodable outbox entry is dead-lettered and cleared.** The owner's
ruling, 2026-12-14. Amends 14.159 (what a letter counts against) and
`command-handling.md` §3 (which key is a fact's own badness).
- **Bad parsing never retries.** A payload that does not decode is
  never retried and, with no caller waiting, is dead-lettered at once,
  under every bug setting (`on_policy_bug`, a process manager's like
  setting, a projector's retry policy, a cap or none): a retry cannot
  make bytes decode. The bug setting still moves or holds the position;
  it never spares the letter. Already in force for a fact its
  destination cannot parse, which is the sender's bad output, never a
  stalled fact: a fact Record answers
  `ANGZARR_REASON_PAYLOAD_UNDECODABLE` joins the malformed fact and the
  fact no handler takes, its sender's trigger dead-lettered under the bug
  rule, never retried under the short bound.
- **One key, named for what failed.** `ANGZARR_REASON_PAYLOAD_UNDECODABLE`
  (DATA_LOSS; args `kind`, `type_url`, `message_type`, `ext_err_txt`)
  replaces `ANGZARR_REASON_PERSISTED_EVENT_CORRUPT` (a stored event or
  snapshot; DATA_LOSS, `type_url`) and `ANGZARR_REASON_ANY_DECODE_FAILED`
  (a handler's input; INTERNAL, `message_type`, `ext_err_txt`). Where the
  payload sat is the `kind` arg: `event`, `snapshot`, `command` or `fact`,
  never part of the key. `type_url` is the Any's type URL as held;
  `message_type` the fully-qualified type it was decoded as;
  `ext_err_txt` the protobuf library's text, verbatim. All three old
  args are kept: each still names something the decoder knows. Its
  status is DATA_LOSS for every kind: the bytes held, or sent, are not
  what their type says, which no caller mends by resending. A clean
  rename: no alias and no deprecated key. Per `reason-keys.md` §7 a
  removed key is simply gone from its enum, and this entry records the
  two names; neither is answered again, and neither string is reused.
- **An undecodable outbox entry.** An outbox entry is a command or fact
  a policy or process manager produced, held until relayed
  (`policies.md` §5). One whose bytes do not decode has no typed book, so
  no cover to locate its letter. It is dead-lettered, alerted, and
  cleared from the outbox in the write that keeps the letter; it is
  never relayed and never retried. The producing handler's position is
  untouched: it already moved past the trigger when the entry was
  written. `AngzarrDeadLetter` gains one payload arm, additive:
  `UndecodablePayload undecodable`, holding the entry's bytes as held,
  packed (`payload`, an Any under the type URL the outbox recorded), its
  origin (`origin`, an EventRef: the stream and sequence of the
  triggering event the entry was written past) and the producing
  handler's registered name (`component`). The spec models no outbox
  entry id (an entry is known by the ids stamped inside its bytes, which
  do not decode), so the arm carries none.
  - **Location:** the origin's stream: `undecodable.origin.stream`, its
    topic `angzarr.dlq.{that stream's aggregate}`, as rejected_refusal's
    is its trigger's.
  - **Reason:** the reason arm, `ANGZARR_REASON_PAYLOAD_UNDECODABLE`,
    `kind` the entry's (`command` or `fact`, as the outbox recorded it);
    `retry_count` 0. `source_component` and `source_component_kind` are
    the producing handler's.
  - **Replay:** refused. ReplayDeadLetter of an undecodable entry fails
    DATA_LOSS `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, the entry's `kind`
    and `type_url`: there is no message to send. Nothing is replayed and
    no replay is recorded. The entry is read (Get, List) and deleted
    (Delete) as any entry is; inspect and delete are its only operations.
  - **Readiness (14.159):** the letter is its sender's: it counts against
    `undecodable.component`, the producing handler, as an undelivered
    output, so that policy or process manager reports UNDELIVERED until
    the entry is deleted (a replay never lands). The coordinator relaying
    the outbox knows whose entry it relays, so it always names it; a
    letter whose origin names no component counts against no component.
- **Why the wire break is taken now, mid-review.** The rename removes
  value 6 and renames value 5 of `AngzarrReason`; `buf breaking`
  (WIRE_JSON) refuses both, and 14.100 and 14.130 hold no reservation and
  keep the numbers contiguous, so keys 7 to 98 are renumbered 6 to 97.
  The owner took this break deliberately, outside 14.130's one renumber
  at the end of the review: reason keys travel by name (`reason-keys.md`
  §3), and no message carries the enum as a field, so the renumber
  changes nothing any store or peer holds. It crosses, per
  `wire-versioning.md` §5, with a new dated draft:
  `proto/WIRE_BASELINE` names the break's commit and the justfile's
  `DRAFT_BRANCH` is `spec/20261214-draft`, cut from the commit that sets
  them.
- Cost: every runtime answers the one key where it answered either old
  one, with `kind`; a handler's input that does not decode is answered
  DATA_LOSS, not INTERNAL; a fact its destination cannot decode fails its
  sender's trigger at once, not after the short bound; every generated
  table of AngzarrReason's numbers moves; a DLQ console renders a fifth
  payload arm, whose replay it does not offer.
- Aligns with: Kafka Connect's `errors.tolerance` and Spring Kafka's
  `DefaultErrorHandler`, which send a deserialization failure straight to
  the dead-letter topic as a non-retryable exception, its raw bytes
  kept; NServiceBus, whose message deserialization failures skip
  immediate and delayed retries and go to the error queue; MassTransit's
  `_skipped`/`_error` queues for a message that cannot be deserialized.
- Consequences: `reasons.proto` (value 5 renamed, value 6 removed, 7 to
  98 renumbered 6 to 97), `reasons.en-US.ftl`, `types.proto`'s
  `dead_letter` region (`UndecodablePayload`, the arm `undecodable = 12`);
  `reason-keys.md` §8.5 (the key), §8.6 removed and §8.7 to §8.12
  renumbered §8.6 to §8.11 (entries above keep the numbers they cite);
  `dead-letters.md` §1, §2, §4, §7 and §8; `dlq-admin.md` §4;
  `command-handling.md` §3; `policies.md` §5; `bus-interface.md` §2.3;
  `diagnostics.md` §7; `scripts/check_reason_keys.py` pins the key, its
  status and args; scenarios C-0293 and C-0670 amended, C-1140 to C-1145
  added.

> **Amended by 14.163 (ruled 2026-12-14):** bad parsing always moves past. "The bug setting still moves or holds the position; it never spares the letter" no longer holds: an input that does not decode, a fact its destination cannot decode included, is dead-lettered and its position moves past under every failure setting (SKIP, PARK, HALT) and every retry policy; it parks no stream and halts no handler.

> **Amended by 14.197 (the owner's ruling, 2026-12-22):** an event that does not decode is held by its handler's failure setting, not passed; the store's own copy is read first.

**14.161 A condition belongs to the mode a handler runs in: an inline
handler is never behind, and its held position is degraded.** The owner's
ruling, 2026-12-14. Amends 14.159 (behind, degraded and held streams) and
`projectors.md` §6 (an inline projector with retrying off). The owner:
"we probably need those layers in the multiprocess/non-in-process
systems, but not direct. lets make sure we polymorphically add them in
when things, for example, can be behind. in the case of inline and a
rejected message for an aggregate in a projector, the error (message
rejection) should trump behind".
- **By mode, polymorphically.** The runtime adds a condition to a
  handler's readiness only where the handler's mode can have it. A
  handler is served or inline (`bus-interface.md` §8):
  - *served*: it has a subscription, a catch-up pass and positions the
    bus holds: a handler on angzarr-embedded's bus, or any handler of a
    multi-process runtime. It contributes BEHIND (its catch-up pass not
    finished, or one of its streams held), DEGRADED and UNDELIVERED, as
    14.159 says.
  - *inline*: a policy, process manager or projector the embedded kernel
    runs direct, in `Kernel::handle`'s chain, with no bus. It never
    reports BEHIND: it has no subscription, so no catch-up pass to
    finish. It contributes DEGRADED and UNDELIVERED.
- **An inline handler's held position is DEGRADED.** When an inline
  handler's position stays at a failure, whatever held it (its trigger
  dead-lettered under `OnPolicyBug::Stay` or a process manager's like
  setting, a message an aggregate rejected included; a projector's
  retryable failure with the kernel's retrying off,
  `OnRetryable.max_retries = 0`; a chain too deep, `ChainTooDeep`; a
  store failure), it reports the error, as DEGRADED, and the readiness
  names the stream in `held_streams`. The error trumps behind. So for an
  inline handler DEGRADED holds while it has an unreplayed letter it
  failed on as the receiver, or a position of its own held at a failure.
  The count is unchanged: `unreplayed_letters` counts letters only; a
  held inline stream adds to `held_streams`, never to the count. The
  stream stops being held, and adds nothing, when its position moves.
- **Work owed after a crash is the kernel's.** What an inline handler is
  owed between a crash and `Kernel::resume` reports nothing more on it:
  it is the kernel's to run, and resume runs it.
- **A served handler is unchanged.** One held at a failure still reports
  BEHIND, the stream named, and DEGRADED for its letter (C-1138, C-1139);
  one still catching up, BEHIND (C-1137).
- Not "current by construction" as the reason: an inline projector a
  caller waits for can fail after the decision commits (14.105), and an
  inline position can stay at a failure. The rule is stated by mode.
- Cost: a host reading an inline handler's readiness cannot tell a held
  position from a passed letter by the conditions alone; it reads
  `held_streams` beside the count. Every runtime decides each handler's
  mode when it assembles its readiness. Not a wire change: the comments
  on core's `ReadinessCondition` and `ComponentReadiness.held_streams`
  say which mode has which condition.
- Aligns with: Kubernetes, whose conditions are per resource type (a
  node's `MemoryPressure` is never a pod's); Axon Framework, whose
  subscribing event processors, run in the publishing thread, report no
  tracking status or lag, only the tracking processors do; and a
  synchronous handler's failure surfacing as an error, never as lag.
- Consequences: no wire break (proto comments only). `bus-interface.md`
  §2.3, §6 and §8, `projectors.md` §6, `diagnostics.md` §7,
  `types.proto`'s `readiness` region (comments); 14.159 marked amended;
  scenarios C-1146 to C-1148 (`readiness.feature`), and C-1137 to C-1139
  amended to name their handler served.

> **Amended by 14.165 (ruled 2026-12-15):** an inline handler's position held by a retryable failure that is not retried is held in the runtime's memory and writes no letter (a transient is never dead-lettered); readiness reports it DEGRADED, the stream named, with 0 letters, and after a restart the stream is work owed, run by `Kernel::resume`.

> **Amended by 14.166 (ruled 2026-12-16):** with BEHIND dropped there is no condition by mode: a held stream is DEGRADED, its stream named, and a halted handler HALTED beside DEGRADED, served or inline alike. An inline handler's owed work after a crash is run when an event of its stream next arrives, or at a catch-up an operator triggers; no resume pass runs at a start.

> **Amended by 14.171 (ruled 2026-12-16):** there is no inline mode beside the bus: every embedded receiver is fed by the bus, its hub served (a task) or driven (the caller's call). "Inline" names a handler a driven hub feeds; it reports what a served one does, but ignores its failure setting while sync, so it is never parked by one or halted; a permanent failure is still dead-lettered, its work owed.

> **Amended by 14.198 (the owner's ruling, 2026-12-23):** no handler runs inline.

**14.162 The owner's ruling, 2026-12-14: the readiness admin, a replay
to a receiver not running, the admin's denial, keep-first, and one
admin path.** Follows 14.161. Amends 14.159 (its last line: a
distributed RPC now answers a component's `ComponentReadiness`) and the
DLQ admin's paths.
- **A1, the readiness admin.** `ReadinessAdminService`, in
  `io.angzarr.transport.distributed.v1` beside `DlqAdminService` (14.64:
  admin RPCs in the transport, the messages core's), answers core's
  `ComponentReadiness`: `ListComponentReadiness` (AIP-158 `page_size` and
  `page_token`, ordered by component name), `GetComponentReadiness` (by
  registered name, the resource itself) and `WatchComponentReadiness`, a
  server stream with `grpc.health.v1.Health/Watch`'s semantics: the
  current readiness first, then the readiness at each change, the latest
  never skipped; an empty component watches every one. Every runtime that
  reports readiness serves it, angzarr-embedded included, as every
  runtime that keeps dead letters serves the DLQ admin (14.132), so its
  keys are core's: `ANGZARR_REASON_COMPONENT_NOT_FOUND` (NOT_FOUND,
  `component`) for Get or Watch of a component the runtime does not run,
  and `ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID` (INVALID_ARGUMENT, no
  args) for a page token that does not parse. A Watch of an unknown
  component fails NOT_FOUND rather than streaming Health's
  SERVICE_UNKNOWN: readiness has no such value, and a runtime's
  components are fixed when it starts.
- **A2, a replay to a receiver not running.** An event or refusal letter
  whose `source_component` no running component is (removed or renamed
  since it was kept) is replayed to nowhere: nothing is delivered, the
  replay is recorded FAILED with
  `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN` (`component`,
  `component_kind`, the letter's; FAILED_PRECONDITION) as its why, and
  ReplayDeadLetter succeeds, answering that replay. The entry stays.
- **A3, the admin's denial.** A DLQ admin call the caller is not allowed
  is PERMISSION_DENIED, on every method, as EndEdition's is (14.143); the
  readiness admin's too. EndEdition's denial carries no reason key, so
  neither does the admin's: 14.143's denial is the status alone.
- **A4, keep-first on re-raise.** A letter is kept under its key: its
  stream, where on it (the event, by sequence, or the input, by
  command_id or fact_id) and its `source_component`. A letter raised again
  under a key already kept leaves the kept letter unchanged (payload,
  why, `retry_count` and `occurred_at`; "payload itself never changes",
  `dlq-admin.md` §2) and adds no entry. The new failure is recorded only
  as the replay's why when a replay caused it; a re-raise with no replay
  (a re-run of a trigger held under `OnPolicyBug::Stay`) changes nothing.
  A deleted letter frees its key.
- **A5, one admin path.** Every admin service's HTTP paths sit under
  `/v1/admin/`: the DLQ moves from `/api/dlq...` to
  `/v1/admin/dead-letters` (List), `/v1/admin/dead-letters/{id}` (Get,
  Delete) and `/v1/admin/dead-letters/{id}:replay` (Replay); readiness is
  `/v1/admin/readiness`, `/v1/admin/readiness/{component}` and
  `/v1/admin/readiness:watch`. Replay takes AIP-136's custom-method
  colon, not a `/replay` segment, because EndEdition's
  `/v1/admin/editions/{name}:end` already does: the one admin custom
  method the spec had sets the style. These are `google.api.http`
  annotations only; `buf breaking` (WIRE_JSON) does not compare them.
- Cost: a new service in every runtime; a DLQ console and any gateway
  route move to the new paths (no alias is kept); a store keeping its
  letters by key keeps the first and drops the re-raise, where it
  replaced the kept letter; the replayer checks the receiver is running
  before it delivers.
- Aligns with: `grpc.health.v1.Health/Watch` (current value first, then
  changes, coalesced for a slow reader); Kubernetes' `watch`, which sends
  the current state and then each change; Google's AIP-131, AIP-136 and
  AIP-158 for get, custom methods and pagination. Keep-first diverges
  knowingly from Kafka Connect's dead-letter topic, which writes each
  failure as a record of its own: here one letter per key, and a
  replay's later failure is that replay's why.
- Consequences: no wire break (a service and three keys added, 98 to
  100, appended; annotations changed). `readiness_admin.proto` (new),
  `dlq_admin.proto` (paths; the FAILED outcome's comment), `reasons.proto`
  and `reasons.en-US.ftl`; `readiness-admin.md` (new), `dlq-admin.md`
  §1, §2 and §4, `dead-letters.md` §5 and §7, `reason-keys.md` §10.59 to
  §10.61, `bus-interface.md` §2.3, `distributed-transport.md`;
  `scripts/check_reason_keys.py` pins the three keys, their statuses and
  args; scenarios C-1149 to C-1156. Two rulings bear on the admin API to
  come, recorded here, not yet normative (no admin authorization section
  exists to hold them; edition-meta-events.md §5 says only that an
  operation is authorised from the call's credentials): an admin
  permission (`AdminOp`) is an open name, so an application adds
  capabilities of its own; and an admin server authenticates every
  caller with a token gate, with no trusted-by-network mode, so a
  listener declared loopback (`reason-keys.md` §10.51) admits no admin
  call without the token. The owner judges a letter's mutable fields
  (`retry_count`, `occurred_at`) probably not data to persist at all: a
  candidate future change, already filed as a task.

> **Amended by 14.167 (ruled 2026-12-16):** the two admin rulings recorded here are normative: an admin permission (`AdminOp`) is an open name, and no admin caller is admitted for its network. In a distributed deployment the admin application authenticates every human (a bearer token or a client certificate) and a component's admin server admits only the admin application's identity; in angzarr-embedded the admin surface is an internal API the host calls, and the host authorizes its own users (`admin.md`). A1's "every runtime ... serves it, angzarr-embedded included" reads "provides it": in process in angzarr-embedded, on its admin address in a coordinator.

> **Amended by 14.168 (ruled 2026-12-16):** an event already dead-lettered and delivered again is not handed again (its stream parked, or its position past it), so it raises nothing; a re-raise with no replay is a command's or a fact's.

> **Amended by 14.209 (the owner's choice, 2026-12-23):** `ListHeldStreams` answers a receiver's held streams, by pages.

**14.163 The owner's ruling, 2026-12-14: a handler's own failure is
skipped, parked or halted; bad parsing and a destination's failure always
move past; only the runtime answers INVALID_ARGUMENT and ABORTED; an
explicit resume, and an operator's suspension.** Given on 2026-12-14 and
2026-12-15, after a review of research on Axon
Framework's sequenced dead-letter queue, Marten 10's Park, Skip and Pause,
KurrentDB's parked messages, Akka's recovery strategies, NServiceBus,
MassTransit and Spring Kafka. Amends 14.37 (the late rulings' "at the
cap" sentence), 14.46 ("Why INTERNAL"), 14.159 (a fourth condition,
HALTED), 14.160 ("The bug setting still moves or holds the position"),
14.161 (its `OnPolicyBug::Stay`, read as PARK), 14.162 (A4's example of
a re-raise with no replay, now a broker's redelivery, since a parked
event is not handed again), and `projectors.md` §6 (a projector's letter
always moved its position past, and its ABORTED was retried).
Replaces `on_policy_bug` (`OnPolicyBug::MovePast`, `OnPolicyBug::Stay`)
and a process manager's like setting.
- **Bad parsing always moves past.** An input that does not decode
  (`ANGZARR_REASON_PAYLOAD_UNDECODABLE`) is never held, under any setting:
  SKIP, PARK and HALT alike, and any retry policy, with a cap or none. It
  is dead-lettered, alerted, and the position moves past it; it parks no
  stream and halts no handler. This covers an event handler's trigger
  that does not decode (its letter rejected_events), an input a
  component cannot decode, and a fact its destination cannot decode,
  whose sender's trigger is the letter (rejected_events, as 14.160 has
  it) and whose sender moves past. Not held, because a held input is
  handed again and fails again for ever: bad parsing never retries. A
  fact Record rejects as malformed (INVALID_ARGUMENT) is not parsing: it
  is its sender's own output and follows the sender's setting (C-1068,
  unchanged).
- **One failure setting for every event handler.** A projector, a policy
  and a process manager each have one setting, `on_handler_failure`,
  configuration of the handler in its runtime (the coordinator, or
  angzarr-embedded's host) beside its retry policy and its fact bounds,
  never a wire field. It governs the handler's OWN failures only: its
  fatal bug, its retryable failure at the retry cap, its malformed output
  (an answer the coordinator's checks refuse, and an output its
  destination rejects as the sender's, below) and its refusal callback's
  failure. Three modes:
  - **SKIP**: dead-letter, alert, and move the position past the failed
    event. The stream goes on.
  - **PARK**, the default: dead-letter, alert, and hold THAT stream: its
    position stays at the failed event, and its later events wait behind
    it, in order, while every other stream of the handler keeps flowing.
    The parked event is not handed again on its own: a re-run fails
    again. A replay of its letter recorded APPLIED or DUPLICATE releases
    the stream (the replay handled the event, and the position moves
    past it), and so does deleting the letter (the position moves past
    without it); the waiting events then run in order. A replay PENDING
    or FAILED leaves it parked. The letter is what parks the stream, so a
    restart finds it parked still.
  - **HALT**: dead-letter, alert, and stop the whole handler: no stream of
    it is handed anything until an operator acts.
  - **The park bound.** A handler may have at most `park_bound` streams
    parked, configurable, by default 100 (at least 1; a configuration of
    0 is refused when it is loaded). A failure that would park one stream
    past the bound halts the handler instead, and alerts: so many streams
    failing at once is systemic, a bad deploy, not bad data.
  - **What releases a halt: every letter cleared, or an explicit
    resume.** A halted handler is held by the letter that halted it and
    by the letters of its parked streams. It runs again once each of them
    has a replay recorded APPLIED or DUPLICATE or is deleted (the DLQ
    admin's replay and delete, 14.132), or at once when an operator
    resumes the halt (the admin operation `ResumeHalt`, below), whatever
    letters remain. Resumed, every parked stream stays parked, each until
    its own letter clears, and the stream whose failure halted the
    handler is one of them, parked by its letter; every other stream goes
    on from its position, in order. A replay is delivered to a parked
    stream and to a halted handler alike: it is the operator acting.
  - **The park bound after a resume: no fresh allowance.** A resume
    leaves the count of parked streams as it is, the halting stream
    included, and the bound is judged against it: a handler resumed with
    as many streams parked as its bound, or more, halts again at its next
    failure that would park another. Not a new baseline counted from the
    resume, because the bound measures systemic failure: a resume says
    the cause is mended, and one more failure while that many streams
    still wait says it is not; a baseline would let parked streams grow
    without limit across resumes. Clearing letters lowers the count, and
    so restores room under the bound.
  - **Retry comes first.** The retry policy (backoff, jitter, its cap)
    applies before the mode: a retryable failure reaches the mode only at
    the cap, a fatal one at once. A retry policy with no cap retries for
    ever, holding its stream, and never reaches the mode for a retryable
    failure.
  - **The relayed path.** Where an output goes through the
    transactional outbox, the position moved past its trigger in the
    write that stored it (`policies.md` §5). So the setting holds only a
    failure found before that write: the reaction's, and an answer the
    coordinator's checks refuse. A failure found after it (an output its
    destination rejects as the sender's own, a refusal callback's
    failure) is dead-lettered and alerted, and the position, already
    past, stays past, whatever the mode.
  - **The name.** `on_handler_failure`, with SKIP, PARK and HALT
    (angzarr-embedded's `OnHandlerFailure::{Skip, Park, Halt}`): it is
    every event handler's, not a policy's; it covers failures that are
    not bugs (a retryable failure at the cap); and "handler" marks it the
    handler's own, never its destination's. Pre-release, so a clean
    rename: no alias of `on_policy_bug` is kept.
- **Readiness.** A parked stream is a held stream (14.159): a served
  handler reports it BEHIND and an inline one DEGRADED (14.161), the
  stream named in `held_streams`, and its letter DEGRADED as any
  receiver's. A halted handler reports a fourth condition, HALTED
  (`READINESS_CONDITION_HALTED`, 4; additive), in either mode, beside
  BEHIND when served and DEGRADED when inline (the error trumps behind,
  as 14.161 says). Its `held_streams` name the stream whose failure
  halted it and every parked stream; HALTED says that every other stream
  waits too, so the list stays bounded by the park bound. A host tells a
  halted handler from a parked one by HALTED alone. A suspended handler
  (below) reports SUSPENDED (`READINESS_CONDITION_SUSPENDED`, 5;
  additive), in either mode, beside HALTED when both hold, and names what
  is suspended in two new fields, `suspended_streams` (7, one Cover per
  root) and `suspended_aggregates` (8, an aggregate suspended whole),
  never in `held_streams`. SUSPENDED adds neither BEHIND nor DEGRADED: it
  is no failure; a host deciding whether a handler is current checks for
  the absence of BEHIND and of SUSPENDED.
- **An operator's suspension: commanded, a state apart from HALTED.** The
  owner: "admin api allows halts on an aggregate root or aggregate as
  well (manual). this is a separate state from HALTED, as its commanded
  and only revokeable by the explicit resume", and "explicit halt should
  prevent queued/backlogged events from processing as well".
  - **Scope.** An operator suspends one stream (an aggregate root, in
    every edition), or a whole aggregate (every stream of the domain),
    for one event handler, named, or for every event handler that reads
    it (no component named: one suspension, covering each). A handler is
    suspended on a stream while any suspension covers it. Per handler,
    with the every-handler form, because a handler is the unit that
    holds positions, readiness and letters, and the every-handler form
    covers an aggregate that must be frozen whole without listing its
    readers.
  - **What it stops: everything not yet handled, at once.** From the
    moment it is in place nothing of the scope is handed to the handler:
    events already queued, events read ahead (prefetched or buffered),
    events waiting in a catch-up pass, the handler's outbox entries
    written for a trigger in the scope (not relayed), and a parked
    stream's waiting events once its letter's replay lands. A step
    already in flight when the suspension lands is allowed to finish,
    atomically: its outputs, its position and any letter land in its one
    write, or none of them does. It is not cancelled, because a cancelled
    step would only run again at the resume, and its business code may
    already have acted. The suspension's answer comes once no step of its
    scope is in flight, so after it nothing of the scope runs.
  - **A replay into a suspended scope is recorded PENDING.** A replay of
    a letter whose stream is suspended for its source_component is taken
    and recorded PENDING; it is delivered when the suspension is
    resumed, first, ahead of the stream's waiting events, and its
    outcome recorded then. Not refused: the operator's request is kept,
    and PENDING already means a replay not yet decided (`dlq-admin.md`
    §2). A delete is done at once, and releases a parked stream, whose
    events still wait for the resume.
  - **What lifts it: its explicit resume, alone.** `ResumeSuspension`,
    naming the same scope (component or every handler, aggregate, and
    root or the whole aggregate). Clearing letters never lifts it, nor a
    replay, nor `ResumeHalt`, nor a restart: the suspension is kept by
    the runtime, durably. Resumed, everything that waited runs in order
    from each stream's position, the pending replays first.
  - **No letter.** A suspension writes no dead letter and raises no
    alert; the events wait in the store, the queue or the outbox.
  - **The aggregate is not suspended.** Commands and facts to a
    suspended aggregate are still handled and their events written; only
    the event handlers reading the scope wait.
  - **Inline.** An inline handler suspended on a stream is not run for
    it in `Kernel::handle`'s chain; what it owes there is run at the
    resume, as `Kernel::resume` runs owed work.
- **The admin operations: normative operations, the RPCs left to the
  admin design.** The owner has deferred the admin API's shape, and
  14.162 left its permissions (`AdminOp`) and its authentication
  unnormative, so these are operations every runtime provides, with
  their semantics, permissions and keys; the RPC that carries each, and
  the service it joins, are the admin design's. Not RPCs on
  `ReadinessAdminService`: that service reads, and these change what
  runs.
  - `ResumeHalt(component)`, permission `resume-halt`: lifts a failure
    halt as above. A handler not halted:
    `ANGZARR_REASON_HANDLER_NOT_HALTED` (101; FAILED_PRECONDITION;
    `component`).
  - `SuspendStream(component?, aggregate, root)`, permission
    `suspend-stream`, and `SuspendAggregate(component?, aggregate)`,
    permission `suspend-aggregate`: put a suspension in place, an
    existing one answered as success, unchanged (idempotent). An
    aggregate the handler (or, with no component, any event handler)
    does not read: `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD` (103;
    FAILED_PRECONDITION; `component`, `aggregate`).
  - `ResumeSuspension(component?, aggregate, root?)`, permission
    `resume-suspension`: lifts exactly that suspension. One not in place:
    `ANGZARR_REASON_SUSPENSION_NOT_FOUND` (102; NOT_FOUND; `component`,
    `aggregate`, `root`, empty where the suspension names none).
  - A component the runtime does not run:
    `ANGZARR_REASON_COMPONENT_NOT_FOUND` (14.162). A caller not allowed
    the operation: PERMISSION_DENIED, the status alone (14.162 A3).
    None of the three keys is ever a dead letter's reason. The keys are
    appended (101 to 103), none renumbered.
- **A destination's failure moves the sender past, whatever its
  setting.** A command or fact a policy or process manager sent, which
  its destination fails as its own bug, keeps failing to the retry cap,
  or loses at the race re-run cap (`ANGZARR_REASON_RETRY_CAP_EXHAUSTED`),
  is the destination's failure, never the sender's. Its letter
  (rejected_command, or rejected_fact at the fact's bound, 14.148) is for
  the destination's operators; the sender reports UNDELIVERED (14.159),
  and its position moves past the trigger, inline or relayed, as for a
  fact parked at its bound: the sender did nothing wrong. The split:
  - the sender's own: a status of the caller's class (INVALID_ARGUMENT,
    FAILED_PRECONDITION, NOT_FOUND, ALREADY_EXISTS, OUT_OF_RANGE,
    PERMISSION_DENIED), `ANGZARR_REASON_UNKNOWN_COMMAND_TYPE` and its
    fact twin `ANGZARR_REASON_NO_FACT_HANDLER`, and
    `ANGZARR_REASON_NOT_ITS_STREAM`. These follow the sender's setting;
  - everything else, at the cap or fatal, is the destination's.
  So the setting governs only the sender's own failures: its reaction,
  its malformed output, an answer the checks refuse, its refusal
  callback's failure.
- **Only the runtime answers INVALID_ARGUMENT and ABORTED.** A
  component's own INVALID_ARGUMENT or ABORTED is remapped by the runtime
  that receives it to INTERNAL `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`:
  `cause` the component's key (the status's name when it carries none),
  its args as `cause.<arg>` (`diagnostics.md` §5), and the cause arg
  `status` the original status's name (`cause.status` =
  `INVALID_ARGUMENT`). It is then the component's bug, fatal, as any
  INTERNAL. INVALID_ARGUMENT from a destination means the sender's
  malformed output (`command-handling.md` §3), so a handler answering it
  would wrongly blame its caller; ABORTED means "re-read and decide
  again", the coordinator's alone. A handler that means "bad input"
  refuses with a typed refusal its command declares.
- Cost: every runtime keeps a parked mark per stream and a halted mark per
  handler, read from its letters at start, and delivers a replay past
  them; it keeps its suspensions durably, stops its prefetch, catch-up
  and outbox relay at a suspension's scope, waits out a step in flight
  before answering a suspension, and holds a replay PENDING across one; the default moves from moving past to holding, so a projector or
  policy configured nowhere now waits at its first failure, by stream,
  and a host must watch BEHIND, DEGRADED and HALTED; one operator act
  (replay or delete) per held letter, a hundred after a bad deploy that
  halted at the bound; a component that answered INVALID_ARGUMENT for
  bad input is now a bug to its caller until it refuses instead; a
  policy no longer waits at a trigger whose output its destination
  failed on.
- Aligns with: Axon Framework's sequenced dead-letter queue, which parks
  a failed event's sequence and queues that sequence's later events
  behind it while other sequences flow, released when the letters are
  processed (PARK); Marten 10's async-daemon error policies, skip, park
  as a dead letter, or pause the projection (SKIP, PARK, HALT);
  KurrentDB's persistent subscriptions, which park a message after its
  retries and replay it on an operator's request; Akka Projections'
  recovery strategies (retry and then fail, skip or keep failing), retry
  first and a mode after; NServiceBus and MassTransit, immediate and
  delayed retries before the error queue, and a deserialization failure
  sent there with no retry; Spring Kafka's `DefaultErrorHandler`, a
  backoff then the dead-letter recoverer, a `DeserializationException`
  never retried, and its container-stopping handler (HALT). The
  suspension follows Kafka's consumer `pause` and `resume` of chosen
  partitions, which stop fetching at once and resume where they were,
  Kubernetes' `suspend` on a Job or CronJob, commanded and lifted only
  by clearing it, and Axon's `shutDown` and `start` of a processor,
  which lets an event in hand finish. The remap
  follows Google's AIP-193, which keeps a dependency's error from passing
  through unchanged as the server's own (knowledge, not re-verified).
- Consequences: `types.proto` (`READINESS_CONDITION_HALTED` = 4,
  `READINESS_CONDITION_SUSPENDED` = 5, `ComponentReadiness`'s
  `suspended_streams` = 7 and `suspended_aggregates` = 8; the readiness
  region's comments) and `reasons.proto`
  (`ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`'s comment: the coordinator's
  remap, `cause.status`; keys 101 to 103 appended, with their en-US
  messages, pinned by `scripts/check_reason_keys.py`); additive, no wire
  break, no field renamed (no proto carried `on_policy_bug`).
  `bus-interface.md` §6.1 (new: resume and suspension), `readiness-admin.md`,
  `reason-keys.md` §10.62 to §10.64, `dead-letters.md` §5, `command-handling.md` §3 and §4, `policies.md` §2, §4,
  §5 and §6, `process-managers.md` §2 and §6, `projectors.md` §6,
  `bus-interface.md` §2.3, §6 and §8, `dead-letters.md` §1, §7 and §8,
  `dlq-admin.md` §2, §4 and §5, `handler-contract.md` §6, `diagnostics.md`
  §3 and §7, `component-descriptors.md` §4, `component-registration.md`
  §8, `child-protocol.md` §2, `readiness-admin.md`, `reason-keys.md`
  §8.1, §8.5, §10.6, §10.30 and §10.31, `docs/guide/state-and-conflicts.md`,
  and the site's error-recovery page and DLQ glossary. 14.37, 14.46,
  14.159 and 14.160 marked amended; a rename note heads this log.
  Scenarios C-1157 to C-1170 (`handler_failure.feature`), C-1171 and
  C-1172 and C-1184 (`readiness.feature`), and C-1173 to C-1183
  (`handler_suspension.feature`) added; C-1012, C-1139, C-1141, C-1145,
  C-1148 and C-1156 amended; C-1068, C-1076, C-1079, C-1080 and C-1092
  renamed ("its failure setting"), unchanged in substance.
  angzarr-embedded's `OnPolicyBug` becomes `OnHandlerFailure`, and every
  runtime gains the park and halt marks, the park bound, and the remap.

> **Amended by 14.164 (ruled 2026-12-15):** halts, their resumes, suspensions and their resumes, and replay records are operational runtime state, kept beside positions and dead letters, never events in an aggregate's stream; export and import carry them. `bus-interface.md` §6's HALT names ResumeHalt as a release, with §6.1.

> **Amended by 14.165 (ruled 2026-12-15):** ResumeHalt is dropped, with `ANGZARR_REASON_HANDLER_NOT_HALTED` (101) and "The park bound after a resume": a halt clears itself once every letter holding it is cleared, and no operator resumes it. "What releases a halt" is the letters alone. The halted mark is the runtime's memory, re-derived at a restart from the letters that hold the handler (under PARK, halted if they number more than the park bound; under HALT, if any remains), so a restart with 1 to `park_bound` letters left lifts a park-bound halt early. The admin operations are three; the keys after 101 are renumbered 101 to 103. "Clearing letters never lifts it, nor a replay, nor `ResumeHalt`" reads without `ResumeHalt`. A suspension is kept in the runtime's operational store, beside positions.

> **Amended by 14.167 (ruled 2026-12-16):** the admin operations' RPCs are placed: `SuspensionAdminService` (`SuspendStream`, `SuspendAggregate`, `ResumeSuspension`), its semantics, permissions and keys as here, a malformed request `ANGZARR_REASON_SUSPENSION_REQUEST_INVALID` (108). An unset component is every handler in angzarr-embedded, and its own in a coordinator, which runs one.

> **Amended by 14.168 (ruled 2026-12-16):** the letter is no longer what parks a stream: PARK writes a park mark in the receiver's position store, naming the letters that parked it, in the write that keeps the letter, and a failure found after the outbox write (a refusal callback's, an output its destination rejects as the sender's own) parks the stream at its position past the trigger, rather than leaving it flowing. A parked stream's arriving events are dropped, not queued, and read again by the stream's catch-up when it is released. A replay is not delivered once a replay of its letter is recorded APPLIED or DUPLICATE.

> **Amended by 14.171 (ruled 2026-12-16):** the failure setting, and the retry policy's backoff, are the served drivers' alone. A handler run inline (a driven hub, sync) is not retried within a call, writes no park mark and is never halted: its failure leaves its work owed, its position at the failed event, run again at the stream's next event or at the next start. A permanent failure is still dead-lettered, its work owed beside the letter; a setting configured for it is ignored while it runs sync and applies once it is served.

> **Amended by 14.197 (the owner's ruling, 2026-12-22):** SKIP is removed, and an event that does not decode follows the setting too. What is said below of a failure at the retry cap is of a time limit the host set (14.195).

> **Amended by 14.199 (the owner's ruling, 2026-12-23):** a stream halted, parked or suspended with an event waiting carries the one waiting mark, and a release goes on with the marked streams.

**14.164 The owner's ruling, 2026-12-15: liveness and readiness are
named statuses, the overall one down when either is; the runtime's own
conditions drain it, a component's never do; the store's failures split
by recovery; a dead serve rejoins.** Given after a review of research on
what angzarr reports and a validation of it against Kubernetes' probe
documentation, gRPC's health checking, connection backoff and gRFC A17,
SQLite's result codes and transactions, Spring Boot's availability
states and ASP.NET Core's health checks. Amends 14.51 (the store's key
narrowed to its transient failures), 14.63 (supervision by the named
statuses), 14.80 (a child's readiness is its readiness service, not
`""`), 14.159 (the surface), 14.163 (operational state), and
`component-registration.md` §5, §7 and §8, `child-protocol.md` §2, §5,
§7, §8 and §10, and `upcasting.md` §5 and §8, which put a missing
descriptor and an unreachable sidecar on `""`, so a supervisor restarted
a process for a dependency that was down.
- **Two named statuses, and the overall one.** Every runtime (an
  angzarr-embedded application, a distributed coordinator, a child)
  serves grpc.health.v1 with:
  - `angzarr-liveness`: NOT_SERVING only for a failure a restart mends:
    the store's connection lost for good or needing a reopen, and a
    wedged writer of this process (below). A wedged server is found by
    its prober's deadline.
  - `angzarr-readiness`: NOT_SERVING while any of the runtime's own
    conditions holds (below); the runtime is drained and not restarted.
    A liveness failure is a readiness failure too.
  - `""`, gRPC's overall status: NOT_SERVING whenever either is, SERVING
    when both are, so a client or load balancer on its default
    (`grpc_health_probe`, Envoy, a Kubernetes gRPC probe with no
    `service`) stops sending to a drained runtime.

  The names follow Kubernetes' recommendation of separate liveness and
  readiness services, prefixed for a health server shared with an
  application's own services, and are stated once as
  `ChildProtocol.liveness_service` and `readiness_service`. Both are
  registered before the server serves, readiness NOT_SERVING, since an
  unknown name answers NOT_FOUND, which every probe counts a failure.
  Readiness becomes SERVING once the runtime is started and resumed and
  no condition holds.
- **The deployer's rules** (normative, `health.md` §2): a Kubernetes
  livenessProbe MUST name `angzarr-liveness`, since one left on `""`
  restarts the pod on any drain, a full disk among them; a readinessProbe
  names `angzarr-readiness` or leaves `""`; nothing that routes calls
  names `angzarr-liveness`; every probe call has a deadline.
- **The runtime's conditions: core's `RuntimeReadiness`.** The process's
  conditions, beside its components': STARTING, STOPPING, UNWRITABLE,
  STORE_UNREADABLE, STORE_DAMAGED (alerted), STORE_LOCKED (another
  process holds the write lock), STORE_LOST and WRITER_WEDGED (both
  liveness), UNREGISTERED (a descriptor not held) and
  UPCASTER_UNAVAILABLE (`RuntimeCondition`, with each failure set as a
  `RuntimeFailure`; additive). `angzarr-readiness` is SERVING exactly when
  the set is empty. The runtime hands it to its host now and at a change,
  and ReadinessAdminService gains GetRuntimeReadiness and
  WatchRuntimeReadiness (`/v1/admin/runtime-readiness`, `:watch`).
  Not a field of `ComponentReadiness`: a runtime has one readiness, and
  its components several.
- **A component's conditions never drain.** BEHIND, DEGRADED,
  UNDELIVERED, HALTED and SUSPENDED stay in `ComponentReadiness` and
  touch no status: one halted handler must not stop the runtime's
  commands. Since no probe shows a halt, a halted handler is alerted when
  it halts and kept as the gauge `angzarr.handler_halted` (attribute
  `component`) while it lasts.
- **UNWRITABLE.** Set only by a write failing in the store's unwritable
  class (the medium refuses: full, an I/O error, read-only, cannot be
  opened); contention (busy, locked) never sets it. No heartbeat row:
  the owner, "heartbeat write will be the first unsuccessful write. when
  it writes correctly, the unwriteable should be cleared, and it should
  resume normally". The failed write is kept and retried, each retry
  rolling back what the failure left and redoing the whole transaction,
  never a bare second COMMIT (SQLite's lang_transaction: after FULL or
  IOERR the transaction "may or may not" have rolled back; respond "by
  explicitly issuing a ROLLBACK"), on gRPC's connection backoff (1 s
  initial, 1.6 multiplier, 0.2 jitter, at most 120 s), the host's timer
  and overridable parameters. Its commit clears the condition, as does a
  refusal the store is sure of or any other write's commit. While it
  holds, every bus serve takes no new delivery. Readiness, never
  liveness: a restart frees no disk.
- **The wedge bound.** k times the store's lock wait, k the runtime's
  `wedged_write_factor`, by default 3, at least 2 (below 2 refused at
  load, `ANGZARR_REASON_CONFIG_INVALID`); measured from holding the
  write lock to commit or rollback, never the wait for it. A write of
  this process past it is WRITER_WEDGED, liveness, on that in-process
  signal alone; this process's writes answered contention for longer,
  none of its own holding the lock, is STORE_LOCKED, readiness. Why 3:
  past it, every other writer has given up on the lock at least twice,
  and a configurable k lets a store with long writes widen it.
- **The store's failures, by recovery.** `StoreError::Unavailable` is
  split, each class's own variant or arg, its code
  `angzarr-ports-store-...`:
  - *transient* (`Unavailable`, `class: transient`): contention, a
    timeout; retried; UNAVAILABLE `ANGZARR_REASON_STORE_UNAVAILABLE`;
  - *unwritable* (`Unavailable`, `class: unwritable`): retried; the same
    key; sets UNWRITABLE on a write, STORE_UNREADABLE on a read;
  - *damaged* (`Damaged`): a bug's class, never retried in hope; DATA_LOSS
    `ANGZARR_REASON_STORE_DAMAGED` (105, new); at open the start fails;
    running, STORE_DAMAGED and an alert, readiness, since a restart mends
    no damage;
  - *lost* (`Lost`): never retried in place or dead-lettered; UNAVAILABLE
    `ANGZARR_REASON_STORE_LOST` (104, new), resent by the caller to the
    restarted runtime; STORE_LOST, liveness;
  - *refused at open* (`MigrationsPending`, `BackupUncreatable`): invalid;
    the start fails; no reason key, being the machine's.

  The normative text is adapter-neutral; SQLite, the reference adapter,
  maps its extended result codes: BUSY and LOCKED transient; FULL, the
  other IOERR codes, READONLY and CANTOPEN at runtime unwritable;
  READONLY_DBMOVED ("the database file has been moved since it was
  opened") and IOERR_FSYNC lost, a reopen being the only mend, and a
  success after a failed fsync not to be trusted; IOERR_SHORT_READ ("might
  be due to a truncated file"), IOERR_CORRUPTFS, CORRUPT and NOTADB
  damaged. A cause keeps the driver's whole extended code, never only its
  primary byte.
- **A dead serve rejoins; it never drains.** The runtime that started a
  serve starts it again when it ends on a failure, never the host's code
  and never a process restart, on the connection backoff above, reset on
  the first message the rejoined serve receives (as gRFC A17 resets its
  own). Meanwhile its handlers report BEHIND and readiness stays
  SERVING: the broker coming back mends it. Every failure is reported to
  the host's report callback, logged and counted (`angzarr.serve_failed`,
  `subscription`, `reason`), never discarded.
- **Startup.** A runtime binds and registers its names as early as its
  host lets it; its start and resume run with readiness NOT_SERVING and
  liveness SERVING. Whatever comes before the bind (the store's open, the
  migration check, the lock) is bounded by the host's deadline;
  otherwise the deployer needs a startupProbe on `angzarr-liveness`,
  `failureThreshold` times `periodSeconds` above the longest pre-bind
  work (`health.md` §2 gives the recipe). Catch-up is BEHIND, never a
  startup probe: it recurs at every serve and rejoin.
- **Shutdown.** Readiness, and `""` with it, go NOT_SERVING first; then
  in-flight calls and deliveries finish; liveness stays SERVING through
  the drain and goes NOT_SERVING as the server stops. Kubernetes already
  marks a terminating pod's endpoints not ready ("Terminating endpoints
  always have their `ready` status as `false`"); the order matters for
  gRPC clients and proxies that watch health, and a deployer behind a
  Service adds a preStop delay.
- **Supervision (14.63).** A host probes a child's named statuses, never
  `""`: it watches both (Health/Watch) rather than polling, and keeps a
  periodic, deadline-bound Check of `angzarr-liveness` only as the wedge
  probe, the one thing a watch held open by a wedged child cannot show.
  A status counts as failed only after its failure threshold of
  consecutive failed observations (3 by default). Readiness failed
  withdraws the child's calls and never restarts it; liveness failed for
  the whole grace restarts it, each restart after an exponentially
  growing delay on the connection backoff, still within the restart
  limit. Liveness is ignored during a stop the host itself started. A
  child answering either name NOT_FOUND or UNIMPLEMENTED is
  misconfigured: refused at its start, or, later, stopped and not
  restarted, under `EMBEDDED_REASON_CHILD_NOT_SERVING`.
- **Operational state (14.163).** The owner: "note that these are
  operational, not in an aggregate". Halts, their resumes, suspensions
  and their resumes, and replay records are the runtime's operational
  state, kept durably beside positions and dead letters, never events in
  any aggregate's stream; an export carries them and an import restores
  them.
- **`bus-interface.md` §6's HALT** said a halted handler has no resume
  call, against §6.1 and 14.163's ResumeHalt; it now names ResumeHalt.
- Not liveness on `""`, because gRPC defines `""` as the overall status
  and every default client reads it: a load balancer on its default would
  keep routing to a drained runtime. Not readiness only on `""` with
  liveness on `""` too, the arrangement this replaces, because a
  dependency outage then restart-looped a supervised child up to its
  limit.
- Cost: every runtime registers three statuses and keeps its
  `RuntimeReadiness`; every adapter classes its driver's codes and keeps
  the whole code; the ports' `StoreError` gains `Damaged`, `Lost`,
  `MigrationsPending` and `BackupUncreatable` and `Unavailable` a class,
  and the conformance suite changes with every adapter; the bus pauses on
  UNWRITABLE and rejoins a dead serve; a host's supervisor watches,
  thresholds and backs off; a deployer's probes must name their services,
  and one on the old `""` liveness restarts on a drain.
- Aligns with: Kubernetes' liveness, readiness and startup probes and
  their recommendation of `liveness` and `readiness` service names
  ([concepts](https://kubernetes.io/docs/concepts/configuration/liveness-readiness-startup-probes/),
  [task](https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/),
  [pod termination](https://kubernetes.io/docs/concepts/workloads/pods/pod-termination/),
  `GRPCAction` in kubernetes/api `core/v1/types.go`); gRPC's
  [health checking](https://github.com/grpc/grpc/blob/master/doc/health-checking.md)
  (`""` overall, NOT_FOUND for an unregistered name, a deadline on the
  rpc), [connection backoff](https://github.com/grpc/grpc/blob/master/doc/connection-backoff.md)
  and [gRFC A17](https://github.com/grpc/proposal/blob/master/A17-client-side-health-checking.md);
  grpc-go's `health/server.go` and tonic-health's `server.rs` (a
  reporter that registers `""` SERVING at creation is set before serving);
  `grpc_health_probe` and Envoy's `HealthCheck.GrpcHealthCheck`, which
  default to `""`; SQLite's [result codes](https://www.sqlite.org/rescode.html)
  and [transactions](https://www.sqlite.org/lang_transaction.html);
  Spring Boot's liveness and readiness states (liveness never based on
  external checks; a shared dependency in readiness "a judgement call")
  and ASP.NET Core's health checks, whose Degraded still serves, as a
  component's conditions do here. Diverges from grpc-go's `Shutdown()`,
  which flips every status at once: liveness stays SERVING through the
  drain, as Spring keeps its liveness CORRECT. Sources as collected
  in the owner's validation of 2026-12-15.
- Consequences: additive, no wire break: `types.proto`
  (`RuntimeCondition`, `RuntimeFailure`, `RuntimeReadiness`; comments of
  `ComponentReadiness`), `readiness_admin.proto` (two RPCs, two
  requests), `child_protocol.proto` (`readiness_service` = 3,
  `liveness_service` = 4, set), `reasons.proto` (keys 104 and 105
  appended, with their en-US messages, pinned by
  `scripts/check_reason_keys.py`; `EMBEDDED_REASON_CHILD_NOT_SERVING`'s
  comment and message). `health.md` (new), `readiness-admin.md` §4
  (new), `bus-interface.md` §2.1, §2.3, §6 and §6.1,
  `component-registration.md` §5, §7 and §8, `child-protocol.md` §2, §5,
  §7, §8 and §10, `upcasting.md` §5 and §8, `reason-keys.md` §10.9,
  §10.10, §10.65 and §10.66 (new), §11 and §11.1. 14.51, 14.63, 14.80,
  14.159 and 14.163 marked amended. Scenarios C-1185 to C-1200
  (`runtime_health.feature`) and C-1201 to C-1205
  (`parity/host/supervision.feature`) added; C-0763, C-0764 and C-0765
  amended to name the child's liveness.

> **Amended by 14.165 (ruled 2026-12-15):** "Operational state" no longer lists halts or their resumes: a halt is held in the runtime's memory and re-derived from the letters at a restart or an import. Suspensions and their resumes, and replay records, stay operational state, kept in the runtime's operational store beside positions and carried by export and import. `bus-interface.md` §6's HALT names no resume call: a halt clears itself. `reason-keys.md` §10.65 and §10.66 are now §10.64 and §10.65, and keys 104 and 105 are 103 and 104.

> **Amended by 14.166 (ruled 2026-12-16):** readiness becomes SERVING once the runtime is started, waiting on no resume; a dead serve's handlers report no condition while it rejoins, and the rejoined serve catches nothing up: each stream is caught up when an event of it arrives.

> **Amended (the owner's ruling, 2026-12-16):** the wedge bound is watched per named store, one watch per store from its first open, a store opened lazily included; `WRITER_WEDGED` and `STORE_LOCKED` are each judged per store and aggregated, the condition held while it holds for any store, with one `RuntimeFailure` per store naming it (`RuntimeFailure.store` = 3, additive), so readiness names the wedged or locked store. `health.md` §3 and §4 and `types.proto` follow.

> **Amended by 14.200 (the owner's ruling, 2026-12-23):** the failed write is not the probe, and no refused write is kept: a small test write, which leaves no trace, clears UNWRITABLE.

> **Amended by 14.203 (the owner's rulings, 2026-12-23):** a handler in another process reports DISCONNECTED while its serve rejoins, and stops on a refused credential.

**14.165 The owner's ruling, 2026-12-15: a halt clears itself and is
the runtime's memory; an inline transient hold is memory too; a
suspension is durable operational state.** Amends 14.161 (an inline
handler's held position under a retryable failure not retried), 14.163
(ResumeHalt, what releases a halt, the park bound after a resume, the
halted mark, the admin operations and their keys) and 14.164
(operational state, and `bus-interface.md` §6's HALT). The owner:
"retry or other transients should not dead letter. anything permanent
should".
- **A halt clears itself; ResumeHalt is dropped.** A handler halted by
  HALT, or by a failure past its park bound, stays halted until every
  letter holding it is cleared, by a replay recorded APPLIED or DUPLICATE
  or by a delete (C-1162); then it runs again. With halts clearing
  themselves there is no operator resume of a halt: the operation
  `ResumeHalt` and its permission `resume-halt` are gone, and so is the
  key that answered a handler not halted. Nothing of "the park bound
  after a resume" remains: the only way out of a halt is clearing its
  letters, which lowers the count of parked streams as it goes.
- **A letter holding a handler** is one it failed on as the receiver at
  which its position stays: the letter that halted it and each parked
  stream's letter. A letter whose position moved past it (SKIP's, bad
  parsing's, a sender's undelivered letter) holds nothing.
- **The halt bit is the runtime's memory.** Whether a handler is halted
  is held in the runtime's memory, never stored. After a restart the
  runtime re-derives it from the letters: under PARK the handler is
  halted again if the letters holding it number more than its park
  bound; under HALT, if any remains. An import re-derives it the same
  way. So a restart while 1 to `park_bound` letters remain lifts a
  PARK-bound halt early, each of those streams still parked by its
  letter. Accepted: the bound measures failures at once, and what is left
  is within it; a parked stream is held by its letter across the restart
  as before (14.163).
- **An inline transient hold is the runtime's memory.** An inline
  handler whose retryable failure is not retried (angzarr-embedded's
  kernel with retrying off) holds its stream in the runtime's memory:
  readiness reports DEGRADED and names the stream in `held_streams`,
  with 0 unreplayed letters (14.161). Transients write no letter; only a
  permanent failure is dead-lettered. After a restart the stream is
  simply owed work, run by `Kernel::resume` (14.161's "work owed after a
  crash is the kernel's").
- **Suspensions stay durable operational state.** A suspension and its
  resume are never aggregate events (14.163, 14.164); they are kept in
  the runtime's operational store, beside its positions and its dead
  letters, and an export carries them and an import restores them. Which
  table or record holds them is the adapter's. Replay records stay
  operational state as 14.164 has it. Halts and their resumes leave that
  list: a halt is memory, and has no resume.
- **The key.** `ANGZARR_REASON_HANDLER_NOT_HALTED` (101) is removed. As
  14.100 and `reason-keys.md` §7 have it before 1.0, a removed key is
  simply gone from its enum, with no reservation, and the live keys stay
  numbered densely: `ANGZARR_REASON_SUSPENSION_NOT_FOUND` is 101,
  `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD` 102,
  `ANGZARR_REASON_STORE_LOST` 103 and `ANGZARR_REASON_STORE_DAMAGED` 104.
  Not a wire break against the draft's baseline: all five were added
  after it (14.163, 14.164), so `buf breaking` against the merge base
  passes; JSON carries names. Its name is not given to another key.
- Not a durable halt, because the letters already record what holds the
  handler: a halt kept beside them would be a second record of one fact,
  free to disagree with it after a crash or an import.
- Cost: an operator who has mended the cause must still clear each
  letter (replay or delete) to lift a halt, a hundred after a bad deploy
  that halted at the bound; a restart part-way through clearing can lift
  a park-bound halt before the last letter is cleared; every runtime
  re-derives its halts from its letters at start, as it already does its
  parked streams; a runtime pinned to 14.163's numbering reads keys 102
  to 105 one lower.
- Aligns with: Axon Framework's sequenced dead-letter queue, which
  decides whether a sequence is held by asking the queue whether it holds
  a letter for it, never from a flag kept beside it; Kafka's consumer
  `pause`, held in the consumer's memory and gone at a restart; Spring
  Kafka's container stop, likewise in memory; and Kubernetes' `suspend`,
  a field of the stored object, as a suspension is kept here (knowledge,
  not re-verified).
- Consequences: `reasons.proto` (101 removed, 102 to 105 renumbered 101
  to 104, comments' sections), `reasons.en-US.ftl`, `types.proto`
  (HALTED's comment), `scripts/check_reason_keys.py` and its test.
  `bus-interface.md` §2.3, §6 and §6.1 (now "Suspension", three
  operations), `dead-letters.md` §1 and §5, `dlq-admin.md` §4,
  `readiness-admin.md`, `projectors.md` §6, `reason-keys.md` §10.62
  removed and §10.63 to §10.66 renumbered §10.62 to §10.65, and the
  site's error-recovery page. 14.161, 14.163 and 14.164 marked amended.
  Scenarios C-1173, C-1174 and C-1175 (`handler_suspension.feature`)
  retired, their ids never reused; C-1206 and C-1207
  (`handler_failure.feature`), C-1208 (`readiness.feature`), C-1209 and
  C-1210 (`handler_suspension.feature`) added; C-1180 retitled (no
  resume of a halt), C-1147's comment amended.

> **Amended by 14.166 (ruled 2026-12-16):** an inline hold owed after a restart is run when an event of its stream next arrives, or at a catch-up an operator triggers, never by a resume pass at the start.

> **Amended by 14.168 (ruled 2026-12-16):** a halt is re-derived at a restart from the park marks in the position store (under PARK, more parked streams than the bound; under HALT, any), not from the letters.

> **Amended by 14.171 (ruled 2026-12-16):** an inline transient hold, like any work a handler run inline owes, is run at the next start by the restart cursor, or at the stream's next event, whichever comes first.

> **Amended by 14.176 (ruled 2026-12-18):** the halt bit is not memory: a handler is halted exactly while its park marks call for it (under PARK more parked streams than its bound, under HALT any), so a release that brings the parked streams back to the bound lifts it at once, running or restarted, and a restart re-derives nothing. "A restart while 1 to `park_bound` letters remain lifts a PARK-bound halt early" no longer holds: the running runtime lifts it there too.

> **Amended by 14.199 (the owner's ruling, 2026-12-23):** each stream a halt keeps waiting is given the waiting mark, and the end of the halt goes on with the marked streams.

**14.166 The owner's rulings, 2026-12-16: an event receiver catches a
stream up when an event of it arrives, and never at its start; a
coordinator answers which streams are behind and catches up when asked;
BEHIND is dropped.** Amends 14.128 (the coordinator's catch-up pass,
`ListStreams`' answer), 14.158 (where a lost publish reaches a handler),
14.159 (BEHIND), 14.161 (an inline handler is never behind), 14.164 (a
rejoined serve's catch-up, readiness after a resume) and 14.165 (an
inline hold owed after a restart, run by `Kernel::resume`). Why: an
application over a store of about 740,000 events took 148.6 s to start,
past its supervisor's 120 s limit, because its start listed every stream
of every source aggregate by reading every event and then read each
stream; a start's cost must not grow with the store. The owner: "the
general case is that it is in response, per aggregate root, to an event
coming in", and "I want the coordinator to be able to ask that
diagnostically and have a triggered catch up". The rest of this entry is
the owner's rulings as relayed on 2026-12-16, not quoted.
- **The catch-up is per stream, on an event.** An event receiver (a
  policy, a process manager, a projector; inline or served, embedded or
  distributed) catches a stream up when an event of that stream arrives
  for it: it first reads the stream from its position up to the event,
  hands those events in order, then hands the event. This is the bus's
  one fill (`bus-interface.md` §16.4) and the inline chain's catch-up of
  the written stream; it is THE catch-up. A receiver with no position in
  the stream (one added over existing history) reads it from sequence 0,
  so it builds each stream the first time an event of it arrives.
- **A start does nothing of the kind.** At its start, a serve, a rejoin
  or a reconnect, a receiver lists no stream, compares no head and reads
  no event: the cost of a start does not depend on what the store holds.
  The one thing a start does is send the outbox entries a crash left
  unsent (a process manager's and a policy's, `policies.md` §5): it reads
  those entries, and only those, and sends them. Its cost is what was
  pending, never the history; it delivers work already recorded as owed
  and is not a catch-up.
- **The diagnostic, on request.** The coordinator that keeps a
  receiver's positions answers, when asked, which streams of the
  receiver's sources are behind and by how much: it lists each source
  aggregate's streams with their heads (`EventQueryService.ListStreams`,
  which now answers each stream's head, `StreamHead`), compares each head
  with its own position, and answers each stream whose head is past it
  (`ReadinessAdminService.ListBehindStreams`). It runs only when asked,
  never at a start and never for readiness. The listing is answered
  without reading events: its cost is per stream, never per event; how a
  store does that is the store's.
- **The triggered catch-up, on request.** On an explicit request the
  coordinator catches its receiver up on one named stream, or on every
  stream the diagnostic finds behind (`ReadinessAdminService.CatchUp`):
  each read from the receiver's position and handed in order, as an
  arriving event's catch-up hands it, a stream's answer reporting its
  outcome and the progress (the done-th of the total behind). A failure
  partway is the receiver's failure setting's, as on any event: SKIP
  writes the letter and goes on, PARK writes it and holds that stream,
  the call going on to the next, HALT writes it and halts the receiver,
  ending the call; a retryable failure holds the stream and writes no
  letter (14.165). A catch-up of a stream while events of it arrive hands
  each event once, in sequence order. The diagnostic and the triggered
  catch-up are for inspection and for streams stranded with no new
  event; they are not a second normal path.
- **Why the readiness admin.** Both are on `ReadinessAdminService`, not
  `DlqAdminService` and not a new service: the diagnostic answers a
  question about a component's currency, which is the readiness admin's
  subject, and the catch-up is its remedy, as a replay is the remedy of
  the dead-letter admin's subject; the dead-letter admin is scoped to
  letters. They are the component's (its coordinator's) own admin RPCs,
  part of its admin surface, which the admin API exposes; the admin
  application, how components register with it and who calls these
  RPCs are a decision of their own, not this one. Its failures: `ANGZARR_REASON_COMPONENT_NOT_FOUND` (14.162),
  and three new core keys, `ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER`
  (105, FAILED_PRECONDITION), `ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD` (106,
  FAILED_PRECONDITION) and `ANGZARR_REASON_CATCH_UP_REQUEST_INVALID` (107,
  INVALID_ARGUMENT); a read service that does not answer is
  `ANGZARR_REASON_STORE_UNAVAILABLE`.
- **BEHIND is dropped.** With no pass, nothing makes a handler behind
  that the runtime knows without asking the store, and a probe must stay
  constant-cost and never consult the read service.
  `READINESS_CONDITION_BEHIND` is removed. A stream held at a failure,
  parked or not, is DEGRADED in every mode, its stream named (as 14.161
  had it inline); a halted handler is HALTED beside DEGRADED in every
  mode. A dead serve's rejoin adds no condition to the handlers it served:
  its failure is reported and counted (`angzarr.serve_failed`). 14.161's
  "an inline handler is never behind" goes with the condition: no mode
  has it.
- **Consequences, accepted.**
  - No readiness condition says "caught up". A host that wants that
    guarantee runs the diagnostic or a triggered catch-up itself.
  - Work owed at a crash on a stream that is never written again stays
    owed until an event of it arrives or an operator catches it up; the
    diagnostic shows it.
  - A lost publish (14.158) reaches its receivers when the stream's next
    event arrives, or at a triggered catch-up; never at a start.
  - A receiver added over existing history builds each stream the first
    time an event of it arrives; streams never written again stay unbuilt
    until a triggered catch-up.
  - Readiness becomes SERVING once the runtime is started, its outbox
    entries sent; it waits on no resume.
  - An aggregate's or a process manager's state is loaded when an input
    for its stream arrives, and MAY be held in a cache bounded by a
    host-given byte budget, the least recently used dropped, in snapshot
    form: the owner, "snapshots are this state" (`pipeline.md` §4). A
    projector's state is never cached: a projector owns its own. The
    cache is filled on demand and never warmed at a start. Process
    managers take the aggregate's one snapshot mechanism, not a second
    one: `snapshots.md` already wrote and offered a process manager's
    state (§2, `ProcessManagerResponse.state`; §3, a
    `ProcessManagerRequest`), and its aggregate-only wording (§1, §2's
    storage policy, §4's rule, the `Snapshot` comment) is widened to
    both. No new message or field.
- **The wire.** `EventQueryService.ListStreams` streams `StreamHead`
  (`cover`, `next_sequence`) instead of `Cover`. `ReadinessAdminService`
  gains `ListBehindStreams` (`ListBehindStreamsRequest`, streaming
  `BehindStream`) and `CatchUp` (`CatchUpRequest` with `CatchUpBehind`,
  streaming `StreamCatchUp` with `CatchUpOutcome`).
  `READINESS_CONDITION_BEHIND` (1) is removed; as 14.100 has it before
  1.0, with no reservation, and the other values keep their numbers until
  the review's one renumber (14.130). Both changes break the wire
  against the released baseline: `buf breaking` fails until the draft
  moves (14.113). No frozen package is touched.
- Not a start-time listing compared by heads, because it still grows
  with the number of streams and runs whether or not anything is owed.
  Not a periodic sweep, for 14.158's reason.
- Cost: a stream with owed work and no new event waits for an operator;
  the first event of a long-idle stream pays its whole catch-up; BEHIND's
  readers (a console, a probe) lose it and must ask the diagnostic.
- Diverges knowingly from Axon Framework's tracking processors and
  EventStoreDB's catch-up subscriptions, which read on from one stored
  global position at their start: angzarr has no store-wide position
  (14.123), so a start-time catch-up must visit every stream, which is
  the cost refused here. Aligns with read-through loading of an aggregate
  when its command arrives, the common practice of event-sourced
  frameworks (knowledge, not re-verified).
- Consequences in the spec: `query.proto` (`StreamHead`),
  `readiness_admin.proto`, `types.proto` (BEHIND removed; the conditions'
  comments), `reasons.proto` 105 to 107 and `reasons.en-US.ftl`,
  `scripts/check_reason_keys.py` and its test. `cross-process-delivery.md`
  §3 and §4, `bus-interface.md` §2.1, §2.3, §6.1, §8, §10, §15.6, §16.4 and
  §16.7, `health.md` §2, §3 and §6, `queries-and-subscriptions.md` §1,
  `readiness-admin.md` (§5 and §6 new), `reason-keys.md` §10.66 to
  §10.68, `pipeline.md` §4, `projectors.md` §6, `policies.md` §5,
  `process-managers.md` §2, `child-protocol.md`,
  `component-registration.md` §8, `diagnostics.md`, and the site's
  error-recovery, projector and replay pages. 14.128, 14.158, 14.159,
  14.161, 14.164 and 14.165 marked amended. Scenarios: C-0958, C-0961
  (`catch_up.feature`), C-0772, C-0773, C-0774
  (`processed_state.feature`), C-0838 (`projector_delivery.feature`),
  C-1000 (`process_manager_delivery.feature`), C-1138, C-1139, C-1147,
  C-1148, C-1171, C-1172, C-1184, C-1208 (`readiness.feature`), C-1186,
  C-1196 (`runtime_health.feature`), C-0832, C-0957
  (`subscriptions.feature`) and C-1178's example rewritten; C-1137 and
  C-1146 (`readiness.feature`) retired, their ids never reused; C-1211
  to C-1219 (`catch_up.feature`), C-1220 (`subscriptions.feature`) and
  C-1221 (`readiness.feature`) added. C-0959, C-0960 and C-0616 hold
  unchanged.

> **Amended by the owner (ruled 2026-12-16):** a bus serve's start reads what changed since a saved change-feed cursor, and nothing more. Why: an alarm or an idle-close timer serves exactly the streams nothing else writes to, so an event committed before a crash and never handed to its served receiver waited for an operator for good. At a serve's start (a start, a rejoin, a reconnect) the bus reads the cursor saved for each subscription and asks the store which streams changed since it (the change feed, `Changes::changed_through`); each stream of the subscription's scope whose head is past its position is caught up as a triggered catch-up is, through its stream's fill (`bus-interface.md` §16.4). The cursor is advanced only once nothing up to it is owed (at a quiet point of the serve, or a clean stop), so a second crash reads a longer window and positions deduplicate what it hands again. It is kept per subscription, in the operational store beside positions (a table of its own); a subscription with none starts from the feed's position at its first serve. Its cost is the commits since the cursor, never a listing of every stream, so the 148.6 s start stays refused. A cursor older than the feed keeps (an overflow) is reported, never answered by a full scan: the operator runs the diagnostic and a triggered catch-up. It lives in the bus, for every transport (the store's own, a broker's); an inline handler's owed work keeps 14.166's rule. Amends the second bullet ("A start does nothing of the kind"), whose outbox send stands, and the consequences on a crash's owed work and a lost publish (14.158): both reach a served receiver at its next start too. No wire change. `bus-interface.md` §15.6 and §16.4, `health.md` §2 and §6, `cross-process-delivery.md` §3 and §4, `catch_up.feature`; C-1211 retired, its id never reused; C-1213 rewritten (its stream committed before the receiver's first serve); C-1262 to C-1264 added.

> **Amended by 14.170 (ruled 2026-12-16):** the state cache holds nothing of a component that declares no state.

> **Amended by 14.167 (ruled 2026-12-16):** the admin application, how components register with it and who calls the readiness admin's ListBehindStreams and CatchUp are decided: a human calls them through the admin application, which forwards them to the receiver's coordinator; in angzarr-embedded the host calls them in process (`admin.md`).

> **Amended by 14.168 (ruled 2026-12-16):** a stream released from a park is caught up at once, that stream alone, from its position, reading again the events dropped while it was parked.

> **Amended by 14.171 (ruled 2026-12-16):** the restart cursor is every receiver's: a driven hub keeps it as a served one does, the runtime's start driving it through the restart read, so an inline handler's owed work is handed at the next start too (`divergence_inline_restart` retired).

> **Amended by 14.172 (ruled 2026-12-20):** a catch-up and the restart read of a projector that keeps its own position ask it for its positions (in one batch at the restart read) instead of reading them from the store; the restart cursor stays the bus's.

> **Amended by 14.181 (the owner's rulings, 2026-12-20):** a reactor's kept state is a `Snapshot` too, one per (reactor, source stream), cached as an aggregate's and a process manager's state is, handed under its own checks, and stored apart from their snapshots (`snapshots.md` §6).

> **Amended by 14.183 (the owner's ruling, 2026-12-22):** the state cache is updated with a step's new state only after the step's write has committed (`pipeline.md` §4).

> **Amended by 14.199 (the owner's rulings, 2026-12-22 and 2026-12-23):** there is no change feed and no restart cursor. A start goes on with the streams its handlers had marked waiting, and looks at no other. A projection held in memory is built from the beginning when its host asks (14.201).

**14.167 The owner's rulings, 2026-12-16: the admin application, the
internal admin API, the suspension and republish RPCs.** Follows 14.166,
which left the admin application, how components register with it and
who calls a component's admin RPCs to a decision of their own. Amends
14.162 (its two admin rulings, `AdminOp` and the token gate, made
normative), 14.163 (bus-interface.md §6.1: the RPCs placed), 14.132 and
14.162 A1 (in angzarr-embedded the admin is an internal API the host
calls) and bus-interface.md §16.10 (the republish's proto, from the
backlog). The rulings, as relayed on 2026-12-16, not quoted:
- **Distributed: an admin application of its own.** The admin
  application runs as its own application and container. At its start
  each component registers with it, giving its name, its kind and its
  admin address. The admin application learns which admin services a
  component serves through gRPC server reflection
  (`grpc.reflection.v1.ServerReflection`), the standard way; the
  registration carries no list of services. A human's admin call goes
  through the admin application, which authenticates and authorizes the
  human and forwards the call to the registered component; a component's
  admin address need be reachable only from the admin application.
- **Embedded: an internal API.** angzarr-embedded has no admin
  application: the admin is an internal API the host calls directly.
- **Scope.** Through the admin surface: the triggered catch-up and the
  behind-streams diagnostic (14.166), dead-letter list, replay and delete,
  readiness, the republish of events, and the suspension operations
  §6.1 defined, whose RPCs are now specified; and, in angzarr-embedded,
  the replay of a bus-served handler's dead letters, which today fails
  receiver unknown.
- **Standards first.** grpc.health.v1.Health where health is meant;
  nothing parallel where a gRPC standard exists.
- **A plain application, on leases** (the same day, after a draft that
  held a registration stream and recorded registrations as events in an
  aggregate of the admin application). The owner: "this should not use
  angzarr internals. simple web/grpc app. the leases are fine", and
  registrations are "not events". And: "app level heartbeat, and we'll
  likely need it between coordinators and driven grpc as well. one code
  block". And, approving this decision with it: "one api for
  keepalive/heartbeat, lets make it adjustable/selectable/trivial to
  change. but children keep health as a default".
- **Facts are imperative.** The owner: a fact is named as a request to
  record (`Record<Something>`), as the example protos name theirs; the
  glossary that called them past tense is corrected.

What this decision draws from them (docs/design/admin.md):
- **The admin surface** is each component's set of admin operations, by
  service and method, each with a permission, an open name (`AdminOp`):
  the DLQ admin, the readiness admin, `SuspensionAdminService` (new),
  `StreamAdminService` (new), the edition admin, grpc.health and the
  admin application's own listing. A method with no permission mapped is
  denied. Who called goes to the security log only.
- **Registration.** `AdminRegistryService.RegisterAdmin` (component,
  kind, admin address, an instance id minted at the start): per
  instance, so replicas register apart; only a framework component's
  mTLS identity may call it. Called the admin registration, never
  "registration" alone, which stays the coordinator's descriptor held.
- **Reflection.** When an instance registers anew, the admin application
  calls `ServerReflectionInfo` `list_services` at its admin address
  before answering; an address that does not answer is
  `DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED` and the instance retries
  at its next heartbeat. Read once per instance id: a restarted
  instance has a new id. The admin application serves reflection of the
  union it forwards, so a console decodes every answer.
- **One liveness API** (`liveness.md`, new). A watcher learns of each
  holder one outcome, `alive` or `lost`, now and on change; a holder has
  one duty, started and stopped with it. Three mechanisms behind it,
  selected per use by the host's configuration (`liveness.mechanism`),
  every parameter the host's: `heartbeat`, an application-level lease (a
  renewal every `heartbeat_interval`, 10 s by default, never above a
  third of the lease; expiry after `lease`, 30 s by default, at least
  twice the interval; a renewal of an unknown holder creates the lease,
  so a restarted watcher is refilled; a stopping holder releases);
  `health`, the grpc.health watch and periodic liveness check of child
  supervision, its parameters unchanged; `keepalive`, HTTP/2 PING (20 s,
  10 s timeout, 10 s minimum), only with no terminating proxy between
  (14.117's finding: such a proxy answers PING itself). Users act on the
  outcome, never on a mechanism, so switching one changes none of them.
  angzarr implements it once: one code block for the watcher's side and
  one for the holder's. Defaults: a host and its local child processes,
  `health`; the admin registration and a coordinator and the components
  it drives across a network, `heartbeat`.
- **Liveness of a registration: the heartbeat, by default.** RegisterAdmin
  is also the renewal, every heartbeat interval; the lease is the admin
  application's configuration (30 s by default), dropped when it
  expires; a stopping instance calls `DeregisterAdmin`. The
  registrations are the admin application's memory: it is a plain gRPC
  and web application, using no angzarr store, aggregate or event. Chosen over the
  admin application watching each instance with grpc.health.v1 because
  a watch is the admin application's memory: after its restart no
  component knows to register again, since components register at their
  start. A lease re-fills a restarted admin application with the next
  renewals, drops a component that went away, needs no store in the
  admin application and no RPC but the registration itself. Health stays
  health's: grpc.health.v1.Health is forwarded like any admin service.
- **Forwarding.** The target is request metadata,
  `angzarr-admin-component` and optionally `angzarr-admin-instance`, so
  the forwarded message is the component's own request, unchanged; the
  method, deadline, cancellation and streams are forwarded; an unnamed
  instance is any live one serving the service, passed over only if it
  did not take the call; the component's status, key and messages come
  back unchanged. The human's credentials and the target keys are not
  forwarded.
- **Authentication and authorization at the admin application.** A
  bearer token (RFC 6750) from the deployment's identity provider, or a
  client certificate; none valid is UNAUTHENTICATED, the status alone;
  a method not granted is PERMISSION_DENIED, the status alone (14.143).
  No caller is trusted for its network. A component's admin server
  serves its admin services, grpc.health and reflection on an admin
  address of its own, takes calls only under the admin application's
  identity, and does not authorize the human again.
- **The suspension RPCs.** `SuspensionAdminService` with
  `SuspendStream`, `SuspendAggregate` (each answering core's new
  `Suspension`) and `ResumeSuspension` (Empty), at
  `/v1/admin/suspensions:suspend-stream`, `:suspend-aggregate` and
  `:resume`; §6.1's semantics, permissions and keys unchanged. An unset
  component is every handler in angzarr-embedded and, in a coordinator
  that runs one, its own. Not on `ReadinessAdminService`, for 14.163's
  reason: that service reads, and these change what runs.
- **Republish.** `StreamAdminService.Republish`, §16.10's republish from
  a point, on the aggregate's coordinator as decided there: one stream or
  every stream of an aggregate in one edition, from a sequence to an end
  or the head, a stream at a time within the publish credit, streaming
  `StreamRepublish` per stream with its progress. A service of its own
  because it is served on the admin address with the other admin
  services, never on `CommandHandlerCoordinatorService`'s address beside
  commands.
- **Embedded.** The admin surface is the runtime's internal API, the same
  operations, answers and keys, for every component it runs; the host is
  the caller and authorizes its own users. A dead letter of a handler the
  application serves on its bus is replayed through that subscription,
  as an inline handler's is; `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN`
  only when no component of that name and kind runs in either mode.
- **Where the admin application's protos live.** In the distributed
  transport's package, beside the admin services it forwards: the admin
  application exists only there, angzarr-embedded has none, and one
  service and six keys need no package of their own (14.64).
- **The keys.** Core, appended: `ANGZARR_REASON_SUSPENSION_REQUEST_INVALID`
  (108, INVALID_ARGUMENT, `field`), `ANGZARR_REASON_REPUBLISH_REQUEST_INVALID`
  (109, INVALID_ARGUMENT, `field`) and
  `ANGZARR_REASON_REPUBLISH_AGGREGATE_NOT_OWNED` (110,
  FAILED_PRECONDITION, `aggregate`). Distributed, appended:
  `DISTRIBUTED_REASON_ADMIN_TARGET_MISSING` (5, INVALID_ARGUMENT),
  `..._ADMIN_TARGET_UNREGISTERED` (6, NOT_FOUND, `component`),
  `..._ADMIN_SERVICE_NOT_SERVED` (7, UNIMPLEMENTED, `component`,
  `service`), `..._ADMIN_TARGET_UNREACHABLE` (8, UNAVAILABLE,
  `component`), `..._ADMIN_REGISTRATION_INVALID` (9, INVALID_ARGUMENT,
  `field`) and `..._ADMIN_REFLECTION_FAILED` (10, UNAVAILABLE,
  `component`, `admin_address`). None is ever a dead letter's reason.
- Not a lease-free registration with the admin application's health
  watch, for the restart above. Not a hand-kept list of services in the
  registration: the owner's ruling, and reflection already answers it.
  Not a typed proxy per admin service with the target as a request
  field: the DLQ admin's requests name no component, and a generic
  forward by metadata takes any admin service an application adds
  without a change to the admin application. Not authorization in each
  component: one place grants permissions, and the human's credential
  never spreads past it. Not a held registration stream on HTTP/2
  keepalive, recorded as events in a registry aggregate: the owner's
  walk-back; keepalive does not cross a terminating proxy, and
  registrations are not events (as 14.134 has presence).
- **Coordinators and the components they drive.** A host supervises its
  child processes through the liveness API, its mechanism `health`, the
  default for children, so child supervision's behaviour is unchanged
  (`child-protocol.md` §8 now names it). A coordinator and the gRPC
  components it drives across a network are a use with `heartbeat` as
  its default, named here and not yet specified; until a decision of its
  own a coordinator re-describes its business process on each reconnect
  (`component-registration.md` §4).
- Cost: every distributed component serves a second, admin, address with
  reflection and health on it, and renews a lease on its host's timer;
  a deployment runs and secures one more application, and issues it the
  identity every admin server admits; the admin application is in the
  path of every admin call, so while it is down no human admin call is
  made (the components run on, unaffected); a suspension of every
  handler is a call per handler in a distributed deployment.
- Aligns with: gRPC server reflection (grpc/grpc
  doc/server-reflection.md) and its use by grpcurl and Postman to
  discover services; Kubernetes' `Lease` and etcd's lease keep-alive for
  liveness by renewal; Consul's and Eureka's registration with a
  TTL renewed by its holder; Envoy's and the Kubernetes API server's
  pattern of one authenticating, authorizing front that forwards to
  backends reachable only from it; Kubernetes' `kubectl proxy` and API
  server proxy, which forward to a named target (knowledge, not
  re-verified).
- Consequences: wire additive (three services, one core message, nine
  keys appended; no field or value renumbered): `admin_registry.proto`,
  `suspension_admin.proto` and `stream_admin.proto` (new),
  `types.proto` (`Suspension`), both `reasons.proto` files and their
  `reasons.en-US.ftl`, `scripts/check_reason_keys.py` and its test.
  `admin.md` (new); `bus-interface.md` §6.1 and §16.10 and its backlog,
  `readiness-admin.md`, `dlq-admin.md` (its opening, §1 and §4),
  `component-registration.md` §4, `health.md` §1, `distributed-transport.md`,
  `reason-keys.md` §10.69 to §10.71 and §12.5 to §12.10, the README's
  package list, `liveness.md` (new), `child-protocol.md` §8, and the site's glossary (`event.md`,
  `command.md`) and `components/commands-vs-facts.md` (facts named in the
  imperative). 14.162, 14.163 and 14.166 marked amended. Scenarios
  C-1222 to C-1229 (`admin.feature`) added; C-1230 and C-1231, written
  for the walked-back registration stream, retired, their ids never
  reused.

> **Amended (the owner's ruling, 2026-12-16):** the imperative names reach the fixtures and docs: every fact named in the past tense (or as a state) in a feature, a fixture proto under `features/` or a site page is renamed `Record<Something>` (or the example wallet's own `ReleaseHold`), and no event is renamed. Where a fixture fact was recorded as itself, the event it records keeps the old, past-tense name (`orders.v1.RecordItemDelivery` records the new event `ItemDelivered`). The scheduler's core fact is renamed with them (`RecordAlarm`, under 14.90). Scenario text changes; no scenario id moves.

> **Amended by 14.180 (the owner's rulings, 2026-12-18):** SuspendStream names one stream by its Cover, exactly that stream in its edition (unset: main), not a root in every edition; ResumeSuspension and `Suspension` name it so, and `ANGZARR_REASON_SUSPENSION_NOT_FOUND` takes `stream` for `root`. Republish's scope is a oneof: a Cover, or an `AggregateFilter` of aggregate and edition.

> **Amended by 14.182 (the owner's ruling, 2026-12-20):** the admin application serves one query of its own beside its registry, `PurgeAdminService.GetPurgeReach`, what a purge reached, walked by the admin application itself, never forwarded (`admin.md` §6).

**14.168 The owner's rulings, 2026-12-16: one coordinator for every
event receiver; a process manager decides through the aggregate
pipeline, each trigger wrapped as a fact; nothing already handled is
forwarded; PARK is state in the position store.** Amends 14.31 (what a
process manager's business process serves), 14.118 (a process manager
"through their own pipeline", its interface and its outputs), 14.136 and
14.141 (a process manager's event's cause, named by its answer), 14.137
and 14.151 (a process manager's ReactToRefusal), 14.162 (A4's re-raise),
14.163 (PARK held by its letter; the relayed path), 14.165 (the halt
re-derived from the letters) and 14.166 (a released stream's catch-up).
The rulings, as relayed on 2026-12-16, not quoted:
- **Process managers go through the aggregate pipeline as facts.** A
  process manager's coordinator still RECEIVES EVENTS, which keeps
  14.118's reason: one event-handler interface, at the boundary, for
  policies, projectors and process managers. It then wraps each event
  mechanically, with no business logic, as an always-accepted fact and
  runs it through the aggregate pipeline: the fact path (Record, always
  accepted, with no refused arm), the snapshot-plus-tail load, the state
  cache, deduplication and the conflict re-run. The handler acts or does
  nothing; it never refuses. A handler failure is dead-lettered under the
  process manager's SKIP, PARK or HALT setting. The accepted answer gains
  OUTPUTS, the commands and facts a process manager sends, written to the
  outbox in the write that holds its events, with its positions on its
  source streams. The wrapped input is never stored on the process
  manager's stream: the stream keeps only the events it decided, each
  stamped with its trigger as cause (EventCause); a duplicate is caught
  by the source position written in the same write. Why this answers the
  CQRS Journey's objection (a process manager is not a consistency
  boundary and must hold no business rules): the fact delineation means a
  process manager cannot refuse what already happened; it reacts and
  sends commands, and the rules that can refuse stay in aggregates.
- **The coordinator never forwards an event it has already handled.**
  Standard for every event handler, in the coordinator, never per kind. A
  second replay of the same dead letter is not forwarded: it is a no-op
  with a recorded outcome. "Already handled" is known from the
  receiver's position for the stream in its position store, and a
  replayed letter is handled once its replay succeeds, which is recorded.
- **PARK is state in the coordinator's position store,** the same store
  and the same code for every event consumer. When a step fails under
  PARK, a policy's or a process manager's refusal callback included, the
  coordinator records in the position store that the root is parked at
  that position. When the next event of the root arrives, the coordinator
  reads the root's record, sees it parked, and drops the event. Parking is
  never inferred from how a dead letter is keyed; a refusal callback's
  letter is keyed by the refused command's id, so its stream never parked
  (the red test `under_park_a_failed_refusal_callbacks_letter_parks_its_stream`).
  A dropped event is not lost: when the root is released, 14.166's
  per-stream catch-up reads it again from the position.
- **A letter of unspecified kind** stays receiver-unknown on replay: the
  literal reading of 14.167.
- **Replaying a SKIP letter: the position wins** (the owner's later
  ruling, 2026-12-16: "position wins, skip letters should be resequenced
  and validated against current state prior to reattempting"). An event
  at or below the receiver's position is handled and is never handed
  again at its original position. A letter whose event is below it is
  RESEQUENCED: validated against the receiver's current state, then
  reattempted as a new input on it. Out of scope, named by the owner as
  future work and not specified here: an admin view of what applying a
  letter would do to the state (a dry run), and mechanical resequencing
  and dispatch from an admin screen.

What this decision draws from them (`event-receivers.md`, new;
`process-managers.md`):
- **One coordinator for every receiver.** A projector's, a policy's and
  a process manager's coordinators share one delivery path, inline and
  served, embedded and distributed, and differ only in the kind's step.
  For each arriving event, in order: a suspension or a halt holds it
  (unchanged, `bus-interface.md` §6 and §6.1); the receiver's record
  for the event's stream is read from its position store, its position
  and its park mark; a parked stream's event is dropped; an event below
  the position is already handled and dropped; an event above it first
  catches the stream up from the position (14.166); then the kind's step
  runs, and its position, its outputs, its letter and its park mark land
  in that step's one write. A dropped event is logged at debug, never
  dead-lettered and never counted as a failure.
- **The process manager's step.** The coordinator wraps one stored event
  of a source stream (every part of it, when an upcast split it) as
  `RecordTrigger { EventBook trigger }` and runs the aggregate pipeline
  on the instance's stream (the PM's aggregate, the trigger's edition,
  the trigger's correlation): step 1 validates; step 2 gives the fact
  produced provenance (the trigger, the PM's name, the trigger's depth +
  1), the trigger's correlation and a fact_id (below); step 3 loads the
  instance (its newest valid snapshot and the events after it, or the
  cached state) and then deduplicates by the PM's position on the
  trigger's stream, read after the load: at or past the trigger, it is
  DUPLICATE and nothing runs; the start rule (`process-managers.md` §4)
  is judged here, before business code; step 5 calls
  `CommandHandlerService.Record` and appends at the loaded head, in one
  write: the PM's events (each EventCause naming the trigger), its
  snapshot by its storage policy, its outputs addressed and stamped into
  the outbox, and its position past the trigger. The write is conditional
  on the head it loaded and on the position it read; losing either is a
  lost race, re-run from step 3 on the new head under the race re-run cap
  (`pipeline.md` §4), so two deliveries of one trigger decide once, and
  two triggers of one instance each decide on the state the other left.
  A refusal of a command the PM sent is wrapped the same way, as
  `RecordRefusal { RefusedCommand refused }`, whose write also clears
  the refused command's outbox entry, conditional on it still being
  pending; its events' cause is the event that caused the refused
  command.
- **The name `RecordTrigger`.** Imperative, as the project's facts are
  (`CaptureFunds`, `RecordRoundResult`, `RecordMoveRefused`); its verb is
  the fact path's own, Record, so the name says which pipeline it takes;
  and "trigger" is the spec's word for the event an event handler
  handles (`RefusedCommand.trigger`, 14.152). `RecordRefusal` follows it.
  Not `ReactToEvent` or `HandleTrigger`: React is a policy's verb and
  Handle the refusable command path's.
- **`ProcessManagerService` is folded into `CommandHandlerService`.** A
  process manager's business process serves `CommandHandlerService`, as
  an aggregate's does, and is called on Record only; `Accepted` gains
  `repeated io.angzarr.component.v1.Output outputs = 3`, the outputs an
  answer sends (each a root, a payload in its kind's arm, and its cause,
  the trigger's sequence), written to the outbox with its events.
  `ProcessManagerService`, `ProcessManagerRequest`,
  `ProcessManagerReactToRefusalRequest`, `ProcessManagerResponse` and
  `ProcessManagerEvent` are deleted; `process_manager.proto` holds the
  two wrappers. Why the smallest change: the ruling runs a process
  manager through the aggregate pipeline, and that pipeline's fact verb
  is Record and its answer `Accepted`; a service of its own would keep a
  second request and answer shape, a second dispatch in every client
  library and a second wire for one pipeline. An aggregate that answers
  outputs answers what its descriptor does not list (an aggregate has no
  sends): INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT, as any undeclared
  output. Every Output an Accepted holds names the trigger as its cause,
  which the client library fills; another is
  ANGZARR_REASON_CAUSE_NOT_IN_BOOK, the trigger being the handed book.
  A process manager's own event names no cause in the answer: one Record
  has one trigger, which the coordinator stamps on each of its events, so
  14.141's pairing has nothing left to pair, and a process manager's
  event can no longer name a page its book does not hold.
- **The wrapped fact's id.** Never recorded (the events carry
  EventCause, not FactCause), so never a deduplication key; still set,
  as every fact page's is: §3.2's reaction id of (trigger, the PM's
  name) without the index netstring, and a RecordRefusal's §3.3's of
  (the refused command's id, the PM's name) without it, so it never
  equals an output's id (`identity-and-streams.md` §3.3).
- **Still the PM's coordinator alone.** A process manager's coordinator
  serves no Handle or Record to any caller (`command-handling.md` §7):
  its Record call is to its own business process. Nothing is sent to a
  process manager, as 14.118 has it.
- **Already handled, for each kind of delivery.** An arriving or
  caught-up event: its position (above). A process manager's refusal:
  its refused command's outbox entry, cleared in the write that records
  it (`policies.md` §4 and §5). A replay of a letter: its replay record.
  A replay is delivered past a park and a halt (14.163), never past the
  position; it is not delivered when a replay of the same letter is
  already recorded APPLIED or DUPLICATE: the new replay is recorded
  DUPLICATE and nothing is delivered. The record is operational state
  beside the positions (14.164) and is written in the replayed step's
  own write, so a replay that lands lands once.
- **Resequencing** (`event-receivers.md` §4.1). A replay whose event is
  at the position (a stream parked at its failed event) is handed at its
  sequence. One whose event is below it (a SKIP letter, or a failure
  found after an outbox write) is first VALIDATED against the receiver's
  current state, in order: the receiver runs with its kind
  (ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN); it is a policy or a
  process manager, or a projector that declares it accepts an event out
  of order (`ProjectorDecl.accepts_resequenced`, copied into
  `ProjectorDescriptor`; else ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE,
  new, 111, FAILED_PRECONDITION, args `component`, `stream`, `check`,
  check "projector"); its stream was not purged past the event (check
  "purged") and is in an edition not ended (ANGZARR_REASON_EDITION_ENDED); the event decodes and
  upcasts under the current upcaster (ANGZARR_REASON_PAYLOAD_UNDECODABLE);
  and a process manager's start rule holds on the instance as it is now
  (ANGZARR_REASON_PM_NO_INSTANCE). A failed check records the replay
  FAILED with that key, delivers nothing and keeps the letter. Then the
  REATTEMPT, the position never written: a process manager's
  RecordTrigger decided by the pipeline on the instance's current state,
  its write holding its events (caused by the letter's event), its
  outputs and the replay's record; a policy's React handed the one
  event now, its outputs' ids derived as the first attempt's would have
  been, so a destination already holding one answers DUPLICATE, written
  with the replay's record in one outbox write. A projector's is OPT-IN
  (the owner's ruling of 2026-12-16, round 3): the coordinator cannot
  see or validate a read model, and a projector past an event applies a
  result only if it is newer than what it holds (14.138 P1), so only a
  projector that declares `accepts_resequenced` is handed the event,
  alone, with `ProjectRequest.resequenced` set; its answer may carry
  `ProjectResponse.preview`, its own account of the change, opaque to
  angzarr, kept in the replay's record (`DeadLetterReplay.preview`). One
  that does not declare it keeps its letter until it is deleted or the
  projection rebuilt. A reattempt that fails is recorded FAILED, the
  letter kept (keep-first), parking and halting nothing.
- **One mechanism, the pipeline's.** The reattempt is not a reordering
  mechanism of its own: a resequenced event is an input with no expected
  sequence, which the pipeline already decides on current state and
  re-runs on the new head when it loses the race (`pipeline.md` §4, the
  race re-run cap of 14.84; angzarr-embedded's `again`/`race_lost`). A
  process manager's RecordTrigger is a fact on exactly that path; a
  policy, stateless, has no head and re-runs React, its outputs
  deduplicated by derived id and decided at their destinations by the
  same path. The conflict modes of 14.122 (`conflict::judge`,
  `conflict::commuting`) are not reused, because they judge a client's
  expected sequence against the head, and a resequenced event has none
  (its receiver never decided on a version of its own stream); a fact has
  no Handling, and the generator refuses a mode on a process manager.
- **The warning.** Every resequenced replay, of any kind, is recorded
  and answered with `REPLAY_WARNING_RESEQUENCED`
  (`DeadLetterReplay.warnings`): the operator who asks for it is
  responsible for its outcome.
- **Held by a park** (`event-receivers.md` §4.2). A resequenced replay
  of a stream another letter parks is not failed: it is recorded PENDING
  with `DeadLetterReplay.held_by` naming the oldest parking letter, kept
  in the store across a restart, and runs by itself once the park mark
  is empty, after the release's catch-up, held replays oldest request
  first (replayed_at, then letter id), each validated again; a catch-up
  that parks the stream again keeps them held under the new letter. One
  held replay per letter; deleting the letter drops it; a suspension
  holds them with the catch-up.
- **The park mark.** Per (receiver, stream), beside the position: the
  letters that parked the stream there. Written in the write that keeps
  the letter, under PARK and under HALT (a halt's stream is parked too,
  14.163), whatever the failure: before the outbox write the position
  stays at the failed event; after it (a refusal callback's failure, an
  output its destination rejects as the sender's own), the position
  stays past the trigger and the stream is parked there. A letter's
  replay recorded APPLIED or DUPLICATE, or its deletion, removes it from
  the mark in the same write; with no letter left, the stream is
  released and caught up at once from its position, by 14.166's
  per-stream catch-up, the one stream alone: the events dropped while it
  was parked are read again from the store. A suspension still holds
  that catch-up until its resume. The park bound counts parked streams;
  a restart re-derives a halt from the park marks (under PARK, more
  parked streams than the bound; under HALT, any), never from the
  letters' keys.
- **Unspecified kind.** `dead-letters.md` §7 says it: a letter whose
  source_component_kind is COMPONENT_KIND_UNSPECIFIED names no running
  component of its kind, so its replay is recorded FAILED
  ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN.
- Not a PM service of its own wrapping the aggregate pipeline inside the
  coordinator, because the business process would still serve a second
  shape. Not storing the wrapped fact on the PM's stream and
  deduplicating it by fact_id, the aggregate's own way, because the
  ruling keeps the stream to the PM's decisions, and the source position
  already says what is handled, in the same write. Not parking by a
  letter's key, because a key names where on a stream a failure is (an
  event or an input), not which stream its receiver must hold, as the
  refusal letter showed. Not queuing a parked stream's arriving events,
  because the store holds them and the catch-up reads them in order; a
  queue would be a second copy, unbounded while the stream waits.
- Cost: every client library routes `RecordTrigger` and `RecordRefusal`
  to a process manager's handlers by the wrapped event's type, and drops
  its React and ReactToRefusal; the generator emits a process manager as
  a fact recorder; every runtime keeps a park mark per stream and a
  replay record per letter in its position store and writes them in the
  step's write; a stream released runs its catch-up at once; a process
  manager's write is conditional on its position as well as its head; a
  process manager's every trigger is its own call, so a book of n events
  is n calls and n writes.
- Aligns with: Yves Reynhout's Workflow Pattern
  (https://blog.bittacklr.be/the-workflow-pattern.html), in which a
  workflow is handed each event as an input it cannot reject and answers
  commands, in the same shape as a command handler; Emmett's workflows,
  "the same mental model as command handlers", whose inputs are events
  and whose outputs are commands; Axon Framework 5, which replaces sagas
  with workflows or event-sourced entities that react to events; and
  Wolverine with Marten, whose process managers are event-sourced
  aggregates handled through aggregate handlers. In each, a wrapped
  input is never rejected. The park mark follows Axon's sequenced
  dead-letter queue, which holds a sequence while it has letters and
  releases it when they are processed (knowledge, not re-verified).
- Consequences: wire (`buf breaking`'s WIRE_JSON reports no break: a
  deleted service and deleted messages are not wire breaks to it; client
  libraries and the generator take the change):
  `command_handler.proto` (`Accepted.outputs` = 3, additive),
  `process_manager.proto` (`ProcessManagerService` and its four messages
  deleted, `RecordTrigger` and `RecordRefusal` added), comments of
  `types.proto` (EventCause, the PM's descriptor, RefusedCommand, the
  refusal letter, `held_streams`), `policy.proto` (Output),
  `dlq_admin.proto` (REPLAY_OUTCOME_DUPLICATE's and PENDING's comments;
  `DeadLetterReplay.warnings` = 6, `preview` = 7, `held_by` = 8 and the
  `ReplayWarning` enum, additive) and `buy_in.proto`;
  `options.proto` (`ProjectorDecl.accepts_resequenced` = 1), `types.proto`
  (`ProjectorDescriptor.accepts_resequenced` = 2) and `projector.proto`
  (`ProjectRequest.resequenced` = 2, `ProjectResponse.preview` = 2), all
  additive;
  `reasons.proto` key 111 appended with its en-US message, pinned by
  `scripts/check_reason_keys.py` and its test. `event-receivers.md` (new), `process-managers.md`,
  `pipeline.md` §2 and §4, `policies.md` §3 to §5, `snapshots.md` §2 and
  §3, `dead-letters.md` §1, §7 and §8, `dlq-admin.md` §4,
  `bus-interface.md` §3, §5 and §6, `cross-process-delivery.md` §4,
  `identity-and-streams.md` §3.3, §5.4 and §7, `handler-contract.md` §1,
  `command-handling.md` §7, `component-registration.md` §2,
  `component-descriptors.md` §4, `component-options.md` §3,
  `projectors.md` §4, `reason-keys.md` (the cause key; §10.72 new), and
  the README's package list. 14.31, 14.118, 14.136, 14.141, 14.151,
  14.162, 14.163, 14.165 and 14.166 marked amended, and 14.137. Scenarios:
  C-1077, C-1079 (`process_manager_delivery.feature`), C-0983, C-1062
  (`policy_refusal.feature`), C-0972 (`handling.feature`), C-1072 to
  C-1074 (`compensation.feature`, the refusal no longer a
  ReactToRefusal), C-1092 (`answer_declarations.feature`), C-1156
  (`dead_letter_queue.feature`) and C-1168 (`handler_failure.feature`)
  rewritten; C-1232 to C-1237 (`process_manager_delivery.feature`) and
  C-1238 to C-1250 (`event_receiver.feature`, new) added, C-1240
  rewritten there for resequencing and C-1245 for the projector's
  opt-in; no scenario retired. The descriptions of `process_manager_delivery.feature`,
  `handler_failure.feature`, `compensation.feature` and the blackjack
  buy-in's, and `edition_propagation.feature`'s header, follow.

> **Amended by 14.170 (ruled 2026-12-16):** a process manager's `Accepted.state` is filled, and its instance snapshotted, only when its declaration names its `state`; one that declares none is never snapshotted.

> **Amended by 14.171 (ruled 2026-12-16):** the coordinator of a receiver run inline is the bus's driven hub, never the kernel's chain, which goes; and the failure setting (§3 of `event-receivers.md`) is the served drivers': a receiver run inline ignores it, writes no park mark and is never halted, and a permanent failure of it is dead-lettered with its work left owed.

> **Amended by 14.172 (ruled 2026-12-20):** the position store holds no position of a projector that keeps its own, only its park marks and replay records; step 2 of the delivery path asks it for its position, and it ignores what it holds; a letter of a parked stream whose event it has applied is recorded APPLIED at the next ask. A position written under its name before it opted in is deleted at its first start opted in, its park marks, letters and replay records kept.

> **Amended by 14.181 (the owner's rulings, 2026-12-20):** the one write holds a reactor's kept state too, with its position and its outbox entries (`event-receivers.md` §2, step 7; `reactors.md` §6).

> **Amended by 14.186 (the owner's rulings, 2026-12-22):** the receiver's coordinator may be given a start time, and a remote receiver is fed by the same path (`event-receivers.md` §1.1; `bus-interface.md` §16.10).

> **Amended by 14.190 (the owner's rulings, 2026-12-22):** a resequenced replay is a reactor's too, on its kept state as it is now.

> **Amended by 14.191 (the owner's rulings, 2026-12-22):** a replay is no longer checked against a purge of its stream: the purge erases the letters about it.

> **Amended by 14.194 (the owner's ruling, 2026-12-22):** a step's outputs are in its one write only where a message outbox is composed; sent directly, they are taken before it.

> **Amended by 14.176 (ruled 2026-12-18):** the park bound's count is the halt itself, not a re-derivation at a restart: a handler is halted while its park marks call for it, running or restarted, and runs again the moment they no longer do.

> **Amended by 14.204 (the owner's rulings, 2026-12-23):** the letter of a refusal callback that failed for a command sent directly is the trigger's; its replay runs the whole step again.

**14.170 A stateful component's state is declared, may live apart from
its anchor, and is what opts it in to snapshots.** The owner's rulings,
2026-12-16 ("marker anchor + state field"; "state is always optional
because it is an optimisation: the snapshot"; and four answers on the
cache, the descriptor, the opt-in and scope). Amends 14.154's wording
only, its rule unchanged; amends 14.40 (state returned on every answer),
14.42 (the coordinator's descriptor checks: no state is no longer
refused) and 14.166 (what the state cache holds). The rest of this entry
is the owner's rulings as relayed on 2026-12-16, not quoted.
- **The declaration.** `AggregateDecl` gains `string state = 2` and
  `ProcessManagerDecl` `string state = 4`: the fully-qualified name of the
  component's state message, what its events fold into and what it is
  snapshotted as. It may name the anchor itself, or a message of any
  package, the anchor then a marker message, as a policy's is.
- **Set: snapshotted.** The descriptor carries it
  (`StateDescriptor.type_name`); the client library returns the
  post-command state as that type on every answer; snapshots are written
  and offered under it (`snapshots.md`); the generator writes the
  snapshot and restore of the component over it. How often one is written
  stays the host's storage policy.
- **Unset: never snapshotted.** Its events fold into the anchor, as
  before. The descriptor carries no `StateDescriptor`; answers carry no
  state; no snapshot is written, offered or kept in a runtime's state
  cache (14.166) for its streams, so every load folds the stream from its
  first event; the coordinator's state-type check of an answer
  (`ANGZARR_REASON_STATE_TYPE_MISMATCH`) is skipped. A descriptor with no
  state is not refused: `ANGZARR_REASON_MISSING_STATE_TYPE` is raised by
  nothing. The key stays live and numbered until the pre-1.0 renumber
  removes it (14.130), since the gate holds the live keys dense and
  removing key 20 now would renumber every key after it, the piecemeal
  renumber 14.130 forbids.
- **The opt-in is the declaration.** Whether a component is snapshotted is
  read from its protos, never from its implementation or a generator's
  configuration: a hand-written override of a generated snapshot method,
  or a scaffold setting naming the components to snapshot, is not a
  second way in.
- **What follows the anchor.** The anchor stays the component's identity:
  every `(command)`, `(fact)` and `(event)` option names it, an
  aggregate's commands, facts and refusals are declared in its package
  (14.154: "the anchor message of the aggregate" is the marker where the
  state is declared apart, never the state), and generated code is named
  after it. A `state` naming no message fails generation,
  `ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED`, as any type reference does.
- **Why.** A snapshot is offered only when its state's type is the
  registered one (`snapshots.md` §3), so an application that versions its
  state's package whenever the fold changes has its stale snapshots
  skipped by type name, with nothing to migrate. With the anchor the
  state, that bump would move the inputs' package too (14.154),
  versioning the input contract, a wire family that must not change on a
  fold change, and rewrite every option naming the anchor. A marker in
  the inputs' package never moves; only the one `state` string does. And
  since the state is declared only to be snapshotted, declaring it is the
  opt-in: one place says whether a component is snapshotted, read by
  every runtime from its descriptor.
- **Not** relaxing 14.154 so that inputs may live outside the anchor's
  package: its reasons stand, and its rule needs no exception once the
  anchor is not the state. **Not** a `(state)` option on the state message
  pointing back at its component: a bump would copy that option into each
  version, where one field on the declaration says it once. **Not** an
  unset `state` meaning "the anchor is the state, snapshotted": state is
  an optimisation, so the default is none.
- Cost: every existing aggregate and process manager that is to keep its
  snapshots declares `state`; the generated interface, in the anchor's
  package's module, names a type of the state's package, and a state
  whose package also holds types of the inputs' package makes the two
  modules depend on each other, which a language whose modules may not
  have a cycle must generate around; key 20 lingers unraised until the
  renumber.
- Aligns with: buf's PACKAGE_VERSION_SUFFIX lint rule, which versions a
  package (a `v1` suffix) as one unit, so a schema that changes at its own
  rate is given a package of its own; and Axon Framework, where an
  aggregate is snapshotted only when a snapshot trigger is configured for
  it, and a snapshot whose type no longer matches is discarded (knowledge,
  not re-verified).
- Consequences in the spec: `options.proto` (`AggregateDecl.state`,
  `ProcessManagerDecl.state`, the anchor's comment), `types.proto`
  (`Snapshot`, the descriptors' `state`, `StateDescriptor`),
  `command_handler.proto` and `process_manager.proto` (`state`),
  `reasons.proto` (key 20's comment); `component-options.md` §1, §2, §3,
  §6, §7, §11 and §14 and its status line; `component-descriptors.md` §3
  and §4; `snapshots.md` §1 and §2; `pipeline.md` §4's cache;
  `handler-contract.md`'s answer; `reason-keys.md` §10.4. 14.40, 14.42,
  14.154 and 14.166 marked amended. Scenarios C-1257,
  C-1258, C-1259 (`codegen/component_options.feature`), C-1261
  (`codegen/descriptor.feature`) and C-1260
  (`coordinator-contract/program_version.feature`) added; C-0687's two
  MISSING_STATE_TYPE rows removed (`component_discovery.feature`);
  C-0716's rows carry a state no longer.

> **Amended by 14.181 (the owner's rulings, 2026-12-20):** a reactor declares its kept state the same way, `ReactorDecl.state` (4), carried as `ReactorDescriptor.state` (5); declared, it is handed with each call, returned with each answer and stored as a snapshot per source stream beside its position (`reactors.md` §6).

**14.171 The owner's rulings, 2026-12-16: in embedded the bus feeds
everything; one hub, two drivers; inline and distributed are one choice
apart.** Amends 14.135 (the in-process bus parked, NATS the one bus, no
bus no processing), 14.161 (a handler served or inline, by mode), 14.163
(every handler's failure setting, in every mode), 14.165 (an inline
transient hold owed after a restart), 14.166 with the owner's amendment
of it (an inline handler's owed work waits for its stream's next event;
the restart cursor a served subscription's) and 14.168 (its coordinator
"for one run inline" the kernel's chain; its failure setting in every
mode). Keeps 2.1. Why: the owner's directive, "switching between inline
and distributed is as easy as possible", with the in-process bus and
NATS as its demonstration. angzarr-embedded ran event receivers two ways:
in the kernel's command chain (inline) or on its bus (served). Two paths
meant two catch-ups and two restart rules (the inline handlers got no
restart cursor, a divergence tagged `divergence_inline_restart` in
angzarr's conformance runner), two failure loops, a served step that
settled the inline chain downstream (`bus-interface.md` §12, 3 and 4),
and a handler moved between them re-registered. The rest of this entry
is the owner's rulings as relayed on 2026-12-16, not quoted.
- **The bus feeds every component.** Every event receiver of an embedded
  runtime (a policy, a process manager, a projector), the commands and
  facts they send to aggregates, and every refusal going back to its
  source, is fed by the bus. There is no separate inline dispatch path:
  the kernel's chain, which ran receivers itself inside a command's call,
  goes. A command's or a fact's call commits its events and hands them to
  the bus; the bus's hub delivers them through 14.168's one coordinator.
  Handlers and their registration are identical across transports: an
  application registers each component once, and which configuration
  runs it is the host's choice, made apart from the components.
- **One hub, two drivers.** The hub (its lanes, positions, park marks,
  fill, dispatch, letters, readiness) is one; what differs is who runs
  its loop:
  - *served*: a task the host gives runs the serve loop
    (`bus-interface.md` §2.1), delivering as its transport hands events;
  - *driven*: there is no task. The call that committed (a command, a
    fact, a start) drives the hub until it is quiet, nothing it owes
    deliverable now, and then returns.
- **Three configurations.**

  ```text
    sync inline        driven   the in-process transport   no task
    async in-process   served   the in-process transport
    NATS               served   the NATS transport
  ```

  Async in-process and NATS differ by one host configuration call, the
  transport it names; sync and async differ by the driver. There is no
  driven hub over a broker: a broker hands events on its own schedule,
  which no caller's call can wait out. A distributed coordinator is
  served, so async in-process is the configuration that behaves as
  distributed does, and an application written against sync moves to
  either by that one choice. "Inline" now names a handler a driven hub
  feeds, and "served" one a served hub feeds; both go through the same
  coordinator (`event-receivers.md`).
- **Sync semantics.** In sync inline every reaction runs before the call
  returns, transitively: what a reaction sends is decided by its target,
  and the reactions to that run in turn, until the hub is quiet. The
  answer is the call mode's (14.121), unchanged: Handle answers its own
  decision; HandleSync adds the named projectors' projections, and a
  named projector's failure fails it,
  `ANGZARR_REASON_SYNC_PROJECTION_FAILED`, as 14.121 has it, since the
  caller named it. Any other failure downstream is not the caller's
  error: the call answers its own decision, and the work stays owed, the
  receiver's position staying at the event it failed on. It is run again
  at the next trigger, the next event of that stream to reach the
  receiver, which catches the stream up from its position first (14.166),
  or at the start, by the restart cursor (below). A stream owed so is
  held for readiness, DEGRADED with the stream named, in the runtime's
  memory (14.165's hold). Sync has no retry, no backoff and no held
  delivery: nothing inside a call waits for a failure to clear. The
  failure setting (on_handler_failure: SKIP, PARK, HALT; 14.163) and the
  retry policy's backoff are the served drivers' alone: a handler run
  inline writes no park mark and is never halted.
- **A permanent failure in sync is lettered and stays owed** (the owner's
  ruling, 2026-12-16). A handler run inline that fails
  permanently (a fatal bug, a malformed output, a refusal callback's
  failure) is dead-lettered and alerted, as 14.163 and 14.168 have every
  handler's bug, AND its work stays owed: no park mark is written and the
  position stays at the failed event. A replay of the letter and the
  stream's next event can each run it again; the position decides once
  (`event-receivers.md` §4): a replay that lands moves the position past
  the event, so the next event's catch-up finds it handled; once the next
  event has run it, the letter's replay is below the position and is
  resequenced as 14.168 has it, or the letter deleted. The handler reports DEGRADED for its letter,
  the stream named among its held streams. A transient failure writes no
  letter (14.165): it is owed only.
- **A failure setting is ignored while sync** (the owner's ruling, 2026-12-16). A setting configured for a handler that runs
  sync inline is accepted at start, never refused, and does nothing
  while the hub is driven; it applies once the host switches the handler
  to a served configuration. So the switch stays one choice: the host's
  configuration need not change with the driver.
- **No cascade.** `CASCADE` stays deleted (2.1 kept): no call mode waits
  for reactions in distributed, and no mode is added. Sync inline runs
  them before the call returns because its driver runs on the caller's
  call, not because any call asks for it; its answer is the one an
  asynchronous runtime gives. An application moved from sync to async or
  to distributed gets the same answers and loses only the guarantee that
  reactions have run when the answer arrives.
- **Callbacks and observers.** Embedded supports the error callbacks (a
  policy's ReactToRefusal, a process manager's RecordRefusal, the
  refusal fact back to the source; 14.31, 14.168) and the observers (its
  letters, alerts, metrics and readiness) in every configuration; both
  drivers call the same ones. A refusal goes back to its source, in sync
  before the call returns.
- **The restart cursor is every receiver's.** A driven hub keeps a
  subscription's change-feed cursor as a served one does (14.166 as
  amended; `bus-interface.md` §16.4, item 9): the runtime's start is a
  call, and it drives the hub through the restart read, catching up each
  stream of a subscription's scope that changed since its cursor and is
  past its position, before it returns; the cursor is advanced at the
  quiet point that ends each drive, once nothing up to it is owed. So
  what a sync call left owed, or a crash left unhanded, is run at the
  next start though its stream gets no other event. The divergence
  `divergence_inline_restart` is retired: an inline handler gets the
  restart cursor like everything else.
- **No encode on the delivery path.** In process, events and outputs go
  from the commit to the handlers as typed messages: nothing is encoded
  to bytes and decoded back to deliver them. Bytes exist only at the
  store (what it writes, the outbox included, and what it reads back) and
  inside a byte transport. NATS encodes and decodes inside its port:
  bytes never cross the port, which hands and is handed typed messages,
  so the port stays broker-neutral (14.135) and the hub never sees a
  transport's encoding. What turns a payload's type URL into its typed
  message is one codec, generated per application from its protos, which
  sits just outside the byte transports and is shared by NATS, RabbitMQ
  and the store's read-back. A payload it does not know does not decode:
  `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, never retried (14.160).
- **Moving keeps every place.** Positions, park marks, cursors, letters
  and suspensions are the hub's, kept under each handler's name in the
  operational store whatever the driver or transport, so a handler moved
  from one configuration to another is handed only what it has yet to
  handle, and the derived ids deduplicate anything in between (as
  `bus-interface.md` §8 had it between inline and the bus).
- **wasm.** The driven hub needs no task and no broker, so a wasm
  application runs its receivers in sync inline. 14.135's "an
  application with no bus wired processes nothing" goes: a runtime with
  event receivers has a hub.
- Not the inline chain kept beside the bus: two paths, two catch-ups and
  two restart rules are what this removes. Not a sync call mode or a
  `CASCADE` option: how a runtime is driven is the host's, never the
  call's (14.121, 4.1). Not encoding in process so that in-process and
  NATS share one byte path: what they share is the port, typed.
- Cost: a transient failure in sync is not retried within the call; it
  waits for its stream's next event or the next start; a deterministic
  bug is run again at every event of its stream until mended; a sync
  call's latency is every reaction's; a sync runtime runs nothing between
  calls, so a start that finds owed work runs it before it returns; every
  application generates its codec; a handler run inline ignores its
  failure setting, so moving it from async to sync loses SKIP, PARK and
  HALT, and a host reading its configuration sees a setting with no
  effect until it switches back; a sync failure may run twice over (a
  replay and the next event), and only the position keeps it to once.
- Aligns with: Axon Framework's subscribing and tracking event
  processors, the same event handlers either run in the publishing
  thread or on the processor's own, chosen by configuration; Marten's
  inline and async projections, one projection under a lifecycle the
  host picks; and MassTransit's in-memory transport beside RabbitMQ,
  the same consumers under a transport chosen at configuration. Diverges
  knowingly from Marten's inline projections, whose failure fails the
  session's commit: here a reaction's failure never fails the call
  (knowledge, not re-verified).
- Consequences in the spec: no wire change (`types.proto`'s HALTED
  comment only). `bus-interface.md` §2.3, §6, §8 (one hub, two drivers),
  §12 (3 and 4 closed) and §16.4's item 9; `cross-process-delivery.md` §1,
  §2 and §4; `event-receivers.md`'s opening and §3; `projectors.md` §6.
  2.1, 14.135, 14.161, 14.163, 14.165, 14.166 and 14.168 marked amended.
  Scenarios: C-0429 (`sync_modes.feature`), C-1147, C-1148, C-1171 and
  C-1208 (`readiness.feature`) and C-1167 (`handler_failure.feature`)
  rewritten, C-1171's inline row removed; C-1265 to C-1273
  (`delivery_configurations.feature`, new) added; no scenario retired.
  The descriptions of `sync_modes.feature`, `readiness.feature`,
  `handler_failure.feature` and `catch_up.feature` follow.

> **Amended by 14.172 (ruled 2026-12-20):** a projector that keeps its own position keeps it across a move by itself; what the hub keeps under its name is its park marks, cursor, letters and suspensions, never a position. Within a serve the hub carries each stream's walk from the projector's answer, asking again at the next serve.

> **Amended by 14.188 (the owner's choice, 2026-12-22):** HandleSync hands a named projector its events from its position, whichever driver runs it.

> **Amended by 14.198 (the owner's ruling, 2026-12-23):** the driven mode is dropped: components run on tasks of their own, in one process as over a broker, and "sync inline" is no configuration. The start's read of the change feed is dropped too (14.199).

**14.172 A projector may keep its own position.** The owner's
ruling, 2026-12-16, with the constraints of its first consumer
(ctxloom) folded in; its open questions answered by the owner on
2026-12-17 (Q1) and 2026-12-20 (Q1 to Q3), below. Amends 14.68 (a projector's driver keeps its
record), 14.97 (the position recorded by the coordinator after the
answer), 14.166 and its amendment (the position read at a catch-up and
at the restart read), 14.168 (the position store holds every receiver's
position; steps 2 to 4 read the store, never the receiver; no receiver
deduplicates what it is handed) and 14.171 (a handler's place kept under
its name in the operational store). Why: a projector whose view lives in
a database of its own (ctxloom's) cannot make "view written" and
"position advanced" atomic while the position is angzarr's, in another
store: a crash between them hands a run again (harmless only if it
dedupes) or, worse, loses one if the mark landed first. Kept in its own
database, in the transaction that writes its view, the two are one
commit, exactly-once in effect with no two-phase commit; the earlier
distributed ruling "projectors: view + mark atomic" points the same way.
The rest of this entry is the owner's ruling and the consumer's
constraints as relayed on 2026-12-16, not quoted.
- **Opt-in, per projector.** `ProjectorDecl.keeps_position = 2`, copied
  into `ProjectorDescriptor.keeps_position = 3`; a client library's
  projector handler answers it (default: not set). Unset, the default,
  angzarr's position machinery tracks the projector exactly as before.
  The opt-in is the declaration, as 14.170's is: never a host setting.
- **What it undertakes.** It stores, per stream, the last sequence it has
  applied, in the transaction that writes its view, once per delivered
  book: the book's `next_sequence` minus one, so a sequence a book
  counts but does not hand (a meta-event) is counted. It ignores any
  page at or below what it holds, so a book handed again changes
  nothing and is answered as handled. An error from `Project` means its
  position did not move: angzarr hands the run again. Delivery stays at
  least once; the effect is once.
- **angzarr keeps NO position for it**: no record, no mark, no cache
  between asks. Nothing is written under its name as a position; an
  export carries none of its positions and an import restores none.
- **angzarr asks it.** `ProjectorService.Positions` answers, for a batch
  of streams, each one's last applied sequence, unset for a stream never
  seen (delivery starts at the stream's start); one cheap indexed read
  per batch, never one call per stream. `ProjectorService.ListPositions`
  pages through every (stream, sequence) it holds. Wherever angzarr needs
  its position, it asks:
  - **start**: after the projector opens and before anything is handed
    to it;
  - **a stream's first delivery** of a serve, and every catch-up (an
    arriving event's, a released park's, a triggered one): step 2 of the
    one delivery path reads the park mark from the store and the
    position from the projector;
  - **the restart read**: the streams the change feed names since the
    cursor, asked in one batch; the store's streams drive it, never the
    projector's list, so a stream it has never seen is caught up too;
  - **readiness and owed work**: the behind-streams diagnostic lists the
    store's streams and asks their positions in batches; a driven hub's
    quiet point, and the cursor's advance, ask the streams it covers;
  - **replay**: whether a letter's event is at or below the position.
  A projector that cannot answer (it cannot open its store, its query
  fails) has failed, and it is reported, coded
  `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED`, its own failure the
  cause; nothing is handed to it until it answers, and the miss is never
  read as "never seen": no silent start from 0.
- **The restart cursor** stays angzarr's: it is a place in the change
  feed, not a position. What it re-hands is harmless, since the
  projector ignores what it holds; it is advanced once every stream the
  feed named since it is at or past its head by the projector's answers.
- **Park marks and letters (14.168)** stay angzarr's: a park mark is not
  a position, so the record under the projector's name holds its park
  mark and no position, written in the letter's write. A stream released
  is caught up from the projector's answered position. A replay at the
  position is handed at its sequence; the projector records it in its
  own write and angzarr its replay record and the mark's release in
  angzarr's, two writes: a crash between them leaves a park mark naming
  a letter whose event the projector has applied, and the next ask
  settles it: a letter of a parked stream whose event is at or below the
  projector's answer is recorded APPLIED, its mark released, nothing
  handed. A resequenced replay (below the position, the projector
  declaring `accepts_resequenced`) is handed with `resequenced` set, and
  the projector applies it although it is below what it holds, its
  position unchanged.
- **The sync driver (14.171).** A call's work owed to it is what its
  answers say is owed; a failure leaves its position where it was, by
  its own commit, and the stream is held in the runtime's memory as any
  receiver's, run at its next event or the next start, the start asking.
- **HandleSync.** A named projector is handed the call's book whatever
  its position (as before); one that keeps its own ignores what it holds
  and answers its projection; its failure fails the call, as 14.121 has it.
- **A projector that clears itself** (a shape change, say: it drops its
  tables) answers every stream unset and is handed each from its start
  at the next ask: angzarr holds nothing that says otherwise.
- **The open questions, ruled.** The owner's answers of 2026-12-20, as
  relayed, not quoted; Q1's of 2026-12-17, confirmed 2026-12-22.
  - **Q1. Moving past an event angzarr cannot pass** (SKIP, a run that
    does not decode, a destination's failure: 14.163 moves a receiver
    past the event, and angzarr holds no position to write for a
    self-positioned projector). Ruled (c) on 2026-12-17 (the amendment
    below) and confirmed on 2026-12-22: the coordinator tells the
    projector, `ProjectorService.Advance`, from the position it read, and
    the projector records the event as applied, its view unchanged. The
    projector holds the stream past the event and the next event is
    handed next (C-1288, C-1430). Cost: one more call to answer, by the
    step `Project`'s own transaction already takes (move the position
    from the one held to the new one), without the view. Not (a), a book
    with no pages and `next_sequence` past the event, no wire change.
    Why (c): a book with no pages cannot be told from a run the
    projector applied, so a projector that dedupes by its position can
    neither tell "moved past" from "handed" nor refuse a pass from a
    position it is not at (the amendment's reason). Not (b), refusing
    SKIP for a self-positioned projector at start and parking an
    undecodable run, because bad parsing is never held.
  - **Q2. The hub's walk within a serve.** Ruled (a): a served hub carries
    each stream's walk (its fill's next sequence) from the projector's
    answer, advancing it as each book is answered; that is memory of the
    serve, never written and never read at a later serve, which asks
    again. Why: a shape change, the one way a projector clears itself
    under a serve, is a deployment, so a restart, whose serve asks. Not
    (b), an ask before every fill, because it costs a call per book to
    catch a change that a restart already catches. Cost: a projector that
    clears itself while served is not refolded until its next serve.
  - **Q3. Switching the opt-in.** Ruled (a): at the first start opted in,
    angzarr deletes the positions it holds under the projector's name,
    before it asks or hands anything; its park marks, letters, replay
    records, suspensions and the restart cursor stay, since none is a
    position. The delete is idempotent: a crash before it lands repeats
    it at the next start, and a later start opted in finds nothing to
    delete. Switched back, the projector has no position in angzarr, and
    each stream is handed from its start, as a new projector's is. Why:
    records nothing reads stop at the switch, so read again they are
    stale, a partial redelivery nobody can tell from a live one. Not (b),
    refusing a start opted out that finds records written before an
    opted-in start, because it adds a start check and still leaves the
    records to the operator. Not (c), leaving them to the operator,
    because switching back would then read them silently. Cost: a
    projector switched back is handed every stream from its start, so it
    rebuilds its view (its own code) or reflects events twice.
- Not a two-phase commit between angzarr's store and the projector's:
  the projector's one transaction is cheaper and has no coordinator to
  lose. Not a shadow copy of the projector's positions in angzarr: two
  copies disagree after any crash, and the consumer must be free to drop
  its tables. Not the projector's list driving catch-up: it cannot name
  a stream it has never seen.
- Cost: every client library adds `Positions` and `ListPositions` to the
  projector's handler, answered only when it declares `keeps_position`;
  every runtime asks before it hands and asks in batches at the restart
  read and the diagnostic; a self-positioned projector dedupes by
  sequence and commits view and position together, which is its own
  code; a projector that cannot answer delivers nothing.
- Aligns with: Marten's async daemon and EventStoreDB's catch-up
  subscriptions, whose checkpoint a projection may store in its own
  target database in the transaction that writes the view, the
  subscription then resuming from the checkpoint the projection reports;
  and Axon Framework's token store, placeable in the projection's own
  database for the same atomicity (knowledge, not re-verified).
- Consequences in the spec: `options.proto`
  (`ProjectorDecl.keeps_position` = 2), `types.proto`
  (`ProjectorDescriptor.keeps_position` = 3), `projector.proto`
  (`Positions` and `ListPositions` with their messages,
  `StreamPosition`), all additive; `reasons.proto` key 112
  `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED` with its en-US message;
  `projectors.md` §4 and §7 (new), `event-receivers.md` §1, §2 and §4,
  `bus-interface.md` §3, §16.4 and §17, `reason-keys.md` §10.73. 14.68,
  14.97, 14.166, 14.168 and 14.171 marked amended. Scenarios C-1274 to
  C-1278 and C-1280 to C-1282 (`projector_own_position.feature`, new);
  no scenario rewritten or retired. The rulings of 2026-12-20:
  `projectors.md` §7 (the walk, the switch), `event-receivers.md` §1,
  `bus-interface.md` §3 and §17, `readiness-admin.md` §6 (a pass in a
  catch-up); the amendments of 14.68, 14.97, 14.166, 14.168 and 14.171
  marked ruled. Scenarios C-1430 (a run that does not decode passes a
  self-positioned projector, under every failure setting), C-1431 and
  C-1432 (the switch) added; none rewritten or retired.
- **For owner review: the store's identity** (ctxloom's constraint 5;
  the owner, 2026-12-16: unsure, built, flagged for review).
  - *The rule.* Every event store keeps an identity, a UUID minted when
    the store is created, which an import (always into an empty store,
    `Import`) mints again. Every `Positions` and `ListPositions` request
    carries it (`PositionsRequest.store` = 2, `ListPositionsRequest.store`
    = 3). The projector stamps it beside its positions; a request naming
    another identity means the history under it was replaced (a fresh
    store, an import), and the projector clears its view and its positions
    before it answers, answering every stream unset. The store port gains
    the identity read (`StoreIdentity`), and a store that keeps one gains
    a migration minting it; the randomness is the store's own at creation
    (sqlite's `randomblob`), not a host capability, since it is minted
    once by the schema and never again by angzarr's code.
  - *Why.* A projector's positions are true only of the history they were
    read from. Replace the store (a fresh one, an import into a new
    database after a generation crossing) and a projector holding
    positions answers "applied to 40" of a stream whose 40 events are now
    different ones, or that holds 3: it skips events, silently. angzarr
    keeps nothing of it to compare, so only the projector can notice,
    and only if the store can be told apart.
  - *Alternatives.* (a) This: an identity minted at creation and import.
    (b) A fingerprint the projector derives itself (the first event's id
    of each stream it holds): no store change, but it cannot tell a store
    restored to an earlier moment, and costs a read per stream. (c) No
    identity: replacing a store is the operator's, who clears every
    self-positioned projector by hand; the failure is silent if
    forgotten. (d) A generation counter bumped at an import: a fresh
    store starts at 1 again and collides with another fresh store.
  - *Open within it.* A restored backup is the same store at an earlier
    moment, its identity unchanged, so a projector ahead of the restored
    heads keeps views of events the store no longer holds, and ignores
    the new events written at those sequences. (a) A restore mints a new
    identity, as an import does. (b) The operator's. Recommendation: (a).
  - Consequences: `projector.proto` (the two `store` fields, additive),
    `projectors.md` §7, the store ports and each store's migration.
    Scenario C-1279.
- **For owner review: a purge's notice, and a rebuild that clears**
  (ctxloom's constraint 6; the owner, 2026-12-16: unsure, built, flagged
  for review).
  - *Purge: the tombstone is the notice.* A purge keeps the stream and
    appends `io.angzarr.v1.StreamClosed` at its next sequence (14.68 as
    amended), handed to every projector as an ordinary event in stream
    order. A projector that keeps its own position drops the stream's
    rows on it and records the tombstone's sequence, in one commit as
    any book. Nothing else is sent: no callback, no event outside the
    stream. A projector down during the purge is handed the tombstone at
    its next ask, from its answered position, since the store keeps it;
    one that never saw the stream is handed the tombstone first, the
    deleted sequences below it no miss (`bus-interface.md` §7).
  - *Rebuild: a catch-up from the start clears first.* angzarr never
    moves a position back, so a "replay from 0" of a projector that
    keeps its own position is a catch-up asked from the start:
    `CatchUpRequest.from_start` = 4 (readiness admin; in
    angzarr-embedded, the kernel's catch-up from the start). The
    coordinator first tells the projector to clear the scope,
    `ProjectorService.Clear` (`ClearRequest`: the streams, or `all`,
    and the store's identity), and only once it answers hands each
    stream from sequence 0, so a projector that dedupes by its position
    is not handed a history it would ignore. Asked of any other receiver
    it is refused INVALID_ARGUMENT
    `ANGZARR_REASON_CATCH_UP_REQUEST_INVALID` (`field` "from_start"),
    nothing handed: angzarr's own positions never move back. A Clear that
    fails is `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED`, nothing
    handed. With `behind` as its scope, from_start clears every stream
    of its sources (`all`) and catches each up. A republish
    (`admin.md` §5) is unchanged: it hands no projector what it holds, so
    it is never a rebuild.
  - *Why.* The tombstone is already the stream's own reset, in order, so
    a second channel could only disagree with it (a callback arriving
    before events the projector has yet to apply, or after events
    written past the tombstone). A rebuild that only redelivers is a
    no-op for a projector that ignores what it holds, so the clear must
    be said, and said before the first event is handed.
  - *Alternatives.* Purge: (a) the tombstone (this); (b) a `Forget`
    callback per purged stream, out of stream order, which a crash
    between the purge and the call loses unless it is outboxed; (c) both.
    Rebuild: (a) `Clear` then a catch-up from 0 (this); (b) a `reset` flag
    on the first book of the replay, the projector clearing that stream
    before applying it: no new RPC, but a stream with no event left to
    hand is never cleared, and `all` cannot be said; (c) no rebuild in
    angzarr: the projector clears itself and answers unset (which still
    works), the operator coordinating the two.
  - Consequences: `projector.proto` (`Clear`, `ClearRequest`,
    `ClearResponse`), `readiness_admin.proto`
    (`CatchUpRequest.from_start` = 4), both additive; `projectors.md` §7,
    `readiness-admin.md` §6. Scenarios C-1283 and C-1284.

> **Amended (the owner's ruling, 2026-12-17):** Q1 is ruled (c): a pass is its own RPC, `ProjectorService.Advance` (`AdvanceRequest`: the stream, `past`, the event moved past, `held`, the position the coordinator read, and the store's identity; `AdvanceResponse`, empty). Where the coordinator moves a self-positioned projector past an event without handing it, it tells it so: a letter deleted (the projector advanced before the letter is removed, so a failure between them leaves the letter for the next ask to settle, never its events handed again) and a failure SKIP passes, as a run that does not decode and a destination's failure. The projector at or past `past` changes nothing; at `held` it records `past` in one commit, its view unchanged; anywhere else it refuses. And its sequencing faults are exported, one key per kind the coordinator's own checks tell apart, FAILED_PRECONDITION, `expected` and `actual` (or `found`) as next sequences: `ANGZARR_REASON_POSITION_MOVED` (113; its position is not where an ask expected it: another instance moved it, or the ask would move it backwards), `ANGZARR_REASON_POSITION_DISCONTINUOUS` (114; what it was handed does not continue its position: a gap or out of order) and `ANGZARR_REASON_POSITION_CONFLICT` (115; a duplicate: its commit found the event already held). One answered to `Positions`, `ListPositions` or `Advance` is handled as the coordinator handles its own of that kind (a move at or past the advance covers it; otherwise the position is read again, or the stream left owed and the fault reported), never as `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED`, which stays the key of a projector that did not answer; one answered to `Project` is its failure, as any, dead-lettered under its failure setting. Why: a book with no pages (Q1's (a)) is indistinguishable from a run the projector applied, so a projector that dedupes by its position cannot tell "moved past" from "handed", nor refuse a pass from a position it is not at; and a fault the coordinator cannot tell from a failure to answer is retried for ever as a transient one, its kind lost. Not four keys (a gap and out of order apart): the coordinator's check is one, sequence found where another was due, and the args tell the two apart. Cost: every client library answers `Advance` beside `Positions` for a projector declaring `keeps_position`, and maps its own sequencing checks onto the three keys. Consequences: `projector.proto` (`Advance`, `AdvanceRequest`, `AdvanceResponse`), `reasons.proto` keys 113 to 115 with their en-US messages, both additive; `projectors.md` §7 (Q1's pass replaced), `reason-keys.md` §10.74 to §10.76. Scenarios C-1285 to C-1288 (`projector_own_position.feature`) added; none rewritten or retired.

> **Corrected (2026-12-22, a repair of the text, not a ruling):** (1) the settling of a crash between two commits, above, tells a replay from a delete: a letter of a parked stream whose event the projector is past is recorded APPLIED only where a replay of it is PENDING; with none its delete was cut short, and is finished. (2) A letter kept for a run the projector is moved past is kept before `Advance` is asked, so a crash leaves no run passed with no letter. (3) The passes include an event of a type the projector does not name and an edition's fork. (4) Q3's cost holds for switching the opt-in on as well: a view already built, for which the projector answers unset, reflects events twice unless it starts empty. (`projectors.md` §7, `event-receivers.md` §4.) (5) Of the two parts marked above for owner review, a purge's notice is settled by the owner's rulings in 14.174 (every handler is handed the tombstone; the purge then wipes the stream, so the store does not keep it); the rebuild that clears stays for review.

> **Amended by 14.188 (the owner's choice, 2026-12-22):** "HandleSync hands a named projector the call's book whatever its position" is replaced: it hands from the projector's position, catching up first.

> **Amended by 14.201 (the owner's rulings, 2026-12-22 and 2026-12-23):** a replay the projector applied before a crash is recorded by the next management operation on its letter, not by a readiness ask; SKIP is gone, and an event that does not decode is not passed for the projector (14.197). A start asks the projector for the streams it was stopped on (14.199).

**14.173 Two component kinds: the reactor (ruled) and the ingester (settled by 14.224).**
The owner's rulings, 2026-12-17, with the survey of other tools
(`component-survey/survey.md`, angzarr-logs), and the owner's rulings
on the reactor's questions, 2026-12-18. The reactor's half is ruled, its
Q2 by decision 14.174, which also carries Q3, Q6 and Q7 to a book. The
ingester's half is the draft: the rulings as relayed, not quoted, and
the draft's choices beyond them, each an open question below, its
recommendation applied.

- **The reactor's principle.** A reactor poses commands and facts to
  aggregates, and whether one is accepted or refused is the aggregate's
  decision, never the reactor's. A reactor holds as little business
  logic as it can and is as near a translator as it can be, but for one
  thing: it interacts with outside systems and their side effects, so it
  is impure, by intent. The owner: "the reactor should pose
  commands/facts to aggregate and the decision to accept/refuse belongs
  with the aggregate. the reactor should try to minimize business logic
  and be as much a translator as possible, excepting that it must
  interact with external systems/side effects and is thusly impure,
  intentionally."
- **The reactor: an event handler that may do I/O.** Woken by angzarr
  events, never by polling; delivered at least once. It may do I/O
  (files, processes, outside services, reading projections), which
  aggregates (which may read an outside system, never write it),
  policies and projectors may not. It feeds results back ONLY as
  commands and facts through its coordinator, each keyed by its reaction
  id (trigger, component, output index), so a resend is a duplicate; it
  never writes state directly. Beside it: a POLICY is the pure rule
  (events to commands and facts for one aggregate, no I/O); a PROCESS
  MANAGER keeps event-sourced state; a PROJECTOR folds events into
  outside output and sends nothing.
- **The verdict.** Before EVERY effect, the coordinator takes a verdict
  on the trigger, handing it the trigger and its stable key. Two values:
  DELIVER (run the effect) and SKIP (the effect is already applied: do
  not run it; the trigger is handled, and the outputs the verdict
  carries are sent under their usual keys). No third value: "cannot
  tell" is the author's choice, DELIVER where the effect tolerates
  repetition (an idempotency key passed to the outside system), SKIP for
  at most once. A verdict that FAILS (the outside system unreachable) is
  an ordinary failure under the reactor's failure setting; a verdict
  neither value is its bug, INTERNAL
  `ANGZARR_REASON_REACTOR_VERDICT_INVALID`. Nothing is guessed silently.
  The verdict is no business decision: it says whether the effect is
  applied, nothing of whether its outputs should be accepted.
- **The verdict is opt-in, one step.** A reactor that declares every
  effect idempotent (`ReactorDecl.idempotent`, copied into
  `ReactorDescriptor.idempotent`) implements no verdict capability: no
  Verdict method, trait or interface. The delivery path has one verdict
  step; the declaration selects who answers it. Declared idempotent, the
  coordinator answers DELIVER itself, in place of
  `ReactorService.Verdict`: no call, no round trip, no latency, and every
  delivery, a redelivery included, runs the effect. Otherwise it calls
  Verdict. The declaration is the kind's arm of the component options,
  as `ProjectorDecl.keeps_position` is: never a host setting.
- **No "started" mark.** Nothing is written before the effect: the one
  write is the step's write after it, the outputs into the outbox with
  the position past the trigger. A crash between the effect and that
  write hands the trigger again, and the verdict is taken again.
- **Private state.** A reactor's in-memory state is its own, rebuildable,
  never snapshotted and never handed to another component. Rebuilding it
  NEVER re-runs I/O: only a new or redelivered trigger does work, since
  its coordinator hands it only what its position has not passed.
- **The name.** "Reactor" names this kind alone. Where the spec used it
  loosely for any event handler (5.6, 13.4, the developer guide's §9 and
  the idempotency record among others), it reads "event handler", the
  normative umbrella term (the banner at the head of this log; the
  guide, `idempotency.md` and `audit-meta-followups.md` reworded; the
  backlog, the critical review's source and the blackjack rulings note
  bannered).
- **The reactor's questions, ruled 2026-12-18.**
  - **Q1. The verdict's default: `idempotent` unset asks the verdict.**
    Why: claiming idempotence is the author's explicit statement, and the
    default never runs an effect twice without asking. Not unset as
    idempotent, a reactor opting in to a verdict, because an author who
    left the flag out would have every redelivery re-run its effect
    unasked.
  - **Q2. What a reactor is handed per call: as every event handler,
    what it declares** (decision 14.174). The first ruling, one event per
    call "the same as policies/pms get", rested on a premise that did not
    hold: a policy's React and a projector's Project were handed one
    stream's book of one or more events, a process manager's business
    code one stored event. The owner's ruling, 2026-12-18: one delivery
    mechanism for every event handler, each declaring whether a call
    hands it one event or a book, the generator emitting either. Unset,
    one event (14.174's Q-A).
  - **Q3. The trigger's key.** UUIDv5 under `ANGZARR_COMMAND_NAMESPACE`
    of the reaction-id name with no index netstring
    (identity-and-streams.md §3.2); a refusal's, §3.3's refusal name with
    no index. Why: it is the same for every delivery of the trigger, and
    never equals an output's id (one netstring fewer). It is the form a
    process manager's wrapped fact takes; component names are unique, so
    the two never coincide. Not a fourth namespace, because nothing it
    would separate collides.
  - **Q4. The refusal callback is an effect.**
    `ReactorService.ReactToRefusal` exists, as a policy's does, and the
    verdict is taken before it (`VerdictRequest.cause` a trigger or a
    refusal). Why: the refusal is the aggregate's decision, and the
    reactor's part is what follows it outside: a compensation for a
    refused command may need the outside system (a refund). Not a pure
    callback answering outputs only, because the one thing a reactor
    does that a policy does not is reach outside.
  - **Q5. A reactor sends to any aggregate**, its sends naming each
    type, each routed to the aggregate its type's declaration names, as a
    process manager's; no output_aggregate. Why: the reactor poses, and
    the aggregate the type names decides.
  - **Q6. SKIP's outputs travel in the verdict's answer**
    (`VerdictResponse.outputs`), and only with SKIP. Why: one call, and
    the outputs of an applied effect are the verdict's knowledge. They
    are what the verdict finds when it is asked, not a replay of what the
    applied effect fed back: sometimes the same (an effect whose record is
    a database the verdict reads back), sometimes not (an outside system
    whose answer has changed since). The coordinator sends them under
    their usual reaction ids, so an output at an index already recorded
    is answered DUPLICATE and the recorded one stands
    (identity-and-streams.md §7.5), and one at an index nothing was
    recorded under is a new input. Nothing may assume a SKIP resends the
    original outputs byte for byte.
  - **Q7. A reason key for an invalid verdict**,
    `ANGZARR_REASON_REACTOR_VERDICT_INVALID` (116, INTERNAL), rather than
    `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`. Why: the operator sees which
    rule was broken.
- **The ingester is ON HOLD** (the owner, 2026-12-18: "ok, lets hold
  ingest for now"): its half below and Q8 to Q13 are the draft, and the
  owner answered against it the same day: "angzarr should hold last
  ingested position and park. the ingester business logic should return a
  pkey for the entity and position, outputting facts and that
  pkey/position", choosing to reuse the policy's step and the outbox.
  The draft's ingester keeps its own position, and its coordinator pulls.
- **The ingester: the inbound mirror of a projector.** Woken by an
  OUTSIDE feed, not by angzarr events. It keeps its own position in that
  feed, and angzarr asks it where it is with decision 14.172's contract
  (a projector keeping its own position): `IngesterService.Positions` and
  `Advance` mirror `ProjectorService.Positions` and `Advance`, a feed in
  a stream's place and an opaque `FeedCursor` in a sequence's, the
  store's identity carried as there; the position faults are the same
  keys. It turns outside records into FACTS only, each keyed by the
  record's own id (`FactOrigin.external_id`, the fact_id derived from
  it), so a re-read is a duplicate. It sends no command: a fact is the
  kind that crosses a boundary and is always accepted. Its failure
  setting is every handler's.
- **The coordinator pulls from an ingester** (gRPC, `IngesterService.Read`).
  Why: the host owns every connection (inversion of control). It hands
  the ingester's business process its feed's client and the coordinator
  its channel to that business process, as for every component; the
  coordinator is then the gRPC client of the ingester as of every
  component service, holding the retry policy, the failure setting and
  the position asks. Read returns when the feed has records, so the feed
  wakes it, and angzarr never polls. Not push (the ingester calling a
  coordinator service): the business process would hold a client to
  angzarr, handle its failures beside the coordinator's, and could not be
  asked its position before anything was read.
- **Not one kind for both**: a reactor is woken by angzarr's events and
  runs an effect outside; an ingester is woken from outside and runs
  none. Not "translation" for the ingester: the policies page uses it for
  a policy.
- **The ingester's open questions (on hold, not ruled; the draft takes the
  recommended side).**
  - **Q8. Read is unary**, answered when the feed has records or empty at
    the call's deadline, one call in flight per feed. (a) Unary (the
    draft). (b) Server-streaming. Recommendation: (a): every component
    RPC is unary, and every transport (in process, a child's socket, the
    network) carries it as is.
  - **Q9. The ingester's position RPCs.** Positions (every feed, no
    batch asked) and Advance only; no ListPositions (its feeds are few)
    and no Clear (a re-read records nothing twice; an ingester that
    clears itself answers its feeds unset). Recommendation: keep.
  - **Q10. The unanswered key.** An ingester that cannot answer
    Positions is `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED`, whose name
    says projector. (a) Reuse it (the draft). (b) A new key. Renaming is a
    JSON break. Recommendation: (a), renamed at the next renumbering
    review.
  - **Q11. An ingester's park mark** is its record in the position store
    under the feed's name, holding no position, with the failing record's
    `after` cursor, which a deleted letter advances past.
    Recommendation: keep.
  - **Q12. Ingested facts' stamps.** Edition main; FactOrigin's
    description the ingester's name; the record's id used verbatim, never
    prefixed by the coordinator (an ingester whose ids may collide with
    another source's prefixes them, identity-and-streams.md §6.4).
    Recommendation: keep.
  - **Q13. In angzarr-embedded an ingester runs served only**: a driven
    hub runs on a caller's call, and no call reads a feed.
    Recommendation: keep.
- Cost: every client library adds `ReactorService` (Verdict only for a
  reactor not declared idempotent) and `IngesterService`; every runtime
  adds the reactor's step (a verdict before each effect; what it hands
  per call, decision 14.174) and the ingester's read loop with its position asks; the
  generator two kind arms. A reactor not declared idempotent costs a
  round trip per effect.
- Aligns with: Spatie's and Cratis Chronicle's reactors and Propulsion's
  reactor (effectful handlers of the system's own events), Temporal's
  activity for the effect's role; Chronicle re-runs its reactors and
  requires idempotence, Spatie never replays them, and angzarr hands a
  reactor only what it has not handled and takes a verdict before each
  effect. The ingester: Propulsion's ingester, Event Modeling's
  translation pattern and DDD's anti-corruption layer.
- Consequences in the spec: `types.proto` (`COMPONENT_KIND_REACTOR` 6,
  `COMPONENT_KIND_INGESTER` 7, `ComponentDescriptor.reactor` 8 and
  `.ingester` 9, `ReactorDescriptor`, `IngesterDescriptor`),
  `options.proto` (`ComponentOptions.reactor` 6 and `.ingester` 7,
  `ReactorDecl`, `IngesterDecl`), `component/v1/reactor.proto` (new:
  `ReactorService` Verdict, React and ReactToRefusal; `ReactorTrigger`,
  `ReactorRefusal`, `VerdictRequest`, `VerdictResponse`, `ReactorVerdict`),
  `component/v1/ingester.proto` (new: `IngesterService` Read, Positions
  and Advance, with their messages), `reasons.proto` key 116 with its
  en-US message, all additive; `reactors.md` and `ingesters.md` (new),
  `component-descriptors.md` §3 and §4, `component-options.md` §1, §3, §4
  and §10, `event-receivers.md` (§6.4 new), `handler-contract.md` §1,
  `reason-keys.md` §10.77, the README. Scenarios C-1289 to C-1296
  (`reactor_delivery.feature`, new) and C-1297 to C-1301
  (`ingester_delivery.feature`, new); none rewritten or retired. The
  reactor's rulings of 2026-12-18 but Q2 change no proto and no
  scenario: `reactors.md` (the principle at its head; §3 and §4, SKIP's
  outputs not a replay; §4, routing by type), the coordinator contract's
  features README. Q2's are decision 14.174's.

> **Amended by 14.179 (the owner's rulings, 2026-12-18):** `IngestedFact.root` is replaced by `IngestedFact.cover` (a Cover, field 5; 1 reserved); the coordinator stamps its aggregate, from the fact's type, and its edition, main.

> **Amended by 14.181 (the owner's rulings, 2026-12-20):** "Private state" above holds for a reactor's in-memory caches only. A reactor may keep state of angzarr's by declaring it (`ReactorDecl.state`): handed with each call, the verdict's included, returned with React's and ReactToRefusal's answers (`ReactorResponse`), one per source stream, stored as a snapshot in the write that moves its position and records its outbox entries (`reactors.md` §6).

> **Amended by 14.184 (the owner's ruling, 2026-12-22):** a reactor's outputs are checked as a policy's but for 14.71's rule: they may name the trigger's own stream (`reactors.md` §4).

> **Amended by 14.190 (the owner's rulings, 2026-12-22):** a SKIP verdict may return a state beside its outputs, and a reactor's letters are replayed, refusal letters included. A reactor that must have one live copy relies on its host.

> **Amended by 14.194 (the owner's rulings, 2026-12-22 and 2026-12-23):** a reactor's outputs are taken by the bus, not saved, unless its host composes a message outbox; its failure settings are PARK and HALT (14.197).

> **Amended (the owner's rulings, 2026-12-29):** the ingester is off hold and its draft is dropped: `IngesterService` with its messages (`component/v1/ingester.proto`) and `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED` are gone. What takes their place is 14.224; Q8 to Q13 fall with the draft.

**14.174 One delivery mechanism: each event handler declares whether a
call hands it one event or a book.** The owner's rulings,
2026-12-18: on 14.173's Q2, once it was found that the kinds were handed
different shapes (a policy's React and a projector's Project a book, a
process manager's business code one event): "can we unify the delivery
mechanism and set up codegen to handle either of them? It's looking like
both are written, so would be feasible to just do both now."; and on
this entry's questions, Q-A to Q-F below, the same day. Amends
14.78 and 14.118 (a projector and a policy always handed a run of one
stream, a book), 14.168 (a process manager's recorded fact wrapping one
stored event, and so every event of one write sharing its cause, the
owner's ruling of 2026-12-10) and 14.173 (a reactor handed one trigger
per effect; its key, its verdict and a SKIP's outputs per trigger).

- **One mechanism.** Every event handler (a policy, a projector, a
  process manager, a reactor) is handed its events by the one delivery
  path (`event-receivers.md` §2), and every call hands it one BOOK:
  consecutive events of one source stream it reads, in stream order, upcast, each whole (every part of a split event). What
  the handler declares is how many a book may hold: one event (every book
  it is handed holds one), or one or more. Every coordinator honours the
  declaration the same way, in every runtime and mode, and nothing else
  of delivery differs between the two.
- **The declaration.** The kind's arm of the component options, as
  `ProjectorDecl.keeps_position` and `ReactorDecl.idempotent` are:
  `per_call`, of the enum `CallShape` (`CALL_SHAPE_EVENT`,
  `CALL_SHAPE_BOOK`; `options.proto`), on `PolicyDecl`, `ProjectorDecl`,
  `ProcessManagerDecl` and `ReactorDecl`, and copied by the generator
  into the kind's descriptor (`per_call` on `PolicyDescriptor`,
  `ProjectorDescriptor`, `ProcessManagerDescriptor` and
  `ReactorDescriptor`). Never a host setting: the shape is what business
  code is written against. Not one field of `ComponentOptions`, because
  an aggregate and an ingester are handed no events, and every other
  kind's declaration is its arm's.
- **Its default.** Unset is one event (Q-A). The generator writes the
  resolved value into the descriptor, never `CALL_SHAPE_UNSPECIFIED`; a
  coordinator reads an unspecified one as one event.
- **What the generator emits.** For one event, a handler taking one typed
  event, its generated adapter unwrapping the book of one and filling
  every cause the answer names (an output's, and a process manager's
  event's) with that event. For a book, a handler taking the typed book,
  business code naming each cause by its sequence in the book. Every
  client library carries both adapters for every kind.
- **One request shape, a book** (Q-B). Every kind's request already
  carries a book: `ReactRequest.events`, `ProjectRequest.events`,
  `RecordTrigger.trigger`, `ReactorTrigger.trigger`; a book of one is the
  one-event case. No second message: the descriptor, not the wire, says
  the shape, so a request is built one way, an answer's causes are
  checked one way (`ANGZARR_REASON_CAUSE_NOT_IN_BOOK`), a letter
  (`rejected_events`, a book) is replayed one way, and changing the
  declaration changes no message.
- **Nothing bounds a book** (Q-F): no declared maximum and no
  coordinator limit. A book is the consecutive events of the stream
  available to hand. Business code relies on no grouping: a redelivery
  may group the same events otherwise. A book never holds an event that does not decode (it is
  lettered alone and passed, as now, the events before and after it
  handed as books of their own), nor, for a process manager, two
  instances' events (below). angzarr-embedded's bus may hand books of one
  to a handler declaring a book: a book of one is a book.
- **The book is the unit of a step, for every kind.** One call, one check
  of its answer, and one write (`event-receivers.md` §2, step 7) holding
  every output of the book (and a process manager's events) with the
  position past its last event: it lands whole or not at all, and there
  is no partial success. Redelivery: a book below the position is
  dropped; one handed again before its write is handed from the
  position, perhaps grouped otherwise, and its outputs keep their
  reaction ids, which derive from each output's cause, never from the
  book, so a re-run sends nothing twice. Failure: a book fails as one,
  is retried as one, and is lettered as one (`rejected_events`, the
  book), and the failure setting applies to it: SKIP moves the position
  past its last event, PARK and HALT park the stream at its first, the
  position unchanged. A replay hands the letter's book, at the position
  or resequenced (`event-receivers.md` §4.1). The coordinator does not
  split a failed book to find the event that failed (Q-C). With one
  event, the book is that event, and every rule reads as for one event.
- **The meta-event list** (the owner's rulings, 2026-12-18: "deliver to
  all handlers, ensure that that's architectural", then "build the
  tombstone in as a list of meta-events that they always get. the meta
  events list is included by default (we may, in the future, make it
  possible to opt out, but not now)"). Beside the event types it names,
  every event handler (a policy, a projector, a process manager, a
  reactor) is handed every event whose type is on the META-EVENT LIST,
  through the one path, at its sequence: under one event per call a call
  of its own, in a book an event of the book, under a reactor's verdict
  an ordinary trigger. The list is part of every handler's subscription
  by default, and the spec offers no way to leave it out. It is stated
  once, `event-receivers.md` §2.2, and named everywhere else:
  - `io.angzarr.v1.StreamClosed`, a purge's tombstone. Why: every
    handler holds or acts on what the stream said, so every handler must
    learn it is gone, and a deletion no handler sees is one no other
    aggregate can be told of.
  - `io.angzarr.v1.EditionEnded`, an edition's version of the stream
    over. Why: it was already handed to every event handler following
    the stream (`edition-meta-events.md` §3; decision 14.129; C-1053),
    as how a handler learns no more of the edition will come; the list
    names it so the reactor, a kind added after, receives it too.
  - Not `io.angzarr.v1.EditionCreated`, an edition's fork point. Why:
    no business code is handed it (`edition-meta-events.md` §3; C-1052);
    the stream reads its parent's timeline to it and its own after, so
    nothing a handler holds changes there, and only the stores act on
    it.

  The list is by type, whichever arm of the EventPage carries it
  (StreamClosed the event arm, EditionEnded the meta_event arm). What a
  meta-event means is business code's: a projector drops its view of a
  purged stream, and a routing to other aggregates is a policy's or a
  process manager's command or fact in answer. For each meta-event a
  handler's code names no arm for, the generator emits one that answers
  nothing, so its position moves past it: the generator's default, which
  business code overrides by naming one, never a coordinator's filter. A
  handler is otherwise handed only the types it names, as before.
  Architectural: the bus's conformance suite (`angzarr_bus::contract`,
  `bus-interface.md` §13) checks every meta-event on the list handed to
  a projector and a policy alike, and the coordinator contract's
  `per_call_delivery.feature` C-1317, bound by every runtime's
  conformance, holds a policy, a projector and a reactor to every
  meta-event on the list, and `processed_state.feature` C-1312 a process
  manager's roots to the tombstone;
  `processed_state.feature` C-0773 and C-1312 to C-1315 hold the
  tombstone's cases.
- **A purge wipes its stream, and its root is spent** (the owner's
  rulings, 2026-12-18: "A purge event should be propagated, which wipes
  itself, tombstones, and all other stream data"; on what tells a stream's
  old life from a new one, "aggregate id should be that id, should it
  not?"). Normative in `bus-interface.md` §7.
  - **The purge event** is `StreamClosed`, appended at the stream's next
    sequence and propagated like every meta-event on the list: to every
    handler, a process manager's roots by the store lookup (Q-G).
  - **Once propagated, the stream is wiped**: every event, the purge
    event and any earlier tombstone, snapshots and the state cache,
    command ids, dead letters about its events, outbox entries its events
    caused, and every handler's position on it. Then ONE `StreamClosed`
    is left at sequence 0: the stream's only record, terminal. It is
    never handed to a handler, since the purge event was propagated
    before the wipe.
  - **The root is the incarnation.** A stream's life is its root; a new
    life is a new root, never the old one. No epoch is added to the Cover: nothing on the wire
    changes. A spent root takes no input: EVERY input to it, with an
    expected sequence or without, is refused FAILED_PRECONDITION
    `ANGZARR_REASON_STREAM_PURGED` (key 118, args stream;
    `reason-keys.md` §10.79), the stream's only event being terminal. It
    is checked at load, before business code and before the expected
    sequence, which plays no part, and from the purge's write on, so an
    input between the write and the wipe is refused the same. Why one
    status, not a sequence conflict for an input with an expected
    sequence (the owner's ruling, 2026-12-18): the client learns the true reason at once, and does not retry as ABORTED would invite it to. A purge of a spent root writes nothing.
  - **Accepted cost:** a derived root (`compute_root`) of a purged stream
    is never usable again: the same aggregate and key name a spent root.
  - **Why a spent root, not a sequence restarting at 0:** a reaction id
    names its cause by (aggregate, edition, root, sequence, part) with
    the component and index (`identity-and-streams.md` §3.2), and every
    destination deduplicates on the ids its stream holds; a restarted
    stream's event k would send its outputs under the purged event k's
    ids, answered DUPLICATE and dropped, and every stored EventCause, a
    handler's position and a broker's late copy naming (stream, k) would
    name two events. A spent root names one event per EventRef for ever.
    Not an epoch in the Cover, because it changes every derivation and
    the wire for what a new root already gives.
  - **The scope is the stream's own data.** Other streams' business data
    is not wiped: a process manager's root events, a destination's
    events, a projection. Clearing those is the meta-event handlers'
    business code, or crypto-shredding's, specified apart.
  - **Propagated means handed to the next hop, in the distributed
    system** (the owner's ruling, 2026-12-18: "they delete as soon as they
    ensure that the message is sent along to whomever/wherever is next in
    the chain/hop"). Once the next hop has durably
    accepted the purge event, the wipe runs. The next hop and its
    acceptance (`bus-interface.md` §7): the broker, its publish
    confirmation; a process manager's lookup, the position past the
    purge event in its last root delivery's write. The outbox relay
    carries the purge's propagation onward, the outbox entries the purge
    event caused never wiped. Not a wait for every handler past it with
    a bound and laggards dead-lettered, because the ruling makes
    propagation a handoff.
  - **angzarr-embedded waits for every handler** (the owner's ruling,
    2026-12-18: embedded is in process, so it may deviate because of its
    bus mechanics). It wipes only once every event handler (projectors,
    policies, reactors, and process managers through the lookup) has
    confirmed the purge event, handled it with its position past it. A
    parked or halted subscription holds the wipe until its letter is
    released and it confirms; the root is spent from the purge's write,
    so inputs are refused meanwhile. A divergence (`bus-interface.md`
    §12 item 9): the embedded runtime tags C-1345 and C-1346 and is bound
    to C-0772 and C-1347. Why: its hub holds every subscription's
    position in process, so it can wait for each and no handler misses
    the purge. Cost: a letter never released holds the stream's data,
    the root spent.
  - **OPEN, to settle when the distributed runtime resumes: a handler
    that has not handled the purge event at the wipe.** A delivery
    carries the event by value (the bus envelope, a broker) unless its
    transport carries references, and every hub repairs a gap from the
    store; the wipe deletes the handler's position, so a by-value purge
    event reaching a handler that was down sits past a gap from sequence
    0, gap repair reads the wiped store, and it is dropped (C-1344). No
    hop's guarantee reaches a down, parked, halted or lagging handler,
    and possibly none, since the broker accepts before any consumer
    handles. Options: (a) the residual handed once to a handler catching
    up on a purged root with no position, presented as the purge event
    at the EventRef `StreamClosed.purge_event` records (handed as
    sequence 0, its outputs' ids would be the wiped event 0's,
    answered DUPLICATE and dropped), C-1344 changing; (b) a by-value
    purge event handed to a handler with no position on a spent root
    without gap repair, for by-value transports only; (c) accepted cost,
    left to crypto-shredding, specified apart, or an operator. Settled for
    angzarr-embedded by the ruling above, a parked, halted or owed
    subscription included. Also OPEN, distributed only, to settle when
    it resumes: a purge whose publish is given up, leaving the root
    spent but unwiped, a spent root having no next event to carry the
    publish again (angzarr-embedded hands it at the next start, and
    waits).
- **A purge an event handler sends: cascading erasure** (the owner's
  rulings, 2026-12-18: yes; "purge is a meta-event and its processing is
  disabled in the non purge builds"; no declaration). A
  policy, a process manager or a reactor (its outputs are the same
  Output, 14.173) may answer an event by sending another stream the
  purge meta-event, `StreamClosed`, by the ordinary output path: no new
  output kind. Its causation names the triggering event, so a cascade's
  tombstone names the upstream purge (C-1348). Ruled with it
  (`bus-interface.md` §7.1): sent through the outbox like any output,
  its id the reaction id; the trigger's edition and correlation; to an
  already purged root it writes nothing; in the plain build the target
  refuses it UNIMPLEMENTED `ANGZARR_REASON_PURGE_NOT_ENABLED` (key 119)
  and removes nothing, and the sender dead-letters the entry as a
  destination's rejection of its own output (`policies.md` §5), alerted,
  its failure setting applying. No declaration gates it: not a `purges`
  declaration, because a declaration is complexity the owner has
  rejected repeatedly. No storm guard, the writer's reading of the same
  words, not a ruling: the owner accepted a purge storm as a stated cost
  of the output, and no guard was put to the owner; the remedies are operator suspension and the handler's
  failure setting. Accepted costs, the owner's choice: history
  destroyed at business code's request, ungated; and a purge storm when
  a handler misfires, unguarded. Ruled too, the carrier (the owner's
  ruling, 2026-12-18): an ordinary Output whose payload, in the existing
  command arm, is an `Any` of `io.angzarr.v1.StreamClosed`, addressed to
  the output's destination stream; command, not fact, because the
  sender must hear a refusal. The target's coordinator recognises the
  framework meta-event by its full type name and handles it itself,
  never dispatching it to business code, the same rule as an
  aggregate's EditionEnded (14.177): deduplicated, refused in the plain
  build, or run as a purge with the input's meta. StreamClosed is listed
  in no `sends` and is not refused `ANGZARR_REASON_UNDECLARED_OUTPUT`,
  as EditionEnded is in no emits.
  OPEN, to settle when the distributed runtime resumes: the distributed
  target's purge processing. Scenarios C-1348 and C-1349.
- **A process manager under a book.** Its book is one source stream's
  consecutive events for ONE instance: an instance is keyed by its
  trigger's correlation, and one write holds one instance's stream, so a
  change of correlation ends a book. Its leading events of a type that
  does not start an instance, for a correlation with no instance, are
  skipped before the book is formed, each under
  `ANGZARR_REASON_PM_NO_INSTANCE` as now (`process-managers.md` §4). The
  coordinator records ONE fact for the book, `RecordTrigger` wrapping it,
  through one Record and one write: its events, its snapshot, its
  outputs, its position past the book's last event. The wrapped fact's
  id derives from the book's first event; it is never a deduplication
  key, the position is. Each event the answer appends names its cause,
  an event of the book by its sequence, in `Accepted.causes`, one per
  event, in order (filled by the client library for one event); a cause
  unset or not in the book is `ANGZARR_REASON_CAUSE_NOT_IN_BOOK`. The
  coordinator stamps each event's `EventCause` from it, so the events of
  one write share their cause only when the book holds one event. The
  2026-12-10 rule stands: a process manager's event is caused by an
  event it was handed, never by an input. Not one fact and one Record
  per event inside one write, because business code would still be
  handed one event, which is not the shape declared.
- **A reactor under a book** (Q-D). One effect per call: React is handed
  the book. One key per event (`ReactorTrigger.keys`, in the book's
  order), each 14.173 Q3's for that event. One Verdict call per book,
  answering one verdict per event, in order (`VerdictResponse.verdicts`):
  any SKIPs first, then any DELIVERs, since a book's effect is applied in
  stream order and the applied events are a leading run. The coordinator
  sends the outputs carried for the skipped events
  (`VerdictResponse.outputs`, each caused by a skipped event), hands
  React the delivered events as its book, and writes both answers'
  outputs with the position past the book in one write. A count other
  than the book's, an unspecified verdict, a DELIVER before a SKIP, or a
  carried output caused by an event not skipped is
  `ANGZARR_REASON_REACTOR_VERDICT_INVALID`. Why this is coherent: the
  verdict says how far the book's effect is applied, so a crash part-way
  through a book's effect resumes where the outside system says it
  stopped. A refusal is one refusal under either shape, and its verdict
  is one.
- **The questions, ruled 2026-12-18.**
  - **Q-A. The default: one event.** `per_call` unset is one event. Why:
    the owner's words for the reactor were one event per call; it is the
    simplest handler; and a book's costs (a failure lettering and holding
    the book's good events with its bad one, business code naming
    causes) are taken only by an author who declares them. Cost: a policy
    or a projector that does not declare a book is handed one event per
    call, more calls and writes for a projector folding a long run.
  - **Q-B. One wire shape, a book**, a book of one the one-event case.
    Why: the four requests already carry a book; two messages per kind,
    or a oneof of an event and a book, would double every request, its
    checks and its letter for nothing the descriptor does not already
    say.
  - **Q-C. A failed book is handled whole**: lettered, and its setting
    applied, as one; never split to find the event that failed. Why: one
    rule for both shapes, and an author who wants a failure to hold one
    event declares one event. Not splitting at the cap, because it is a
    second delivery path and would run a reactor's effects again event
    by event.
  - **Q-D. A reactor's verdicts: one per event, in one call, SKIPs before
    DELIVERs.** Why: a book's effect is applied in stream order, so the
    applied events are a leading run, and the verdict says how far the
    outside system got. Not one verdict for the whole book, because an
    effect applied part-way could not be told; not a book for an
    idempotent reactor only, because it would deny the verdict to the
    reactors that need it.
  - **Q-E. The names: `CallShape`, `per_call`, `CALL_SHAPE_EVENT`,
    `CALL_SHAPE_BOOK`** (the writer's names; the owner's answer to Q-E and
    Q-F was Q-F's). Not "delivery": `DeliveryOutcome` already names
    what a delivery did. Not "batch": a book is one call, not a batch of
    them.
  - **Q-F. Nothing bounds a book.** The owner: "don't regulate/limit". No
    declared maximum and no coordinator limit: a book is whatever
    consecutive events of the stream are available. Why: business code
    relies on no grouping, so a bound would regulate nothing it can
    observe.
  - **Q-G. The tombstone reaches a process manager by a store lookup**
    (the owner's rulings, 2026-12-18). A process manager records each
    event on the root its correlation names (14.168), and a purged
    stream's events may have reached several roots, the flows it took
    part in; the purge's own correlation would land the tombstone on a
    new, empty root, never on the workflows holding the reference. So the
    process manager's coordinator asks its own store for the roots
    holding an event whose EventCause names an event of the purged stream
    (EventCause.produced.causation, an EventRef naming the causing stream
    and sequence), and hands the tombstone to each once, a RecordTrigger
    through the normal recast; no root is started for it. Nothing new is
    written on the tombstone. A policy, a projector and a reactor are
    handed it once. The store contract gains the lookup from a cause
    stream to a process manager's roots (`identity-and-streams.md` §7),
    its schema the backend's. Accepted cost, the owner's choice: a root
    that was handed the stream's events but decided nothing has no trace
    of them, since inputs are never stored (14.168), so it is not told;
    it holds nothing derived from the stream. Mechanics: each delivery is
    a book of its own, one write per root in the lookup's order, the
    position past the tombstone in the last one's write, or with no call
    when the lookup finds none; a delivery handed again after its root's
    write is answered DUPLICATE by the root's stream holding an event the
    tombstone caused (one that decided nothing is decided again). Its
    outputs' reaction-id name holds the root beside the tombstone
    (`identity-and-streams.md` §3.2), still needed though each root is
    distinct: the root is in the process manager's write but not in an
    output's id, which names only its cause, the component and its index,
    so two roots answering the one tombstone would send the same ids and
    the second's outputs would be answered DUPLICATE at their
    destinations. The tombstone is the one trigger handed to more than
    one root; every other names one by its correlation. Not a list of
    correlations recorded on the tombstone, because a root is found by
    what it recorded, and a correlation carried by an event no root
    acted on would name a workflow with nothing to clear.
  - **Q-H. The tombstone's correlation, and its outputs': the purge's**
    (the owner's ruling, 2026-12-18). The purge's correlation follows
    `identity-and-streams.md` §6.2 unchanged: the caller's when supplied
    (a data subject's erasure request id, say), otherwise the purge's
    command_id. The tombstone carries it, and so does every output a
    policy or a reactor sends because of the tombstone, as any output
    takes its trigger's; a process manager's own events keep their
    root's correlation (`process-managers.md` §3). The framework mints
    nothing new. Why: it keeps an erasure request's id on the chain that
    reaches every recipient, which GDPR Art. 19 asks for (the controller
    communicates an erasure to each recipient the data was disclosed
    to; https://gdpr-info.eu/art-19-gdpr/).
  - **What a purge reached: no log; a cause-linked chain** (the owner's
    rulings, 2026-12-18). No propagation log is kept. The answer is the
    admin query "everything caused by event E": the
    process manager events whose EventCause names E, and the events,
    outbox entries and dead letters whose input's produced provenance
    names E. The store contract's causation index widens from a process
    manager's roots to every component's recorded causation
    (`identity-and-streams.md` §7), its schema the backend's; the query
    is a requirement of the admin surface (`admin.md` §1), its service
    and RPC OPEN, since no admin service reads the event store and the
    one that does, `EventQueryService`, is not the admin surface. Why no
    log: the causation stamps already hold this state; a log would
    duplicate it, would miss the outputs of policies and reactors, which
    stamp causation but keep no root, and would be a new record, kept
    after the erasure, linking the data subject to workflows. After the
    wipe the reach is a cause-linked chain: the sequence-0 `StreamClosed`
    records its purge event's original EventRef (`StreamClosed.purge_event`,
    field 2, additive) and keeps the purge event's EventMeta, so the
    purge's own cause, when another purge triggered it, is its meta's
    causation (the produced provenance naming the upstream purge event),
    not a second field: one copy, where every event's cause already is.
    The query starts from `purge_event` and is followed recursively; a
    downstream `StreamClosed` it meets is a store that purged too, naming
    the upstream purge as its cause, a purge an event handler requested
    (below). Pointers run from downstream to
    upstream, as causation does; no recipient list is stored anywhere.
    Why: causation already holds it. Accepted cost: answering
    needs the causation index in every store along the chain, and the
    walk stops at a store that is gone or offline. A process manager
    handed the residual by the write-time check is handed it as the
    purge event, at that EventRef, so what it causes is on the chain and
    its outputs' ids are a timely delivery's. Scenario C-1348.
  - **Two gaps in the lookup closed** (the owner's ruling, 2026-12-18).
    (a) A write-time check: when a process manager writes an event whose
    cause is an event of a purged (spent) or ended stream, the
    coordinator hands that root the stream's terminal meta-event in the
    same step (a purged stream's `StreamClosed` as stored, the purge
    event before the wipe, the residual after), answered DUPLICATE if the
    root already holds an event caused by that stream's terminal
    meta-event of that kind. No sequence is compared: the check keys on
    the stream being spent or ended. It covers a refusal arriving after
    the lookup, whose event is caused by the event that caused the
    refused command (`process-managers.md` §5). (b) No bound: a root is
    purged once, being spent, and an ended stream ends once, so no
    lookup finds roots an earlier one told. Scenarios C-1330 and C-1331.
  - **Q-I. An EditionEnded reaches a process manager by the same store
    lookup** (the owner's ruling, 2026-12-18, with decision 14.177). The
    roots holding an event caused by an event of the ended stream, in
    its edition (main included, 14.177), are each handed the
    EditionEnded once, as the tombstone is; no root is started. The
    write-time check applies alike, and so do the DUPLICATE, position and output-id rules. Why: one rule
    for both meta-events, nothing new on the event, and the workflows the
    stream's events reached are the ones to learn it is over; EndEdition's
    correlation names no workflow. Scenario C-1337.
- Rulings this disturbs: 14.78 and 14.118 (a policy and a projector are
  handed a book only when they declare one; Q-A's default); 14.168 and
  the owner's ruling of 2026-12-10 (a process manager's recorded fact
  may wrap a book, and the events of one write share their cause only
  for a book of one); 14.173 Q3 (a key per event of the book, the
  formula unchanged), Q6 (a SKIP's outputs per skipped event, a response
  mixing SKIPs and DELIVERs carrying outputs) and Q7 (the invalid
  verdict's cases widened to a book). 14.173 Q1, Q4 and Q5 stand
  unchanged. 14.68's 2026-11-25 amendment and decision 46 Q3 (a policy
  not called for the tombstone) and 12.2 (dedup forever), both amended
  above. `edition-meta-events.md` §3's list of the kinds handed an
  EditionEnded, now the meta-event list's. The process manager's
  start rule (the owner's ruling Q2, 2026-12-09) stays: an event for no
  instance of a type that starts none is skipped by its coordinator, a
  type-based rule that is the instance's, not a delivery filter.
- Cost: every client library carries two adapters per event-handler
  kind; every runtime forms a process manager's books by instance and
  takes a reactor's verdicts per event; the generator a field per arm;
  `reactor.proto` reshaped (unreleased: in no baseline); `Accepted` gains
  `causes`.
- Aligns with: Spring for Apache Kafka's record and batch listeners (the
  one-event and the book shape, chosen per listener); Propulsion's
  handlers, handed a stream's span of events; Axon Framework's event
  handlers, handed one event, batching only the unit of work.
- Consequences in the spec: `options.proto` (`CallShape`; `per_call` on
  `PolicyDecl` 3, `ProjectorDecl` 3, `ProcessManagerDecl` 5,
  `ReactorDecl` 3), `types.proto` (`per_call` on `ProcessManagerDescriptor`
  7, `PolicyDescriptor` 4, `ProjectorDescriptor` 4, `ReactorDescriptor`
  4), `command_handler.proto` (`Accepted.causes` 4), all additive;
  `reactor.proto` (`ReactorTrigger.keys` in place of `key`,
  `VerdictResponse.verdicts` in place of `verdict`; in no baseline);
  comments of `policy.proto`, `projector.proto` and
  `process_manager.proto`, and key 116's comment and en-US message.
  `event-receivers.md` (§2.1 new, §3, §6),
  `component-options.md` (§3, §16 new), `component-descriptors.md` §3,
  `handler-contract.md` §1, `policies.md` §1, `projectors.md` §1 and
  §4, `process-managers.md` §1, §2 and §4, `reactors.md` §1 to §4,
  `identity-and-streams.md` §3.3 and §5.4, `bus-interface.md` §12,
  `reason-keys.md` §10.30 and §10.77. Scenarios C-1302 to
  C-1310 (`per_call_delivery.feature`, new) and C-1311
  (`reactor_delivery.feature`: a SKIP's outputs are not a replay, 14.173
  Q6); C-0968 (`handling.feature`) and C-0837 to C-0842
  (`projector_delivery.feature`, by its Background) reworded to declare
  a book per call; C-0773 (`processed_state.feature`) rewritten, every
  handler handed the tombstone, and C-1312 to C-1316 and C-1317
  (`per_call_delivery.feature`, every meta-event on the list to every
  kind) added; none retired. The tombstone: `bus-interface.md` §7 and §13,
  `event-receivers.md` §2.2 (new, the meta-event list),
  `edition-meta-events.md` §3 and §4, `policies.md` §1,
  `process-managers.md` §1, `reactors.md` §2, `types.proto`'s
  `StreamClosed` comment, `process-managers.md` §1 and
  `identity-and-streams.md` §3.2 and §7 (Q-G: the store lookup, the root
  in a tombstone delivery's output ids; the causation index widened to
  every component's, the write-time check), `admin.md` §1 (what an
  event reached), and the tombstone's correlation in
  `event-receivers.md` §2.2 and `policies.md` §1 (Q-H). Scenarios C-1330
  to C-1332 (`processed_state.feature`). The command ids:
  `identity-and-streams.md` §7.5, `dlq-admin.md`, `idempotency.md`,
  `annals-divergence.md`, `backlog.md`, `audit-meta-followups.md`. The
  wipe and the spent root: `bus-interface.md` §7 and §12 item 9,
  `identity-and-streams.md` §3.2 and §7.5, `event-receivers.md` §2.2 and
  §4, `process-managers.md` §1, `pipeline.md` §3, `command-handling.md`
  §3, `edition-meta-events.md` §4.1, `types.proto`'s `StreamClosed`
  comment and its field `purge_event` (2, additive), EndStream and
  EndStreamRequest in `transport/distributed/v1/meta.proto` (14.177),
  `admin.md` §1 and
  `identity-and-streams.md` §7 (the reach as a cause-linked chain), key 118 `ANGZARR_REASON_STREAM_PURGED` (`reasons.proto`, its
  en-US message, `reason-keys.md` §10.79) and the comment of key 111's
  "purged" check; `processed_state.feature` rewritten to the wipe
  (C-0771, C-0772, C-0773, C-0880, C-0881, C-0882, C-1087, C-1312,
  C-1316, C-1330, C-1331) and C-1340 to C-1348 added;
  `event_receiver.feature`'s replay row reworded.

> **Amended by 14.179 (the owner's rulings, 2026-12-18):** an Output carries a Cover; a purge request's `StreamClosed`, whose type belongs to no aggregate, goes to the aggregate its Cover names, the component's, at the Cover's root, the coordinator stamping the trigger's edition.

> **Amended by 14.181 (the owner's rulings, 2026-12-20):** the wipe takes each reactor's kept state for the purged stream too, with its position on it (`bus-interface.md` §7).

> **Amended by 14.182 (the owner's ruling, 2026-12-20):** the query of what a purge reached is no longer OPEN: it is the admin application's `PurgeAdminService.GetPurgeReach` (`purge_admin.proto`), its request the purged stream's Cover, its answer the chain as found (`admin.md` §6), not on `EventQueryService`; the per-store call it makes, a stream not purged and its failure keys stay OPEN.

> **Amended by 14.184 (the owner's ruling, 2026-12-22):** a reactor may send the purge meta-event to its trigger's own stream too; a policy and a process manager send it to another stream, as above (`bus-interface.md` §7.1).

> **Amended by 14.185 (the owner's ruling, 2026-12-22):** the wipe deletes no outbox entry: it waits until each one the stream's events below the purge event caused is settled or dead-lettered at its retry limit (`bus-interface.md` §7).

> **Amended by 14.191 (the owner's rulings, 2026-12-22):** a purge is one write, unconditional: there is no step between the purge event and the erasure. The StreamClosed at sequence 0 IS handed, as the purge event at the EventRef it records. `ANGZARR_REASON_PURGE_NOT_ENABLED` is FAILED_PRECONDITION.

**14.176 The owner's ruling, 2026-12-18: a handler is halted exactly
while its parked streams call for it; a halt keeps no memory.** Amends
14.165 (the halt bit is the runtime's memory; a restart lifting a
park-bound halt early) and 14.168 (a restart re-derives a halt from the
park marks). The owner, on the rule that kept a handler halted from its
halt until no stream was parked: that hysteresis "is not a good thing".

- **The rule.** A handler is halted if and only if its park marks, read
  from its position store, call for it: under PARK while more of its
  streams are parked than its park bound; under HALT while any is; under
  SKIP never. A release that brings the parked streams back to the bound
  lets the handler run again at once, the streams still parked each held
  by its mark. One rule, running and at a restart: a restart finds the
  handler halted exactly when the running runtime would have it halted,
  and re-derives nothing.
- **No memory.** The runtime keeps no halted set. Its delivery, its
  readiness (HALTED) and the gauge `angzarr.handler_halted` each read the
  halt from the marks: the delivery before each step, the readiness when
  asked, the gauge at each park, release and start. A failure whose park
  leaves its handler halted, read after the park's write, raises the
  halt's alert; a release landing before that read may leave the handler
  within its bound, and then it is not halted and nothing is alerted. So
  the count need not be read in the park's write.
- **The lift's catch-up.** An event of a stream not parked that arrives
  while its handler is halted is dropped, as a parked stream's is, and
  read again from the store. A release that lifts a halt (the parked
  streams one past the halt before it, within it after) catches the
  handler up on every stream it is behind on (14.166's catch-up), and
  any other release on its released stream alone. A start catches up
  each handler with a stream parked and no halt, for a crash between a
  release and its catch-up.
- Not hysteresis, because it kept a state the store did not: a restart
  lost it, so a running runtime and a restarted one disagreed on the
  same marks (C-1207 recorded the disagreement), and keeping it beside
  concurrent parks and releases took an atomic count in the park's write.
  A handler back within its bound is in the state its bound allows. Not
  a durable halt mark, for 14.165's reason: the marks already record it.
- Cost: a handler hovering at its bound halts and runs again as streams
  are parked and released, alerting at each halt; an operator clearing
  letters after a bad deploy sees the handler run again once the parked
  streams are back to the bound, not once the last is cleared; each
  delivery step of a handler under PARK or HALT reads its parked streams
  (it already did).
- Aligns with: Axon Framework's sequenced dead-letter queue, which
  decides whether a sequence is held by asking the queue, never from a
  flag kept beside it (14.165), now for the whole handler as for a
  stream; and a Kubernetes readiness condition, recomputed from the
  current probe outcome rather than latched (knowledge, not re-verified).
- Consequences: no wire change; `types.proto`'s HALTED comment.
  `bus-interface.md` §2.3 and §6 (the halt, the park bound, operational
  state), `event-receivers.md` §5, `dead-letters.md` §1, `dlq-admin.md`
  §4, `projectors.md` §6, `policies.md` §4, `process-managers.md`,
  `diagnostics.md`, `health.md` §7, the site's error-recovery page and its
  DLQ glossary entry. 14.165 and 14.168
  marked amended. Scenarios C-1162 (the release that brings the parked
  streams within the bound runs the handler again; a failed replay keeps
  it halted) and C-1207 (a restart keeps the halt the running runtime
  has, its Given now the release that ran it again) rewritten, their ids
  kept, and C-1206's comment; the `handler_failure.feature` and
  `handler_suspension.feature` descriptions and the features README
  follow. None added or retired.

> **Amended by 14.197 (the owner's rulings, 2026-12-22 and 2026-12-23):** there is no SKIP; the settings are PARK and HALT.

> **Amended by 14.199 (the owner's ruling, 2026-12-23):** the lift's catch-up goes by the waiting marks. A stream not parked that gets an event while its handler is halted, or has work owed when it halts, is given the mark, once; the release that ends the halt goes on with the marked streams and looks at no other, and a start reads the marks alone. The halt itself is as above, read from the park marks: the waiting mark never calls for one.

**14.177 Ending one stream; main is an edition.** The owner's rulings,
2026-12-18. Main is an edition: the unnamed one, Cover.edition unset.
Amends 14.129 (an EditionEnded appended only by EndEdition, to a named
edition's forks) and 14.107's "main can be neither forked into nor
ended" (main still cannot be forked into, nor ended as a whole).

- **Ending one stream.** Any one stream may be ENDED in its edition,
  main included: the existing `EditionEnded` meta-event is appended to
  that one stream at its next sequence, every event kept. Every later
  input to it is refused FAILED_PRECONDITION
  `ANGZARR_REASON_EDITION_ENDED`, the existing key, before business
  code; every event handler of it is handed the `EditionEnded` (it is on
  the meta-event list, 14.174). Nothing is removed, so it works in the
  default build, which has no purge. EndEdition, ending every forked
  stream of a named edition, is unchanged, and its INVALID_ARGUMENT for
  an unnamed edition applies to it alone. Ending one stream of a named
  edition leaves its other streams open.
- **Who may end a stream: both.** (a) An operator, by an admin request
  naming one stream (aggregate, root, edition, main allowed), beside
  EndEdition in EditionAdminService; a stream already ended is answered
  OK and nothing is written. (b) The aggregate itself, by deciding the
  terminal meta-event (below).
- **Terminal meta-events** (the owner's ruling, 2026-12-18). The
  meta-event list (14.174; `event-receivers.md` §2.2) marks some
  meta-events TERMINAL: `EditionEnded`, and `StreamClosed` for purge. A
  terminal meta-event closes the write that appends it; what follows the
  write is each one's own: after an `EditionEnded` every input is
  refused, and a `StreamClosed`, once propagated, wipes its stream and
  spends its root, every input then refused (14.174). Business code
  ends its own stream by DECIDING `EditionEnded` as the last event of its
  answer: no field, no type option, and the same event whether EndEdition,
  an operator's end or an aggregate wrote it. The answer's events and the
  end land in one write. The coordinator refuses as malformed an answer
  with an event after a terminal meta-event, which is also an answer whose
  terminal meta-event is not last: INTERNAL
  `ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST` (key 117, args component,
  input_type, event_type; `reason-keys.md` §10.78), the component's
  fatal-bug path, nothing recorded. Not `ANGZARR_REASON_UNDECLARED_EVENT`,
  because an answer of declared events may still be malformed by its
  order; no existing key names a malformed answer's order. Not a flag on
  Accepted, because the ruling makes the end an event business code
  decides, read where every other decided event is.
- **A process manager may end its own root** the same way: under 14.168
  it is an aggregate. A consequence: every later trigger of
  that correlation is refused `ANGZARR_REASON_EDITION_ENDED` before
  business code and, the root never reopening, dead-lettered at once as
  rejected_events, the PM's failure setting (on_handler_failure) applying,
  PARK by default parking the trigger's source stream
  (`process-managers.md` §3).
- **The admin shape, accepted** (the owner's ruling, 2026-12-18):
  `EditionAdminService.EndStream(EndStreamRequest { Cover stream = 1 })
  returns (EventRef)`, the EditionEnded's (the existing one when already
  ended), `POST /v1/admin/streams:end`, permission `end-stream`, its
  refusals INVALID_ARGUMENT, FAILED_PRECONDITION
  (`ANGZARR_REASON_EDITION_NOT_FORKED`; a purged root
  `ANGZARR_REASON_STREAM_PURGED`), PERMISSION_DENIED and UNAVAILABLE
  (`edition-meta-events.md` §5; `transport/distributed/v1/meta.proto`;
  `admin.md` §1). Ruled too (the owner's ruling, 2026-12-18), how
  business code builds the terminal meta-event: the answer's last `Any` packs the empty
  `io.angzarr.v1.EditionEnded`, each client library offers it
  ready-made, and the generated answer builder of an aggregate and of a
  process manager offers `end_stream()`, appending it last and taking no
  event after it. With it: an `EditionEnded` is listed in no emits and is
  exempt from `ANGZARR_REASON_UNDECLARED_EVENT`; a `StreamClosed` in an
  aggregate's answer is refused that key, a purge alone writing it. Ruled with the
  terminal meta-events: the coordinator reads an answer's `EditionEnded` by its fully-qualified name, the
  answer's events being `Any`s with no arm, and writes it in the
  meta_event arm (14.106).
- **`StreamClosed` stays purge-only**, meaning "events deleted"; no new
  reason value. Why: a reader must know its data was
  erased, as distinct from ended.
- **Three operations, kept apart.** Ending keeps every event and refuses
  what follows; a purge deletes the events and leaves its tombstone
  (14.68, 14.174); crypto-shredding is specified apart.
- Cost: every runtime writes an answer's EditionEnded, checks that a
  terminal meta-event is its answer's last, and serves the admin end; a
  main stream's handlers now meet an EditionEnded; a late event to a
  process manager's ended root is a letter.
- Aligns with: Axon Framework's `AggregateLifecycle.markDeleted()`, the
  aggregate's own decision, its events kept and later commands refused,
  as the aggregate's ending here.
- Consequences in the spec: `edition-meta-events.md` §3, §4.1 (new), §5
  and §7; `types.proto`'s `EditionEnded` comment; `reasons.proto` key 45's
  comment and its en-US message; key 117
  `ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST` in `reasons.proto`, its en-US
  message and `reason-keys.md` §10.78; `reason-keys.md` §10.29;
  `command_handler.proto`'s Accepted.events comment;
  `process-managers.md` §2 and §3, and `event-receivers.md` §2.2 (the
  terminal mark; 14.174 Q-I). Scenarios C-1333 to C-1336 and C-1338 (an
  event after the EditionEnded refused) and C-1339 (a process manager
  ends its root; a late event dead-lettered) in `edition_forks.feature`,
  and C-1337 (a process manager's roots handed an EditionEnded, 14.174
  Q-I); none rewritten or retired.

> **Amended by 14.191 (the owner's rulings, 2026-12-22):** a process manager's root that has itself ended is logged and skipped when told of an EditionEnded, as of a purge.

**14.179 An output names its stream by a Cover; the coordinator stamps
it.** The owner's rulings, 2026-12-18: Covers are the addressing scheme,
a single stream always named by a Cover; and "coordinators have the final
say on routing, control, storage on everything within angzarr (not
projectors or reactors), etc. The business code is to [stay] as small and
focused as it can." Amends 14.78 (a response has no field the coordinator
stamps), 14.118 (an Output a root, a payload and its cause), 14.150
(`Output.root` on the wire), 14.173 (`IngestedFact.root`) and 14.174 (the
purge carrier addressed to "the output's destination stream"). 14.24 (a
policy's one output aggregate) is left as it is, open with the owner.

- **An output carries a Cover.** `Output.root` (field 1) is replaced by
  `Output.cover`, an `io.angzarr.v1.Cover` (field 5); 1 and `root` are
  reserved. `IngestedFact` alike: `cover` (5), 1 and `root` reserved.
  Business code's part of it is the root, required as before.
- **Every coordinator stamps the Cover** (a policy's, a process
  manager's, a reactor's, an ingester's). It always stamps the edition:
  the trigger's, for an ingester main. It stamps the aggregate the payload
  type's declaration names whenever the type has one, REPLACING whatever
  the component set. Only for a meta-event payload, whose type belongs to
  no aggregate (the purge request, a `StreamClosed` in the command arm,
  `bus-interface.md` §7.1), is the component's Cover aggregate used. The
  root is always the component's. Replaced, not refused: the ruling.
- **The routing consequences.** An output no longer "goes to the
  aggregate its type's declaration names": the coordinator stamps that
  aggregate. `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT` (key 18, its args
  unchanged) is the output's Cover lacking a root: the Cover or its root
  unset, or a root not 16 bytes. `ANGZARR_REASON_UNDECLARED_OUTPUT` loses
  its "a React output of an aggregate other than its destination" clause,
  since the coordinator stamps the aggregate; it is an output its sends do
  not list, as before. A policy's React still sends only its destination's
  types (`component-options.md` §10, decision 14.24, unchanged).
- **Who decides what: `authority.md`** (the owner's words above). A new
  normative page, `docs/design/authority.md`, states for each concern
  (routing and addressing, identity, storage, delivery with retries and
  dead letters, concurrency, meta-events, editions, purge and ending) who
  decides it, each line citing the section that holds the rule; it adds
  no rule. Business code decides only what is business: an aggregate's
  accept or refuse and its events, a handler's outputs with their roots
  and payloads; a projector and a reactor own their outside effects,
  their positions, delivery and dead letters staying the coordinator's.
  Not a section of `handler-contract.md`, because that page is the
  boundary's messages, and the concerns here reach storage, delivery,
  editions and purge.
- Cost: every runtime and client library moves from `Output.root` to
  `Output.cover`, and from `IngestedFact.root` to `IngestedFact.cover`;
  a wire break of the component layer, pre-release.
- Aligns with: Axon Framework's command routing, where the framework
  routes a command to its aggregate by the command's type and the
  command names only the target's identifier
  (`@TargetAggregateIdentifier`), as here the type names the aggregate and
  business code the root.
- Consequences in the spec: `policy.proto` (`Output.cover` 5, 1 and
  `root` reserved), `ingester.proto` (`IngestedFact.cover` 5, 1 and `root`
  reserved), `command_handler.proto`'s `Accepted.outputs` comment, key
  18's comment in `reasons.proto` and its en-US message;
  `policies.md` §2, §3, §4 and §6, `reactors.md` §1 and §4,
  `process-managers.md` §2, `ingesters.md` §1 and §2,
  `component-descriptors.md` §3, `component-options.md` §15,
  `handler-contract.md` §2, `pipeline.md` §3, `reason-keys.md` §10.2,
  `bus-interface.md` §7.1 (the purge carrier addressed by its Cover's
  aggregate); the site's policy pages. Scenarios C-1364
  (`policy_addressing.feature`: a Cover's aggregate and edition replaced)
  and C-1365 (`processed_state.feature`: a process manager's purge
  request to its Cover's aggregate); `policy_addressing.feature`'s
  description reworded; none rewritten or retired. `authority.md` (new),
  linked from the README, `handler-contract.md` §2 and `policies.md` §2.

> **Amended by 14.187 (the owner's choice, 2026-12-22):** the Cover's aggregate is used wherever the payload type has no declaration in the sender's process, not for a meta-event alone.

**14.180 A policy declares no destination; suspension and republishing
name one stream by its Cover; the root field checks the payload.** The
owner's rulings, 2026-12-18, folded after 14.179. Drops 14.24 as a rule;
amends 14.140 (React narrowed to the destination's sends), 14.150 (the
root field's role) and 14.157 (the output-aggregate checks).

- **14.24 is dropped as a rule.** A policy no longer declares one output
  aggregate, and nothing enforces one: `PolicyDecl.output_aggregate` (1)
  and `PolicyDescriptor.output_aggregate` (2) are removed, their numbers
  and names reserved. Each output's aggregate is its type's, stamped by
  the coordinator (14.179). Its checks go: the generator's refusal of a
  policy declaring none and a coordinator's readiness refusal of a
  descriptor with none (`ANGZARR_REASON_POLICY_NO_OUTPUT_AGGREGATE`, key
  21), `angzarr lint app`'s and a host's check that some component has it
  (`ANGZARR_REASON_OUTPUT_AGGREGATE_ABSENT`, key 75), the generator's
  narrowing of a sends entry and of React's return to it, and the ANZ101
  warning. Keys 21 and 75 are raised by nothing and stay numbered until
  the pre-1.0 renumber removes them (14.130), as
  `ANGZARR_REASON_MISSING_STATE_TYPE` does. Kept as written GUIDANCE in
  `policies.md` and `authority.md`, not enforced: "a policy should be
  single-target, with one policy per target type."
  - Why: the coordinator stamps every output's aggregate from its type
    (14.179), so a declared destination routes nothing; it only
    restricted what a policy may send.
  - Cost: nothing holds a policy to one destination; a policy fanning
    out is caught by review, not by a tool. Every client library, the
    generator and every runtime drop the field and its checks.
  - Consequences: `options.proto`, `types.proto`, the examples'
    `policies.proto` and the handler-contract fixture's `counter.proto`;
    keys 21 and 75 (`reasons.proto` comments, `reason-keys.md` §10.5,
    §10.58, §13 and §13.12); `policies.md` (its head, §2, §6),
    `component-options.md` §1, §3, §5, §10 and §14,
    `component-descriptors.md` §3 and §4, `component-registration.md` §6,
    `distributed-transport.md`, `bus-interface.md` §1 and §11,
    `reactors.md` §4, `authority.md` §2; the site's policy pages.
    Scenarios C-0515 and C-0582 retired (never reused); C-1078 reworded
    (React and the refusal callback each answer any sends entry); C-1033,
    C-0583, C-0736, C-0687's examples and the Givens of
    `component_options.feature` reworded to declare no output aggregate.
- **Suspension is per Cover, one edition.** `SuspendStreamRequest` takes
  a Cover (`stream`, 4; `aggregate` 2 and `root` 3 reserved) and suspends
  exactly that stream in its edition, unset main, where it suspended a
  root in every edition. As far as the single-stream form needs:
  `ResumeSuspensionRequest` and core's `Suspension` name a suspended
  stream by a Cover (`stream`, 4; `root` 3 reserved), `aggregate` (2)
  kept for the aggregate-wide one; `ANGZARR_REASON_SUSPENSION_NOT_FOUND`
  (key 101) takes `stream` in place of `root` (args component, aggregate,
  stream; `scripts/check_reason_keys.py`'s pin moved with it). The
  aggregate-wide suspend stays a filter: `SuspendAggregateRequest`
  unchanged. Consequences: `suspension_admin.proto`, `types.proto`
  (`Suspension`, the `suspended_streams` comment), key 101's comment and
  en-US message, `bus-interface.md` §2.3 and §6.1, `admin.md` §4,
  `reason-keys.md` §10.62 and §10.69, `handler_suspension.feature`'s
  description.
- **Republish names its scope by a oneof.** `RepublishRequest.scope` is
  a Cover (`stream`, 6) for one stream, or an `AggregateFilter`
  (`filter`, 7: aggregate and edition) for every stream of an aggregate
  in one edition; `aggregate` 1, `root` 2 and `edition` 3 reserved. The
  path loses its `{aggregate}`: `POST /v1/admin/streams:republish`, as
  EndStream's `streams:end`. The filter's member is `filter`, not
  `aggregate`, because a reserved name cannot be reused. Consequences:
  `stream_admin.proto`, `admin.md` §5, `reason-keys.md` §10.70.
- **The (root) field option is kept** (14.150), its role restated: it
  fills the Cover's root in generated code, and lets the coordinator
  check that a payload agrees with the stamped Cover
  (`ANGZARR_REASON_NOT_ITS_STREAM`, unchanged). Consequences:
  `options.proto`'s `root` comment, key 48's comment,
  `component-options.md` §15, `pipeline.md` §2, `reason-keys.md` §10.32.
- No scenario added or changed for these three.

**14.181 A reactor's kept state: declared, handed and returned with each
call, stored as a snapshot beside its position.** The owner's rulings,
2026-12-20, and for its storage 2026-12-22, as relayed, not quoted, but
for the lines quoted below.
Amends 14.173 (a reactor's in-memory state "never snapshotted"), 14.170
(a third kind declares its state), 14.166 and 14.168 (the snapshot one
mechanism for an aggregate's and a process manager's stream: its message
and code now serve a reactor's state too) and 14.174 (what a purge's wipe
takes).
- **The declaration.** `ReactorDecl` gains `string state = 4`, the
  fully-qualified name of its state message, as `AggregateDecl.state` and
  `ProcessManagerDecl.state` (14.170); `ReactorDescriptor` gains
  `StateDescriptor state = 5`. Unset, the reactor keeps no state of
  angzarr's. Its anchor stays a marker message.
- **State in, state out.** Every call hands the reactor its current state
  with the trigger: `ReactorTrigger.state` (3) and `ReactorRefusal.state`
  (3), each an `io.angzarr.v1.Snapshot`; the verdict sees it, since
  `VerdictRequest` carries the trigger or refusal whole, so a
  redelivery's SKIP or DELIVER can be judged from recorded state. React
  and ReactToRefusal answer a new message, `ReactorResponse` (`outputs`
  1, `state` 2, an `Any`), filled by the client library on every answer
  as an aggregate's state is. There is no fold step and no event stream
  of its own. Not a field on the policy's `ReactResponse`, because a
  policy keeps no state and would carry a field it must never set.
- **Durability.** The coordinator writes the returned state in the SAME
  write as the reactor's position and its outbox entries (the step's one
  write, `event-receivers.md` §2, step 7), so the three never disagree
  after a crash: a redelivered trigger is handed the state as it stood
  before it. A ReactToRefusal's state is written in the write that
  records its outputs and clears the refused command's entry.
- **Scope: one state per source stream**, keyed by the reactor's name
  and the trigger's Cover, beside its position for that stream; a
  refusal's, by its trigger's (`RefusedCommand.trigger`) Cover.
  Concurrency across streams is unchanged.
- **Stored apart, by the same code** (the owner's ruling, 2026-12-22). The
  owner: "separate state table/database. we reuse *code*, not the
  aggregate table structure, but the persist/ser/deser code". The state is
  a `Snapshot` message on the wire and in storage (`sequence` the last
  event of the source stream the reactor handled, `state`,
  `program_version` the answer's), one per (reactor, source stream), kept
  apart from the aggregates' and process managers' snapshots, so it never
  meets the source aggregate's snapshot of that stream or another
  reactor's state for it. It is held in the state cache as an aggregate's
  is.
  Because no fold rebuilds it and it must agree with the position, it is
  written on every answer, never by the storage policy, the newest kept.
- **The store contract is the commit, not the place** (the same ruling).
  The position, the outbox entries and the state commit atomically; where
  the state is kept and how that is achieved is each storage engine's
  (the owner: "possibly different locations or software-stored
  transactions in other engines"). SQLite keeps it in a table of its own
  in the database file that holds the reactor's position and outbox, not
  in an attached file, because a transaction across attached files is not
  crash-atomic in WAL mode.
- **Its rows carry the `wire` stamp** (the owner's ruling, 2026-12-22), as
  events' and snapshots' do (`wire-versioning.md` §3 and §4): the state is
  long-lived and cannot be rebuilt, so a later format change must be able
  to tell and convert old rows.
- **A purge takes it.** The wipe removes each reactor's state for the
  purged stream, with its position on it (`bus-interface.md` §7).
- **Private caches stay allowed**, rebuildable, never declared and never
  snapshotted, as 14.173 had them; rebuilding one runs no I/O.
- **No program-version check** (the owner's ruling, 2026-12-22). That check
  discards state computed under an old program version so that it is refolded, and
  nothing refolds this. `program_version` is still recorded. The state is
  upcast as stored; if its type then is not the declared one, or it does
  not decode, that is the reactor's failure under its failure setting, no
  effect run, never silently no state: INTERNAL
  `ANGZARR_REASON_REACTOR_STATE_UNREADABLE` (new, 121; the key is the
  writer's). Not
  `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, which moves the position past its
  payload under every setting, nor `ANGZARR_REASON_STATE_TYPE_MISMATCH`,
  which is an answer's. Cost: a reactor must read the state its older
  releases wrote, or ship an upcaster for it.
- **An answer with its state unset is a bug** (the owner's ruling,
  2026-12-22), of React or ReactToRefusal, from a reactor that declares
  one: INTERNAL `ANGZARR_REASON_REACTOR_STATE_UNSET` (new, 120). The whole
  answer is refused, nothing sent or stored, the state it was handed
  stands, and the trigger follows the failure setting. Clearing is
  returning an empty state message. The client library fills it in, so
  only a hand-written reactor meets this. A verdict returns no state: a
  SKIP leaves the kept one as it is. A state answered by a reactor that
  declares none is neither checked, written nor cached, as every
  component's is (14.170). Two keys, not one: the stored state's fault and
  the answer's have different remedies.
- **A refusal and a delivery on one stream never run at once** (the
  writer's, not a ruling): a refusal
  is handled in its trigger's stream's turn. Each reads and replaces the
  same state, so running both at once would lose one's change.
- **OPEN, crypto-shredding** (specified apart, not in this log): the state is
  derived from the source stream's events but stored apart from that
  stream's snapshots, so what a shred does to those does not of itself
  reach it; what a shred does to a reactor's kept state is the owner's.
- Cost: every client library, the generator and every runtime carry a
  reactor's state in and out, and answer `ReactorResponse` where they
  answered `ReactResponse` for a reactor (a wire break of the reactor
  service, pre-release); a reactor's coordinator reads and writes its
  state on every call; and every storage engine gains a place for it that
  commits with the position and the outbox.
- Aligns with: Restate's virtual objects, whose per-key state is
  committed atomically with the handler's journal, as the state here is
  with the position and outbox; and Kafka Streams' state stores, a
  processor's per-key state written with its offsets in one transaction
  under exactly-once (knowledge, not re-verified).
- Consequences in the spec: `options.proto` (`ReactorDecl.state` 4),
  `types.proto` (`ReactorDescriptor.state` 5, `Snapshot.sequence`'s
  comment), `reactor.proto` (`ReactorTrigger.state` 3,
  `ReactorRefusal.state` 3, `ReactorResponse`, React and ReactToRefusal
  returning it), all additive but the two return types; `reasons.proto`
  keys 120 and 121 with their en-US messages, `reason-keys.md` §10.81 and
  §10.82; `upcasting.md` §2 and §3.1; `reactors.md`
  (its status line, §1, §2, §6 rewritten as kept state and private
  caches), `snapshots.md` (status, §1, §5, §6 new), `component-options.md`
  (status, §1, §3), `component-descriptors.md` (status, §3),
  `event-receivers.md` (status, §2 step 7, §6.4), `pipeline.md` §4's
  cache, `bus-interface.md` §7's wipe, `authority.md` §1 and §4.
  Scenarios C-1410 to C-1415, C-1433, C-1434 and C-1438 to C-1441
  (`reactor_delivery.feature`) added, its
  description and the coordinator contract's README following; C-1295
  (rebuilding private state) unchanged; none rewritten or retired.

> **Amended by 14.190 (the owner's rulings, 2026-12-22):** "a verdict returns no state" is replaced: a SKIP may return one (`VerdictResponse.state`, 3), optional. A kept state is replaced only if it is still the version the step was handed, the refusal write included.

> **Amended by 14.191 (the owner's rulings, 2026-12-22):** a reactor is handed the purge event with no kept state, which the purge erased, and a state it returns for it is not kept.

> **Amended by 14.201 (the owner's ruling, 2026-12-23):** a reset and a purge delete the state's counter with the state; the rare overwrite by a writer that had loaded it before is accepted.

**14.182 What a purge reached is an RPC of the admin application.** The
owner's ruling, 2026-12-20, on the service 14.174 left OPEN for the query
"what did this purge reach?": it is an RPC on the admin application
(14.167: its own container in distributed mode, an internal API in
embedded mode), not on `EventQueryService`. Amends 14.174 (its service
and RPC OPEN) and 14.167 (the admin application serves its registry
alone, and forwards everything else).
- **The RPC.** `PurgeAdminService.GetPurgeReach`
  (`transport/distributed/v1/purge_admin.proto`), permission
  `read-purge-reach`, `POST /v1/admin/purges:reach`. The request names
  the purged stream by its Cover (`GetPurgeReachRequest.stream`); the
  answer, `PurgeReach`, is the chain as found: the purge event the
  tombstone records, each thing found (`PurgeReached`: its cause, the
  component whose store answered, and a stored event, a pending outbox
  entry by id or a kept dead letter by its store's id), in the order
  found, and the components whose stores did not answer (`unanswered`),
  where the walk stopped.
- **Served by the admin application, not forwarded.** Its answer runs
  through many components' stores, so no one component can answer it;
  the admin application walks the chain itself. In angzarr-embedded it
  is an operation of the internal admin API, walking the runtime's own
  stores. Its own service in the distributed transport's package, beside
  `AdminRegistryService`: not a method on that service, because that one
  is the components' registry.
- **OPEN, the per-store call.** The admin application keeps no store
  (14.167), and no admin service of a component answers by causation;
  which call it makes of each component's store is the owner's.
- **A stream not purged is an empty answer** (the owner's ruling,
  2026-12-22): it holds no tombstone, `purge_event` is unset and nothing
  is reached; no error, no key. Cost: a mistyped id looks the same.
- **OPEN, the failure keys.** A malformed request (no aggregate; a root
  unset or not 16 bytes) needs an INVALID_ARGUMENT key; none is taken on
  this branch, since core's live keys are numbered densely and the next
  numbers are held by other drafts. UNAUTHENTICATED and PERMISSION_DENIED
  are every human call's (`admin.md` §2.6).
- Cost: the admin application, otherwise a forwarder, now reads (through
  the OPEN per-store call) every store along a chain; an answer is as
  complete as the stores that answer.
- Aligns with: the GDPR's Art. 19 duty to tell each recipient of an
  erasure (https://gdpr-info.eu/art-19-gdpr/), answered here from the
  causation every store already holds, as 14.174 has it.
- Consequences in the spec: `purge_admin.proto` (new: `PurgeAdminService`,
  `GetPurgeReachRequest`, `PurgeReach`, `PurgeReached`), additive;
  `admin.md` (status, §1's table and its OPEN text closed, §2.1, §2.5,
  §6 new), `identity-and-streams.md` §7 and `bus-interface.md` §7.1
  (their links). No scenario added: C-1348 (`processed_state.feature`)
  already asks what a purge reached and is answered along the causes;
  how the query is served is not a business outcome. C-1445, a stream not
  purged, beside it.

> **Amended by 14.191 (the owner's rulings, 2026-12-22):** GetPurgeReach may be asked before the purge, and then answers what the stream's events caused that is undelivered.

> **Amended by 14.200 (the owner's ruling, 2026-12-23):** a malformed request is INVALID_ARGUMENT `ANGZARR_REASON_PURGE_REACH_REQUEST_INVALID` (124), with the arg `field`.

**14.183 A snapshot commits in the step's one write.** The owner's
ruling, 2026-12-22, as relayed, not quoted. Amends 14.40 (its Writing,
which left the write open) and 14.166 (when the state cache is updated).
14.168 already has it for a process manager and 14.181 for a reactor's
kept state; the rule is now every kind's.
- **One write.** When a snapshot is due it commits in the same write as
  the step's events: an aggregate's with its events, a process manager's
  with its events, outputs and position, a reactor's kept state with its
  position and outbox entries. There is no separate snapshot write.
- **When one is due is unchanged.** The storage policy decides it for an
  aggregate and a process manager; a reactor's kept state is written on
  every answer (14.181).
- **A snapshot that cannot be written fails the step**, which lands
  nothing: no event, no output, no position. It is answered and retried
  as any write the store refuses (`health.md` §5).
- **The state cache follows the commit.** A runtime updates its cached
  state only after the step's write has committed, so a cache never holds
  a state whose write failed.
- **An aggregate's or a process manager's snapshot stays an
  optimisation**, rebuildable from its events: deleting one, or not
  offering one, loses nothing. Only a reactor's kept state is the one copy
  of itself.
- Why: one commit per command, not two; a slower writer can no longer
  replace a newer snapshot with an older one, since its write loses the
  race at the append and its snapshot with it; and a reactor's state
  cannot be rebuilt from anything, so it can never be left behind.
- Not a second write whose failure is logged and ignored, because it
  costs a commit of its own and can land out of order.
- Cost, accepted: a step whose events could be stored fails when its
  snapshot cannot be, though the snapshot is only an optimisation.
- Aligns with: Marten's inline projections, an aggregate's stored state
  updated in the transaction that appends its events; diverges from Axon
  Framework, which snapshots apart from the append (knowledge, not
  re-verified).
- Consequences in the spec: `snapshots.md` (status, §2), `pipeline.md`
  (status, §2 step 5, §4's cache), `handler-contract.md` (status, §7),
  `authority.md` §4, the state guide's §7
  (`docs/guide/state-and-conflicts.md`) and `FUTURE.md`'s snapshot line;
  `event-receivers.md` §2 and `process-managers.md` §2 already say it. No
  wire change. Scenario C-1435 (`program_version.feature`) added; none
  rewritten or retired.

> **Corrected (2026-12-22, a repair of the text, not a ruling):** the cost is not always one failed step. A snapshot refused for its size fails every later step of the stream that has one due, until the storage policy or the state changes; a reactor's kept state, written on every answer, has no policy to leave it out (`snapshots.md` §2 and §6).

> **Amended by 14.189 (the owner's choice, 2026-12-22):** a write refused for its size is the component's bug, fatal, not a store failure to retry.

**14.184 A reactor may answer its trigger's own stream.** The owner's
rulings, 2026-12-22, as relayed, not quoted. Amends 14.71 (a policy never
addresses its trigger's own stream), which 14.173 applied to reactors by
checking their outputs as a policy's, and 14.174 (a reactor's purge
meta-event sent to another stream).
- **The rule.** A reactor may send commands and facts to the stream that
  triggered it. It covers every output a reactor makes: React's,
  ReactToRefusal's and a SKIP verdict's. Policies keep 14.71 unchanged,
  with `ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER` and C-0784.
- Why: a reactor exists to do something outside and report back, and the
  stream that asked is the usual one to report to (a run's stop
  requested, then its exit). A policy is a translator, and answering its
  own trigger's stream would let it decide for that aggregate.
- Not dropped for policies too, because of that side door (14.71). Not
  facts only, because a fact loops as a command does.
- Cost, accepted knowingly: nothing refuses a reactor's self-loop at run
  time. 14.126 has no depth limit: the generator warns on a cycle of sends
  and subscriptions, and the causation depth metric shows a runaway. A
  reactor should not subscribe to the types it reports to the same
  stream; that is guidance, and nothing checks it.
- **The purge meta-event included.** A reactor may purge its trigger's
  own stream, with no check of its own. Why: one rule for a reactor's
  outputs; a stream that asks to be erased is purged once the reactor has
  cleaned up outside; and it can already purge every other stream. A
  policy and a process manager stay as 14.174 has them. Cost, accepted: a
  faulty reactor can destroy the stream that woke it, with its own state
  and position there.
- Consequences in the spec: `reactors.md` (status, §4),
  `bus-interface.md` §7.1, `event-receivers.md` (status, §6.4), `authority.md` (status, §2),
  `reason-keys.md` (status, §10.13). No wire change, no key added or retired.
  Scenarios C-1436 (`reactor_delivery.feature`) and C-1437
  (`processed_state.feature`) added; none rewritten or retired.

> **Corrected (2026-12-22, a repair of the text, not a ruling):** under a driven hub (14.171) the call that starts a self-loop does not return while it runs, since it drives the hub until it is quiet. `bus-interface.md` no longer names a chain too deep, since 14.126 measures depth and limits it nowhere.

> **Amended by 14.191 (the owner's rulings, 2026-12-22):** what a reactor had not yet sent goes with the stream it purges, and it is handed the purge event with no kept state. A process manager may purge its trigger's stream too.

**14.185 A purge waits for the outputs its stream's events caused.** The
owner's rulings, 2026-12-22, as relayed, not quoted. Amends 14.174 (the
wipe took the outbox entries the stream's events caused) and 14.89 (a
refusal reaches its sender's one callback).
- **The rule.** The wipe waits not only for the handlers' steps but for
  every outbox entry an event of the stream caused, until it is sent and
  settled or dead-lettered at its retry limit. It deletes none.
- Why: nothing a handler decided to send vanishes, a reactor's own report
  that it cleaned up included.
- Cost, accepted: an unreachable destination delays the erasure up to the
  retry limit: 24 hours by default for a fact (14.149), the retry cap for
  a command (in angzarr-embedded `OnRetryable.max_retries`, 3 by default),
  unbounded only where a host removes the cap.
- **Dead letters about the purged stream's own events are deleted** by the
  wipe: `rejected_events`, `rejected_refusal`, and the `undecodable` of an
  entry they caused. Why: they hold the data the purge erases, and the
  handler was set to move on. Not holding the wipe, because one ignored
  letter would block an erasure for good; not keeping them, because the
  erased events would live on. Cost: an operator who had not looked loses
  the record of that failure.
- **A kept `rejected_command` replayed after the wipe and refused**: the
  refusal is recorded as the replay's outcome (FAILED, the refusal its
  why), and the refusal callback of the policy, process manager or reactor
  that sent it is not called. Why: its trigger is erased, and the source
  stream takes nothing more. Not calling it with the StreamClosed, because
  every callback would have to cope with a missing trigger; not forbidding
  the replay, because the destination may still need the command. Cost: a
  handler that would have compensated another stream is not asked.
- **Met with the rest of `bus-interface.md` §7.** The entries the purge
  event itself caused are its propagation, relayed as any and not waited
  for (14.174). A given-up output's letter concerns its destination's
  stream (`dead-letters.md` §1), so the wipe leaves it. PARK and HALT hold
  events back, not the relay; a suspension holds both (14.163), so the wipe
  waits for its resume. A halted handler holds the wipe until its halt is
  cleared, as it must confirm the purge event, and a refusal it is owed
  waits likewise.
  A purge a reactor asked of its trigger's own stream (14.184) is settled
  by the purge event's write, not by the wipe.
- **OPEN, to settle when the distributed runtime resumes:** how the wipe
  learns that entries in the handlers' own stores are settled
  (`bus-interface.md` §7 holds the options).
- Consequences in the spec: `bus-interface.md` §7 and §12 item 9,
  `policies.md` §4 to §6, `process-managers.md` §5, `reactors.md` §4 and
  §5, `dlq-admin.md` §4, `event-receivers.md` §2.2, `types.proto`'s StreamClosed comment.
  No wire change, no key. Scenarios C-1442 to C-1444
  (`processed_state.feature`) added; C-1330 rewritten: the refusal it
  records comes before the wipe, which now waits for it.

> **Corrected (2026-12-22, a repair of the text, not a ruling):** the cost above is bounded by the retry limit only where sends are retried. A driven hub (14.171) retries nothing in a call, so an entry it could not send waits for the runtime's next start, and the wipe with it (`bus-interface.md` §7).

> **Replaced by 14.191 (the owner's rulings, 2026-12-22):** a purge waits for nothing, and what its stream's events caused and is not yet sent is erased in its one write.

**14.186 One code feeds events into every component, with a start time,
local or remote.** The owner's rulings, 2026-12-22. Amends 14.65 (key 16
refused every handler of a remote source), 14.168 and the ruling in
`bus-interface.md` §16.10 that kept `EventStreamService.Subscribe` outside
the bus.
- **A start time is the coordinator's.** "start time needs to be part of
  coordinator code -- one code system for feeding events into components".
  A host may give a coordinator one fixed, saved instant; events recorded
  before it are not handed. Unset, nothing changes. It applies to a stream
  the receiver has no position on (the writer's reading: a position is
  already the answer to where the receiver is).
  - Why: a handler that filtered for itself would be a second feed.
  - Cost, accepted: angzarr cannot tell a saved instant from "now" given
    at each launch, which drops events; the text warns. The diagnostic of
    behind streams reads no event, so it lists a stream older than the
    start time.
- **One feed path, local or remote** (chosen). A hub may be fed by another
  coordinator's `Subscribe`, and reads that coordinator only to fill gaps.
  - Not a separate path for remote handlers, because each delivery
    guarantee would be built and proved twice.
- **Who owns a remote handler.** "runner owns it, it gets events from bus
  like any other component. it injects facts back to daemon/aggregates".
  Its hub, positions, undelivered outputs and letters are in the runner's
  process and store.
- **Defaults, announced 2026-12-22, awaiting the owner:** a process
  manager stays refused on a remote source; a new remote handler is
  handed the whole history, from the start time where one is set.
- Aligns with: EventStoreDB's catch-up subscriptions, which start from a
  given point and keep their own checkpoint; Kafka's `offsetsForTimes`,
  where a consumer with no committed offset begins at a timestamp.
- Consequences in the spec: `event-receivers.md` §1, §1.1 (new) and §2,
  `bus-interface.md` §9, §10, §16.4, §16.7, §16.10, §16.11 and the
  Backlog, `cross-process-delivery.md` §4 and §5, `readiness-admin.md` §5
  and §6, `reason-keys.md` §9.5 and key 16's comment. No wire change, no
  key. Scenarios C-1449 to C-1452 (`catch_up.feature`) added; none
  rewritten or retired.

> **Amended by 14.198 (the owner's rulings, 2026-12-22 and 2026-12-23):** a handler in another process is attached to the one bus, over gRPC or a broker, and has no path of its own.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** a hub fed by another coordinator's `Subscribe` names no position on connecting and is told nothing it missed; it reads a stream when that stream's event arrives.

**14.187 An output of a type its sender does not know goes where its Cover
says.** The owner's choice, 2026-12-22. Amends 14.179.
- **The rule.** Where the payload type has no declaration in the sender's
  process, the aggregate the output's Cover names is used, as already for
  a meta-event; the receiving coordinator accepts or refuses. Where the
  type is declared, its declaration's aggregate still replaces the
  Cover's.
- Why: a sender in one process may send to an aggregate another process
  holds, whose declarations it does not have, and the aggregate that owns
  the type is the one that can judge it.
- Not refused at the sender, because that would need every process to hold
  every other's declarations.
- Cost: a wrong aggregate on such an output is found at the destination,
  not before it is sent.
- Consequences in the spec: `policies.md` §2, §4 and §6, `process-managers.md`
  §2, `reactors.md` §4, `authority.md` §2, `component-descriptors.md` §3,
  `component-options.md`, `distributed-transport.md`, `reason-keys.md`
  §10.7, `Output.cover`'s comment (`policy.proto`). No wire change, no key.
  Scenario C-1453 (`policy_addressing.feature`) added; none rewritten or
  retired.

**14.188 HandleSync goes through the one feed.** The owner's choice,
2026-12-22. Amends 14.172.
- **The rule.** A named projector is handed the stream from its own
  position, caught up first; a parked or halted one fails the call
  (`ANGZARR_REASON_SYNC_PROJECTION_FAILED`), the command standing.
- Why: a book handed beside the feed runs ahead of what the projector
  still owes, out of order, and again when the feed reaches it.
- The writer's two consequences: a suspended stream fails the call as a
  parked one does, since nothing of it may be handed; and a projector
  already past the call's events is handed nothing, its `Projection`
  answered with its position and `projection` unset.
- Cost: a caller naming a projector far behind waits for its catch-up.
- Consequences in the spec: `command-handling.md` §10, `projectors.md` §5
  to §7, `bus-interface.md` §8, `distributed-transport.md` §3,
  `reason-keys.md` §10.18, comments of `ProjectorCoordinatorService.HandleSync`
  and `Projection.projection`. No wire change, no key. Scenarios C-1457 to
  C-1459 (`sync_modes.feature`) added; none rewritten or retired.

> **Amended by 14.205 (the owner's rulings, 2026-12-23):** the call goes before the projector's waiting streams.

**14.189 A write refused for its size is the component's bug.** The
owner's choice, 2026-12-22. Amends 14.183.
- **The rule.** Not retried; the component's failure setting applies.
- Why: the same bytes are refused every time, and the store is well.
- Not the unwritable class (`health.md` §5), because that is retried and
  drains the runtime for one component's answer.
- **OPEN:** the store port's variant for it, and a reason key of its own;
  until then the letter's reason is `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`
  with the store's code as its cause.
- Consequences in the spec: `health.md` §5, `snapshots.md` §2 and §6,
  `event-receivers.md` §3. No wire change, no key. Scenario C-1456
  (`handler_failure.feature`) added; none rewritten or retired.

> **Amended by 14.200 (the owner's ruling, 2026-12-23):** the key is `ANGZARR_REASON_WRITE_TOO_LARGE` (123); its OPEN item is closed.

**14.190 A reactor's state: a SKIP may return it, it is checked before it
is replaced, and one live copy is the host's to ensure.** The owner's
rulings, 2026-12-22. Amends 14.168, 14.173 and 14.181.
- **SKIP may return state** (chosen): one optional field beside the
  outputs; absent, the state stays. "document why. reactors deal with
  nondeterministic external systems. sometimes skip/no execution may pick
  up on erroneous or external changes".
  - Optional where React's is required, because most SKIPs learn nothing,
    and a missing state must not be read as an empty one.
  - The writer's consequences: when a book's SKIPs are followed by
    DELIVERs, React is handed the state the verdict returned; a state with
    nothing SKIPped is `ANGZARR_REASON_REACTOR_VERDICT_INVALID`.
- **State is checked before it is replaced.** A counter, a write failing if
  the state is not the version read, then redone on the new state. It
  covers the refusal write, which moves no position.
  - Not the position alone, because a refusal's answer and a replay's
    replace the state and leave the position as it was.
- **Single-actor reactors.** "hosting system ensures, but it needs to be
  documented". The check protects the state, not the outside effect: two
  live copies both run the effect before either write is refused. A
  reactor that must have one live copy relies on its host, which holds its
  own lock before starting it. angzarr has no declaration or lease for it.
- **A reactor's letter can be replayed**, refusal letters included
  (chosen): asked its verdict first, then run on its current state; the
  state it returns is saved, the position unchanged.
- Cost, accepted: a step redone after a lost state check has run its
  effect once already; its verdict is what keeps it from running twice.
- Aligns with: Temporal's activities, retried on new input and never
  undone; Kubernetes controllers, whose `resourceVersion` refuses a write
  made on a stale read.
- Consequences in the spec: `reactor.proto` (`VerdictResponse.state`, 3,
  additive; comments), `reactors.md` §3, §6 and §7, `event-receivers.md`
  §4.1 and §6.4, `snapshots.md` §6, `dead-letters.md` §2 and §7,
  `dlq-admin.md` §4, key 116's comment and `reason-keys.md` §10.77. No key.
  Scenarios C-1460 to C-1463 (`reactor_delivery.feature`) added; C-1412 and
  C-1441 rewritten.

> **Amended by 14.201 (the owner's ruling, 2026-12-23):** the counter goes with the state at a reset or a purge.

**14.191 A purge is one write and waits for nothing.** The owner's
rulings, 2026-12-22. Replaces 14.185; amends 14.68, 14.168, 14.174, 14.177,
14.181, 14.182 and 14.184.
- **Unconditional.** "we probably (evaluate this) need a synchronous walk to
  show what remains undelivered for a purge that an operator can run
  (without a --yes) to confirm, then a purge is unconditional". Evaluated,
  and chosen:
  - GetPurgeReach may be asked before the purge too, and shows what is
    undelivered. The confirmation is the operator's tool's.
  - One write erases the stream and its unsent messages and waits for
    nothing: "suspended items still purge. outbox/pending items are removed
    as part of purge". No unfinished purge, no repeat to finish one,
    nothing at a start.
  - A suspended or lagging handler is handed the purge event the tombstone
    records when it next runs the stream. Events it had not reached are
    gone.
  - What the purge event itself causes is sent as any message.
  - A handler with a store of its own erases its part when the purge event
    reaches it, suspended or not.
- **A process manager's root that has ended** is logged and skipped when
  told of a purge. The writer's consequence: of an EditionEnded too, since
  one lookup and one rule serve both.
- **No check of who may purge**; taskloom unburned-shawl holds the question.
- **OPEN:** how the walk reads another process's store, until the
  distributed runtime resumes; such components are listed in `unanswered`.
- **Defaults, announced and awaiting the owner:**
  - letters addressed TO a purged stream are erased with it;
  - `ANGZARR_REASON_PURGE_NOT_ENABLED` is FAILED_PRECONDITION, the sender's
    error, never retried;
  - GetPurgeReach is "what is still linked", not proof of completeness;
  - a StreamClosed is reported, and walked from, by its purge event's
    EventRef;
  - a process manager may purge its trigger's stream, as a reactor may.
- Why unconditional: a purge that waits is held for ever by one suspended
  handler or one unreachable destination, and an erasure must be done when
  it is said to be.
- Not a hold with a time limit, because whatever is erased at its end is
  what the operator could have been shown at its start.
- Not an answer to a late refusal, because the event that would give it
  meaning is erased.
- Costs, accepted: a message a handler had decided to send is lost with the
  stream; a lagging handler never sees the events it had not reached; an
  outside effect of a reactor already run stays; two runtimes no longer
  differ, so the distributed one's own rules for when a purge erases go.
- The writer's consequences: a step in flight finds what its write was
  conditional on gone and lands nothing; what a handler still keeps of the
  stream is erased when the purge event reaches it, whatever its store,
  which also covers a first step in flight; a purged stream's head stays
  one past its purge event, so a handler not told of it counts as behind;
  `REPLAY_NOT_RESEQUENCEABLE` loses its "purged" check, no letter being
  left to replay.
- Consequences in the spec: `bus-interface.md` §7, §7.1, §12 and §16,
  `event-receivers.md` §2, §2.2 and §4.1, `process-managers.md` §1 and §2,
  `policies.md`, `reactors.md` §4 to §6, `projectors.md` §7, `snapshots.md` §6,
  `admin.md` §1 and §6, `dlq-admin.md` §4, `identity-and-streams.md` §3.2
  and §7, `queries-and-subscriptions.md` §1, `readiness-admin.md` §5,
  `authority.md` §9, `reason-keys.md` §10.72, §10.79 and §10.80; key 119's
  status; comments in `types.proto`, `reasons.proto`, `query.proto` and
  `purge_admin.proto`. No message, field, RPC or key. Scenarios C-1464 to
  C-1468 (`processed_state.feature`) added; C-0771, C-0772, C-0773, C-0880,
  C-1246, C-1344, C-1347, C-1348, C-1415, C-1442, C-1443 and C-1445
  rewritten; C-1330, C-1343, C-1345 and C-1346 retired.

> **Amended by 14.194 (the owner's rulings, 2026-12-22 and 2026-12-23):** a purge's unsent messages exist only where a message outbox is composed.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** a subscriber away for a purge is not told of it on connecting; C-1515 is retired.

**14.192 A stream editions were forked from is not purged while they
exist.** The owner's ruling, 2026-12-22: "refuse loudly while editions
exist, name editions and divergence points". Amends 14.43.
- **The rule.** FAILED_PRECONDITION, each edition's fork and its sequence
  named, nothing erased. It holds of any parent, a named edition's stream
  included.
- Why: an edition reads its parent's events below its fork, so the purge
  would erase history the edition still shows.
- Not copying the history into the edition first, because the data a purge
  exists to erase would live on.
- Cost: main's "knows nothing of editions" has this one exception; the
  lookup reads the editions' own streams, and main still records nothing.
- **Defaults, announced and awaiting the owner:** an ended edition still
  counts as existing; forking from a purged stream is refused
  `ANGZARR_REASON_STREAM_PURGED`.
- **OPEN:** the refusal's reason key and args, and the check where the
  editions are kept in another store than the stream.
- Consequences in the spec: `bus-interface.md` §7,
  `edition-meta-events.md` §1, §5 and §7, `authority.md` §9. No wire change,
  no key. Scenarios C-1469 to C-1471 (`processed_state.feature`) added;
  none rewritten or retired.

> **Amended by 14.200 (the owner's ruling, 2026-12-23):** the OPEN items are closed: the key is `ANGZARR_REASON_PURGE_EDITIONS_EXIST` (122), and a fork in another store that races the purge is accepted and documented.

**14.193 Business code chooses where a message flows; the bus routes it.**
The owner's ruling, 2026-12-22: "business logic (policy, pm, aggregate)
chooses, explicitly or implicitly, the aggregate and root to which messages
flow. Its business ends when the bus/distribution mechanism takes it.
bus/distribution routes it to the appropriate handler." And, the same day:
"the event outputter doesn't and shouldn't know where its going
specifically and does *not* track delivery. the bus systems (to include
outbox) track delivery and angzarr tracks delivery for *inbound* messages".
- **The rule.** `handler-contract.md` §2.1. Implicitly means by the
  message's type, whose declaration names its aggregate; explicitly, in the
  output's Cover.
- Why: the same business code runs over an in-process bus and over one that
  crosses processes, the difference being the host's composition alone.
- **Refusals.** The owner, the same day: "refusal flows as a *grpc*
  callback, message, not through the buses, so it handles faster". It is
  what the contract has: `Handle` answers the refusal, and `ReactToRefusal`
  hands it to the sender.
- Not a sender that follows its message to delivery, because the receiver
  already tracks what it has taken in, by its position.
- **OPEN:** the pages that have the sender's coordinator hold, retry or park
  on an undelivered output (`policies.md` §2, §4 and §5,
  `process-managers.md` §6, `command-handling.md` §3, `bus-interface.md` §5
  and §6) are to be conformed once it is ruled what the bus does with a
  message it gives up on.
- Consequences in the spec: `handler-contract.md` §2.1, `authority.md` §2.
  No wire change, no key, no scenario.

> **Amended by 14.194 (the owner's rulings, 2026-12-22 and 2026-12-23):** the OPEN item is closed: the pages are conformed. The bus gives up on nothing unless its host set a time limit (14.195), and `ReactToRefusal` is `HandleRefusal` (14.196).

**14.194 A message is taken by the bus; an outbox is a host's choice, never
a runtime's duty.** The owner's rulings, 2026-12-22 and 2026-12-23. Amends
14.118, 14.120, 14.163, 14.168 and 14.173; settles 14.193's open item.
- **Taken.** The outputter "does *not* track delivery. the bus systems (to
  include outbox) track delivery and angzarr tracks delivery for *inbound*
  messages". An event is handled once the bus has taken every message it
  caused.
- **Two compositions,** the host's per event handler:
  - direct, the default: a message is taken when its destination has
    answered it. Nothing is saved for sending. "there's no real chance of
    loss when we're operating solely within process".
  - through a message outbox: a message is taken when it is saved, in the
    step's one write, and is sent after. "Rebuild it as a wrapper now": the
    host composes it around the bus. It is kept in the handler's own event
    store, since its rows are part of that write.
- **No runtime is required to have an outbox.** Two processes that run
  handlers over one store need it.
- **Order is the receiver's:** "that target projection/event handler for
  that aggregate pauses/waits until it can process the message(s). other
  handlers with their own position stores continue. we do not permit out of
  sequence execution/evaluation".
- **A process manager instance takes one turn at a time** ("One at a
  time"). Sent directly, its outputs are taken before its own events are
  recorded.
- Why: a message whose handler is run again is told apart by its derived id,
  so a second record of what was sent protects only a handler that would
  answer differently.
- Not an outbox everywhere, because in one process it writes every message
  twice to guard a gap the id already closes.
- Costs of sending directly, accepted: a crash between the delivery and the
  handler's write runs the handler again, and so does each retry of a message
  still waiting; an answer that differs the second time leaves what the first
  one sent standing; a crash, or a target that cannot answer yet, can leave a
  process manager's record and what it sent apart until it is handed the event
  again. A reactor whose verdict SKIPs an applied effect without answering
  again everything it owed loses the rest.
- **OPEN:** what is lettered when a refusal callback fails for a command sent
  directly, and what its replay and deletion do (`policies.md` §5).
- Consequences in the spec: `bus-interface.md` §5, §14 and §16,
  `event-receivers.md` §2, `policies.md` §5, `process-managers.md` §2,
  `reactors.md` §2, `command-handling.md` §3, `pipeline.md`,
  `handler-contract.md` §2.1, `authority.md`, the site's component and
  architecture pages. No wire change. Scenarios C-1488, C-1494 to C-1496,
  C-1498, C-1499 and C-1514 added; C-0616, C-0999, C-1000, C-1062, C-1140,
  C-1143, C-1168, C-1179, C-1236 and C-1445 rewritten.

> **Amended by 14.204 (the owner's rulings, 2026-12-23):** the OPEN is closed: that letter is `rejected_events`, the trigger's book, and a replay runs the whole step again.

**14.195 The bus never gives up, unless a host sets a time limit.** The
owner's rulings, 2026-12-22. Replaces the bounds of 14.147, 14.148 and
14.149; amends 14.120, 14.152 and 14.163.
- **The rule.** "Once it's recorded by the aggregate, it needs to be
  handled". What may pass is tried again with growing backoff for as long as
  it takes: an unreachable destination, a lost race, a stream not yet
  forked, the destination's own bug, the handler's own retryable failure.
  An alert is raised once, and the handler reports DEGRADED, the stream
  held.
- **The limit** is the host's, in seconds, per event handler: -1, the
  default, never; 0 at the first failure; any other negative refused. Its
  clock starts at the first failure in this run. A command or fact given up
  is dead-lettered and alerted, and its sender goes on; a handler's own
  failure given up follows its failure setting.
- **What holds nothing up:** a message to a purged stream or an ended
  edition. A command is dead-lettered and alerted, a fact logged and
  skipped.
- **Errors are the operators'.** "angzarr attempts to heal/retry/etc, but
  bugs, unreachables, and hte like that are not handled or exceed the
  retry/timeouts should be handled by monitoring and may take more extreme
  approaches (pages, etc -- beyond angzarr)".
- Why: a message given up leaves the streams telling different stories, and
  no default can know how long an outage lasts.
- Not a no-op put in the abandoned message's place, because a receiver keeps
  no sequence of what it is sent; the owner: "ok, drop the no-op thing".
- Cost: a destination broken for good holds its sender's stream until someone
  acts, so a host must watch DEGRADED and the alert.
- **OPEN:** whether a message whose aggregate's write is larger than its store
  takes waits like any other (`command-handling.md` §3).
- Defaults, the writer's from the design: the waits grow from 1 second by
  1.6 to at most 120 seconds, with 20% jitter, after a short burst of 3
  attempts.
- Consequences in the spec: `command-handling.md` §3 and §4,
  `bus-interface.md` §5 and §6, `event-receivers.md`, `policies.md`,
  `process-managers.md`, `dead-letters.md`, `health.md` §5, `authority.md`,
  `identity-and-streams.md`, comments in `types.proto` and `reasons.proto`,
  the guide's state-and-conflicts page and the site's error-recovery page. No
  wire change. Scenarios C-1484 to C-1487 and C-1507 added; C-0444, C-0445,
  C-0630, C-0835, C-0977, C-1012, C-1051, C-1095, C-1096, C-1098, C-1099,
  C-1110, C-1121, C-1135 and C-1166 rewritten.

> **Amended by 14.207 (the owner's choice, 2026-12-23):** the OPEN is closed: such a message waits like any other.

**14.196 One refusal callback, HandleRefusal, and an expected sequence a
handler may state.** The owner's rulings, 2026-12-22 and 2026-12-23. Amends
14.122 (e2), 14.137, 14.140 and 14.193.
- **One callback.** `HandleRefusal`, on the policy and the reactor service,
  replaces `ReactToRefusal`. It answers outputs and an optional state, which
  a reactor alone returns. A process manager keeps its recorded fact.
- **An expected sequence is optional on a handler's command,** stated "when
  known", when it reacts to an event of the stream it commands, as a reactor
  (14.184) or a process manager may and a policy may not (14.71), so a policy
  has no stream to use it for today (`Output.expected_sequence`, 6;
  `CommandPage.expected_sequence`, 6). It is judged as a client's is, by the
  command's own conflict mode: "we already have rules for this w/re conflict
  resolution, use them".
- **A target that has moved on** comes back through the same callback, as
  `TargetMoved` with the expected and the actual sequence. The command is
  never sent again with the same number; the handler decides again.
- **A late copy of a refused command** is accepted where the command stated
  no expected sequence: "ok, we accept and document iff there's no sequence
  on the fact/command. commands, in particular, should try to carry
  sequences".
- Why: 14.122 kept the sequence from handlers until a real case; a handler
  answering an event of the stream it commands knows the sequence, and
  without it the target cannot tell a late copy from a new command.
- Not a record of refused ids at the target, because a refusal records
  nothing.
- **A reactor or a process manager that sends a command has the callback,**
  its choice holding "the target has moved": a command that cannot refuse can
  still find its target moved. A policy, which can state no sequence, has it
  only for refusals.
- Costs, accepted: a command or fact with no sequence may be decided after its
  sender has moved on; one of a mergeable command may too, whatever sequence
  it states. No sequence closes what a crash can leave when messages are sent
  directly: a refusal's compensation delivered, the command, sent again, then
  answered "moved", and what the handler answers to that standing beside it
  (`policies.md` §5).
- **OPEN:** whether `RefusedCommand.refusal` and `.moved` become a oneof, to
  settle before clients are built on `moved` (`policies.md` §3).
- The writer's reading: a COMMUTATIVE command whose events do not commute
  with what came between is TargetMoved also. An expected sequence stated
  for a fact is the handler's bug.
- Consequences in the spec: `policies.md` §2, §3, §6 and §7,
  `process-managers.md` §5, `reactors.md` §5, `command-handling.md` §5,
  `handler-contract.md` §8, `component-options.md`, the guide's
  state-and-conflicts page, the site's sequence and policy pages. Wire,
  additive: `HandleRefusalResponse` {outputs 1, state 2}, `TargetMoved`
  {expected 1, actual 2}, `RefusedCommand.moved` 5, the two fields above;
  `ReactToRefusal` is deprecated and never called. Scenarios C-1489 to C-1493,
  C-1497, C-1509 and C-1513 added; C-0458, C-0861, C-0981, C-1022 and C-1042
  rewritten, and C-0618, C-0674, C-0833, C-0854, C-0971, C-0979, C-0984,
  C-0995 and C-1088 for the names alone.

> **Amended by 14.211 (the owner's choice, 2026-12-23):** the OPEN is closed: `refusal` and `moved` are one oneof, `RefusedCommand.answer`. `ReactToRefusal` is deleted.

**14.197 No failure setting skips an event.** The owner's rulings,
2026-12-22. Amends 14.160, 14.163, 14.172, 14.173 and 14.176.
- **SKIP is removed** from on_handler_failure: PARK, the default, and HALT
  remain. An event waits until it is handled, or a person moves past it by
  deleting its letter.
- **An event that does not decode** pauses its handler as any failure does,
  by the setting. The store's own copy is read before it is judged, so bytes
  damaged on the way are not a failure.
- Why: "we do not permit out of sequence execution/evaluation"; a handler
  that has skipped an event holds a wrong state and looks healthy.
- Not an exception for bytes that cannot be decoded, because a retry is not
  the way out of a parked stream: a corrected build and a replay, or a
  delete, is.
- Cost: one operator act for each such event.
- A reactor's verdict SKIP is another thing, and stays (14.173).
- Consequences in the spec: `bus-interface.md` §6, `event-receivers.md`,
  `dead-letters.md`, `dlq-admin.md`, `projectors.md` §7, `ingesters.md`,
  `reason-keys.md`, comments in `types.proto` and `reasons.proto`. No wire
  change. Scenario C-1483 added; C-1141, C-1145, C-1165, C-1217, C-1234,
  C-1291, C-1300, C-1305, C-1306, C-1339 and C-1430 rewritten, and C-1076,
  C-1129, C-1133, C-1167, C-1170, C-1240 and C-1244 to C-1250 where their
  first state named the setting; C-1157 and C-1288 retired.

**14.198 One way of running, in one process or over a broker.** The owner's
rulings, 2026-12-22 and 2026-12-23. Replaces the driven hub of 14.171;
amends 14.161 and 14.186.
- **Components run on tasks of their own,** always: running a reaction
  inside its caller's call is gone, and no caller may rely on a reaction
  having run when its call returns, or on its not having.
- **Two configurations,** in process and over a broker, and **three ways a
  component is attached** to its one bus: locally, over gRPC to the
  in-process bus, over a broker. "is this not just a nats-attached
  component?" None has a path of its own.
- **The bus decides, a transport moves.** The bus knows who wants an event,
  keeps positions, order per root, repeats and gaps, holds, pauses and
  retries. A transport is answered "done", once the bus is responsible for
  the event, or "again later"; "transport is the driver/ser/deser for the
  bus".
- **A component's generated interface names no transport.**
- **A broker's consumers are durable,** named by the host, removed when the
  session ends, expired when idle.
- Why: two ways of running are two sets of rules for order, failure and
  readiness, and an application written against the one breaks on the other.
- Not a transport that redelivers by its own count, because it would count
  attempts no handler failed.
- Cost: a caller that needs a reaction's result asks for it (HandleSync, a
  query, a subscription).
- Consequences in the spec: `bus-interface.md` (§8, inline runs, and §10
  removed; §14 to §16 rewritten), `cross-process-delivery.md`,
  `distributed-transport.md`, `component-descriptors.md`,
  `readiness-admin.md`, `snapshots.md`, `diagnostics.md`, `admin.md`. No
  wire change. Scenarios C-1474 to C-1476 added; C-1171, C-1184, C-1190,
  C-1195, C-1213, C-1221, C-1229, C-1265 and C-1266 rewritten; C-1147, C-1148, C-1208 and C-1267 to C-1273 retired.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** a component attached over gRPC states no positions when it attaches; it is sent what commits from then on.

> **Amended by 14.203 (the owner's rulings, 2026-12-23):** the runtime, not the host, reconnects a component in another process.

> **Amended by 14.206 (the owner's choice, 2026-12-23):** a commit by another process over the same store is handled at its stream's next event, or at an operator's catch-up.

**14.199 A stream that waits is marked; a start reads only the marks.** The
owner's rulings, 2026-12-22 and 2026-12-23. Replaces the change feed and
cursor of 14.166; amends 14.158, 14.159, 14.163, 14.165, 14.171 and 14.176.
- **No list of changes and no check at a start.** "we accept the restart after
  crash problem. admin can fix it by redispatching".
- **The mark.** When a handler's stream gets stuck, whatever the cause and
  whatever feeds it, one mark beside its position says so, and goes when the
  stream is caught up: "that mark is universal, not tied to bus". Nothing is
  written while a handler keeps up. A start reads the handler's own marks
  and goes on with those streams.
- **A normal stop:** "finish, report, throw warnings of pendings on
  shutdown". It works through what is queued within the host's time, marks
  each stream left and warns the host of it. A host may give no time.
- **One list.** A stream touched by a parked letter, a halt or a suspension
  carries the mark too. The letters, halts and suspensions stay the detailed
  records. Readiness names the streams held from the marks, each with the
  failure's code and whether it is parked, and a halt or suspension released
  goes on with the marked streams without a look through every other.
- **A publisher to a broker never gives up.** It keeps the place of the last
  event it sent and resumes there, in order; kept through a stop where its
  host gives it a place to save it.
- Why: the store already holds every event, so only what is stuck need be
  written down.
- Not a scan at the start, because it costs the number of streams there are,
  not the number that waited.
- Cost, accepted: an event committed just before a crash and never tried waits
  for its stream's next event, or for an operator's catch-up; the diagnostic
  shows it. A purged or an ended stream has no next event, so its last one
  waits for the operator alone.
- **OPEN:** how a very long list of held streams is answered; whether a held
  stream names the destination it waits for, and what is shown for a message
  held in a message outbox (`bus-interface.md` §2.3).
- Consequences in the spec: `event-receivers.md`, `bus-interface.md` §2, §6
  and §7, `readiness-admin.md`, `health.md`, `cross-process-delivery.md` §3,
  `liveness.md`. Wire, additive: `HeldStream` {stream 1, code 2, parked 3},
  `ComponentReadiness.held` 9; `held_streams` (6) is deprecated and never set.
  Scenarios C-1477 to C-1481, C-1500, C-1504 to C-1506, C-1508, C-1510 to
  C-1512 and C-1515 added; C-1138, C-1139, C-1172, C-1193, C-1196, C-1206,
  C-1277 and C-1279 rewritten; C-1262 to C-1264 retired.

> **Amended by 14.202 (the owner's rulings, 2026-12-23):** what an outage cannot lose is a stream the publisher has tried; and a purged stream's subscriber that was away is not told on connecting.

> **Amended by 14.206 (the owner's choice, 2026-12-23):** the same holds of an event another process committed over the same store.

> **Amended by 14.208 (the owner's choice, 2026-12-23):** a held stream names the aggregate it waits for, `HeldStream.target_aggregate`. What is shown for a message held in a message outbox stays OPEN.

> **Amended by 14.209 (the owner's choice, 2026-12-23):** readiness answers `held_count` and a sample of the held streams, parked first; `ListHeldStreams` answers them all, by pages.

> **Amended by 14.211 (the owner's choice, 2026-12-23):** `held_streams` (6) is deleted.

**14.200 A full disk is found mended by a small test write; three reason
keys.** The owner's rulings, 2026-12-22 and 2026-12-23. Amends 14.164 and
14.182; completes 14.189 and 14.192.
- **The test write.** "yes to test write, assuming it gets cleaned up
  properly". While UNWRITABLE holds, the runtime makes a small write on the
  backoff of `health.md` §4, which really reaches the medium and leaves the
  store as it was, whether it lands or fails. The condition clears when it
  lands. No refused write is kept to be tried again.
- **An oversized write** is `ANGZARR_REASON_WRITE_TOO_LARGE` (123).
- **A purge refused while editions exist** is
  `ANGZARR_REASON_PURGE_EDITIONS_EXIST` (122).
- **A malformed GetPurgeReach** is
  `ANGZARR_REASON_PURGE_REACH_REQUEST_INVALID` (124), with the arg `field`.
- **The race across stores, accepted:** where editions are kept in another
  store than the stream, a fork made between the purge's look and its write
  is not seen. Its edition then reads a purged parent.
- Why a test write: a drained runtime is sent no calls, so no caller's write
  can show that the medium has room.
- Not free space asked of the medium, because space may be there and the
  write still refused (a quota, a read-only mount).
- Cost: a medium with room for the test and not for the work clears and
  returns; the waits go on growing until a real write commits.
- Consequences in the spec: `health.md` §4, `bus-interface.md` §7,
  `edition-meta-events.md` §7, `admin.md` §6, `component-options.md`,
  `reason-keys.md`, `reasons.proto` and its en-US messages. Scenarios
  C-1472, C-1473, C-1502 and C-1503 added; C-1188, C-1456 and C-1469
  rewritten.

**14.201 Where the runtime's part ends, and what a reset takes.** The
owner's rulings, 2026-12-22 and 2026-12-23. Amends 14.172, 14.181 and
14.190.
- **The runtime's part ends at the letter.** "the DLQ is part of the outside
  of angzarr/monitoring", and "our management stays". What happens to a kept
  letter is a person's act through the admin operations: list, delete,
  replay, a resequenced replay among them.
- **An interrupted replay or delete** is finished by the next management
  operation that touches the letter, never by a health check: reading a
  handler's readiness writes nothing.
- **A projection held in memory** is built from the beginning at a start
  when its host asks for it, the one exception to catching up on demand.
- **A reactor's kept state is deleted with its counter** by a reset and by a
  purge. A slow writer that loaded the state before may then write over the
  new one unnoticed; it is rare, and accepted.
- **The web UI is future work** (`FUTURE.md`): it fronts the admin gRPC,
  shows state and events, and edits commands and facts only. A stored event
  is never edited: "if an event is bad, it'll need to be reversed (with
  another event) and then a modified original event pushed via a command".
- Why: a probe that finishes work gives a different answer each time it is
  asked, and does it under no operator's name.
- Not a counter kept after the state, because something would be left behind
  of what a purge erased.
- Cost: a replay cut short by a crash stays pending until an operator
  returns to it.
- Consequences in the spec: `dead-letters.md`, `dlq-admin.md`,
  `projectors.md` §7, `readiness-admin.md`, `reactors.md` §6,
  `snapshots.md`, `event-receivers.md`, `bus-interface.md` §7, `FUTURE.md`.
  No wire change. Scenarios C-1482 and C-1501 added; C-1281 rewritten.

**14.202 A subscription is live only; a handler's records are checked against
nothing.** The owner's rulings, 2026-12-23. Amends 14.105, 14.106, 14.128,
14.134, 14.142, 14.143, 14.186, 14.191, 14.198 and 14.199.
- **Connecting replays nothing.** "connects by connecting, listening to
  incoming events. it rebuilds missing state by catching up on the fly with
  its backfill mechanism. It may also backfill via admin mgmt, but we do *not*
  swamp the event system by asking for every root by position preemptively.
  this is an *eventually consistent* system." And: "we don't do the full
  replay. that's stupid, load and reliability wise. the catch up will lead to
  load and crashes like that".
- **All three forms alike**, a stream, a correlation and an aggregate: "none,
  connection opens the connection. it doesn't have ohter unsolicited effects.
  eventual consistency or external administration will replay". No sequence to
  start from, no list of positions, no history, no listing of streams.
- **The consequence, accepted.** A stream whose last event was committed while
  nobody was connected waits for its next event, or for management's
  backfill. A subscriber that needs history reads `GetEvents`; it subscribes
  first and reads after, which leaves no gap. It knows the subscription is
  open by the call's response headers (the writer's words for when, not a
  ruling).
- **An event that cannot be upcast** fails that event and holds its stream
  only: "why does it drop the whole connection versus failing the event,
  which halts the event and stream only?" The subscriber is sent the stream's
  cover and `next_sequence` with no pages, every subscriber accepts such a
  book, and the connection stays. A store that cannot be read at all ends the
  call.
- **A record is checked against nothing.** "the position is an entirely
  different store and concept. it references (thought can't fk reference
  across databases) to store position". No store checks a handler's positions,
  marks or kept state against its events or editions, in any configuration,
  imports included.
- **NATS stands as it is** (chosen): a new or forgotten consumer takes in
  everything NATS still holds. The broker delivering its own mail is not a
  replay asked for.
- Not a start from the subscriber's own positions, because every subscriber
  that reconnects would ask for every stream at once.
- Cost: the wait above; and a subscriber joins history to live events itself.
- Consequences in the spec: `queries-and-subscriptions.md` §5 and §6,
  `cross-process-delivery.md` §5, `bus-interface.md` §8 and §16.10,
  `event-receivers.md` §1, `upcasting.md` §5, `command-handling.md` §10,
  `reason-keys.md` §12.4, `FUTURE.md`, the site's pitch, architecture and
  projector pages.
  Wire: `StreamFrom.from_sequence` (2), `CorrelationFrom.seen` (2) and
  `AggregateFrom.seen` (2) are removed, their numbers and names reserved.
  `StreamCursor` is used by nothing and stays until the protos' baseline next
  moves, since deleting a message of the baseline is a break. Scenarios
  C-1516 to C-1520 added; C-0822, C-0824 to C-0827, C-0829, C-0830, C-0953,
  C-0955, C-0956, C-1081 and C-1082 rewritten; C-0823, C-0828, C-0954 and
  C-1515 retired.

> **Amended by 14.211 (the owner's choice, 2026-12-23):** `StreamCursor` is deleted.

**14.203 The runtime reconnects a handler in another process.** The owner's
choice, 2026-12-23, over the host. Amends 14.159, 14.164 and 14.198.
- A handler in another process whose connection drops is connected again by
  its own runtime, on the backoff its host configured, for as long as it
  takes. It stops on a refused credential (UNAUTHENTICATED or
  PERMISSION_DENIED; the writer's reading of "refused").
- Its readiness shows it: a condition, `READINESS_CONDITION_DISCONNECTED`
  (6). Connecting asks for nothing (14.202).
- Why: every host would otherwise write the same loop, and one that forgot it
  would leave a handler silent.
- Not DEGRADED, because nothing failed on an event and no letter is kept.
- Consequences in the spec: `bus-interface.md` §2.1, §2.3 and §16.10,
  `cross-process-delivery.md` §5, `health.md`, `readiness-admin.md`,
  `component-registration.md`. Wire, additive: the enum value. Scenarios
  C-1523 and C-1524 added.

**14.204 A refusal callback that fails before its event's step is finished
leaves a letter of the event.** The owner's choice, 2026-12-23. Closes
14.194's OPEN; amends 14.151 and 14.168.
- Sent directly, the letter is `rejected_events`, the trigger's book, and a
  replay runs the whole step again. Through a message outbox it stays
  `rejected_refusal`, and a replay runs the callback alone.
- Why: sent directly nothing of the step is written, so a letter of the
  refusal alone, once cleared, would pass an event whose other messages, own
  events or state were never kept.
- Not the refusal's letter with the event run again after it, because a
  process manager could record its answer twice; not the rest of the step
  saved in the letter, because that is a new kind of letter.
- Cost: the letter does not show the refusal, the log and the alert do; what
  was delivered is deduplicated only where the handler answers the same again;
  deleting the letter gives up the step's rest.
- Consequences in the spec: `policies.md` §4 and §5, `process-managers.md` §5
  and §6, `reactors.md` §5, `event-receivers.md` §5, `bus-interface.md` §6,
  `dead-letters.md`, `dlq-admin.md` §4, `diagnostics.md`, `reason-keys.md`
  §8.8, the site's error-recovery page and DLQ glossary entry. No wire change.
  Scenario C-1521 added; C-1239 reworded.

**14.205 A synchronous call goes before waiting streams.** The owner's ruling,
2026-12-23. Amends 14.188.
- "why do we track or know about roots waiting? If a sync call comes in, the
  pending items are supersceded by catch up for the aggregate that the sync
  call depends on, it gets caught up, the sync call is processed, and life
  goes on".
- The call takes the projector's next free instance before any waiting stream;
  its stream is read from the position and caught up, which does what was
  waiting for it; the call is answered.
- Cost: calls that never stop coming keep the waiting streams waiting.
- Consequences in the spec: `command-handling.md` §10, `bus-interface.md`
  §15.7, `projectors.md` §7. No wire change. Scenario C-1522 added.

**14.206 A commit by another process over the same store waits.** The owner's
choice, 2026-12-23. Amends 14.198 and 14.199.
- It is handled at its stream's next event in the process that runs the
  handlers, or at an operator's catch-up. No polling.
- So one process owns a store's handlers, and others send it commands.
- Cost, accepted: until then the event is unhandled, and only the diagnostic
  shows it.
- Consequences in the spec: `bus-interface.md` §4. No wire change. Scenario
  C-1525 added.

**14.207 A message that makes its target write too much waits like any
other.** The owner's choice, 2026-12-23. Closes 14.195's OPEN.
- The sender's stream waits, as for any other bug of the target's; the target
  does not retry the write by itself (14.189).
- Not a letter at once, because later messages would arrive although this one
  did not.
- Cost: the target decides again at each attempt, until a new build.
- Consequences in the spec: `command-handling.md` §3, `health.md` §5,
  `reason-keys.md` §10.84. No wire change. Scenario C-1526 added.

**14.208 A held stream names the aggregate it waits for.** The owner's choice,
2026-12-23. Amends 14.199, closing half of its OPEN.
- `HeldStream.target_aggregate` (4): the aggregate that has not taken the
  message the handler sent it; unset when the failure is the handler's own.
  The waiting mark keeps it beside the failure's code.
- Why: a code such as "unavailable" does not say what is unavailable.
- What the list shows for a message held in a message outbox stays OPEN.
- Consequences in the spec: `bus-interface.md` §2.3, `event-receivers.md`
  §1.2. Wire, additive: the field. C-1138 extended.

**14.209 Readiness answers a count and a sample of held streams.** The owner's
choice, 2026-12-23. Closes the other half of 14.199's OPEN, but for a message
outbox's.
- `ComponentReadiness.held_count` (10) counts them all; `held` (9) is a sample,
  parked first, at most 100 (the bound is the writer's).
  `ReadinessAdminService.ListHeldStreams` answers every one, by pages, as the
  readiness list pages.
- Why: one destination that is away can hold every stream that sends to it, so
  the whole list would be largest during the outage that causes it.
- Consequences in the spec: `bus-interface.md` §2.3, `readiness-admin.md` §1
  to §3, `admin.md` §1, `component-registration.md`, `reason-keys.md` §10.60,
  §10.61 and §10.66. Wire, additive: the field, the RPC and its two messages.
  Scenarios C-1527 to C-1529 added.

**14.210 The outermost layer may adapt another party's text.** The owner's
ruling, 2026-12-23. Amends 14.37.
- "shorten the longest. adjust the rule to allow for adaption at display layer
  (outermost layer)".
- Inside, `ext_err_txt` is carried word for word. The layer that hands an error
  to what carries or shows it may fit it there: where a gRPC status would not
  hold it, the longest arg is shortened, until it does. The status, the key and
  the args' names stand.
- Why: a status past the limit lost its key, or turned a final failure into one
  that is tried again.
- Consequences in the spec: `diagnostics.md` §6. No wire change. Scenario
  C-1530 added.

**14.211 What a refused command's destination answered is one choice; what
nothing uses is deleted.** The owner's choices, 2026-12-23. Closes 14.196's
OPEN; amends 14.199 and 14.202.
- `RefusedCommand.refusal` (3) moves into a oneof, `answer`, with `moved` (5).
  The oneof's name is the writer's.
- Why: exactly one is ever set, and a oneof says so to every client; two
  fields for the refusal, one of them deprecated, would not.
- Deleted with it, since nothing uses them: the message `StreamCursor`, the
  RPC `ReactToRefusal` of `PolicyService` and `ReactorService`, and
  `ComponentReadiness.held_streams` (6, number and name reserved).
- Cost: a break of the released baseline, so the owner approved a new dated
  draft (`wire-versioning.md` §5). The bytes of `refusal` and `moved` are
  unchanged.
- Consequences in the spec: `policies.md` §3, `process-managers.md` §5. Wire:
  the above. No scenario named what is deleted.

**14.212 Editions and forks are removed: a stream is an aggregate and a
root.** The owner's ruling, 2026-12-23. Overtakes 14.32, 14.36 (its fork
sequence), 14.107, 14.129, 14.142, 14.144 and 14.152; amends 14.65, 14.174,
14.177, 14.179 and 14.180 where they name an edition.
- "remove editions", chosen against streams that join an edition by themselves
  at a split time, and against naming them by hand.
- Whoever wants a what-if, or to try other logic, copies the data into another
  deploy.
- Cost, accepted: no what-if beside live data, and no common moment at which to
  copy several stores.
- They may come back: `FUTURE.md` keeps the best form found.
- What stays: ending one stream (`EndStream`, or the aggregate deciding its
  end), a purge of a root, and reading a stream as of a time. The end's event
  is named `StreamEnded` and its key `ANGZARR_REASON_STREAM_ENDED`; the names
  are the writer's.
- Consequences in the spec: `edition-meta-events.md` goes, the end of a stream
  moves to `identity-and-streams.md` §9, and a derived id's name (§3.2) has one
  netstring fewer, so every derived id changes. Wire, not yet made:
  `Cover.edition` and every other edition field, `EditionCreated`,
  `EditionAdminService` but for `EndStream`, which goes to
  `StreamAdminService`, and the keys `ANGZARR_REASON_EDITION_NOT_FORKED` and
  `ANGZARR_REASON_PURGE_EDITIONS_EXIST`.

**14.213 A letter after a few tries, and an orderly stop that saves what is
left.** The owner's rulings, 2026-12-23 and 24. Overtakes 14.176, 14.195 and
14.197, and what 14.163, 14.199, 14.208 and 14.209 say of parked, halted, held
and waiting streams.
- "bug responses should dlq immediately (no retry) and probable transients (the
  common case) should retry a few times and then dql"; "letter and the stream
  moves. the next event on stream will force a catch up for that root".
- Nothing is tried by itself after the letter. The handler's position stays
  before the failed event, which the stream's next event, a replay or a
  catch-up brings first. Only a skip passes it.
- A letter whose event the handler has passed is flagged, for an operator to
  delete.
- An orderly stop saves which streams are left, in process and over gRPC; the
  next start goes on with them, and warns where the last stop saved nothing. A
  broker is durable and needs none of it.
- Cost, accepted: a stream that gets no further event stays behind until an
  operator acts, and what a crash cuts off is not listed.
- Consequences in the spec: rules BUS-STUCK-001 to -003.

**14.214 A snapshot's own failure is logged, and fails nothing.** The owner's
ruling, 2026-12-24. Amends 14.160, 14.183 and 14.189 where they speak of
snapshots.
- "the snapshot failing is a warning/error worth logging, but is tolerated".
- One that cannot be made or saved is left out of the step's one write; it
  stays due, and is tried again with the next step. One that does not decode is
  not used, and the events are read instead.
- A store that cannot be written still fails the step, and a reactor's kept
  state is not a snapshot in this sense: its failure stands.
- Cost, accepted: a stream whose snapshot always fails is read ever longer, and
  each step logs it.
- Consequences in the spec: `snapshots.md` §2 and §3; scenario C-1435 changed,
  C-1603 added.

**14.215 The client library gives each command its id when it is built.** The
owner's ruling, 2026-12-24.
- Unless the caller sets one. A command that still arrives without one, from a
  client without the library, is given one by the coordinator.
- Why: sending the same command again is then always safe, gRPC's own retry
  included.
- Cost, accepted: a command built anew, after a crash or a double click, needs
  an id of the caller's own to be known as the same.
- Consequences in the spec: `identity-and-streams.md` §4 and §6.1,
  `command-handling.md` §2. No wire change.

**14.216 A process manager is no kind of its own: what joins several
aggregates is an aggregate.** The owner's rulings, 2026-12-24.
- In his words: "PMs do not send directly, they're integration aggregates".
- An integration aggregate is an ordinary aggregate. Policies on the
  aggregates it joins feed it with facts, it records events, and policies on
  its own stream send. It sends no command, fact or delete.
- Returns to 14.31's process manager, and goes further: there is no kind,
  service, descriptor or option for one. Reverses 14.118 and 14.168 on a process
  manager's inputs and outputs, and ends 14.132's starting types and 14.174's
  Q-G, Q-H and Q-I as far as they tell a process manager of a delete or an end.
- Why: the decision is saved first and sent from the saved event, so a second
  run sends the same messages under the same ids. An aggregate already takes one
  message at a time in each stream.
- Cost, accepted: one more event and one more policy for each step that causes
  something.
- Cost: angzarr looks up no more which flows a deleted, ended or shredded stream
  took part in. The policy that is told must be able to work out the root, so give
  the aggregate a root that comes from the source stream
  (`integration-aggregates.md` §2 and §3).
- Consequences in the spec: `process_manager.proto`, the process manager's
  declaration, descriptor and component kind, `Accepted.outputs`,
  `Accepted.causes`, `EventCause`, `RefusedCommand.instance` and
  `HandlerResult.flow` are gone, and so are the reasons `PM_NO_INSTANCE`,
  `UNDO_TARGETS_COMMAND`, `STARTING_TYPE_NOT_HANDLED`,
  `INPUT_FOR_PROCESS_MANAGER` and `COMMUTING_ON_PROCESS_MANAGER`. The rules
  HANDLER-FOLLOW-001, HANDLER-DELETE-001 and GEN-FOLLOW-001 say it; the
  scenarios are C-1727 to C-1730. HANDLER-END-001 speaks of flows no more. `integration-aggregates.md` is new, and the
  buy-in example is one.

**14.217 Handlers send directly; the message outbox is parked.** The owner's
ruling, 2026-12-24.
- An event counts as handled when each message sent for it was accepted or
  refused by its target. Commands and facts are not saved for sending.
- Amends 14.194: no composition with a message outbox. It may come back.
- A delete that a handler sends is still saved until it is sent, since it goes
  after the rest of the answer.
- Why: the outbox made up for handlers that decide on a state not yet saved.
  A policy decides on the saved event alone.
- Cost, accepted: after a crash or a failure, a policy whose release changed
  meanwhile may answer differently; a refused command whose compensation was
  sent may be accepted the second time; one target that is away holds the source
  stream.
- Consequences in the spec: BUS-ORDER-003, `policies.md` §5,
  `bus-interface.md` §5, `dead-letters.md` §2 and §7.

**14.218 Wrapped events: angzarr may supply the policy that only copies.** The
owner's rulings, 2026-12-24. Designed, and built later.
- In his words: "that saves us mechanical policies"; "it'll be the same policy
  interface, essentially the policy, running by the PM's coordinator".
- An aggregate with a fact handler for another aggregate's event is handed that
  event as a fact. angzarr supplies the policy that does it, and works it out
  from the handler. The policy interface is unchanged. The coordinator of the
  aggregate that is fed runs it.
- The fact's id comes from the event, and the root is the event's correlation.
  Only what the aggregate decides is stored. Its generated page lists the
  events of others that it takes.
- Cost, accepted: a fact that led to no event is judged again if a crash comes
  before the position is saved; a change of the other aggregate's event type
  reaches this one.
- Consequences in the spec: `integration-aggregates.md` §6. No message, reason
  or scenario until it is built.

**14.219 A policy may send to the stream it answers, and state the sequence it
expects there.** The owner's rulings, 2026-12-24.
- In his words, on the rule of 14.71: "so we probably drop the rule". A policy
  may send to any stream, the one it answers included. Reverses 14.71.
- So 14.196's expected sequence is a policy's as much as a reactor's: it may
  state it, and should where it knows it.
- A policy that sends a command has its refusal callback, since it may be told
  that the target has moved.
- Consequences in the spec: `policies.md` §2, §3 and §7,
  `component-options.md` §12, `Output.expected_sequence`; scenarios C-0861,
  C-1042 and C-1489.

**14.220 A handler states no expected sequence.** The owner's rulings,
2026-12-25. Amends 14.196 and 14.219.
- A policy or a reactor states no expected sequence on anything it sends. Its
  command is always decided at the head. A client may still state one, judged by
  the command's conflict mode as before.
- Sequences are control logic, not data: they stand in the envelope, never in a
  payload, and no business meaning is drawn from them.
- A typed refusal still comes back through the one refusal callback. The callback
  translates the refusal and decides nothing: a policy is a translator and holds
  no logic.
- A policy or a reactor that sends only commands that declare no refusal has no
  refusal callback.
- What stands of 14.196: `HandleRefusal` and its answer. What stands of 14.219: a
  policy may send to the stream it answers.
- Cost, accepted: a late copy of a handler's refused command, delayed on the way,
  is decided afresh.
- Parked: carrying a client's note of another stream's sequence through a policy.
- Consequences in the spec: `policies.md` §2 to §7, `reactors.md` §4 and §5,
  `pipeline.md` §1, §3 and §5, `command-handling.md` §3 to §5,
  `component-options.md` §12 and §13, `authority.md`, `identity-and-streams.md`
  §5.2, `reason-keys.md` §8.8, §10.6 and §10.24, the guide's state-and-conflicts
  page, the site's policy, sequence, command and error-recovery pages. Wire:
  `Output.expected_sequence`, `CommandPage.expected_sequence`,
  `RefusedCommand.moved` and `TargetMoved` are gone, and with them the oneof of
  14.211: `RefusedCommand.refusal` stands alone. Scenario C-1489 retired; C-0861,
  C-1042 and C-1492 changed.

**14.221 An event comes with its message, and a broker is told "done" only once
it is handled.** The owner's rulings, 2026-12-25. Amends 14.191, 14.197 and
14.198.
- An event reaches a handler with its message, in process, over gRPC or over a
  broker. The event store is read only for a gap: when the message's sequence is
  later than the one expected next. A repeat is answered and not handed on. The
  handler's position and suspension are read every time, from the coordinator's
  own local store, which is not the event store.
- While a handler is busy with a stream, later events stay in the bus's custody. A
  broker keeps them itself. The in-process bus keeps them in memory up to a limit,
  drops what comes past it, and drops what waits behind an event that becomes a
  dead letter; they are later read as a gap. Nothing of this is saved.
- A transport is told "done" only once the event is handled, a repeat of a handled
  one included. In every other case (failed, damaged, its handler suspended,
  waiting behind a failed event, a stop) it is asked to bring the event again. Past
  the broker's own limit, what happens is the broker's matter. No exceptions. For
  an event that waits behind a failed one, the failed one is read from the event
  store and tried first at each redelivery.
- Putting a dead letter back hands over that one event. Later events come right
  after it if still queued behind it, else with the stream's next event or a
  backfill.
- An answer to an event whose stream is deleted meanwhile is still sent. A
  handler's own delete stays held back in that case.
- Consequences in the spec: rules BUS-FEED-003 and MANAGE-REPLAY-001,
  `bus-interface.md` §2, §4, §6, §7, §11, §13 to §16, `event-receivers.md` §2 to
  §5, `dead-letters.md` §7, `cross-process-delivery.md` §4, `diagnostics.md`, the
  site's error-recovery, DLQ and broker pages. No wire change. Scenarios C-1159,
  C-1464, C-1476, C-1511 and C-1900 changed.

> **Amended by the owner (ruled 2026-12-27):** once the event of a dead letter that is put back, by an operator or by its age, is handled, what the stream recorded after it follows in order up to the stream's end, with no further event of the stream (`dead-letters.md` §7; C-1159, C-1547, C-1726, C-1900, C-1906, C-2310). The operator is answered before that.

**14.222 A reactor's kept state is not built yet, and its generated code speaks of
a verdict.** The owner's rulings, 2026-12-25. Amends 14.181 and 14.190.
- A reactor that names a kept state is refused, when its code is generated and
  when it is registered, until an application needs one: a reactor that must
  remember something that neither its events nor the outside can tell it. A
  projector's kept state is not touched. A mark that an act was begun does not
  belong there: a kept state is saved after the act, so it cannot tell. Such a
  mark is an aggregate's event.
- The generated interface has, for each event that the reactor follows, one
  function for the verdict and one for the act, and answers `Deliver`, or `Skip`
  with the messages still owed: the wire's own words.
- Consequences in the spec: `reactors.md` §6; the scenarios and rows of a
  reactor's entry are marked @parked (C-0716, C-0979, C-1291, C-1410, C-1411,
  C-1413, C-1439, C-1441, C-1462, C-1463, C-1802, C-1803). C-1456, C-1466 and
  C-1210 speak of a projector's.

**14.223 A handler's message to a stream that is over leaves a dead letter, and
holds nothing up.** The owner's rulings, 2026-12-29 (396, 748 to 750, 752). Replaces what
14.177 and 14.217 had of it: an alert or a log line, and no dead letter.
- A command, a fact or a compensation that a policy or a reactor sends to an ended or
  a deleted stream is a bug, not a failure that may pass. The event that led to it is
  dead-lettered at once, with an alert, and is not tried again.
- The handler goes on with the stream's next event. A dead letter holds up what
  follows for the sake of the order, and a stream that is over takes nothing. Every
  other cause holds up the stream as before.
- There is one dead letter for each event and handler. Its reasons are always a list
  (`DeadLetterFailure.reasons`, 754), with one entry for each target that was over (C-2521), and it holds no copy of a message. It can
  be put back as any other.
- A delete still comes through: an ended stream is deleted, a deleted one is done
  already, and every handler is told, also where a dead letter holds its stream.
- A target that never existed is no such case: its first message starts it, and its
  logic decides. Cost, accepted: a fact with a wrong key starts a new stream unless
  its author checks.
- Consequences in the spec: rule BUS-STUCK-008, split from BUS-ORDER-003; scenarios C-1465, C-1487, C-1713 and
  C-2451 changed, C-2504 to C-2507 new; `dead-letters.md` §1, §4, §5 and §7,
  `command-handling.md` §3, `policies.md` §2, §4 and §5, `bus-interface.md` §5 and §6,
  `event-receivers.md` §3, `diagnostics.md`, `pipeline.md`, `reason-keys.md` §10.29
  and §10.79, the site's error-recovery, DLQ and fact pages.
- An operator can throw a dead letter out, one at a time, by its id (396):
  `DeadLetterQueueService.DiscardDeadLetter` (753), rule MANAGE-DISCARD-001,
  C-2508; C-1029, C-1031 and C-1903 have rows for it. Only the entry and its alert go;
  a stream that waits still waits.

**14.224 The ingester hands its facts in, and its coordinator buffers them.** The
owner's rulings, 2026-12-29 (744, 747 to 750, 752, 753). Closes the ingester's half of 14.173,
whose Q8 to Q13 fall with its draft. Amended by 14.234: the program's side.
- The program opens the source and calls its coordinator with the fact, the record's
  own id and the place in the feed. The coordinator saves them in one write in the ingester's
  own database, confirms, and sends on by gRPC in the feed's order. Not a pull by the
  coordinator, and no command bus.
- It is a buffer and no record: a fact is removed once its aggregate has answered.
- A target that is away stops no taking in. A bad fact holds the sending of its feed, and
  taking in goes on; while its feed waits for it, its dead letter cannot be thrown out, since it
  is the only copy (333, 753). Without a feed it can be, and what waits behind it goes on `[proposed]`. One to a stream that is over leaves a dead letter at once, and the
  feed goes on.
- Accepted costs: each fact is written twice; a bad one is known only after the source was
  told that it is done; the buffer is limited by the database alone.
- Consequences in the spec: `ingest.proto` (`IngestService`), `AngzarrDeadLetter.rejected_fact`,
  `ANGZARR_REASON_DEAD_LETTER_ONLY_COPY`, all `[proposed]`; `ingesters.md`; rules
  INGEST-TAKE-001, INGEST-FEED-001, INGEST-SEND-001, INGEST-STUCK-001 and INGEST-CALL-001;
  C-1297 to C-1301 rewritten, C-2509 to C-2520 new; all parked until built.
- The ingester knows what came in (the owner, 785: "because it should"; the library's side as
  well). Its database keeps the fact_id of each fact, written with it, and never the
  content. A repeat is confirmed and not sent, whichever stream it names, and `IngestResponse.outcomes` says
  so of each fact, in `DeliveryOutcome`'s words. `[proposed]`: 30 days, the host's to set, for
  ever included; an operator who throws out a fact's dead letter has its id forgotten.
- An id names one fact among all that an ingester hands in, whatever its type and whichever feed it
  comes from (the owner, 791), as it does for an aggregate: were the type a part of it, two facts of two types with one id would both be confirmed, and the second be lost
  in the stream that they share. C-2590 to C-2595.

**14.225 A program whose handler declares deletes does not start in a build that
cannot delete.** The owner's rulings, 2026-12-29 (762, 764). Replaces a delete that
such a build does not send, with a line in the log.
- It is found at the start, before any event: the start is refused with
  `ANGZARR_REASON_DELETES_NOT_ENABLED`, which names the handler. Not a dead letter for
  each such event: a program that can never do what it declares is wrong from the start.
- Cost, accepted: such a program does not run in an ordinary build at all, though all
  else in it would work.
- A target in another process that cannot delete is found only when the delete
  arrives: the event leaves a dead letter (C-1713).
- Consequences in the spec: HANDLER-DELETE-002 keeps what goes last, HANDLER-DELETE-003
  is new, C-1349 changed; `bus-interface.md` §7.1, `reason-keys.md` §10.96.

**14.226 Each setting may be given by an environment variable, which goes before the
file, as the file goes before the default.** The owner's rulings, 2026-12-26 and
2026-12-29 (548, 766, 767, 771), after the twelve-factor app
(<https://12factor.net/config>).
- No file is needed; in a pod there is none.
- A variable's name is made from the setting's key: `retry.max_retries` is
  `ANGZARR_RETRY_MAX_RETRIES`, and `dir` of the component `player` is
  `ANGZARR_COMPONENT_PLAYER_DIR`. No list of names is kept beside the settings.
- A value that a setting cannot take keeps the application from starting; the error
  names the variable, and not what it held, also where the fault is found only when
  the setting is used. So do two components whose names give the same variables
  throughout; where only some are the same, one that is set does `[proposed]`. A
  variable that names no setting is only warned of: Kubernetes adds such by itself.
- An empty variable counts as not set. A variable adds no component and removes none.
- angzarr's libraries read no environment: the author's `main` hands it over.
- Cost, accepted: names are long, and a misspelt one is found only in a warning.
- `[proposed]`: a list is written as in the file, in one line; a relative path counts
  from the file's folder, also where there is no file; a child process does not inherit
  the variables that its parent took a setting from; what the author says in code goes
  before both.
- Consequences in the spec: `configuration.feature` is new (PLATFORM-CONFIG-001 and
  -002, C-2540 to C-2543).

**14.227 An event book is a cover and pages, and a policy and a projector
get the events of one delivery in one gRPC stream.** The owner's rulings of
2026-12-29. What he was not shown is marked `[proposed]`. Amends 14.202,
and of the ruling of 2026-12-27 on gRPC streams (605) the part on policies and projectors.
- `EventBook.next_sequence` goes. Sequences are consecutive integers, so whoever is given
  events counts. Nothing sends a number that its receiver can work out.
- What counting does not tell is found by asking: a read of a part that is empty does not say whether
  the stream has nothing there yet or was deleted. The same read with no upper end
  does. A read by time that is empty gives no sequence at all.
- `StreamHead.last_sequence` and `MovedOn.next_sequence` stay: whoever gets them was given
  no event to count from.
- `[proposed]` An event that cannot be upcast is named, on a subscription, by its own sequence:
  its page has that and no body.
- `EventBook.snapshot` goes too. `Handle` and `Record` send the snapshot as a part of
  their own, and no query was ever answered one. The cost: a reader of a long stream folds all
  of it.
- `pages` keeps its field number and the two that go are reserved: a book that was
  stored in the earlier form is still read.
- Business logic has handled what it was given once its answer is there whole, whether or
  not its call then ends properly; that holds for an aggregate's answer too (PLATFORM-CALL-002).
- `React` and `Project` answer each event in a stream that begins with the cover: the missed
  events in order, then the one that came. The next is sent only once the last is handled. An
  author's function takes one event, as before (149, 240). A reactor keeps a
  stream for each event, for its verdict.
- Not chosen: sending ahead of the answers, which would leave open what a crash was a try of;
  a function of the author's that takes a whole book.
- Consequences in the spec: `handler-contract.md` §1, §9 and §9.1, `projectors.md` §1, `policies.md` §1 and
  §6, `event-receivers.md` §2.1 and §6, `queries-and-subscriptions.md` §1 to §4, `snapshots.md`
  §5, `upcasting.md` §5, `bus-interface.md` §16, `component-options.md` §16; `EventBook`, `EventPage`,
  `ReactRequest`, `ReactResponse`, `ProjectRequest`, `ProjectResponse`. Scenarios C-0402, C-0840,
  C-0958, C-1516 and C-2121 changed, C-2361 and the title of PLATFORM-CALL-002 changed,
  C-2570 to C-2574 new, C-0119 retired, and `[proposed]` C-0403 to C-0406, C-0408 and
  C-0556.

**14.228 An operator may delete a stream of an aggregate that the application has
given up.** The owner's ruling, 2026-12-29 (774).
- It is the same call as for any other stream, in a build that can delete, and the
  handlers of the program that is asked are told. Otherwise the events of a component
  that was taken out could never be removed.
- Cost, accepted: no business code is asked first, as there is none.
- Cost, accepted with a plain warning (596): a program cannot tell an aggregate that was
  given up from one that it lacks itself, as an older copy in a release does or a build
  without the component. Asked, such a program deletes the stream, and a handler that only
  another program has is not told until a catch-up. So the newest, full program is to be
  asked.
- `[proposed]`: an aggregate counts as given up when no component has it, here or in
  another process, and the store has the stream that is named. Where the store has none,
  the call is refused as before, since the name may be mistyped; for a root that never
  existed the answer is the same. Nothing is declared: a list of old aggregates would be
  one more thing to keep.
- `[proposed]`: an operator's call alone does it, not a handler's delete, and there is
  no such call to end the stream.
- Consequences in the spec: C-2575 and C-2576 are new, under AGG-DELETE-001, whose title stays;
  `bus-interface.md` §7, `admin.md` §1.

**14.229 A broker carries events alone.** The owner's ruling, 2026-12-29 (742),
which ends the command bus.
- Events go over one interface to a broker, NATS's JetStream or RabbitMQ. Whatever
  wants an answer goes by gRPC, everywhere: commands, facts, deletes and questions.
- There is no command bus over plain NATS. What its scenarios held and gRPC has as well, C-2300,
  C-2301 and C-2303 hold over gRPC `[proposed]`; C-2302 and C-2304 are retired, their ids never
  reused (C-2102, C-1120 and C-1199 hold the like).
- Refused: both, one job each. It was the easy choice, and RabbitMQ has no counterpart
  to it, so an application's broker would have decided how its commands travel.
- Cost, accepted: a program without an address cannot be called. It follows events, and
  sends by gRPC.

**14.230 A broker's message says the format of its business message in a header.** The
owner's ruling, 2026-12-29 (743), which has 612 and 620 built for brokers.
- One header for NATS and RabbitMQ alike, `angzarr-format` `[proposed]`. A message that
  names none is protobuf.
- A header that disagrees with the event is a damaged message: nobody is handed it, and
  the broker is asked for it again `[proposed]`.
- Consequences in the spec: `distributed-transport.md` §4; C-1483 has a row for it,
  C-2503 is new.

**14.231 An upcaster is a second sidecar, any component may have one, and none is asked for
nothing.** The owner's rulings, 2026-12-29 (745, 769).
- A pod has up to three containers: business logic, coordinator, upcaster. The
  upcaster stays a helper without a coordinator, and belongs to one component.
- A component of any kind may have one. A handler's is for the events that waited in a
  broker while its new release came, which it would else pass over without a word.
- An event whose type no rule takes is not sent to an upcaster, nor decoded and encoded
  for one, on any path: a command's history, a read, a publishing, a handing to a handler.
- Refused: aggregates alone.
- Consequences in the spec: rule PLATFORM-UPCAST-001; `upcasting.md` §1, §2 and §8;
  C-2522 to C-2526. An ingester has none `[proposed]`.

**14.232 A handler's delete goes where its commands go, and the coordinator that deletes is an
image of its own.** The owner's rulings, 2026-12-29 (755, 759). Replaces the half of the
ruling of 320 that put it at the admin address.
- Between programs a handler's `DeleteStream` is taken at the address for commands and
  facts, and only where it names the handler and the event that led to it. That sorts
  calls and protects nothing: a caller can write the field. An operator's stays at the
  admin address.
- The coordinator comes as two images. The ordinary one cannot delete; the other is picked
  by one line in the chart, with a warning beside it.
- Cost, accepted: with that image, whoever may send an aggregate commands can delete its
  streams too, so the warning names both ports. Two images are built, tested and published.
- Consequences in the spec: `distributed-transport.md` §1, `admin.md` §2.7.

**14.233 `[proposed]` A handler fed by a broker looks for a compensation only where there may be
one.** Refines the rule of `policies.md` §5 that it always looks.
- Before a compensation is sent, the handler notes it in its own store, beside its position,
  on condition that the position still stands; the write that moves the position clears it.
  Note and position are read together just before each try of a command. If the position
  moved, the copy drops its work: the other's write took the note with it. The source is
  asked if the note is there, or if the event was read at the source.
- Why: a look before each command asked the source once for every command, and held a new
  event's command back while the source was away.
- Not "handed the event before", saved at the start of each event: it costs a write for each event, and
  the refusal is the rare case.
- Cost, accepted: one local read for each try of a command, one local write for each refusal
  that is compensated.
- Known limits, accepted: two copies whose command and refusal cross; a compensation that
  lands after the event was handled again; a source stream deleted meanwhile; a store that
  lost the note, by a restore, an export and import, or an upgrade from a release without it.
- Consequences in the spec: `policies.md` §5, `event-receivers.md` §1 and §4.1. No scenario changes:
  C-2252, C-2299 and C-2381 say what holds, not how it is known.

**14.234 The ingester's program is its author's own, and calls by a generated client.** The
owner's ruling, 2026-12-29 (784). Amends 14.224.
- angzarr calls nothing of an ingester and gives its program no form. The generator makes a
  client from the declaration, with one function for each fact, in the form of the aggregates'
  client. Not one function of the author's that angzarr calls: a web server and many tasks at
  once do not fit in it.
- The place that a feed moves on to is said before the fact, so that a feed's call is the
  same as any other's. It is saved with the fact.
- The id is as in the aggregates' client (307, 308): required, unless the fact's type marks
  the parts of one.
- One fact in one save, by the client; the service takes several, so that the client may too one
  day without a change to the wire. Accepted cost: a long file is taken in more slowly, and
  the first of two facts from one record does not keep the feed's order.
- `send` answers with `DeliveryOutcome` whether the fact was taken in or was known (785); both
  are Ok. An answer that does not say it of each fact is an error `[proposed]`. The client
  keeps no list of its own: a restart would lose it, and copies would not share it.
- Whoever runs the program starts it again after an error, and nothing tries a feed again by
  itself.
- Consequences in the spec: `ingesters.md` §1 to §3; C-2511, C-2513 and C-2518 reworded.

**14.235 An ingester's pod is its author's program beside a coordinator.** `[proposed]` Follows
14.224 and 14.234.
- The program serves its descriptor and gRPC health on the socket that every component's has,
  and calls `IngestService` on a second one, `ANGZARR_COORDINATOR_SOCKET`. Not one socket for both: each
  is made by whoever answers on it, and a coordinator is started before the program.
- The coordinator learns from the descriptor that its component is an ingester. Not from a
  setting or the chart, which would say it a second time and could say something else.
- Its socket is there before that, and a call waits. Refused, a program that is well would end and be
  started again, each time after a longer pause.
- It needs no broker. A coordinator that was given neither a broker nor that socket says so at
  once; with the socket alone, it says so once its program is not an ingester.
- Accepted: health says that the program answers, not that it reads its source. Kubernetes has no
  better answer, and a report of the program's own would be one more thing to write and to trust.
- Consequences in the spec: `ingesters.md` §4 and §6; C-2519 is no longer parked.

**14.236 A copy that stands takes up what another left for the handlers inside the program.** The
owner's ruling, 2026-12-30 (788). Amends 14.206 for a store that other copies use, and 697 ("no timer").
- The look that sends to a broker what a copy left (rulings 727 and 728) is each handler's too:
  every 10 seconds, 256 streams at a time, taken up at the second look that finds the same event waiting.
- Only where other copies may use the store. The store says so itself: `Store::is_shared` `[proposed]`.
  A file has one copy, so there is no look and no timer.
- A reactor without a broker records its start on such a store, and a policy notes there that it
  compensates: another copy may be at the event `[proposed]`. The cost: a small write before each act, a read
  before each try of a command, and, after a crash, a wait until the start has run out, for a
  single copy as well.
- A suspended handler's streams are not opened, and go on by themselves after the resume. A dead letter is
  not tried by the look.
- Not a lease for each stream, nor a sign of life of each copy: either is a write all the time.
- Accepted: what waits behind 256 others waits 20 seconds longer; logic slower than some 20
  seconds is run by the second copy too; twice the tries and alerts while a target is away.
- Consequences in the spec: `bus-interface.md` §2.4, `reactors.md` §6, `policies.md` §5,
  `event-receivers.md` §1.2 and §4.1; C-2596, C-2597 and C-2598 new;
  the titles of BUS-RUN-005, BUS-STUCK-004, MANAGE-RESUME-001 and HANDLER-DELETE-001 (792).

**14.237 The only copy of a fact is thrown out only by who says so.** The owner's ruling,
2026-12-30 (821). Amends 753.
- `DiscardDeadLetter` of a fact that its feed waits for stays refused by default. The refusal
  names the fact's type, stream and id. With `lose_only_copy` `[proposed]` the fact goes with its dead letter, and the feed goes on.
- One line at WARN for each fact so lost, never with its content.
- Not three steps over the end or the delete of its stream: they cost the stream, and fail where there is none yet, or
  its aggregate has left.
- Accepted: somebody in a hurry can lose a payment for good.
- Consequences in the spec: `ingesters.md` §5, `dead-letters.md` §5, `reason-keys.md` §10.97; C-2599 new;
  the title of INGEST-STUCK-001 `[proposed]`, and that of MANAGE-DISCARD-001, in the owner's words (843).

**14.238 A component is configured by its one name, and says itself what it is.** The owner's
rulings, 2026-12-31 (880 and 887). Amends 14.157.
- An application's configuration has one entry for each component, under the component's own
  registered name. A child with another name is refused with
  `ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT`, which now names both: `described_component` `[proposed]`.
- The entry of a program of its own has its whole launch command; one without runs inside the
  application. So `EMBEDDED_REASON_LANGUAGE_NOT_LOADED` and `EMBEDDED_REASON_NO_LAUNCH` are gone.
- The entry says neither language nor kind: the description does. So
  `ANGZARR_REASON_CONFIGURED_NOT_REGISTERED` has no `component_kind` any more `[proposed]`.
- The scheduler's component is `agg-scheduler`. Its streams keep the name `scheduler`: no stored
  record holds the component name of an aggregate.
- Consequences in the spec: `child-protocol.md` §7 and §9, `component-options.md` §14,
  `reason-keys.md` §10.42, §10.48, §10.49 and §11.4.
