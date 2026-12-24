Feature: Processed state, and a delete that erases its stream and spends its root
  The driver of a projector, or of a policy, keeps the record of what its
  handler has processed: every stream it has seen, and where it is on each
  (decision 14.68). A projector's run is recorded only after the
  projector's affirmative answer (decision 14.97;
  projector_delivery.feature). A delete ends a stream's life and erases it
  in one write, unconditionally, waiting for nothing (decisions 14.174 and
  14.191; bus-interface.md section 7): its events, its snapshots and cached
  state, its command ids, every handler's record of it, the dead letters
  about its events and those addressed to it, and every message its events
  caused that is not yet sent. One StreamClosed is left, the stream's only
  record. It records the place the delete had in the
  stream, which is what every event handler is handed (HANDLER-DELETE-001).
  The root is the stream's incarnation, and a deleted root is SPENT: from
  the delete's write on, every input to it is refused, and a new life is a
  new root. Other streams' data that the stream's events caused is not
  erased; it is the handlers' to clear. "Tombstone" below
  is that StreamClosed.

  @C-0880
  Scenario: A deleted stream keeps one tombstone, naming its delete, handed to each handler once
    # Decisions 14.174 and 14.191: the tombstone stands for the delete
    # event, keeps its meta and records its place, the start of what the
    # delete reached.
    Given order "order-1" holds events at sequences 0 to 2
    And a projector "OrderSummary" of aggregate "order"
    When order "order-1" is deleted
    Then order "order-1" holds only a StreamClosed, at sequence 0
    And that StreamClosed records the delete's place, order "order-1" at sequence 3, and keeps the delete's meta
    And "OrderSummary" is handed the delete once, at sequence 3, and never at sequence 0

  @C-0881
  Scenario: A deleted root is deleted once: a repeat delete writes nothing
    Given order "order-1" was deleted
    When order "order-1" is deleted
    Then order "order-1" still holds only a StreamClosed, at sequence 0
    And no handler of order "order-1" is handed anything

  @C-1331
  Scenario: A deleted root is never deleted again, so no root is told of it twice
    # Decision 14.174: a root is spent by its delete, so the process
    # manager's lookup needs no bound.
    Given a process manager "Fulfillment" whose root recorded an event caused by an event of order "order-1"
    And order "order-1" was deleted, and that root was handed its tombstone
    When order "order-1" is deleted again
    Then nothing is written to order "order-1"
    And that root is not handed the tombstone again

  @C-1347
  Scenario: A stream parked for a handler is deleted all the same, and the park goes with its letter
    # Decision 14.191: a park holds events back, never an erasure; the
    # letter holds what the delete erases.
    Given a projector "OrderSummary" of aggregate "order" has parked order "order-1" on a dead letter
    When order "order-1" is deleted
    Then order "order-1" holds only a StreamClosed
    And the dead letter is gone, and "OrderSummary" is not parked on order "order-1"
    And "OrderSummary" is handed the delete of order "order-1"

  @C-1348
  Scenario: What a delete reached is read back from its tombstone along the causes
    # Decision 14.174: the reach is the by-cause query started from the
    # delete the tombstone records, followed recursively; a downstream
    # delete's tombstone names the upstream delete as its cause. No
    # recipient list is kept.
    # A policy's delete, sent by the ordinary output path
    # (bus-interface.md section 7.1), names its triggering event as its
    # cause, as any output does.
    Given a process manager "Fulfillment" recorded an event on a root, caused by the delete of order "order-1"
    And a policy "CustomerErasure" answered that delete with a delete of customer "cust-1"
    And customer "cust-1" was deleted by it
    When the operator asks what the delete of order "order-1" reached
    Then the answer holds the event of "Fulfillment"'s root and the delete of customer "cust-1", at the place it had in that stream
    And the tombstone of customer "cust-1" names the delete of order "order-1" as its cause

  @C-1442
  Scenario Outline: A delete erases what the stream's events caused and is not yet sent
    # Decision 14.191: a delete is unconditional, a suspended handler's
    # messages included; an unreachable destination would otherwise hold an
    # erasure.
    Given a policy "OrderFulfillment" that answered an event of order "order-1" with a "ReserveStock" command for inventory "sku-1", not yet sent because <cause>
    When order "order-1" is deleted
    Then order "order-1" holds only a StreamClosed at once
    And inventory "sku-1" is never sent that "ReserveStock"
    And no dead letter is written for it

    Examples:
      | cause                                                   |
      | inventory "sku-1" is unreachable                        |
      | the operator suspended "OrderFulfillment" on the order  |

  @C-1443
  Scenario Outline: A dead letter addressed to another stream outlives the delete of the stream that caused it, and one addressed to the deleted stream does not
    # The letter is about the stream it was sent to. For owner review
    # (decision 14.191, a default): letters addressed to a deleted stream go
    # with it, since a replay of one could only be refused.
    Given a dead letter holds a fact an event of <source> caused, sent to <destination>
    When order "order-1" is deleted
    Then the dead letter <outcome>

    Examples:
      | source              | destination               | outcome                                                       |
      | order "order-1"     | erasure register "reg-1"  | is kept, and its replay records the fact on register "reg-1"  |
      | customer "cust-1"   | order "order-1"           | is gone                                                       |

  @C-1444
  Scenario Outline: A command replayed after its source stream was deleted, and refused, is the operator's to act on
    # Decision 14.191: the event that caused the command is erased, so its
    # sender is not asked to answer the refusal. The replay stays allowed:
    # the destination may still need the command.
    Given <sender> sent inventory "sku-1" the command "ReserveStock" because of an event of order "order-1"
    And "ReserveStock" met an error of inventory's and was kept as a dead letter
    And order "order-1" was then deleted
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
  Scenario Outline: Asking before a delete shows what it would leave undelivered, and changes nothing
    # Decision 14.191: the delete waits for nothing, so the operator looks
    # first; an empty answer is no error (decision 14.182). Only a message
    # outbox holds messages not yet sent (decision 14.194).
    Given order "order-2" was never deleted, and its events caused <undelivered>
    When the operator asks what the delete of order "order-2" reached
    Then the answer names no delete, and <answer>
    And order "order-2" is unchanged, and nothing is sent or held for the asking

    Examples:
      | undelivered                                                            | answer                                                      |
      | nothing that is still undelivered                                      | nothing reached                                             |
      | a dead letter, its handler sending directly                            | the dead letter, with its cause                             |
      | a "ReserveStock" command waiting in a message outbox and a dead letter | the unsent command and the dead letter, each with its cause |

  # C-1330 (a refusal recorded after a delete) is retired: a message the
  # deleted stream's events caused is erased or already answered for, and a
  # late refusal of one is recorded nowhere (decision 14.191). C-1343 (an
  # input between a delete's write and its erasing) is retired: a delete is one
  # write (C-1316). C-1345 and C-1346 (when the distributed system erases)
  # are retired: a delete waits for nothing, alike in every runtime (C-0772).
  # C-1363 (a delete for an aggregate the handler does not declare,
  # refused) is retired: no declaration gates a delete (decision
  # 14.174). Their ids are never reused.
