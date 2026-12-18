# Personal data: crypto-shredding

**Status:** draft (decision 14.178). The owner's rulings of 2026-12-18 are
normative; every item marked **OPEN** is undecided, and where the draft
needs a side to state its scenarios it takes the recommended one, marked
so. No proto is written yet: the messages and options named here are
proposals, written once the OPEN items that shape them are ruled. The
scenarios are `features/coordinator-contract/personal_data.feature`.

Forgetting a person is one of three operations on history, each separate
and each independent of the others (the owner's ruling, 2026-12-18):

| Operation | What it does | History | Build |
|---|---|---|---|
| **Ending** one stream (decision 14.177) | appends `EditionEnded` | kept | every build |
| **Purge** (decision 14.68, as amended) | deletes a stream's events, appends `StreamClosed` | deleted | the `purge` feature only |
| **Shredding** (this decision) | destroys one data subject's key | kept, unreadable where personal | every build |

History is ended, superseded or shredded, never deleted (P5 and P6,
decision 14.138). Shredding is the erasure approach: a person's data is
spread across every stream they appear in, and destroying one key forgets
it everywhere at once, rewriting nothing.

## 1. Personal fields

A field of a message is **personal** when its proto field carries the
option `(io.angzarr.v1.personal)` (proposed: FieldOptions 50113, the next
number of angzarr's range after `root`, 50112):

```proto
message PlayerRegistered {
  io.angzarr.v1.UUID player = 1;
  string email = 2 [(io.angzarr.v1.personal) = { subject: "player" }];
  string display_name = 3 [(io.angzarr.v1.personal) = {}];
  uint64 bankroll_after = 4;
}
```

- **Where it may appear.** On a field of an event, of a declared state
  message (aggregate or process manager, decision 14.170), of a command or
  of a fact. Any field type: a scalar, a message, a repeated or map field
  (sealed whole, every element under the one subject), or a oneof member.
  A field inside a nested message is personal by its own option; the path
  is the field numbers from the top message.
- **What it means.** The field's value is stored only sealed under its
  subject's data key (§3) and handed to business code only opened (§4).
- **Marking reaches forward only.** Pages written before a field was marked
  hold it in the clear and a shred does not reach them; nothing rewrites
  them. A field must be marked before personal data is stored in it (P5
  and P6: "to land before personal data is stored"). Unmarking a field
  stores later values in the clear.
- **The generator emits a field map, not crypto.** From the options it
  emits, for each type, the personal field paths and the subject each
  names; the map travels in the component's descriptor (proposed:
  `PersonalField { path, subject_path }` per type), so the coordinator has
  it from registration (14.146: the descriptor is always generated).
  Client libraries carry no cryptography and hold no key.

## 2. Subjects

A **data subject** is the person the data is about, named by a subject id.

- **A subject id is an `io.angzarr.v1.UUID`, opaque.** It is minted
  (UUIDv7) or random, never derived from the person's data: a value
  derived from personal data is itself personal data (§8).
- **The option names it.** `subject` names a field of the same message,
  of type `io.angzarr.v1.UUID`, holding the subject id. Empty names the
  stream's root: the subject is the aggregate itself (a player's own
  stream). Empty is a generation error on a process manager's events and
  state, whose root is a correlation id (decision 14.118), never a person.
  A `subject` naming no field, or a field of another type, is a
  generation error.
- **One subject per field.** Data about two people (a message between
  them) is two fields, each under its subject.
- **Identifiers are not personal data.** A root, a correlation id, a
  command or fact id, an `external_id`, an edition name and a type URL
  stay in the clear in every page, cover, position and dead letter, and
  survive a shred. Keeping personal data out of them is the application's
  modeling rule, as identity is kept out of events (decision 12.3).

## 3. Sealing

