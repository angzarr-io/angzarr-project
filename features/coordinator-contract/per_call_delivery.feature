Feature: What a handler is told when a stream is deleted or ended
  A delete and an end are each an event, which every handler of the
  stream is handed whether or not its author wrote anything for it. One whose
  author wrote nothing fails on it: GEN-ANSWER-003. A delete is handed at
  the sequence that the stream's next event would have had. See docs/design/event-receivers.md section 2.2
  and docs/design/bus-interface.md section 7.

  @HANDLER-DELETE-001
  Rule: Every handler of a deleted stream is told, after a crash at the next start or sooner by another copy on a shared database, one that was not in the program when an operator asks for it, and from then on is given nothing of that stream; what angzarr kept for it there is gone, but what other streams recorded because of it stays

    It has copies of its own to erase, and the events that it missed no
    longer exist. What brings the delete after a crash: BUS-RUN-005. One that is suspended
    is told at the first start after its resume, on a shared database by itself soon after the
    resume, or when an operator asks. The events of other streams are a record of their own. Until the
    handler's coordinator hears of the delete, the handler may still be given
    an older event. Its dead letters in another store than the stream's go
    then too.

  @meta_events
  @C-1317
  Scenario Outline: Every handler of a deleted stream is told once
    Given <handler> follows "order" events and has processed order "order-1" to sequence 2, its last event
    When order "order-1" is deleted
    Then the handler is handed the order's delete at sequence 3, once, and <answer>
    And its position on the stream is past it, nothing else of the stream is in its record, and nothing is dead-lettered
    And a late copy of an event of the stream delivered to it afterwards is not handed to it

    Examples:
      | handler                                                               | answer                                                                                  |
      | the policy "OrderWatcher", which has nothing to do then,              | answers nothing                                                                         |
      | the projector "OrderSummary", which deletes the order's row,          | deletes the row                                                                         |
      | the reactor "OrderArchiver", which deletes an order's outside record, | is asked for its verdict first, answers DELIVER, and deletes the order's outside record |

  @meta_events @integration_aggregate
  @C-1728
  Scenario: What another stream recorded because of a deleted stream stays, and a policy can tell it of the delete
    Given a policy "OrderToFulfillment" that sends facts to the "fulfillment" stream of the same root as the order it follows
    And "fulfillment" recorded FulfillmentStarted there, because of OrderPlaced of order "order-1"
    And "OrderToFulfillment" answers an order's delete with a RecordOrderDeleted fact
    When order "order-1" is deleted
    Then that "fulfillment" stream still holds FulfillmentStarted, and after it what "fulfillment" decided on the RecordOrderDeleted fact
    And no other stream of "fulfillment" is told of the delete

  @meta_events
  @C-0772
  Scenario Outline: A delete waits for no handler, and one that could not be told then is told later
    Given order "order-1" holds events at sequences 0 to 4
    And a projector "OrderSummary" of aggregate "order", its position kept in the order's store, that has processed order "order-1" to sequence 2 and is <held>
    When order "order-1" is deleted
    Then its events are gone at once, and only a mark says that it was deleted
    And once <what follows>, "OrderSummary" is handed the delete of order "order-1" at sequence 5, and none of the events at sequences 3 and 4
    And nothing is reported missing and nothing is dead-lettered

    Examples:
      | held                    | what follows                                                                                    |
      | left out of the program | it is in the program again, and an operator asks for it to be caught up                         |
      | suspended by angzarr    | an operator has resumed it, and the program is started again, with nobody asking for a catch-up |
      | suspended by angzarr    | an operator has resumed it, and asks for it to be caught up                                     |

    @parked
    Examples:
      | held                                       | what follows                                                    |
      | cut off from it, its business process away | its business process is back, with nobody asking for a catch-up |

  @meta_events
  @C-1464
  Scenario Outline: An answer to an event whose stream is deleted meanwhile is still sent, and its handler is told of the delete
    Given <handler> of aggregate "order" is reacting to an event of order "order-1" it was handed
    When order "order-1" is deleted before <handler> answers, and it then answers with <answer>
    # The event did happen; the answer to the delete can undo what it led to.
    Then "ReserveStock" is sent, and nothing else of that answer is <done>
    And <handler> is handed the delete of order "order-1"

    Examples:
      | handler                       | answer                                         | done                                        |
      | the policy "OrderFulfillment" | "ReserveStock"                                 | saved                                       |
      | the reactor "ShipmentBooker"  | "ReserveStock"                                 | saved                                       |
      | the policy "OrderFulfillment" | "ReserveStock" and a delete of order "order-2" | saved or sent, and "order-2" is not deleted |
      | the reactor "ShipmentBooker"  | "ReserveStock" and a delete of order "order-2" | saved or sent, and "order-2" is not deleted |

  @meta_events
  @C-1466
  Scenario Outline: What angzarr keeps for a handler of a deleted stream is gone at once, though the handler is suspended
    Given a projector "OrderSummary", running <handler runs>, whose coordinator holds a dead letter for order "order-1" and one for order "order-2"
    And angzarr has suspended "OrderSummary"
    When order "order-1" is deleted <reached>
    Then the dead letter for order "order-1" is gone, and the one for order "order-2" is as it was
    And "OrderSummary" is handed the delete only once it is resumed and <what follows>

    Examples:
      | handler runs     | reached                     | what follows                            |
      | beside the store | and nothing further arrives | an operator asks for it to be caught up |
      | beside the store | and nothing further arrives | the program is started again            |

    @parked
    Examples:
      | handler runs       | reached                                 | what follows                            |
      | in another process | and the news of it reaches that process | an operator asks for it to be caught up |

  @meta_events
  @C-1465
  Scenario Outline: What a handler sends because of a delete is sent and answered as any message
    Given <handler> of aggregate "order" that answers an order's delete with a "ReleaseReservation" command for inventory "sku-1"
    When order "order-1" is deleted under a request's correlation, and inventory "sku-1" <answers>
    Then <outcome>

    Examples:
      | handler                       | answers                      | outcome                                                                                                                                                                                                                                                                                    |
      | the policy "OrderFulfillment" | takes "ReleaseReservation"   | inventory "sku-1" records it once, caused by the delete of order "order-1" at the sequence it had, under that correlation, which the delete carries too                                                                                                                                    |
      | the policy "OrderFulfillment" | refuses "ReleaseReservation" | the handler's refusal callback is handed the refusal, the command as it was sent, and the delete of order "order-1" at the sequence it had, which has no contents; what it compensates with is not recorded, and a dead letter holds that delete, with reason ANGZARR_REASON_STREAM_DELETED |
      | the reactor "ShipmentBooker"  | takes "ReleaseReservation"   | inventory "sku-1" records it once, caused by the delete of order "order-1" at the sequence it had, under that correlation, which the delete carries too                                                                                                                                    |
      | the reactor "ShipmentBooker"  | refuses "ReleaseReservation" | the handler's refusal callback is handed the refusal, the command as it was sent, and the delete of order "order-1" at the sequence it had, which has no contents; what it compensates with is not recorded, and a dead letter holds that delete, with reason ANGZARR_REASON_STREAM_DELETED |

  @HANDLER-END-001
  Rule: When a stream is ended, each of its handlers is told after its last event

    A handler cannot know otherwise that nothing more will come. Nothing is
    erased.

  @meta_events
  @C-1053
  Scenario Outline: Every handler of an ended stream is handed its StreamEnded after its other events
    Given order "order-1" recorded OrderPlaced, OrderAmended and OrderShipped
    And <handler> following "order" events, which has nothing to do at an end, has handled the first of them
    When an operator ends order "order-1"
    Then <handler> is handed OrderAmended and OrderShipped, and then the StreamEnded, and answers nothing to that
    And <handler> is past it, and nothing kept for <handler> about the stream is cleared
    And no aggregate is handed the StreamEnded

    Examples:
      | handler                      |
      | the policy "OrderWatcher"    |
      | the projector "OrderWatcher" |
      | the reactor "OrderWatcher"   |
