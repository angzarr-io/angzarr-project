Feature: Processed state, and a delete that erases its stream and spends its root
  The driver of a projector, or of a policy, keeps the record of what its
  handler has processed: every stream it has seen, and where it is on each
  (decision 14.68). A projector's run is recorded only after the
  projector's affirmative answer (decision 14.97;
  projector_delivery.feature). A delete ends a stream's life and erases it
  in one write, unconditionally, waiting for nothing (decisions 14.174 and
  14.191; bus-interface.md section 7): its events, its snapshots and cached
  state, its command ids, every handler's record of it, the dead letters
  about its events and those addressed to it, and every delete its events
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
    Given the aggregate "fulfillment" recorded an event for a fact that a policy "OrderToFulfillment" sent it because of the delete of order "order-1"
    And a policy "CustomerErasure" answered that delete with a delete of customer "cust-1"
    And customer "cust-1" was deleted by it
    When the operator asks what the delete of order "order-1" reached
    Then the answer holds that event of "fulfillment" and the delete of customer "cust-1", at the place it had in that stream
    And the tombstone of customer "cust-1" names the delete of order "order-1" as its cause

  @C-1442
  Scenario Outline: A delete also takes away the deletes that the stream's events caused and that are not yet done
    Given a policy "CustomerClosure" answered an event of order "order-1" with a delete of customer "cust-1", which <state>
    When order "order-1" is deleted
    Then order "order-1" holds only a StreamClosed at once
    And customer "cust-1" is never sent that delete and keeps its events, and no letter of it is kept

    Examples:
      | state                                                      |
      | is saved but not yet sent                                  |
      | the process that holds the customer refused, with a letter |

  @C-1443
  Scenario Outline: The letters that a deleted stream caused, and those addressed to it, go with it
    Given a dead letter holds a fact an event of <source> caused, sent to <destination>
    When order "order-1" is deleted
    Then the dead letter <outcome>

    Examples:
      | source             | destination              | outcome       |
      | order "order-1"    | erasure register "reg-1" | is gone       |
      | customer "cust-1"  | order "order-1"          | is gone       |
      | customer "cust-1"  | erasure register "reg-1" | is as it was  |

  @C-1445
  Scenario Outline: Asking before a delete shows what it would leave undelivered, and changes nothing
    # Decision 14.191: the delete waits for nothing, so the operator looks
    # first; an empty answer is no error (decision 14.182). Only a delete
    # that a handler sent is saved before it is sent.
    Given order "order-2" was never deleted, and its events caused <undelivered>
    When the operator asks what the delete of order "order-2" reached
    Then the answer names no delete, and <answer>
    And order "order-2" is unchanged, and nothing is sent or held for the asking

    Examples:
      | undelivered                                                           | answer                                                     |
      | nothing that is still undelivered                                     | nothing reached                                            |
      | a dead letter                                                         | the dead letter, with its cause                            |
      | a delete of customer "cust-1" that is not yet sent, and a dead letter | the unsent delete and the dead letter, each with its cause |

  # C-1330 (a refusal recorded after a delete) is retired: a message the
  # deleted stream's events caused is erased or already answered for, and a
  # late refusal of one is recorded nowhere (decision 14.191). C-1343 (an
  # input between a delete's write and its erasing) is retired: a delete is one
  # write (C-1316). C-1345 and C-1346 (when the distributed system erases)
  # are retired: a delete waits for nothing, alike in every runtime (C-0772).
  # C-1363 (a delete for an aggregate the handler does not declare,
  # refused) is retired: no declaration gates a delete (decision
  # 14.174). Their ids are never reused.