- **The cipher is angzarr-sealed's data key** (`DataKey::seal`, `open`):
  ChaCha20-Poly1305 under a 256-bit key per subject, a fresh random 96-bit
  nonce per value, the key id, the algorithm and the caller's data bound as
  associated data. The HPKE half of angzarr-sealed (sealing to a
  recipient's public key) is not used here (OPEN Q9).
- **The associated data binds the value to its place:** the type URL, the
  field path, the subject id and the page's identity (the stream's
  aggregate, root and edition and the page's sequence for an event; the
  stream and sequence for a snapshot; the command or fact id for an input).
  A sealed value moved to another field, subject or page does not open.
- **The stored form.** The field is cleared in the payload and its sealed
  value kept beside it on the page, keyed by field path (proposed:
  `EventPage.sealed`, `Snapshot.sealed` and `CommandPage.sealed`, each a
  `repeated SealedField { path, subject, value }`, `value` the spec's form
  of angzarr-sealed's `Sealed`, OPEN Q9). A ciphertext never sits in a
  field of another type.
- **Where sealing happens: the coordinator** (OPEN Q1, the draft's side).
  It seals after business code answers and before the write; it opens after
  the load and before handing anything to business code, an upcaster or a
  delivery. The store, the bus and every row at rest (events, snapshots,
  the outbox, dead letters) hold the sealed form.
- **The first value for a subject creates its key** in the key store
  (§5), create-if-absent: two coordinators racing both read back the one
  key that won.

## 4. Reading, and the erased-field marker

Opening a page answers one of:

| Key store says | The field | Business code sees |
|---|---|---|
| `ACTIVE` | opened | the value |
| `SHREDDED` | erased | the field's default, and the field's path in the page's erased list |
| no record | **error**, never erased | nothing: the read fails `ANGZARR_REASON_SUBJECT_KEY_MISSING` (proposed) |
| unavailable | retryable | nothing: UNAVAILABLE `ANGZARR_REASON_KEY_STORE_UNAVAILABLE` (proposed) |
| the cipher's check fails | **error** | nothing: INTERNAL, the page does not open |

- **Erased is told from never set.** The page handed to business code
  carries the erased field paths (proposed: `EventPage.erased`, a list of
  paths; OPEN Q4); each client library offers `is_erased(page, path)`. A
  projector, a policy and an upcaster can then write "erased" where the
  value was, never a silent empty string.
- **A missing key is never an erasure.** A lost or misconfigured key store
  must fail loudly; reading it as erased would forget everyone silently.
- **Upcasting.** The coordinator opens before upcasting: an upcaster is
  handed the opened payload and its erased paths, and answers the erased
  paths of its output; a field it fills from an erased one is erased. An
  upcast is never stored, so nothing is sealed again.
- **An aggregate's fold** sees erased fields at their defaults with the
  marker, as every reader does. A command handled after a shred decides on
  state that no longer holds the subject's data.

## 5. The key store: a host port

The key store is a host-given capability, so it is one trait, in
angzarr-ports (the IoC rule: a capability the host gives has one trait,
never a crate's own). Proposed shape:

```text
  SubjectKeys
    key_for_seal(subject)  -> (key_id, DataKey) | Shredded | Unavailable
        // create-if-absent; Shredded refuses (§6.3)
    key_for_open(subject, key_id) -> DataKey | Shredded | Missing | Unavailable
    shred(subject)         -> Shredded { had_key } | Unavailable
        // idempotent; a subject never seen is recorded SHREDDED
    state(subject)         -> Active | Shredded | Unknown | Unavailable
```

- **angzarr-sealed is the reference wrapping.** A key store may keep each
  data key as a `WrappedKey` under a key-encryption key (`wrap`, `unwrap`),
  the KEK the host's (a KMS, a secret store): shredding erases the subject's
  wrapped record, and its test `shredding_the_wrapped_record_leaves_the_sealed_value_unrecoverable`
  is the property. Whether the port speaks wrapped or unwrapped keys is
  OPEN Q11.
- **Not in the event store's database.** A key kept where the event store
  is backed up is restored with it, and the shred undone. The key store's
  backups are its own, and a restored one is shredded again from the
  shred records (§6.2).
- **Every edition shares the one key store.** A subject's key is the
  subject's, not a stream's or an edition's: a shred erases them in every
  edition at once, and an edition forked before the shred reads its pages
  below the fork (main's) erased too.
- **The coordinator's key cache** holds opened data keys in memory for a
  bound the host sets (with the host's clock, never a crate's own), and
  drops a subject's key at its shred notice (§6.2). The bound is how long a
  coordinator that missed the notice can still open.
- **A conformance suite** in angzarr-ports holds every key store to it:
  create-if-absent under a race, shred idempotent, a shredded subject never
  answering a key, a missing record never answering shredded.

## 6. The shred

### 6.1 The request

An admin operation (admin.md §1, proposed: `PersonalDataAdminService`,
permission `shred-subject`, and `GetSubject`, permission `read-subjects`):

```text
  ShredSubjectRequest  { subject (UUID, required);
                         erasure_request_id (string, optional: the caller's,
                           a data-subject request's reference, kept verbatim);
                         correlation_id (optional, identity-and-streams.md §6.2) }
  ShredSubjectResponse { subject; erasure_request_id;
                         outcome SHREDDED | ALREADY_SHREDDED;
                         had_key (false: no value of the subject was ever sealed);
                         shredded_at (the shred record's time) }
```

- **Served** by every runtime that seals, since the key store is the
  deployment's (any coordinator holding the port; the admin application
  forwards to one, admin.md §2); in angzarr-embedded, the internal admin
  API (admin.md §3).
- **Idempotent.** A subject already shredded answers OK,
  `ALREADY_SHREDDED`, writing nothing. A subject never seen is recorded
  shredded, so a later value for it is refused (§6.3).
- **Failures.** INVALID_ARGUMENT (subject unset); PERMISSION_DENIED, the
  status alone; UNAVAILABLE `ANGZARR_REASON_KEY_STORE_UNAVAILABLE`, or the
  event store's `ANGZARR_REASON_STORE_UNAVAILABLE`, and the caller calls
  again: a shred answers OK only once the key is destroyed.
- **Correlation** follows identity-and-streams.md §6.2 (the owner's ruling,
  2026-12-18): the caller's correlation_id when supplied, verbatim;
  otherwise the coordinator sets it before the write, as it sets a client
  command's. The erasure-request id is kept: on the shred record, in the
  answer and in the security log. A purge made for the same erasure (a
  separate operation, in a build with purge) takes the same correlation.
- **The security log** records who asked, when, the subject id, the
  erasure-request id and the outcome, never in the data (decision 12.3,
  identity-and-streams.md §8). The subject id there is pseudonymous; the
  security log's retention is the deployment's.

### 6.2 The shred record, the commit point

**OPEN Q2, the draft's side:** the shred is recorded in the event store
before the key is destroyed, as the subject's erasure record: a framework
meta-event (proposed: `MetaEvent.subject_shredded`, `SubjectShredded {
erasure_request_id }`) appended to a framework stream rooted at the subject
id. The order:

1. Append `SubjectShredded`: the commit point.
2. Destroy the subject's key in the key store (`shred`).
3. Every coordinator drops the subject's key from its cache, and its state
   cache drops states holding the subject's fields; every projector
   declaring it forgets subjects is handed the record (§7).

Each step is idempotent. A crash between 1 and 2 is completed by the next
call or by the record's handler at the next catch-up. A key store restored
from a backup taken before the shred is shredded again when the records
are handled; a record whose subject's key is `ACTIVE` is an inconsistency,
alerted. The record holds the opaque subject id and the caller's
erasure-request id, never personal data.

### 6.3 After the shred

- **Nothing is deleted, ended or purged.** Every stream that held the
  subject's fields keeps its events and takes input as before.
- **A new value for a shredded subject is refused** (OPEN Q3, the draft's
  side): an answer sealing a field for a `SHREDDED` subject fails the
  write, FAILED_PRECONDITION `ANGZARR_REASON_SUBJECT_SHREDDED`; a person
  who returns is a new subject id.
- **Shredding needs no purge.** It works in the default build, which has
  no purge.

## 7. Derived copies

- **Snapshots** seal a declared state's personal fields like an event's
  (snapshots.md). A snapshot holding a shredded subject's field is not used
  (OPEN Q5, the draft's side): the stream is folded from its start, as with
  no snapshot (snapshots.md §3), and the next snapshot taken replaces it.
- **Process manager streams** are aggregates' streams in this respect: a
  process manager's events and state seal their personal fields, each
  naming its subject explicitly (§2).
- **Commands and facts** seal their personal fields wherever the framework
  keeps them (the outbox, a dead letter, a waiting input). A dead letter
  replayed after a shred is handed its erased fields as erased.
- **Read models hold plaintext.** What a projector wrote outside angzarr is
  out of angzarr's reach. A projector declaring that it forgets subjects
  (proposed: `ProjectorDecl.forgets_subjects`) is handed each
  `SubjectShredded`, in its order, and drops what it derived for that
  subject in the same commit as its position (OPEN Q6, the draft's side).
  A projector rebuilt after a shred reads erased fields and so writes none
  of the subject's data again.
- **Outside sinks** (exports, warehouses, integration events, P4) are each
  the application's: the shred record is their notice, through a projector
  or reactor that forwards it.
- **A state field derived from personal data** (a hash, an initial) must be
  marked personal itself; the framework cannot see a copy that is not.

## 8. Searching, and personal data in roots

- **Searching by a personal field** (find the player by email) is a read
  model's: the projector keeps the lookup and forgets the subject's rows on
  the notice (OPEN Q7, the draft's side). No searchable form of a personal
  value is stored in an event.
- **A root derived from personal data.** `compute_root("player",
  "alice@example.com")` is an unkeyed UUIDv5 of the email: anyone holding a
  candidate email recomputes it and confirms it. The root is in every
  cover, position and dead letter of the stream, survives a shred, and
  survives a purge (the tombstone keeps the stream). Under GDPR Recital 26
  that is pseudonymous personal data. **OPEN Q8, the draft's side:** a field
  marked both `(root)` and `(personal)` fails generation, and a lookup by a
  natural key goes through a read model (above) to an opaque subject id.

## 9. Interactions

- **Purge.** Independent. A purge deletes a stream's events, sealed fields
  with them, and leaves the subject's key (the subject's other streams
  still hold its data); a shred deletes nothing. An erasure that wants both
  makes both calls, under one correlation (§6.1).
- **Ending (decision 14.177).** Independent. An ended stream's sealed
  fields read as before until a shred; a shred ends nothing.
- **Editions.** One key per subject for every edition (§5).
- **Store transfer.** `angzarr-store-transfer` moves pages as stored:
  sealed fields stay sealed, and the export holds no key. Keys move only by
  the key store's own migration, the host's; a shredded subject has no key
  to move, so its fields read erased in the target. A target without the
  source's keys reads every sealed field as `ANGZARR_REASON_SUBJECT_KEY_MISSING`,
  never as erased.
- **Wire versioning.** A store's rows carry the sealed form across a proto
  generation as any field (decision 14.130).

## 10. Prior art

- Axon Data Protection: `@PersonalData` fields encrypted under the key the
  `@DataSubjectId` field names, a `replacement` value after the key is
  deleted (https://docs.axoniq.io/axon-framework-reference/5.1/data-protection/annotations/).
  angzarr takes the field mark and the subject field, and marks the erasure
  instead of substituting a value (OPEN Q4).
- Mathias Verraes, "Forgettable Payloads"
  (https://verraes.net/2019/05/eventsourcing-patterns-forgettable-payloads/):
  personal data out of line, deleted there. The sealed value plays the
  payload's part, and the key, not the value, is what is deleted.
- Marten's event masking
  (https://martendb.io/events/protection.html): masking rules applied by
  rewriting stored events. Not taken: angzarr never rewrites an event.
