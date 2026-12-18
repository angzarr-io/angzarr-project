Feature: Personal data - sealed per data subject, forgotten by a shred
  A field marked personal is stored only sealed under its data subject's
  key, and handed to business code opened. Shredding a subject destroys
  that key: every value sealed under it, in every stream and edition,
  reads as erased, and no event is deleted, ended or rewritten. Shredding
  is separate from ending a stream and from purge, and works in the
  default build, which has no purge (decision 14.178, draft; where an
  open question shapes a scenario, the draft's recommended side is
  stated). See docs/design/personal-data.md.

  Background:
    Given an aggregate "player" whose event "PlayerRegistered" holds the personal field "email" of the subject the stream's root names
    And an aggregate "table" whose event "PlayerSeated" holds the personal field "display_name" of the subject its field "player" names
    And player "0192a6b0-0000-7000-8000-000000000100" registered with an email, and was seated at a table under a display name

  @personal_data
  @C-1350
  Scenario: A personal field is stored sealed and handed to business code opened
    # Decision 14.178: only the coordinator opens; the store, the bus and
    # every row at rest hold the sealed form.
    When the player's stream is read from the store as stored
    Then the stored "PlayerRegistered" holds no email in its payload, only the email sealed under the player's key
    And a projector following "player" is handed the email as it was registered

  @personal_data
  @C-1351
  Scenario: Shredding a subject erases their fields in every stream at once, deleting nothing
    # Decision 14.178: one key per subject; destroying it forgets the
    # subject everywhere without rewriting history.
    When an operator shreds the player
    Then the player's email and the table's display name for the player both read as erased
    And the player's stream and the table's stream hold as many events as before
    And no stream is ended or purged

  @personal_data
  @C-1352
  Scenario: Shredding needs no purge
    # Decision 14.178, the owner's ruling: shredding works in the default
    # build, independently of purge and of ending.
    Given the runtime is built without purge
    When an operator shreds the player
    Then the shred succeeds and the player's fields read as erased

  @personal_data
  @C-1353
  Scenario: An erased field is told from a field never set
    # Decision 14.178 (open question Q4, the draft's side): the page
    # handed to business code lists its erased fields.
    Given the player was shredded
    And another player registered without an email
    When a projector following "player" is handed both registrations
    Then the shredded player's email is at its default and marked erased
    And the other player's email is at its default and not marked erased

  @personal_data
  @C-1354
  Scenario: A missing key is an error, never an erasure
    # Decision 14.178: a lost or misconfigured key store must fail
    # loudly, never forget every subject silently.
    Given the key store holds no record for the player, who was never shredded
    When the player's stream is loaded for a command
    Then the load fails with ANGZARR_REASON_SUBJECT_KEY_MISSING
    And no field is handed to business code as erased

  @personal_data
  @C-1355
  Scenario: A shred is idempotent and keeps the caller's erasure-request id
    # Decision 14.178, the owner's ruling: a caller-supplied erasure-request
    # id is kept; correlation follows identity-and-streams.md section 6.2.
    Given the player was shredded under an erasure-request id
    When an operator shreds the player again under the same erasure-request id
    Then the answer is ALREADY_SHREDDED and names the erasure-request id
    And nothing is written

  @personal_data
  @C-1356
  Scenario: Who shredded a subject goes to the security log, never to the data
    # Decisions 12.3 and 14.178: identity is kept out of the event store.
    When an operator shreds the player under an erasure-request id
    Then the security log records the operator, the player's subject id and the erasure-request id
    And no event, record or answer names the operator

  @personal_data
  @C-1357
  Scenario: A shredded subject's streams still take input
    # Decision 14.178: a shred ends and purges nothing.
    Given the player was shredded
    When the table records a hand dealt to the player's seat
    Then the hand is recorded on the table's stream after its earlier events

  @personal_data
  @C-1358
  Scenario: A new value for a shredded subject is refused
    # Decision 14.178 (open question Q3, the draft's side): an erased
    # subject never quietly gains data again; a returning person is a new
    # subject.
    Given the player was shredded
    When the table seats the player again under a display name
    Then the command fails FAILED_PRECONDITION with ANGZARR_REASON_SUBJECT_SHREDDED
    And nothing is recorded

  @personal_data
  @C-1359
  Scenario: A snapshot holding a shredded subject's field is not used
    # Decision 14.178 (open question Q5, the draft's side): state derived
    # from an erased field is recomputed by the fold, never kept.
    Given the player's stream has a snapshot holding the player's email
    And the player was shredded
    When the player's stream is loaded for a command
    Then the snapshot is not used and the state is folded from the stream's first event

  @personal_data
  @C-1360
  Scenario: A projector that forgets subjects drops what it derived on the shred
    # Decision 14.178 (open question Q6, the draft's side): read models
    # hold plaintext, and the shred record is their notice, in order.
    Given a projector following "player" that declares it forgets subjects, and keeps the player's email in its view
    When an operator shreds the player
    Then the projector is handed the player's shred
    And its view no longer holds the player's email

  @personal_data
  @C-1361
  Scenario: A store moved without its keys reads sealed fields as missing, never erased
    # Decision 14.178: store transfer moves sealed fields as stored and
    # no key; only a shred erases.
    Given the player's store was exported and imported into a deployment whose key store holds no key of the player
    When the player's stream is loaded there for a command
    Then the load fails with ANGZARR_REASON_SUBJECT_KEY_MISSING

  @personal_data
  @C-1362
  Scenario: A field that is both a root and personal fails generation
    # Decision 14.178 (open question Q8, the draft's side): a root
    # derived from personal data is pseudonymous personal data that
    # survives a shred and a purge.
    Given a command "RegisterPlayer" whose field "email" is marked both root and personal
    When the component is generated
    Then generation fails naming "RegisterPlayer" and "email"
