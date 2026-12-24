Feature: Call modes - how much of a command's or a fact's processing the caller waits for
  How much the caller waits for is a call-level choice, never part of the
  input: one RPC for each mode (docs/design/command-handling.md §1). A
  command has Handle, HandleAsync and HandleSync; a fact has Record and
  RecordSync. A fact has no form without waiting: its sender sends it again
  until it is recorded, and so must learn the outcome.

  Background:
    Given an "order" aggregate that accepts CreateOrder, and whose CancelOrder names the refusal OrderUnknown, refused for an unknown order
    And the "order" aggregate declares the fact RecordPaymentCapture
    And a projector "OrderSummary" subscribed to "order"
    And a projector "OrderAudit" subscribed to "order"
    And a projector "StockLevels" subscribed to "inventory" only
    And a policy "OrderFulfillment" translating OrderCreated into a ReserveStock command for "inventory"
    And a policy "StockToOrder" translating from "inventory" to "order"
    And a reactor "ShipmentBooker" subscribed to "order"

  @AGG-DECIDE-001
  Rule: A command is accepted, and all its events are recorded together, or it is refused, and nothing is recorded; a sender that waits is told which, but does not wait for what others do with the events, unless it names handlers to wait for

    The sender learns what became of its command, and half a decision never
    stands. A sender that does not wait: AGG-ASYNC-001.

  @C-0985
  Scenario Outline: An accepted command is answered with the events it recorded, in order
    Given <stream> holds <held> events
    When a client sends it <command> through Handle
    Then the answer is accepted, with delivery APPLIED, holding <events>
    And those events are the stream's next, from sequence <held> on, and it holds nothing after them

    Examples:
      | stream                                             | held | command                                                       | events                                        |
      | order "order-1"                                    | 0    | a CreateOrder command                                         | one OrderCreated event                        |
      | order "order-1"                                    | 0    | a CreateOrder command listing two items                       | an OrderCreated and then two ItemAdded events |
      | order "order-1"                                    | 3    | an AddItem command                                            | one ItemAdded event                           |
      | order "order-1"                                    | 3    | a command its business logic answers with no event            | no event                                      |
      | the "inventory" stream that the sku "SKU-42" names | 0    | a ReserveStock command whose content names it by sku "SKU-42" | one StockReserved event                       |

  @C-0204
  Scenario: A command whose events cannot all be recorded records none of them
    Given order "order-1" holds 3 events
    And the store fails while it records the second of a command's three events
    When a client sends that command to order "order-1" through Handle
    Then the call fails UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE
    And order "order-1" holds the same 3 events, and no handler is ever given one of the command's

  @C-0986
  Scenario Outline: A refused command is answered, not failed, with the refusal its business logic gave
    Given the "order" aggregate refuses <command> with the refusal <refusal>
    When <sender> sends <command>
    Then the call does not fail
    And the answer is refused, carrying <refusal>, and no text of the business logic's
    And it holds no event and no projection, and nothing is recorded

    Examples:
      | sender                                             | command                                   | refusal                                            |
      | a client through Handle                            | a CancelOrder for the unknown order "o-9" | OrderUnknown with order "o-9"                      |
      | a client through HandleSync, naming "OrderSummary" | a CancelOrder for the unknown order "o-9" | OrderUnknown with order "o-9"                      |
      | a client through Handle                            | an AddItem for an item whose price moved  | PriceMoved, which asks it to look and decide again |
      | a policy                                           | an AddItem for an order that is closed    | OrderClosed                                        |

  @C-1474
  Scenario Outline: A call is answered with its own events, whatever others do with them
    # An application must not learn to rely, in one process, on a reaction
    # having run when the call returns: between processes, it has not.
    Given the application runs <configuration>
    And neither "OrderSummary" nor "OrderFulfillment" can finish its work on any OrderCreated event
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event with delivery APPLIED and no projections
    And "OrderSummary" and "OrderFulfillment" go on trying after the answer was returned

    Examples:
      | configuration |
      | in process    |
      | over a broker |

  @AGG-ASYNC-001
  Rule: The sender of a command sent without waiting learns only that it was handled, in one process, and that the call is not implemented, between processes

    An application must not learn to rely, in one process, on an answer it
    would not get between processes. A refusal is in the log line alone. A
    command that was malformed or met a failure was not handled, so its sender
    is told.

  @C-0425
  Scenario Outline: A command sent without waiting does not bring its decision back
    Given the application runs <where>
    And "OrderSummary" cannot project any OrderCreated event
    When a client sends <command> through HandleAsync
    Then <answer>
    And <recorded>, and <logged>

    Examples:
      | where                | command                                             | answer                                                                  | recorded                           | logged                                               |
      | in one process       | a CreateOrder command                               | the call succeeds, and its answer is empty                              | its OrderCreated event is recorded | the command's log line says accepted                 |
      | in one process       | a CancelOrder command for the unknown order "o-9"   | the call succeeds, and its answer is empty                              | nothing is recorded                | the command's log line says refused, OrderUnknown    |
      | in one process       | a CreateOrder command that expects sequence 4       | the call succeeds, and its answer is empty                              | nothing is recorded                | the command's log line says sequence error           |
      | in one process       | a CreateOrder command that does not say who sent it | the call fails INVALID_ARGUMENT, naming the provenance field            | nothing is recorded                | the error is logged                                  |
      | in one process       | a CreateOrder command while the store is away       | the call fails UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE | nothing is recorded                | the command's log line says failed, with that reason |
      | in several processes | a CreateOrder command                               | the call fails UNIMPLEMENTED                                            | nothing is recorded                | the business logic is not asked                      |

  @BUS-CALL-001
  Rule: A caller that waits for handlers, of any kind, is served before the streams nobody waits for, and is answered with what each made of the events recorded on that stream because of its call; a message to another stream is not waited for; a repeated call that finds the events already handled is told so, without the result

    The caller needs to see its own write, or to know who has heard, and must
    not pay for other streams' backlog. A message that a handler sends back to
    the same stream is waited for, and so are the named handlers of what it
    records there. One to another stream is answered as decided: whether it
    arrives is not told. A request that writes to several streams, such as a
    shred, is answered for each of them. What a handler made at
    an earlier event is not kept.

  @C-1522
  Scenario Outline: A synchronous call does not wait behind other streams
    Given events reach "OrderSummary" <by>, it handles one stream at a time, and thousands of other orders each have events waiting for it, one of them a hundred thousand
    And "OrderSummary" has not yet projected the first two events of order "order-1", which wait behind them
    When a command that records a third is sent through HandleSync naming the projector "OrderSummary"
    Then the next stream "OrderSummary" is handed is order "order-1"'s: the first two events and then the third, each once
    And the call is answered before the other orders' waiting events are all projected
    And those events are then projected, each once

    Examples:
      | by                                     |
      | in process                             |
      | over a broker, in a process of its own |

  @C-1457
  Scenario Outline: A named projector behind on the stream is caught up before the call's events
    Given "OrderSummary" has not yet projected the first two events of order "order-1", <why>
    When a command that records a third and a fourth is sent through HandleSync naming the projector "OrderSummary"
    Then "OrderSummary" projects the first two events, then the third and the fourth, each once
    And the answer is accepted, its projections holding the "OrderSummary" Projection covering the fourth

    Examples:
      | why                                                                      |
      | which it was never given                                                 |
      | having failed on the first, its letter kept, for a cause that has passed |

  @C-0808
  Scenario Outline: A synchronous call answers one projection for each projector it names, and waits for nothing else
    Given a projector "OrderHistory" subscribed to "order" that never answers
    When a <input> is sent through <call> naming the projectors "OrderSummary", "OrderAudit" and "OrderSummary"
    Then the answer is accepted, holding the <event> event with delivery APPLIED
    And its projections hold exactly one Projection for "OrderSummary" and one for "OrderAudit", each covering that event
    And "OrderSummary" projects the event once
    And the answer carries nothing of the OrderFulfillment policy

    Examples:
      | input                     | call       | event           |
      | CreateOrder command       | HandleSync | OrderCreated    |
      | RecordPaymentCapture fact | RecordSync | PaymentCaptured |

  @C-1531
  Scenario: A caller gets its result though ordinary delivery reaches the projector first
    Given "OrderSummary" is projecting an earlier event of order "order-1"
    When a command to order "order-1" is sent through HandleSync naming the projector "OrderSummary"
    And "OrderSummary" goes straight on to the command's event, before the call's own turn
    Then the answer is accepted, its projections holding the "OrderSummary" Projection covering that event, with what "OrderSummary" answered for it
    And "OrderSummary" projects the event once

  @error_keys
  @C-0811
  Scenario Outline: A synchronous command sent again is answered as already applied, and waits only for a handler still to handle it
    Given a CreateOrder command sent through HandleSync naming "<handler>" recorded its OrderCreated event, and <ended>
    When the caller sends the command again with the same command_id through HandleSync naming "<handler>"
    Then business code is not invoked, and nothing is recorded
    And the answer is accepted, holding that event with delivery DUPLICATE, and for "<handler>" <result>
    And "<handler>" handled the event once in all

    Examples:
      | handler        | ended                                                                                                                    | result                                             |
      | OrderSummary   | the call answered its error ANGZARR_REASON_SYNC_PROJECTION_FAILED, for a cause that passes while the repeated call waits | what it answered once it had handled the event     |
      | OrderSummary   | it has handled the event                                                                                                 | that it had already handled it, without its result |
      | ShipmentBooker | it has handled the event                                                                                                 | that it had already handled it, without its result |

  @C-1534
  Scenario Outline: Each kind of handler answers a caller with what it made of the event
    Given a <kind> "OrderWatcher" following "order", which on OrderCreated <does>
    When a CreateOrder command is sent through HandleSync naming "OrderWatcher"
    Then the answer is accepted, holding the OrderCreated event, and for "OrderWatcher" <result>

    Examples:
      | kind            | does                                                                                             | result                                                                                                             |
      | policy          | sends ReserveStock to "inventory", whose business process is away                                | the ReserveStock command, as decided                                                                               |
      | policy          | sends nothing                                                                                    | an empty result                                                                                                    |
      | reactor         | books a shipment and sends the order a ShipmentBooked fact                                       | that it acted, and the fact with the event it recorded                                                             |
      | reactor         | finds the shipment already booked                                                                | that it was already done, and no message                                                                           |
      | process manager | records FulfillmentStarted and sends ReserveStock to "inventory"                                 | its flow, the FulfillmentStarted event and the ReserveStock command                                                |
      | process manager | records FulfillmentStarted and sends ReserveStock to "inventory", whose business process is away | its flow, the FulfillmentStarted event and the ReserveStock command, as decided, though its flow holds nothing yet |

  @C-1535
  Scenario: The wait follows what comes back to the same stream, and no other
    Given "ShipmentBooker" answers OrderCreated with a ShipmentBooked fact for the order and a command for "billing"
    And "billing" answers that command with an event that a policy turns into a fact for the order
    When a CreateOrder command is sent through HandleSync naming "ShipmentBooker" and "OrderSummary"
    Then the "OrderSummary" Projection covers the event that the ShipmentBooked fact recorded
    And the answer waits neither for "billing" nor for what comes of its event

  @BUS-CALL-002
  Rule: If a handler that a caller waits for fails, is suspended or takes too long, the caller is given that handler's error beside the results of the others, and what was recorded stands

    Waiting would block the caller on a repair, and a recorded event is
    never taken back. The other handlers still run and answer. The one that
    failed leaves a letter, as without a caller. The caller waits one time
    for the whole call, which also ends a wait that would go on for ever. It
    sends the command again under the same id, or reads.

  @error_keys
  @C-0677
  Scenario Outline: One named handler fails or takes too long, and the others still run and answer
    Given the projector "OrderSummary" <trouble>, and "OrderAudit" and "ShipmentBooker" handle every event
    When a CreateOrder command is sent through HandleSync naming "OrderSummary", "OrderAudit" and "ShipmentBooker"
    Then the answer is accepted, holding the OrderCreated event, with the results of "OrderAudit" and "ShipmentBooker" for it
    And for "OrderSummary" it holds the error UNAVAILABLE with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED, arg stream naming the order stream, arg projector "OrderSummary" and arg cause naming <cause>, and no text
    And the OrderCreated event stays persisted, and <afterwards>

    Examples:
      | trouble                                                              | cause                                  | afterwards                                         |
      | fails UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | one dead letter holds the event for "OrderSummary" |
      | is still at work when the time the coordinator waits has passed      | ANGZARR_REASON_HANDLER_UNAVAILABLE     | "OrderSummary" projects the event once it is done  |
      | fails INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR    | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | one dead letter holds the event for "OrderSummary" |

  @error_keys
  @C-1458
  Scenario Outline: A named handler that cannot be handed the call's events is not waited for, and the others answer
    Given <state>
    When a command to order "order-1" is sent through HandleSync naming "<handler>" and "OrderAudit"
    Then the answer is accepted, holding the command's events, with the result of "OrderAudit"
    And for "<handler>" it holds at once the error UNAVAILABLE with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED and arg projector "<handler>"
    And the command's events stay persisted
    And "<handler>" is handed none of the command's events

    Examples:
      | handler        | state                                            |
      | OrderSummary   | "OrderSummary" is suspended on order "order-1"   |
      | ShipmentBooker | the business process of "ShipmentBooker" is away |

  @error_keys
  @C-1536
  Scenario: An endless exchange with the same stream ends the wait, and nothing else
    Given a reactor "OrderEcho" that answers every event of an order with a fact for that order, which records an event
    When a CreateOrder command is sent through HandleSync naming "OrderEcho" and "OrderSummary"
    Then once the time the coordinator waits has passed, the answer is accepted, and for "OrderEcho" it holds the error with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED and arg cause naming ANGZARR_REASON_HANDLER_UNAVAILABLE
    And for "OrderSummary" it holds the Projection of what it had handled by then
    And every event recorded stays persisted, and "OrderEcho" is handed the next one

  @C-1537
  Scenario Outline: Whoever asks for a wipe, an end or a shred learns which handlers have heard, on every stream it wrote to
    Given "OrderSummary" and "ShipmentBooker" have handled every event of the orders "order-1", "order-2" and "order-3"
    And orders "order-2" and "order-3" hold sensitive values of the subject "Alice"
    And the business process of "ShipmentBooker" is away
    When <request> is asked for, naming "OrderSummary" and "ShipmentBooker"
    Then it is done, and for each of <streams> the answer holds a result for "OrderSummary" and an error for "ShipmentBooker"
    And once "ShipmentBooker" is back and has handled what it was not given, the same request again is answered that both had already handled it, on each of them

    Examples:
      | request                        | streams                        |
      | a wipe of order "order-1"      | order "order-1"                |
      | the end of order "order-1"     | order "order-1"                |
      | a shred of the subject "Alice" | orders "order-2" and "order-3" |
