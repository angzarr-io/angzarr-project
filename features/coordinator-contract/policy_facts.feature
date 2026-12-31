Feature: When an event counts as handled, for the messages a policy answers
  What a policy sends and what is checked of it is policy_addressing.feature.
  A fact cannot be refused; one that its target fails on is sent again
  (BUS-STUCK-002), and one whose target is away waits (BUS-AWAY-001). The correlation ids below are UUIDs, as in every
  scenario.

  Background:
    Given an "order" aggregate "order-1"
    And an "inventory" aggregate "inv-7"
    And the inventory aggregate declares RecordStockHoldRequest a fact, with the (fact) option

  @BUS-ORDER-003
  Rule: An event counts as handled only when each message the handler sent for it has been accepted or refused by its target

    Otherwise a later event's message could arrive before an earlier one's. The
    messages of one answer have no order among them: each is sent, whatever
    becomes of the others, and only one that failed is sent again. Only a
    delete goes last (HANDLER-DELETE-002). What depends on something having
    happened follows the event that records it. A message to a stream that is
    over waits for no answer: BUS-STUCK-008.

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
  Scenario Outline: A message whose target is away holds back no other message of the same answer
    Given a policy "OrderToInventory" translating from "order" to "inventory" that answers OrderPlaced with a RecordStockHoldRequest fact for "inventory" "inv-7" and one for "inventory" "inv-8"
    And "inventory" "<away>" cannot be reached
    When order "order-1" records OrderPlaced
    Then "inventory" "<other>" records its fact, and the policy's position does not pass the OrderPlaced event
    When "<away>" can be reached
    Then "inventory" "<away>" records its fact, "<other>" records nothing more, and the policy's position passes the OrderPlaced event

    Examples:
      | away  | other |
      | inv-7 | inv-8 |
      | inv-8 | inv-7 |

  @policy_refusal
  @C-1488
  Scenario: A refusal is answered before the event that caused the command counts as handled
    Given a policy "OrderToInventory" translating from "order" to "inventory" that answers OrderPlaced with a ReserveStock command and the refusal of it with a RecordStockDecline fact for the order
    And "inventory" "inv-7" refuses ReserveStock, and "order" "order-1" cannot be reached for the fact
    When order "order-1" records OrderPlaced
    Then "OrderToInventory"'s position does not pass the OrderPlaced event, and no dead letter is written
    And once "order" "order-1" can be reached, it records the RecordStockDecline fact once, and the position passes the OrderPlaced event

  @policy_facts
  @C-1726
  Scenario: A delete that cannot be done holds its event back, as any message does
    Given the application is a delete build
    And a policy "OrderToInventory" answers OrderPlaced with a delete of "inventory" "inv-7", whose process cannot be reached
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then "inventory" "inv-7" keeps its events, "OrderToInventory" is not handed OrderConfirmed, and no dead letter is written
    And once "inventory" can be reached, "inventory" "inv-7" is deleted, and "OrderToInventory" is then handed OrderConfirmed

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

  @BUS-STUCK-008
  Rule: A message to a stream that is over leaves a dead letter at once, and its sender goes on

    A stream that was deleted or ended can never accept: whoever sent a
    command, a fact or a compensation there has a mistake in it, which a person
    must hear of. But a dead letter holds up what follows for the sake of the
    order, and a stream that takes nothing any more has none to keep. So the
    handler goes on with the stream's next event, once the other messages of
    its answer are taken (BUS-ORDER-003), and an ingester with its feed's next
    fact. Only an operator has such an event
    given again (C-2504), and whatever becomes of it then holds up nothing either. "At once" is
    as soon as those other messages are taken: while one waits for its target, the event waits
    too, and is on no dead letter yet (C-2506). A target that never existed is no mistake that
    angzarr could see: its first message starts the stream, and its logic
    decides. A client is told that a stream is over, and nothing goes on the
    DLQ: AGG-OVER-001.

  @handler_failure
  @C-1487
  Scenario Outline: A message to a stream that is over leaves a dead letter at once, and holds nothing up
    Given <handler> of aggregate "order", and the "inventory" stream "inv-7", which was <over>
    And order "order-1" records OrderPlaced and then OrderConfirmed, and <handler> answers OrderPlaced with a <message> for "inv-7"
    When <handler> is handed the events of order "order-1"
    Then the <message> is sent once, and one dead letter of <handler> holds the OrderPlaced event, with reason <reason> naming "inventory" "inv-7", and an alert is raised once
    And <handler> is not told that "inv-7" is over: nothing comes back to it as a refusal
    And <handler> handles the OrderConfirmed event, with no further event needed

    Examples:
      | handler                       | over    | message                 | reason                        |
      | the policy "OrderToInventory" | ended   | ReserveStock command    | ANGZARR_REASON_STREAM_ENDED   |
      | the policy "OrderToInventory" | ended   | RecordOrderShipped fact | ANGZARR_REASON_STREAM_ENDED   |
      | the policy "OrderToInventory" | deleted | ReserveStock command    | ANGZARR_REASON_STREAM_DELETED |
      | the policy "OrderToInventory" | deleted | RecordOrderShipped fact | ANGZARR_REASON_STREAM_DELETED |
      | the reactor "ShipmentBooker"  | ended   | ReserveStock command    | ANGZARR_REASON_STREAM_ENDED   |
      | the reactor "ShipmentBooker"  | deleted | RecordOrderShipped fact | ANGZARR_REASON_STREAM_DELETED |

  @handler_failure
  @C-2521
  Scenario: Several messages of one answer to streams that are over leave one dead letter, which names each stream
    Given a policy "OrderToInventory" that answers OrderPlaced with a ReserveStock command for "inventory" "inv-7", which was ended, and one for "inventory" "inv-9", which was deleted
    When order "order-1" records OrderPlaced
    Then one dead letter of "OrderToInventory" holds the OrderPlaced event
    And it says that "inv-7" was ended and that "inv-9" was deleted, and holds neither command

  @handler_failure
  @C-2504
  Scenario Outline: A dead letter that a stream which is over left ends the same way when it is put back, unless the logic has changed
    # Proposed.
    Given dead letter 31 of the policy "OrderToInventory" holds the OrderPlaced event of order "order-1", for which it had sent a ReserveStock command to "inventory" "inv-7", which was ended
    And "OrderToInventory" has since handled the OrderConfirmed event of that order
    When <the logic>, and the operator puts back dead letter 31
    Then dead letter 31 is gone, and <outcome>
    And "OrderToInventory" is not handed OrderConfirmed again

    Examples:
      | the logic                                                    | outcome                                                                                                   |
      | nothing has changed                                          | a new dead letter holds the event, with reason ANGZARR_REASON_STREAM_ENDED, and an alert is raised         |
      | a corrected release answers OrderPlaced with one for "inv-8" | "inventory" "inv-8" records the reservation, and no dead letter holds the event                           |

  @handler_failure
  @C-2626
  Scenario Outline: An event that its handler went on past, put back, holds up nothing, whatever becomes of it
    Given dead letter 31 of the policy "OrderToInventory" holds the OrderPlaced event of order "order-1", for which it had sent a ReserveStock command to a stream that was ended
    And "OrderToInventory" has since handled the OrderConfirmed event of that order
    And a corrected release of "OrderToInventory" answers OrderPlaced with a command for "inventory" "inv-8", which <what happens>
    When the operator puts back dead letter 31, and order "order-1" records OrderShipped
    Then "OrderToInventory" handles OrderShipped, and OrderPlaced <what becomes of it>

    Examples:
      | what happens        | what becomes of it                                        |
      | answers UNAVAILABLE | waits by itself, until "inv-8" records the reservation    |
      | fails INTERNAL      | is on a new dead letter, which only an operator puts back |

  @handler_failure
  @C-2505
  Scenario: An event that a stream which is over sent to the DLQ is given again to nobody by itself
    # Proposed.
    Given a dead letter of the policy "OrderToInventory" holds the OrderPlaced event of order "order-1", for which it had sent a ReserveStock command to "inventory" "inv-7", which was ended
    When the program is started again, and order "order-1" records OrderShipped
    Then "OrderToInventory" is handed OrderShipped, and not OrderPlaced
    And the dead letter is as it was, and no further alert is raised

  @handler_failure
  @C-2506
  Scenario: Beside a message to a stream that is over, the others of the answer still hold the event until they are taken
    # Proposed.
    Given a policy "OrderToInventory" that answers OrderPlaced with a ReserveStock command for "inventory" "inv-7", which was ended, and a BookShipment command for "shipping", which cannot be reached
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then "OrderToInventory" is not handed OrderConfirmed, and no dead letter is written
    And once "shipping" can be reached, it handles BookShipment once, one dead letter holds the OrderPlaced event with reason ANGZARR_REASON_STREAM_ENDED, and "OrderToInventory" is handed OrderConfirmed

  @C-2509
  Scenario Outline: An ingester's fact to a stream that is over leaves a dead letter at once, and its feed goes on
    # Proposed.
    Given an ingester "StockFeed" that has taken in a fact for "inventory" "inv-7", which was <over>, and after it one for "inventory" "inv-8"
    When the facts are sent
    Then the first is sent once, and one dead letter of "StockFeed" holds that fact with its stream, with reason <reason>, and an alert is raised once
    And "inventory" "inv-8" records the second
    And an operator who throws that dead letter out has removed the last copy of the fact

    Examples:
      | over    | reason                       |
      | ended   | ANGZARR_REASON_STREAM_ENDED  |
      | deleted | ANGZARR_REASON_STREAM_DELETED |
