Feature: When an event counts as handled, for the messages a policy answers
  What a policy sends and what is checked of it is policy_addressing.feature.
  A fact cannot be refused; one its target cannot take now is sent again
  (BUS-STUCK-002). The correlation ids below are UUIDs, as in every
  scenario.

  Background:
    Given an "order" aggregate "order-1"
    And an "inventory" aggregate "inv-7"
    And the inventory aggregate declares RecordStockHoldRequest a fact, with the (fact) option

  @BUS-ORDER-003
  Rule: An event counts as handled only when each message the handler sent for it has been accepted or refused by its target, or its target's stream is over

    Otherwise a later event's message could arrive before an earlier one's. The
    messages of one answer have no order among them: each is sent, whatever
    becomes of the others, and only one that failed is sent again. Only a
    delete goes last (HANDLER-DELETE-002). What depends on something having
    happened follows the event that records it. A
    stream that was deleted or ended can never accept, so its answer is final:
    a command to it raises an alert, a fact to it is only logged (for a
    compensation an alert is raised too: HANDLER-REFUSED-002), and the
    event counts as handled. So nothing is left that could still be handled,
    and nothing goes on the DLQ.

  @policy_facts @order
  @C-1494
  Scenario Outline: One handler's messages reach a destination in the order of the events that caused them
    Given <handler> of aggregate "order", whose business code answers each event with a fact for "inventory" "inv-7"
    And "inventory" "inv-7", which its messages reach over <command path>, cannot be reached when order "order-1" records OrderPlaced and then OrderConfirmed
    When "inventory" "inv-7" can be reached again, and order "order-1" records OrderShipped
    Then "inventory" "inv-7" records the facts that OrderPlaced, OrderConfirmed and OrderShipped caused, in that order, once each

    Examples:
      | handler                       | command path |
      | the policy "OrderToInventory" | in process   |
      | the policy "OrderToInventory" | gRPC         |
      | the policy "OrderToInventory" | NATS         |
      | the reactor "ShipmentBooker"  | in process   |

  @policy_facts
  @C-2289
  Scenario Outline: A message that fails holds back no other message of the same answer
    Given a policy "OrderToInventory" translating from "order" to "inventory" that answers OrderPlaced with a RecordStockHoldRequest fact for "inventory" "inv-7" and one for "inventory" "inv-8"
    And "inventory" "<away>" cannot be reached
    When order "order-1" records OrderPlaced
    Then "inventory" "<other>" records its fact, only the one for "<away>" is tried again, and a dead letter holds the OrderPlaced event
    When "<away>" can be reached, and the dead letter is put back
    Then "inventory" "<away>" records its fact, "<other>" records nothing more, and the policy's position passes the OrderPlaced event

    Examples:
      | away  | other |
      | inv-7 | inv-8 |
      | inv-8 | inv-7 |

  @handler_failure
  @C-1487
  Scenario Outline: A message to a stream that is over holds nothing up
    Given a policy "OrderToInventory" translating from "order" to "inventory"
    And the "inventory" stream "inv-7" is over: it was <ended>
    And order "order-1" records OrderPlaced and then OrderConfirmed, and "OrderToInventory" answers OrderPlaced with a <message> for "inv-7"
    When "OrderToInventory" is handed the events of order "order-1"
    Then <outcome>
    And "OrderToInventory" is not told that "inv-7" is over: nothing comes back to it as a refusal
    And "OrderToInventory" is handed the OrderConfirmed event

    Examples:
      | ended   | message              | outcome                                                                                                                        |
      | ended   | ReserveStock command | an alert is raised that names ReserveStock and "inv-7", with reason ANGZARR_REASON_STREAM_ENDED, and nothing is dead-lettered  |
      | ended   | OrderShipped fact    | the fact is only logged, and nothing is dead-lettered                                                                          |
      | deleted | ReserveStock command | an alert is raised that names ReserveStock and "inv-7", with reason ANGZARR_REASON_STREAM_PURGED, and nothing is dead-lettered |
      | deleted | OrderShipped fact    | the fact is only logged, and nothing is dead-lettered                                                                          |

  @policy_refusal
  @C-1488
  Scenario: A refusal is answered before the event that caused the command counts as handled
    Given a policy "OrderToInventory" translating from "order" to "inventory" that answers OrderPlaced with a ReserveStock command and the refusal of it with a RecordStockDecline fact for the order
    And "inventory" "inv-7" refuses ReserveStock, and "order" "order-1" cannot be reached for the fact
    When order "order-1" records OrderPlaced
    Then "OrderToInventory"'s position does not pass the OrderPlaced event
    And once "order" "order-1" can be reached and the dead letter is put back, it records the RecordStockDecline fact once, and the position passes the OrderPlaced event

  @policy_facts
  @C-1726
  Scenario: A delete that cannot be done holds its event back, as any message does
    Given the application is a delete build
    And a policy "OrderToInventory" answers OrderPlaced with a delete of "inventory" "inv-7", whose process cannot be reached
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then one dead letter holds the OrderPlaced event, "inventory" "inv-7" keeps its events, and "OrderToInventory" is not handed OrderConfirmed
    And once "inventory" can be reached and the dead letter is put back, "inventory" "inv-7" is deleted, the dead letter has left the DLQ, and "OrderToInventory" is handed OrderConfirmed once order "order-1" has its next event

  @policy_facts @taken
  @C-1495
  Scenario Outline: A handler asked again after a crash has nothing recorded twice, though a corrected one may answer otherwise
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with two RecordStockHoldRequest facts, for "inventory" "inv-7" and "inv-8"
    And "inventory" "inv-7" recorded its fact, and the policy's coordinator crashed before the one for "inv-8" was sent
    When the policy, started again, is handed the OrderPlaced event again and answers it with <answer>
    Then <records>
    And the policy's position passes the OrderPlaced event

    Examples:
      | answer                                                                | records                                                                                             |
      | the same two facts                                                    | "inventory" "inv-7" records nothing more, and "inv-8" records its fact                              |
      | the same two facts, now the one for "inv-8" first                     | "inventory" "inv-7" records nothing more, and "inv-8" records its fact                              |
      | two facts of that type, the one for "inv-7" now with another quantity | "inventory" "inv-7" keeps the first quantity and records nothing more, and "inv-8" records its fact |
      | two facts of that type, now for "inv-9" and "inv-8"                   | "inventory" "inv-9" and "inv-8" record theirs, and what "inv-7" recorded stands                     |
