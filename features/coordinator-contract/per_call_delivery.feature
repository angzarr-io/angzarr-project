Feature: What a handler is told when a stream is deleted, ended or shredded
  A delete, an end and a shred are each an event, which every handler of the
  stream is handed whether or not its code names it. A handler whose code
  names no arm for a delete or an end answers nothing. A delete leaves one
  StreamClosed of the stream, handed as the event "deleted" at the sequence
  the delete had. See docs/design/event-receivers.md section 2.2
  and docs/design/bus-interface.md section 7.

  @HANDLER-DELETE-001
  Rule: Every handler of a deleted stream is told, even if it was away, and from then on is given nothing of that stream; what angzarr kept for it there is gone, but what a flow recorded stays

    It has copies of its own to erase, and the events that it missed no
    longer exist. A flow's events are a record too. What angzarr keeps in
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

  @meta_events @process_manager
  @C-1312
  Scenario: A process manager is told of a delete in every flow that recorded an event because of the stream
    Given a process manager "Fulfillment" that handles "order" events
    And three flows of "Fulfillment" each recorded an event caused by an event of order "order-1", and the third has since ended itself
    And a fourth flow was handed an event of order "order-1" and decided nothing
    When order "order-1" is deleted
    Then the first and the second flow are each handed the delete of order "order-1" once, and record what "Fulfillment" decides on it after what they held
    And the third and the fourth are not handed it, and record nothing
    And no flow is begun for it, no dead letter is written, and the position of "Fulfillment" on order "order-1" passes it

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
      | held                                                        | it runs again                                        |
      | not running                                                 | the operator asks for "OrderSummary", started again, to be caught up |
      | not running                                                 | a late copy of the event at sequence 3 is delivered to "OrderSummary", started again |
      | suspended on it                                             | the operator resumes "OrderSummary" on it            |
      | cut off from it, its business process away                  | its business process is back                         |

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
    Given a reactor "ShipmentBooker", run <where>, whose coordinator holds, for order "order-1", an entry, an unsent message and a letter of a message to "shipping", and an entry for order "order-2"
    And the operator suspended "ShipmentBooker" on order "order-1"
    When order "order-1" is deleted <reached>
    Then none of the three for order "order-1" remains, no message of them is sent, and the entry for order "order-2" is as it was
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

  @meta_events
  @C-1337
  Scenario: Every flow that holds an event because of an ended stream is told of the end
    Given a process manager "Seating" that handles "player" events
    And two flows of "Seating" each recorded an event caused by an event of "player" "p-1"
    And a third flow of "Seating" was handed an event of "player" "p-1" and decided nothing
    When an operator ends "player" "p-1"
    Then each of the two flows is handed the StreamEnded of "player" "p-1" once
    And the third flow is not handed it
    And no flow of "Seating" is begun for it

  @meta_events
  @C-1710
  Scenario: A flow that fails on the end of a stream keeps no other flow from being told
    Given three flows of the process manager "Seating" each recorded an event caused by an event of "player" "p-1"
    And the business code of "Seating" fails INTERNAL on the end for the second of them alone
    When "player" "p-1" is ended by a call that waits for "Seating"
    Then the first and the third flow each record once what "Seating" decides on the StreamEnded
    And the caller is given the results of those two and the error of the second
    And the StreamEnded is dead-lettered for "Seating", and an alert is raised
    And once the business code of "Seating" is corrected and the letter is replayed, the second flow records its decision, and the first and the third are not handed the StreamEnded again

  @process_manager
  @C-1339
  Scenario Outline: A late event for a flow that is over is logged and passed over
    Given a process manager "Seating"
    And <over>
    When "player" "p-1" records an event of correlation "c-1" and then one of correlation "c-2"
    Then "Seating"'s business code is not called for the first, which is logged with reason <reason>, and nothing is appended to the flow for correlation "c-1"
    And no message of "Seating" is sent for the first
    And nothing is dead-lettered, and "Seating" is handed the second

    Examples:
      | over                                                                                   | reason                       |
      | "Seating" ended its flow for correlation "c-1" by deciding a StreamEnded last          | ANGZARR_REASON_STREAM_ENDED  |
      | an operator deleted the flow of "Seating" for correlation "c-1"                        | ANGZARR_REASON_STREAM_PURGED |

  @HANDLER-SHRED-001
  Rule: Every handler of a stream that recorded a shred is given that event like any other; what angzarr keeps for it loses only that subject's sensitive values, which read as erased; one whose events hold sensitive fields and whose author wrote nothing for a shred fails on it

    Destroying the key does not reach copies that a handler made in the
    clear, and an author who forgot them must hear of it. A process manager
    is told in each flow that the stream touched, as it is of an end. In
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
      | handler                           | standing                         | progress                                                                                              | in turn                                                                                       | with                                                                                                       |
      | the projector "OrderSummary"      | and takes new events             | keeps an entry of it with the subject's name, a sensitive value, and the order's total                           | once, after the event at sequence 2                                                           | the entry handed over with it holds the total, and its name reads as erased                                |
      | the reactor "ShipmentBooker"      | and has ended                    | keeps an entry of it with the subject's name, a sensitive value, and the carrier booked                          | once, after its StreamEnded                                                                   | the entry handed over with it holds the carrier, and its name reads as erased                              |
      | the policy "OrderToInventory"     | and takes new events             | had handled only the event at sequence 0 and was not running, and is caught up by a person afterwards | once, after the events at sequences 1 and 2, whose values for "subj-1" read as erased         | the "ForgetHolder" command it answers with is handled by "inventory" "inv-7" like any other                |
      | the process manager "Fulfillment" | and takes new events             | recorded events caused by it in two flows, and was handed an event of it in a third that decided nothing | once in each of the two flows, and not in the third                                       | the events that each flow had recorded stay, any value for "subj-1" in them reading as erased              |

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
