Feature: Shredding an aggregate - the operator's request and what it leaves
  A person's personal data lives in their own aggregate, in claimed events
  encrypted under that aggregate's keys; everything else refers to them by
  the aggregate's root. An operator shreds the aggregate: its tombstone is
  appended and its keys destroyed, so its claimed payloads are never read
  again, and no event is deleted, ended or rewritten. Shredding is separate
  from ending a stream and from purge, and works in the default build,
  which has no purge (decision 14.178, draft, over the claim check of
  decision 14.115; where an open question shapes a scenario, the draft's
  recommended side is stated). See docs/design/personal-data.md.

  Background:
    Given a domain "player" whose personal events are claimed and encrypted
    And player "0192a6b0-0000-7000-8000-000000000100" registered with an email and a name
    And a table seated that player, recording only the player's root

  @shred_request
  @C-1350
  Scenario: An operator's shred forgets the player once it is answered
    # Decision 14.178: the call answers OK only once the tombstone is
    # written and the aggregate's keys are destroyed (14.115's order).
    When an operator shreds the player
    Then the answer is SHREDDED and names the player's tombstone
    And the player's registration can no longer be read by any reader
    And the player's stream holds every event it held, and its tombstone

  @shred_request
  @C-1351
  Scenario: Shredding needs no purge
    # Decision 14.178, the owner's ruling: shredding works in the default
    # build, independently of purge and of ending.
    Given the runtime is built without purge
    When an operator shreds the player
    Then the answer is SHREDDED
    And no stream is ended or purged

  @shred_request
  @C-1352
  Scenario: A repeated shred changes nothing and keeps the caller's erasure-request id
    # Decision 14.178, the owner's ruling: a caller-supplied erasure-request
    # id is kept; correlation follows identity-and-streams.md section 6.2.
    Given the player was shredded under an erasure-request id
    When an operator shreds the player again under the same erasure-request id
    Then the answer is ALREADY_SHREDDED, names the same tombstone and the erasure-request id
    And nothing is written

  @shred_request
  @C-1353
  Scenario: Who shredded an aggregate goes to the security log, never to the data
    # Decisions 12.3 and 14.178: identity is kept out of the event store.
    When an operator shreds the player under an erasure-request id
    Then the security log records the operator, the player's aggregate and root, and the erasure-request id
    And no event, record or answer names the operator

  @shred_request
  @C-1354
  Scenario: One edition's version of a stream cannot be shredded alone
    # Decision 14.178: an aggregate's keys cover every edition (14.115),
    # so a shred names a root, never an edition.
    Given the player's stream is forked into edition "what-if"
    When an operator asks to shred the player in edition "what-if" only
    Then the request is refused INVALID_ARGUMENT
    And the player's registration still reads in main and in "what-if"

  @shred_request
  @C-1355
  Scenario: A player kept in their own aggregate is forgotten while others keep their root
    # Decision 14.178, the owner's modelling rule: other aggregates refer
    # to a person by root, so shredding the person's aggregate is enough,
    # and the other streams carry on.
    When an operator shreds the player
    Then the table's stream still holds the player's root and nothing else of the player
    And the table still records hands dealt at its other seats

  @shred_request
  @C-1356
  Scenario: A projector drops what it holds of a shredded aggregate on its tombstone
    # Decision 14.178: read models hold plaintext outside angzarr; the
    # tombstone, handed in order, is their notice.
    Given a projector following "player" keeps the player's email in its view, keyed by the player's root
    When an operator shreds the player
    Then the projector is handed the player's tombstone
    And its view no longer holds the player's row

  @shred_request
  @C-1357
  Scenario: A shredded aggregate stays shredded in a store it is moved to
    # Decision 14.178: store transfer moves the tombstone and never a key.
    Given the player was shredded
    When the player's store is exported and imported into another deployment
    Then the player's registration cannot be read there
    And the player takes no input there
