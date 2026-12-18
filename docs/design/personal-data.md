# Personal data: shredding an aggregate

**Status:** draft (decision 14.178), built on decision 14.115, the claim
check and its encryption layer (`docs/design/claim-check.md`, a draft
on branch `spec/claim-check-shred`, not yet on main). The owner's rulings
of 2026-12-07/08 (14.115) and 2026-12-18 (this decision) are normative;
every item marked **OPEN** is undecided, and where a scenario needs a side
the draft takes the recommended one, marked so. No proto is written here:
the messages, fields and keys named are proposals. The scenarios are
`features/coordinator-contract/shred_request.feature`.

Forgetting is one of three operations on history, each separate and each
independent of the others (the owner's ruling, 2026-12-18):

| Operation | What it does | History | Build |
|---|---|---|---|
| **Ending** one stream (decision 14.177) | appends `EditionEnded` | kept | every build |
| **Purge** (decision 14.68, as amended) | deletes a stream's events, appends `StreamClosed` | deleted | the `purge` feature only |
| **Shredding** (14.115; this decision) | destroys one aggregate's keys, appends `Shredded` | kept, its claimed payloads unreadable | every build |

History is ended, superseded or shredded, never deleted (P5 and P6,
decision 14.138).

## 1. The unit is the aggregate

The owner's ruling, 2026-12-18: a shred erases one aggregate, `(domain,
root)`, in every edition at once, as 14.115 specifies. What 14.115 already
covers is not repeated here: the `claimed` event option, the `ClaimCheck`
and its blob, the per-aggregate keys (a versioned data key that
encrypts with XChaCha20-Poly1305, and a digest key for the HMAC-SHA-256
digest; no elliptic-curve cryptography),
the `Shredded` tombstone as the authority on a shred, the shred's order,
the typed read outcomes, a shredded aggregate refusing every input, and
the outbox entries and dead letters of the aggregate removed.

This decision adds the modelling rule that makes an aggregate the right
unit (§2), the shred request (§3), what readers see (§4), the derived
copies (§5), the key store port (§6), searching and roots (§7), and the
interactions (§8).

## 2. The modelling rule: personal data lives in its person's aggregate

Normative modelling guidance (the owner's ruling, 2026-12-18):

- **A person's personal data (PII) lives in that person's own
  aggregate**, the one whose keys a shred destroys. Its event types that
  carry PII are `claimed`, so the payloads sit encrypted under that
  aggregate's keys.
- **Everything else refers to the person by root id, never by a copy.**
  Another aggregate's events and state, a process manager's events and
  state, a command or fact sent to another aggregate, a read model's keys,
  and an integration event carry the person's root, not their name, email
  or address.
- **The root is opaque.** A person's aggregate is rooted at a minted UUID,
  never at a value derived from their data (§7).

This rule is why a per-aggregate key suffices: when every copy of a
person's data is under their aggregate's keys, destroying those keys
forgets the person, and the references left elsewhere are opaque ids that
point at nothing readable.

**The accepted cost (the owner's ruling).** A person whose data sits in
a stream shared with others (a conversation between two people, a joint
account whose events name both) cannot be erased without erasing that
whole stream, and with it the others' data. Avoiding that is the
application's modelling concern: keep each person's data in their own
aggregate, and let the shared stream hold roots.

Whether the generator enforces the rule is OPEN Q5.

## 3. The shred request

A shred is asked of the aggregate's own coordinator, which owns its
events (OPEN Q2, the draft's side): proposed
`StreamAdminService.Shred`, permission `shred-stream` (admin.md §1);
in angzarr-embedded, the internal admin API (admin.md §3). It is where
14.115 leaves "where a shred is invoked" open.

```text
  ShredRequest  { aggregate (required); root (required);
                  erasure_request_id (string, optional: the caller's
                    reference, e.g. a data-subject request's, kept verbatim);
                  correlation_id (optional, identity-and-streams.md §6.2) }
  ShredResponse { cover (aggregate, root; no edition);
                  outcome SHREDDED | ALREADY_SHREDDED;
                  tombstone (the Shredded event's EventRef in main);
                  erasure_request_id }
```

- **A root, never one edition's stream.** The keys are the aggregate's in
  every edition (14.115 §10), so a request naming an edition is
  INVALID_ARGUMENT: one edition's version of a stream cannot be shredded
  alone.
- **The order is 14.115's**: append `Shredded` to main's stream (the
  commit point), the key store's handler destroys the keys, every
  projection, snapshot store and cache drops what it derived. The call
  answers OK once the tombstone is appended and the keys are destroyed.
- **Idempotent.** An aggregate already shredded answers OK,
  `ALREADY_SHREDDED`, its existing tombstone, writing nothing.
- **Failures.** INVALID_ARGUMENT (aggregate or root unset, an edition
  named); PERMISSION_DENIED, the status alone; NOT_FOUND (no stream of the
  aggregate at that root); FAILED_PRECONDITION for a domain under the nil
  protection, which cannot shred (14.115 §7), proposed
  `ANGZARR_REASON_SHRED_UNPROTECTED`, nothing written; UNAVAILABLE
  `ANGZARR_REASON_STORE_UNAVAILABLE` or
  `ANGZARR_REASON_KEY_STORE_UNAVAILABLE` (proposed), and the caller calls
  again: the tombstone, once appended, makes the repeat finish the keys.
- **Correlation** follows identity-and-streams.md §6.2 (the owner's
  ruling, 2026-12-18): the tombstone's `EventMeta.correlation_id` is the
  caller's correlation_id when supplied, verbatim; otherwise the
  coordinator sets it before the write, as it sets a client command's.
  The caller's erasure-request id is kept: on the tombstone (proposed
  `Shredded.erasure_request_id`, OPEN Q3), in the answer, and in the
  security log. A purge made for the same erasure (a separate operation,
  in a build with purge) takes the same correlation.
- **The security log** records who asked, when, the cover and the
  erasure-request id, never in the data (decision 12.3,
  identity-and-streams.md §8).
- **Shredding needs no purge.** It works in the default build, which has
  no purge, and it ends and purges no stream.

## 4. What readers see after a shred

14.115's typed reads apply; this section says what business code is
handed.

- **Claimed pages are passed over**, counted, never handed to business
  code, an upcaster or a delivery (14.115 §9): no payload, no erased-field
  marker, because the whole payload is gone.
- **The tombstone is handed** to every event handler following the
  stream, in order, in the page's `meta_event` arm, as `EditionEnded` is:
  it is the shred's notice (§5).
- **Clear pages stay readable.** An event type of the aggregate that is
  not `claimed` keeps its payload after the shred. Under §2 such a type
  carries no PII; whether a domain should claim every type is OPEN Q4.
- **No input is taken again** (14.115 §10,
  `ANGZARR_REASON_AGGREGATE_SHREDDED`); a person who returns is a new
  root.
- **Upcasting.** An upcaster is handed only pages that opened; a passed
  over page and the tombstone are never upcast.

## 5. Derived copies

- **Snapshots** of a domain with a claimed type hold `claimed_state`
  (14.115 §2); after the shred it does not open, and the aggregate takes
  no input, so no state is folded again. The snapshot store drops the
  aggregate's snapshots in its handler of the tombstone.
- **Process manager streams** are rooted at a correlation, never at a
  person (decision 14.118), and a shred of a person's aggregate does not
  reach them. Under §2 a process manager holds the person's root, never a
  copy of their data; a process manager's state or event that copies PII
  is a modelling error the shred cannot repair.
- **The outbox and dead letters.** 14.115 removes the commands kept for
  the shredded aggregate (an outbox entry or a dead letter bound for it,
  in every edition). A dead letter of another component's event that
  names the root is kept: under §2 it holds the root, not the data.
- **The state cache** of every runtime drops the aggregate's state at the
  tombstone.
- **Read models** hold plaintext outside angzarr's reach. The tombstone is
  their notice: a projector is handed it in order and drops the rows it
  keyed by the root, in the same commit as its position (a projector
  keeping its own position, decision 14.172, does it in its own
  transaction). A rebuild after the shred reads nothing of the aggregate.
  Read-model keys are roots, never PII (§2).
- **Outside sinks** (exports, warehouses, integration events) are the
  application's; 14.115's known gap (a registry with a purge procedure
  per sink) stands. The tombstone reaches them through a projector or
  reactor that forwards it.

## 6. The key store port

14.115 names a KeyStore port and leaves key storage and wrapping open.
This decision places it: the key store is a host-given capability, so it
is ONE trait, in angzarr-ports (the IoC rule), with a conformance suite
there. Proposed operations, per aggregate `(domain, root)`:

```text
  create_if_absent(aggregate) -> Keys { dek_version, dek, digest_key }
  dek(aggregate, version)     -> Key | Shredded | Missing | Unavailable
  digest_key(aggregate)       -> Key | Shredded | Missing | Unavailable
  shred(aggregate)            -> Shredded | Unavailable   // idempotent; marks SHREDDED, destroys every version and the digest key
  state(aggregate)            -> Active | Shredded | Unknown | Unavailable
```

- **Create-if-absent under a race**: two coordinators read back the one
  record that won.
- **A missing record is never a shred** (14.115's `Pending(KeyMissing)`).
- **Not in the event store's database**: its backups would restore the
  keys a shred destroyed. The key store's own backups are re-shredded from
  the tombstones (14.115 §10).
- **The key-encryption key is the host's** (a KMS, a secret store): the
  port speaks plain keys or wrapped records, OPEN Q7.
- **angzarr-sealed** (in the code repository) holds today's wrapping
  (`wrap`, `unwrap`, `WrappedKey`) and its shred test; it is rewritten to
  14.115's symmetric suite (task pesky-commerce), OPEN Q6.

## 7. Searching, and roots derived from personal data

- **Searching by a personal value** (find the player by email) is a read
  model's: an email-to-root lookup, kept by a projector of the person's
  aggregate and dropped on its tombstone. No searchable form of PII is
  stored in another aggregate's events.
- **A root derived from PII breaks §2.** `compute_root("player",
  "alice@example.com")` is an unkeyed UUIDv5 of the email: anyone holding
  a candidate email recomputes it and confirms it. The root is the handle
  §2 copies everywhere (other aggregates, process managers, read-model
  keys, dead letters), and it survives a shred and a purge (both keep the
  stream): pseudonymous personal data under GDPR Recital 26. So a person's
  aggregate is rooted at a minted UUID, and a natural-key lookup goes
  through the read model above. Whether the generator enforces it is OPEN
  Q8.

## 8. Interactions

- **Purge.** Independent. A purge deletes a stream's events and appends
  `StreamClosed`; it does not destroy keys, and its stream takes input
  after it. A shred deletes no event and is terminal. An erasure wanting
  both makes both calls, under one correlation (§3).
- **Ending (decision 14.177).** Independent. An ended stream's claimed
  payloads read until a shred; a shred ends nothing. An ended stream may
  be shredded.
- **Editions.** A shred covers every edition (14.115 §10); an edition
  forked before the shred is refused input too.
- **Store transfer.** `angzarr-store-transfer` moves events as stored:
  claim checks, the tombstone included, never a key. Blobs move by
  14.115's backend migration, keys by the key store's own migration, the
  host's. A shredded aggregate's tombstone travels, so it stays shredded
  in the target. A target without the source's keys reads
  `Pending(KeyMissing)`, never shredded.
- **Wire versioning.** Claim checks and tombstones are spec messages and
  cross a proto generation as any row (decision 14.130).

## 9. Prior art

- Axon Data Protection: fields encrypted under a key the
  `@DataSubjectId` names, the key deleted to forget
  (https://docs.axoniq.io/axon-framework-reference/5.1/data-protection/annotations/).
  Axon keys per subject field; angzarr keys per aggregate and makes the
  aggregate the subject by the §2 rule.
- Mathias Verraes, "Forgettable Payloads"
  (https://verraes.net/2019/05/eventsourcing-patterns-forgettable-payloads/):
  the payload out of line, forgotten there. 14.115's claim check is this
  pattern, encrypted.
- Marten's event masking (https://martendb.io/events/protection.html):
  stored events rewritten. Not taken: angzarr never rewrites an event.
