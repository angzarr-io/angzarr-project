Feature: When an event counts as handled, for the messages a policy answers
  What a policy sends and what is checked of it is policy_addressing.feature.
  A fact cannot be refused; one its target cannot take now is sent again
  (BUS-STUCK-002). The correlation ids below are UUIDs, as in every
  scenario.

  Background:
    Given an "order" aggregate "order-1" on the main timeline
    And an "inventory" aggregate "inv-7" on the main timeline
    And the inventory aggregate declares RecordStockHoldRequest a fact, with the (fact) option

  @policy_facts @fact_stall
  @C-1097
  Scenario: A dead-lettered fact redriven after the fix is recorded, with its own identity
    # A fact is always accepted: parked is not lost. A redrive is the same
    # message with the same ids, so it is recorded once however often it
    # is redriven.
    Given the RecordStockHoldRequest fact "OrderToInventory" sent to "inventory" "inv-7" is dead-lettered as rejected_fact
    And "inventory"'s business process records RecordStockHoldRequest facts as its emits declares
    When the dead letter is replayed
    Then "inventory" "inv-7" records the RecordStockHoldRequest fact, delivery APPLIED
    And the events it records carry the fact cause with the fact_id and the produced provenance the fact was sent with
    And replaying the dead letter again is answered DUPLICATE, and nothing more is recorded

  @BUS-ORDER-003
  Rule: An event counts as handled only when each message the handler sent for it has been accepted or refused by its target, or saved for delivery

    Otherwise a later event's message could arrive before an earlier one's.
    A stream that was wiped or ended can never accept, so its answer is
    final: a command to it leaves a letter that holds nothing up. "Saved"
    means in an outbox.

  @policy_facts @order
  @C-1494
  Scenario Outline: One handler's messages reach a destination in the order of the events that caused them
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers each event with a fact for "inventory" "inv-7", its outputs <composition>
    And "inventory" "inv-7" cannot be reached when order "order-1" records OrderPlaced and then OrderConfirmed
    When "inventory" "inv-7" can be reached again
    Then "inventory" "inv-7" records the fact OrderPlaced caused, and then the fact OrderConfirmed caused, once each

    Examples:
      | composition                   |
      | sent directly                 |
      | sent through a message outbox |

  @handler_failure
  @C-1487
  Scenario Outline: A message to a stream that is over holds nothing up
    Given a policy "OrderToInventory" translating from "order" to "inventory"
    And the "inventory" stream "inv-7" is over in <edition>: it was <ended>
    And order "order-1" records, in <edition>, OrderPlaced and then OrderConfirmed, and "OrderToInventory" answers OrderPlaced with a <message> for "inv-7"
    When "OrderToInventory" is handed the events of order "order-1"
    Then <outcome>
    And "OrderToInventory" is handed the OrderConfirmed event

    Examples:
      | edition         | ended | message              | outcome                                                                                       |
      | main            | ended | ReserveStock command | the command is dead-lettered with reason ANGZARR_REASON_EDITION_ENDED, and an alert is raised |
      | main            | wiped | ReserveStock command | the command is dead-lettered with reason ANGZARR_REASON_STREAM_PURGED, and an alert is raised |
      | main            | wiped | OrderShipped fact    | the fact is logged and skipped, and nothing is dead-lettered                                  |
      | edition "trial" | ended | ReserveStock command | the command is dead-lettered with reason ANGZARR_REASON_EDITION_ENDED, and an alert is raised |
      | edition "trial" | ended | OrderShipped fact    | the fact is logged and skipped, and nothing is dead-lettered                                  |

  @policy_refusal
  @C-1488
  Scenario: Sent directly, a refusal is answered before the event that caused the command counts as handled
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent directly, that answers OrderPlaced with a ReserveStock command and the refusal of it with a RecordStockDecline fact for the order
    And "inventory" "inv-7" refuses ReserveStock, and "order" "order-1" cannot be reached for the fact
    When order "order-1" records OrderPlaced
    Then "OrderToInventory"'s position does not pass the OrderPlaced event
    And once "order" "order-1" can be reached, it records the RecordStockDecline fact once, and the position passes the OrderPlaced event

  @policy_facts @taken
  @C-1495
  Scenario Outline: A handler asked again after a crash has nothing recorded twice, though a corrected one may answer otherwise
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with two RecordStockHoldRequest facts, for "inventory" "inv-7" and "inv-8", its outputs sent directly
    And "inventory" "inv-7" recorded the first, and the policy's coordinator crashed before sending the second
    When the policy, started again, is handed the OrderPlaced event again and answers it with <answer>
    Then <records>
    And the policy's position passes the OrderPlaced event

    Examples:
      | answer                                                                | records                                                                                             |
      | the same two facts                                                    | "inventory" "inv-7" records nothing more, and "inv-8" records its fact                              |
      | the same two facts, now the one for "inv-8" first                     | "inventory" "inv-7" records nothing more, and "inv-8" records its fact                              |
      | two facts of that type, the one for "inv-7" now with another quantity | "inventory" "inv-7" keeps the first quantity and records nothing more, and "inv-8" records its fact |
      | two facts of that type, now for "inv-9" and "inv-8"                   | "inventory" "inv-9" and "inv-8" record theirs, and what "inv-7" recorded stands                     |

  @policy_facts @taken
  @C-1496
  Scenario Outline: Through a message outbox, what was saved before a crash is sent once after it, and the handler is not asked again
    Given <handler>, its outputs sent through a message outbox
    And its coordinator crashed <when>
    When the coordinator restarts
    Then <sent>, and <not asked again>

    Examples:
      | handler                                                                                              | when                                                                            | sent                                                             | not asked again                                            |
      | a policy "OrderToInventory" that answers OrderPlaced with a fact for "inventory" "inv-7"             | after saving that answer and before sending it                                  | "inventory" "inv-7" records the fact once                        | "OrderToInventory" is not handed OrderPlaced again         |
      | a process manager "Fulfillment" that answers OrderPlaced with its own event and a ReserveStock command | after saving the event and the command in one write and before sending the command | the ReserveStock command is sent once                            | "Fulfillment" is not handed OrderPlaced again, its own event recorded once |
      | a policy "OrderToInventory" whose ReserveStock was refused and answered with a RecordStockDecline fact | before saving that answer                                                       | ReserveStock is refused again, and RecordStockDecline is recorded once | "OrderToInventory" is not handed OrderPlaced again         |
