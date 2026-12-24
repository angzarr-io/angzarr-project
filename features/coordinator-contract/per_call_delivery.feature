Feature: What a handler is told when a stream is deleted, ended or shredded
  A delete, an end and a shred are each an event, which every handler of the
  stream is handed whether or not its code names it. A handler whose code
  names no arm for a delete or an end answers nothing. A delete leaves one
  StreamClosed of the stream, handed as the event "deleted" at the sequence
  the delete had. See docs/design/event-receivers.md section 2.2
  and docs/design/bus-interface.md section 7.

  @HANDLER-DELETE-001
  Rule: Every handler of a deleted stream is told, even if it was away, and from then on is given nothing of that stream; what angzarr kept for it there is gone, but what other streams recorded because of it stays

    It has copies of its own to erase, and the events that it missed no
    longer exist. The events of other streams are a record of their own. What angzarr keeps in
    another store than the stream's goes when the handler is told; until
    then the handler may still be given an older event.

  @meta_events
  @C-1317
  Scenario Outline: Every handler of a deleted stream is told once
    Given <handler> follows "order" events and has processed order "order-1" to sequence 3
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
    Then its events are gone at once, and it holds only a StreamClosed
    And when <it runs again>, "OrderSummary" is handed the delete of order "order-1" at sequence 5, and none of the events at sequences 2 to 4
    And nothing is reported missing and nothing is dead-lettered

    Examples:
      | held                                       | it runs again                             |
      | not running                                | "OrderSummary" is started again           |
      | suspended on it                            | the operator resumes "OrderSummary" on it |
      | cut off from it, its business process away | its business process is back              |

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
    Given a reactor "ShipmentBooker", run <where>, whose coordinator holds, for order "order-1", an entry, an unsent delete and a letter of a message to "shipping", and an entry for order "order-2"
    And the operator suspended "ShipmentBooker" on order "order-1"
    When order "order-1" is deleted <reached>
    Then none of the three for order "order-1" remains, nothing of them is sent, and the entry for order "order-2" is as it was
    And "ShipmentBooker" is handed the delete, with no entry, only once it is resumed

    Examples:
      | where                                        | reached                                     |
      | in the process that holds the stream         | and nothing further arrives                 |
      | by another process with a store of its own   | and the news of it reaches that process     |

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
  Rule: When a stream is ended, each of its handlers is told after its last event, and so is every flow that it touched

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

  @HANDLER-SHRED-001
  Rule: Every handler of a stream that recorded a shred is given that event like any other; what angzarr keeps for it loses only that subject's sensitive values, which read as erased; one whose events hold sensitive fields and whose author wrote nothing for a shred fails on it

    Destroying the key does not reach copies that a handler made in the
    clear, and an author who forgot them must hear of it. In
    which streams the shred is recorded, and what becomes of the key, are
    Sealing's.

  @meta_events @sealed
  @C-1707
  Scenario Outline: A handler is told of a shred in its turn, with what was kept for it whole but for the subject's values
    Given order "order-1" holds events at sequences 0 to 2, one of them holding sensitive values of subject "subj-1", <standing>
    And <handler> <progress>
    When subject "subj-1" is shredded
    Then <handler> is handed the shred event of order "order-1", which names subject "subj-1", <in turn>
    And <with>
    And what it answers is taken as its answer to any event, and nothing is dead-lettered

    Examples:
      | handler                           | standing             | progress                                                                                                            | in turn                                                                               | with                                                                                                           |
      | the projector "OrderSummary"      | and takes new events | keeps an entry of it with the subject's name and the name of "subj-2", sensitive values both, and the order's total | once, after the event at sequence 2                                                   | the entry handed over with it holds the total and the name of "subj-2", and the subject's name reads as erased |
      | the reactor "ShipmentBooker"      | and has ended        | keeps an entry of it with the subject's name, a sensitive value, and the carrier booked                             | once, after its StreamEnded                                                           | the entry handed over with it holds the carrier, and its name reads as erased                                  |
      | the policy "OrderToInventory"     | and takes new events | had handled only the event at sequence 0 and was not running, and is started again afterwards                       | once, after the events at sequences 1 and 2, whose values for "subj-1" read as erased | the "ForgetHolder" command it answers with is handled by "inventory" "inv-7" like any other                    |

  @meta_events @sealed
  @C-1712
  Scenario Outline: A handler whose author wrote nothing for a shred fails on it only if its events hold sensitive fields
    Given a projector "OrderSummary" whose code names no arm for a shred, and which follows <events>
    When order "order-1" records the shred event of subject "subj-1"
    Then <outcome>

    Examples:
      | events                                                    | outcome                                                                                                                                            |
      | the "order" event OrderPlaced, which has a sensitive field | the shred event is dead-lettered for "OrderSummary" with UNIMPLEMENTED, an alert is raised, and its position on order "order-1" does not pass it |
      | only the "order" event OrderShipped, which has none       | "OrderSummary" answers nothing, its position on order "order-1" passes it, and nothing is dead-lettered                                             |
