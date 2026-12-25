Feature: What a handler is told when a stream is deleted or ended
  A delete and an end are each an event, which every handler of the
  stream is handed whether or not its code names it. A handler whose code
  names no arm for a delete or an end answers nothing. A delete is handed at
  the sequence that the stream's next event would have had. See docs/design/event-receivers.md section 2.2
  and docs/design/bus-interface.md section 7.

  @HANDLER-DELETE-001
  Rule: Every handler of a deleted stream is told, even if it was away, and from then on is given nothing of that stream; what angzarr kept for it there is gone, but what other streams recorded because of it stays

    It has copies of its own to erase, and the events that it missed no
    longer exist. The events of other streams are a record of their own. What angzarr keeps
    for the handler in another store than the stream's goes when the handler's
    coordinator hears of the delete; until then the handler may still be given
    an older event.

  @meta_events
  @C-1317
  Scenario Outline: Every handler of a deleted stream is told once
    Given <handler> follows "order" events and has processed order "order-1" to sequence 2, its last event
    When order "order-1" is deleted
    Then the handler is handed the order's delete at sequence 3, once, and <answer>
    And its position on the stream is past it, nothing else of the stream is in its record, and nothing is dead-lettered
    And a late copy of an event of the stream delivered to it afterwards is not handed to it

    Examples:
      | handler                                                             | answer                                                                                  |
      | a policy "OrderWatcher", whose code names no arm for it,            | answers nothing                                                                         |
      | a projector "OrderSummary", whose code names no arm for it,         | answers nothing                                                                         |
      | a reactor "OrderWatcher", whose code names no arm for it,           | answers nothing                                                                         |
      | a projector "OrderSummary", which deletes the order's row,          | deletes the row                                                                         |
      | a reactor "OrderArchiver", which deletes an order's outside record, | is asked for its verdict first, answers DELIVER, and deletes the order's outside record |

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
  Scenario Outline: A delete waits for no handler, and one that could not be told is told when it next runs the stream
    Given order "order-1" holds events at sequences 0 to 4
    And a projector "OrderSummary" of aggregate "order", its position kept in the order's store, that has processed order "order-1" to sequence 2 and is <held>
    When order "order-1" is deleted
    Then its events are gone at once, and only a mark says that it was deleted
    And when <it runs again>, "OrderSummary" is handed the delete of order "order-1" at sequence 5, and none of the events at sequences 3 and 4
    And nothing is reported missing and nothing is dead-lettered

    Examples:
      | held            | it runs again                             |
      | not running     | "OrderSummary" is started again           |
      | suspended on it | the operator resumes "OrderSummary" on it |

    @parked
    Examples:
      | held                                       | it runs again                |
      | cut off from it, its business process away | its business process is back |

  @meta_events
  @C-1464
  Scenario: A step running when its stream is deleted leaves nothing, and its handler is told
    Given a policy "OrderFulfillment" is reacting to an event of order "order-1" it was handed
    When order "order-1" is deleted before "OrderFulfillment" answers, and it then answers with "ReserveStock"
    Then "ReserveStock" is never sent, and nothing of the answer is saved
    And "OrderFulfillment" is handed the delete of order "order-1"

  @meta_events @entry
  @C-1466
  Scenario Outline: What angzarr keeps for a handler of a deleted stream is gone at once, though the handler is suspended
    Given a reactor "ShipmentBooker", run <where>, whose coordinator holds, for order "order-1", an entry, an unsent delete and a dead letter, and an entry for order "order-2"
    And the operator suspended "ShipmentBooker" on order "order-1"
    When order "order-1" is deleted <reached>
    Then none of the three for order "order-1" remains, nothing of them is sent, and the entry for order "order-2" is as it was
    And "ShipmentBooker" is handed the delete, with no entry, only once it is resumed

    Examples:
      | where                                | reached                     |
      | in the process that holds the stream | and nothing further arrives |

    @parked
    Examples:
      | where                                      | reached                                 |
      | by another process with a store of its own | and the news of it reaches that process |

  @meta_events
  @C-1465
  Scenario Outline: What a handler sends because of a delete is sent and answered as any message
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that answers an order's delete with a "ReleaseReservation" command for inventory "sku-1"
    When order "order-1" is deleted under a request's correlation, and inventory "sku-1" <answers>
    Then <outcome>

    Examples:
      | answers                      | outcome                                                                                                                                              |
      | takes "ReleaseReservation"   | inventory "sku-1" records it once, caused by the delete of order "order-1" at the sequence it had, under that correlation, which the delete carries too |
      | refuses "ReleaseReservation" | "OrderFulfillment"'s refusal callback is handed the refusal, its trigger the delete of order "order-1" at the sequence it had                    |

  @HANDLER-END-001
  Rule: When a stream is ended, each of its handlers is told after its last event

    A handler cannot know otherwise that nothing more will come. Nothing is
    erased.

  @meta_events
  @C-1053
  Scenario Outline: Every handler of an ended stream is handed its StreamEnded after its other events
    Given order "order-1" recorded OrderPlaced, OrderAmended and OrderShipped
    And <kind> "OrderWatcher" following "order" events, whose code names no arm for StreamEnded, has handled the first of them
    When an operator ends order "order-1"
    Then "OrderWatcher" is handed OrderAmended and OrderShipped, and then the StreamEnded, and answers nothing to that
    And "OrderWatcher" is past it, and nothing kept for "OrderWatcher" about the stream is cleared
    And no aggregate is handed the StreamEnded

    Examples:
      | kind        |
      | a policy    |
      | a projector |
      | a reactor   |
