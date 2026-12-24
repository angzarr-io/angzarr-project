Feature: Processed state, and a purge that erases its stream and spends its root
  The driver of a projector, or of a policy, keeps the record of what its
  handler has processed: every stream it has seen, and where it is on each
  (decision 14.68). A projector's run is recorded only after the
  projector's affirmative answer (decision 14.97;
  projector_delivery.feature). A purge ends a stream's life and erases it
  in one write, unconditionally, waiting for nothing (decisions 14.174 and
  14.191; bus-interface.md section 7): its events, its snapshots and cached
  state, its command ids, every handler's record of it, the dead letters
  about its events and those addressed to it, and every message its events
  caused that is not yet sent. One StreamClosed is left, the stream's only
  record. It records the purge event: the place the purge had in the
  stream, which is what every event handler is handed (HANDLER-WIPE-001).
  The root is the stream's incarnation, and a purged root is SPENT: from
  the purge's write on, every input to it is refused, and a new life is a
  new root. Other streams' data that the stream's events caused is not
  erased; it is the handlers' to clear. A stream an edition was forked from
  is not purged while that fork exists (decision 14.192). "Purge event" and
  "tombstone" below name the same event.

  @C-0880
  Scenario: A purged stream keeps one tombstone, naming its purge event, handed to each handler once
    # Decisions 14.174 and 14.191: the tombstone stands for the purge
    # event, keeps its meta and records its place, the start of what the
    # purge reached.
    Given order "order-1" holds events at sequences 0 to 2
    And a projector "OrderSummary" of aggregate "order"
    When order "order-1" is purged
    Then order "order-1" holds only a StreamClosed, at sequence 0
    And that StreamClosed records the purge event's place, order "order-1" at sequence 3, and keeps the purge's meta
    And "OrderSummary" is handed the purge event once, at sequence 3, and never at sequence 0

  @C-0881
  Scenario: A purged root is purged once: a repeat purge writes nothing
    Given order "order-1" was purged
    When order "order-1" is purged
    Then order "order-1" still holds only a StreamClosed, at sequence 0
    And no handler of order "order-1" is handed anything

  @C-1087
  Scenario: An ended edition's stream may be purged
    # Owner ruling R6, 2026-12-10 (decision 14.144): purging an ended
    # edition's stream is allowed in the purge build variants; its
    # EditionEnded is no bar to it.
    Given order "order-1" holds events at sequences 0 to 1
    And order "order-1" is forked into edition "what-if" with one event of its own
    And edition "what-if" is ended
    When the edition "what-if" of order "order-1" is purged
    Then the purge succeeds, and the edition "what-if" of order "order-1" holds only a StreamClosed, at sequence 0
    And order "order-1" in main still holds events at sequences 0 to 1

  @C-0882
  Scenario: An edition's purge spends the edition's stream and leaves main's
    # Decision 14.174: the purge takes the edition's stream, its fork
    # included; the root is spent in that edition only.
    Given order "order-1" holds events at sequences 0 to 1
    And order "order-1" is forked into edition "what-if" with one event of its own
    When the edition "what-if" of order "order-1" is purged
    Then the edition "what-if" of order "order-1" holds only a StreamClosed, at sequence 0
    And a client's command to order "order-1" in edition "what-if" is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED
    And order "order-1" in main still holds events at sequences 0 to 1

  @C-1316
  Scenario: A command resent after its stream's purge is refused, never applied again
    # Decision 14.174: the purge spends the root; its command ids are erased
    # with the rest, and a new life is a new root.
    Given order "order-1" applied a command "c-1" and was purged
    When the command "c-1" is sent to order "order-1" again, with no expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" holds no event of it

  @C-1331
  Scenario: A purged root is never purged again, so no root is told of it twice
    # Decision 14.174: a root is spent by its purge, so the process
    # manager's lookup needs no bound.
    Given a process manager "Fulfillment" whose root recorded an event caused by an event of order "order-1"
    And order "order-1" was purged, and that root was handed its tombstone
    When order "order-1" is purged again
    Then nothing is written to order "order-1"
    And that root is not handed the tombstone again

  # ---------------------------------------------------------------
  # A purged root is spent (decision 14.174)
  # ---------------------------------------------------------------

  @C-1340
  Scenario: An input carrying an expected sequence to a purged root is refused as purged, not as a sequence conflict
    # Decision 14.174: the spent-root check runs before the expected
    # sequence, which plays no part; the client learns the true reason and
    # is not invited to retry as a conflict would.
    Given order "order-1" was purged
    When a client's command to order "order-1" carries an expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1341
  Scenario: A sequence-finding input to a purged root is refused: its only event is terminal
    # Decision 14.174: a new life is a new root, never the spent one.
    Given order "order-1" was purged
    When a client's command to order "order-1" carries no expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1342
  Scenario: A sequence-finding input to a new root starts a new life
    # Decision 14.174: the root is the incarnation; a new root shares no
    # EventRef, and so no output id, with the purged one.
    Given order "order-1" was purged
    When a client's command to a new order root carries no expected sequence
    Then it is applied, its events starting at sequence 0 of the new root
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1347
  Scenario: A stream parked for a handler is purged all the same, and the park goes with its letter
    # Decision 14.191: a park holds events back, never an erasure; the
    # letter holds what the purge erases.
    Given a projector "OrderSummary" of aggregate "order" has parked order "order-1" on a dead letter
    When order "order-1" is purged
    Then order "order-1" holds only a StreamClosed
    And the dead letter is gone, and "OrderSummary" is not parked on order "order-1"
    And "OrderSummary" is handed the purge event of order "order-1"

  @C-1348
  Scenario: What a purge reached is read back from its tombstone along the causes
    # Decision 14.174: the reach is the by-cause query started from the
    # purge event the tombstone records, followed recursively; a downstream
    # purge's tombstone names the upstream purge as its cause. No
    # recipient list is kept.
    # A policy's purge meta-event, sent by the ordinary output path
    # (bus-interface.md section 7.1), names its triggering event as its
    # cause, as any output does.
    Given a process manager "Fulfillment" recorded an event on a root, caused by the purge event of order "order-1"
    And a policy "CustomerErasure" answered that purge event by sending customer "cust-1" the purge meta-event
    And customer "cust-1" was purged by it
    When the operator asks what the purge of order "order-1" reached
    Then the answer holds the event of "Fulfillment"'s root and the purge event of customer "cust-1", at the place it had in that stream
    And the tombstone of customer "cust-1" names the purge event of order "order-1" as its cause

  # ---------------------------------------------------------------
  # A purge an event handler requests (decision 14.174)
  # ---------------------------------------------------------------

  @C-1349
  Scenario: In the build without purge, a purge meta-event a handler sends removes nothing and is dead-lettered at the sender
    # Decision 14.174: purge is a meta-event whose processing is disabled
    # in the build without purge; the target refuses it as its sender's
    # error, never retried (decision 14.191), and the sender
    # keeps it as a letter to replay once the application is built with
    # purge.
    Given the application is built without purge
    And a policy "CustomerErasure", its outputs sent directly, that answers an order's "ErasureRequested" by sending customer "cust-1" the purge meta-event
    When order "order-1" records "ErasureRequested"
    Then customer "cust-1" refuses the purge meta-event with reason ANGZARR_REASON_PURGE_NOT_ENABLED, and keeps every event
    And "CustomerErasure" dead-letters it, an alert is raised, and its position does not pass the "ErasureRequested" event

  @C-1442
  Scenario Outline: A purge erases what the stream's events caused and is not yet sent
    # Decision 14.191: a purge is unconditional, a suspended handler's
    # messages included; an unreachable destination would otherwise hold an
    # erasure.
    Given a policy "OrderFulfillment" that answered an event of order "order-1" with a "ReserveStock" command for inventory "sku-1", not yet sent because <cause>
    When order "order-1" is purged
    Then order "order-1" holds only a StreamClosed at once
    And inventory "sku-1" is never sent that "ReserveStock"
    And no dead letter is written for it

    Examples:
      | cause                                                   |
      | inventory "sku-1" is unreachable                        |
      | the operator suspended "OrderFulfillment" on the order  |

  @C-1443
  Scenario Outline: A dead letter addressed to another stream outlives the purge of the stream that caused it, and one addressed to the purged stream does not
    # The letter is about the stream it was sent to. For owner review
    # (decision 14.191, a default): letters addressed to a purged stream go
    # with it, since a replay of one could only be refused.
    Given a dead letter holds a fact an event of <source> caused, sent to <destination>
    When order "order-1" is purged
    Then the dead letter <outcome>

    Examples:
      | source              | destination               | outcome                                                       |
      | order "order-1"     | erasure register "reg-1"  | is kept, and its replay records the fact on register "reg-1"  |
      | customer "cust-1"   | order "order-1"           | is gone                                                       |

  @C-1444
  Scenario Outline: A command replayed after its source stream was purged, and refused, is the operator's to act on
    # Decision 14.191: the event that caused the command is erased, so its
    # sender is not asked to answer the refusal. The replay stays allowed:
    # the destination may still need the command.
    Given <sender> sent inventory "sku-1" the command "ReserveStock" because of an event of order "order-1"
    And "ReserveStock" met a bug of inventory's and was kept as a dead letter
    And order "order-1" was then purged
    When the operator replays the dead letter, and inventory "sku-1" refuses "ReserveStock" with OutOfStock
    Then the replay is recorded failed, its why the refusal OutOfStock
    And the refusal is not handed to <sender>
    And the dead letter is kept

    Examples:
      | sender                              |
      | the policy "OrderFulfillment"       |
      | the process manager "Fulfillment"   |
      | the reactor "StockBooker"           |

  @C-1445
  Scenario Outline: Asking before a purge shows what it would leave undelivered, and changes nothing
    # Decision 14.191: the purge waits for nothing, so the operator looks
    # first; an empty answer is no error (decision 14.182). Only a message
    # outbox holds messages not yet sent (decision 14.194).
    Given order "order-2" was never purged, and its events caused <undelivered>
    When the operator asks what the purge of order "order-2" reached
    Then the answer names no purge event, and <answer>
    And order "order-2" is unchanged, and nothing is sent or held for the asking

    Examples:
      | undelivered                                                            | answer                                                      |
      | nothing that is still undelivered                                      | nothing reached                                             |
      | a dead letter, its handler sending directly                            | the dead letter, with its cause                             |
      | a "ReserveStock" command waiting in a message outbox and a dead letter | the unsent command and the dead letter, each with its cause |

  # ---------------------------------------------------------------
  # A purge of a stream editions were forked from (decision 14.192)
  # ---------------------------------------------------------------

  @C-1469
  Scenario Outline: A stream editions were forked from is not purged while a fork of it exists
    # Decision 14.192: an edition reads its parent's events below its fork,
    # so the purge would erase history the edition still shows.
    Given order "order-1" holds events at sequences 0 to 5
    And order "order-1" is forked into edition "what-if" at sequence 2 and into edition "audit" at sequence 4
    And edition "audit" <state>
    When order "order-1" in main is purged
    Then the purge is refused FAILED_PRECONDITION with reason ANGZARR_REASON_PURGE_EDITIONS_EXIST, naming edition "what-if" at sequence 2 and edition "audit" at sequence 4
    And order "order-1" still holds its events at sequences 0 to 5
    And no handler is handed a purge event

    Examples:
      | state         |
      | is still open |
      | has ended     |

  @C-1470
  Scenario: Once every edition's stream forked from it is purged, the stream may be purged
    Given order "order-1" is forked into edition "what-if" only
    And the edition "what-if" of order "order-1" was purged
    When order "order-1" in main is purged
    Then order "order-1" in main holds only a StreamClosed

  @C-1471
  Scenario: An edition is not forked from a purged stream
    # Decision 14.192, a default for owner review: its history is erased,
    # and its root spent.
    Given order "order-1" was purged
    When ForkStream forks order "order-1" into edition "what-if" at sequence 0
    Then the request is refused FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED
    And no EditionCreated is written

  # C-1330 (a refusal recorded after a purge) is retired: a message the
  # purged stream's events caused is erased or already answered for, and a
  # late refusal of one is recorded nowhere (decision 14.191). C-1343 (an
  # input between a purge's write and its wipe) is retired: a purge is one
  # write (C-1341). C-1345 and C-1346 (when the distributed system wipes)
  # are retired: a purge waits for nothing, alike in every runtime (C-0772).
  # Their ids are never reused.

  # C-1363 (a purge for an aggregate the handler does not declare,
  # refused) is retired: no declaration gates a purge meta-event (decision
  # 14.174). Its id is never reused.
