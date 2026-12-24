Feature: What a handler is told when a stream is wiped, ended or shredded
  A wipe, an end and a shred are each recorded as a meta-event, which every
  handler of the stream is handed whether or not its code names it. A
  handler whose code names no arm for one answers nothing. A purge leaves
  one StreamClosed of the stream, and hands it as the purge event at the
  sequence the purge had. See docs/design/event-receivers.md section 2.2
  and docs/design/bus-interface.md section 7.

  @HANDLER-WIPE-001
  Rule: Every handler of a wiped stream is told, even if it was away, and is given nothing older; what angzarr kept for it there is gone, but what a flow recorded stays

    It has copies of its own to erase, and the events that it missed no
    longer exist. A flow's events are a record too. A wipe waits for no
    handler; who has heard of it is learned from a call that waits for them
    (BUS-CALL-001). What angzarr keeps in another store than the
    stream's goes when the handler is told.

  @meta_events
  @C-1317
  Scenario Outline: Every handler of a wiped stream is handed its purge event once
    Given <handler> follows "order" events and has processed <stream> to sequence 3
    When order "order-1" is purged
    Then the handler is handed the purge event of <stream> at sequence 3, once, and <answer>
    And its position on <stream> is past it, nothing else of the stream is in its record, and nothing is dead-lettered
    And a late copy of an event of <stream> delivered to it afterwards is not handed to it

    Examples:
      | handler                                                             | stream                                                                        | answer                                                                                                   |
      | a policy "OrderWatcher", whose code names no arm for it,            | order "order-1"                                                               | answers nothing                                                                                          |
      | a projector "OrderSummary", whose code names no arm for it,         | order "order-1"                                                               | answers nothing                                                                                          |
      | a reactor "OrderWatcher", whose code names no arm for it,           | order "order-1"                                                               | answers nothing                                                                                          |
      | a reactor "OrderArchiver", which deletes an order's outside record, | order "order-1"                                                               | is asked for its verdict first, answers DELIVER, and deletes the order's outside record                  |
      | a projector "OrderSummary", which deletes the order's row,          | the fork of order "order-1" in edition "what-if"                              | deletes the row of that edition                                                                          |
      | a projector "OrderSummary", which deletes the order's row,          | the fork in edition "audit" of the fork of order "order-1" in edition "what-if" | deletes the row of that edition                                                                        |

  @meta_events @editions
  @C-1708
  Scenario: A fork wiped alone is told of to its own handlers and those of the forks made from it
    Given a projector "OrderSummary" keeps an entry for order "order-1" on the main timeline, in edition "what-if", in edition "audit" forked from "what-if", and in edition "trial" forked from the main timeline
    When order "order-1" is purged in edition "what-if" alone
    Then "OrderSummary" is handed the purge event of the order in "what-if" and that of it in "audit", once each, and no other
    And its entries for the order in those two are gone, and the two others are as they were
    And the order's next event on the main timeline is handed to it with its entry there

  @meta_events @process_manager
  @C-1312
  Scenario: A process manager is told of a wipe in every flow that recorded an event because of the stream
    Given a process manager "Fulfillment" that handles "order" events
    And three flows of "Fulfillment" each recorded an event caused by an event of order "order-1", and the third has since ended itself
    And a fourth flow was handed an event of order "order-1" and decided nothing
    When order "order-1" is purged
    Then the first and the second flow are each handed the purge event of order "order-1" once, and record what "Fulfillment" decides on it after what they held
    And the third and the fourth are not handed it, and record nothing
    And no flow is begun for it, no dead letter is written, and the position of "Fulfillment" on order "order-1" passes it

  @meta_events
  @C-0772
  Scenario Outline: A purge waits for no handler, and one that could not be handed its purge event is handed it when it next runs the stream
    Given order "order-1" holds events at sequences 0 to 4
    And a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 2 and is <held>
    When order "order-1" is purged
    Then order "order-1" is erased at once, and holds only a StreamClosed
    And when <it runs again>, "OrderSummary" is handed the purge event of order "order-1" at sequence 5, and none of the events at sequences 2 to 4
    And nothing is reported missing and nothing is dead-lettered

    Examples:
      | held                                                        | it runs again                                        |
      | not running                                                 | the operator asks for "OrderSummary", started again, to be caught up |
      | not running                                                 | a late copy of the event at sequence 3 is delivered to "OrderSummary", started again |
      | suspended on it                                             | the operator resumes "OrderSummary" on it            |
      | behind, no event of it arriving                             | the operator asks for "OrderSummary" to be caught up |
      | stuck on the event at sequence 2, its business process away | its business process is back                         |

  @meta_events
  @C-1464
  Scenario: A step running when its stream is purged leaves nothing, and its handler is handed the purge event
    Given a policy "OrderFulfillment" is reacting to an event of order "order-1" it was handed
    When order "order-1" is purged before "OrderFulfillment" answers, and it then answers with "ReserveStock"
    Then "ReserveStock" is never sent, and nothing of the answer is saved
    And "OrderFulfillment" is handed the purge event of order "order-1"

  @meta_events @entry
  @C-1466
  Scenario Outline: What angzarr keeps for a handler of a wiped stream is gone at once, though the handler is suspended
    Given a reactor "ShipmentBooker", run <where>, whose coordinator holds, for order "order-1", an entry, an unsent message and a letter of a message to "shipping", and an entry for order "order-2"
    And the operator suspended "ShipmentBooker" on order "order-1"
    When order "order-1" is purged <reached>
    Then none of the three for order "order-1" remains, no message of them is sent, and the entry for order "order-2" is as it was
    And "ShipmentBooker" is handed the purge event, with no entry, only once it is resumed

    Examples:
      | where                                        | reached                                     |
      | in the process that holds the stream         | and nothing further arrives                 |
      | by another process with a store of its own   | and its purge event reaches that process    |

  @meta_events
  @C-1465
  Scenario Outline: What a handler sends because of a wipe is sent and answered as any message
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that answers an order's purge with a "ReleaseReservation" command for inventory "sku-1"
    When order "order-1" is purged under an erasure request's correlation, and inventory "sku-1" <answers>
    Then <outcome>

    Examples:
      | answers                      | outcome                                                                                                                                              |
      | takes "ReleaseReservation"   | inventory "sku-1" records it once, caused by the purge event of order "order-1" at the place it had, under that correlation, which the purge event carries too |
      | refuses "ReleaseReservation" | "OrderFulfillment"'s refusal callback is handed the refusal, its trigger the purge event of order "order-1" at the place it had                      |

  @HANDLER-END-001
  Rule: When a stream or a fork is ended, each of its handlers is told after its last event, and so is every flow that it touched

    A handler cannot know otherwise that nothing more will come. Nothing is
    erased.

  @editions @meta_events
  @C-1053
  Scenario Outline: Every handler of an ended stream is handed its EditionEnded after its other events
    Given order "order-1" recorded OrderPlaced, OrderAmended and OrderShipped <timeline>
    And <kind> "OrderWatcher" following "order" events, whose code names no arm for EditionEnded, has handled the first of them
    When <end>
    Then "OrderWatcher" is handed OrderAmended and OrderShipped, and then the EditionEnded in the page's meta_event arm, and answers nothing to that
    And "OrderWatcher" is past it, and nothing kept for "OrderWatcher" about the stream is cleared
    And no aggregate is handed the EditionEnded

    Examples:
      | kind        | timeline              | end                                       |
      | a policy    | on the main timeline  | an operator ends order "order-1" there    |
      | a projector | on the main timeline  | an operator ends order "order-1" there    |
      | a reactor   | on the main timeline  | an operator ends order "order-1" there    |
      | a policy    | in edition "what-if"  | EndEdition ends "what-if"                 |
      | a projector | in edition "what-if"  | EndEdition ends "what-if"                 |
      | a reactor   | in edition "what-if"  | EndEdition ends "what-if"                 |

  @editions @meta_events
  @C-1337
  Scenario Outline: Every flow that holds an event because of an ended stream is told of the end
    Given a process manager "Seating" that handles "player" events
    And two flows of "Seating" each recorded on the main timeline an event caused by an event of "player" "p-1"
    And <since>
    And a third flow of "Seating" was handed an event of "player" "p-1" and decided nothing
    When an operator ends "player" "p-1" <where>
    Then each of the two flows is handed the EditionEnded of "player" "p-1" once, <where>
    And the third flow is not handed it
    And no flow of "Seating" is begun for it

    Examples:
      | since                                                                                                     | where                |
      | nothing is forked                                                                                         | on the main timeline |
      | "player" "p-1" and the two flows were then forked into edition "what-if", where no flow recorded anything | in edition "what-if" |

  @editions @meta_events
  @C-1710
  Scenario: A flow that fails on the end of a stream keeps no other flow from being told
    Given three flows of the process manager "Seating" each recorded an event caused by an event of "player" "p-1"
    And the business code of "Seating" fails INTERNAL on the end for the second of them alone
    When "player" "p-1" is ended by a call that waits for "Seating"
    Then the first and the third flow each record once what "Seating" decides on the EditionEnded
    And the caller is given the results of those two and the error of the second
    And the EditionEnded is dead-lettered for "Seating", and an alert is raised
    And once a person has "Seating" skip it, its position on "player" "p-1" passes it, and no flow is handed it again

  @editions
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
      | "Seating" ended its flow for correlation "c-1" by deciding an EditionEnded last        | ANGZARR_REASON_EDITION_ENDED |
      | an operator wiped the flow of "Seating" for correlation "c-1"                          | ANGZARR_REASON_STREAM_PURGED |

  @HANDLER-SHRED-001
  Rule: When a person's data is shredded, every handler of a stream that held it is given an event that says so, like any other event; what angzarr keeps for a handler loses only its encrypted values

    Destroying the key does not reach copies that a handler made in the
    clear. That the event is recorded, in which streams, and what becomes
    of the key are Sealing's.

  @meta_events @sealed
  @C-1707
  Scenario Outline: A handler is told of a shred in its turn, with what was kept for it whole but for the subject's values
    Given order "order-1" holds events at sequences 0 to 2, one of them holding sensitive values of subject "subj-1", <standing>
    And <handler> <progress>
    When subject "subj-1" is shredded
    Then <handler> is handed the sensitive-data purge event of order "order-1", which names subject "subj-1", <in turn>
    And <with>
    And what it answers is taken as its answer to any event, and nothing is dead-lettered

    Examples:
      | handler                           | standing                         | progress                                                                                              | in turn                                                                                       | with                                                                                                       |
      | the projector "OrderSummary"      | and takes new events             | keeps an entry of it with the subject's encrypted name and the order's total                           | once, after the event at sequence 2                                                           | the entry handed over with it holds the total, and its name reads as erased                                |
      | the reactor "ShipmentBooker"      | and has ended                    | keeps an entry of it with the subject's encrypted name and the carrier booked                          | once, after its EditionEnded                                                                  | the entry handed over with it holds the carrier, and its name reads as erased                              |
      | the policy "OrderToInventory"     | and takes new events             | had handled only the event at sequence 0 and was not running, and is caught up by a person afterwards | once, after the events at sequences 1 and 2, whose values for "subj-1" read as erased         | the "ForgetHolder" command it answers with is handled by "inventory" "inv-7" like any other                |
      | the process manager "Fulfillment" | and takes new events             | recorded events caused by it in two flows, and was handed an event of it in a third that decided nothing | once in each of the two flows, and not in the third                                       | the events that each flow had recorded stay, any value for "subj-1" in them reading as erased              |
