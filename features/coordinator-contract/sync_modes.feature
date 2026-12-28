Feature: Call modes - how much of a command's or a fact's processing the caller waits for
  How much the caller waits for is a call-level choice, never part of the
  input: one RPC for each mode (docs/design/command-handling.md §1). A
  command has Handle and HandleSync; a fact has Record and RecordSync. Every
  sender waits at least until its message is recorded or refused.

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
    stands.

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
  Scenario Outline: A command whose events cannot all be recorded records none of them
    Given an application whose store is <store>
    And order "order-1" holds 3 events
    And the store fails while it records the second of a command's three events
    When a client sends that command to order "order-1" through Handle
    Then the call fails UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE
    And order "order-1" holds the same 3 events, and no handler is ever given one of the command's

    Examples:
      | store  |
      | SQLite |

  @C-0986
  Scenario Outline: A refused command is answered, not failed, with the refusal its business logic gave
    Given the "order" aggregate refuses <command> with the refusal <refusal>
    When <sender> sends <command>
    Then the call does not fail
    And the answer is refused, carrying <refusal>, and no text of the business logic's
    And it holds no event and no handler's result, and nothing is recorded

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
    Given the application's event bus is <event bus>
    And neither "OrderSummary" nor "OrderFulfillment" can finish its work on any OrderCreated event
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event with delivery APPLIED and no results
    And it was returned before either "OrderSummary" or "OrderFulfillment" had finished

    Examples:
      | event bus          |
      | the in-process bus |

    @parked
    Examples:
      | event bus |
      | NATS      |

  @BUS-CALL-001
  Rule: A caller that waits for handlers, of any kind, is served before the streams nobody waits for, and is answered with what each made of the events recorded on that stream because of its call; a message to another stream is not waited for; a repeated call that finds the events already handled is told so, without the result

    The caller needs to see its own write, or to know who has heard, and must
    not pay for other streams' backlog. A message that a handler sends back to
    the same stream is waited for, and so are the named handlers of what it
    records there. One to another stream is answered as decided: whether it
    arrives is not told. What a handler made at an earlier event is not kept.
    Where a broker is attached, it must have the events as well: BUS-DONE-001.

  @C-1522
  Scenario Outline: A synchronous call does not wait behind other streams
    Given events reach "OrderSummary", running <handler runs>, over <event bus>, it handles one stream at a time, and thousands of other orders each have events waiting for it, one of them a hundred thousand
    And "OrderSummary" has not yet projected the first two events of order "order-1", which wait behind them
    When a command that records a third is sent through HandleSync naming the projector "OrderSummary"
    Then the next stream "OrderSummary" is handed is order "order-1"'s: the first two events and then the third, each once
    And the call is answered before the other orders' waiting events are all projected
    And those events are then projected, each once

    Examples:
      | handler runs     | event bus          |
      | beside the store | the in-process bus |

    @parked
    Examples:
      | handler runs       | event bus |
      | in another process | NATS      |

  @C-1457
  Scenario Outline: A named projector behind on the stream is caught up before the call's events
    Given "OrderSummary" has not yet projected the first two events of order "order-1", <why>
    When a command that records a third and a fourth is sent through HandleSync naming the projector "OrderSummary"
    Then "OrderSummary" projects the first two events, then the third and the fourth, each once
    And the answer is accepted, its results holding that of "OrderSummary" for the fourth

    Examples:
      | why                                                                           |
      | which it was never given                                                      |
      | having failed on the first, its dead letter kept, for a cause that has passed |

  @C-0808
  Scenario Outline: A synchronous call answers one result for each handler it names, and waits for nothing else
    Given a projector "OrderHistory" subscribed to "order" that never answers
    When a <input> is sent through <call> naming the projectors "OrderSummary", "OrderAudit" and "OrderSummary"
    Then the answer is accepted, holding the <event> event with delivery APPLIED
    And its results are exactly one for "OrderSummary" and one for "OrderAudit", each for that event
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
    And "OrderSummary" goes straight on to the command's event, before it takes up the call that waits
    Then the answer is accepted, its results holding that of "OrderSummary" for that event, with what "OrderSummary" answered for it
    And "OrderSummary" projects the event once

  @error_keys
  @C-0811
  Scenario Outline: A synchronous command sent again is answered as already applied, and waits only for a handler still to handle it
    Given a CreateOrder command sent through HandleSync naming <handler> recorded its OrderCreated event, and <ended>
    When the caller sends the command again with the same command_id through HandleSync naming <handler>
    Then business code is not invoked, and nothing is recorded
    And the answer is accepted, holding that event with delivery DUPLICATE, and for <handler> <result>
    And <handler> handled the event once in all

    Examples:
      | handler                       | ended                                                                                                                 | result                                             |
      | the projector "OrderSummary"  | the call answered its error ANGZARR_REASON_SYNC_HANDLER_FAILED, for a cause that passes while the repeated call waits | what it answered once it had handled the event     |
      | the projector "OrderSummary"  | it has handled the event                                                                                              | that it had already handled it, without its result |
      | the reactor "ShipmentBooker"  | it has handled the event                                                                                              | that it had already handled it, without its result |
      | the policy "OrderToInventory" | it has handled the event                                                                                              | that it had already handled it, without its result |

  @C-1534
  Scenario Outline: Each kind of handler answers a caller with what it made of the event
    Given <handler> following "order", which on OrderCreated <does>
    When a CreateOrder command is sent through HandleSync naming <handler>
    Then the answer is accepted, holding the OrderCreated event, and for <handler> <result>

    Examples:
      | handler                      | does                                                               | result                                                                     |
      | the policy "OrderWatcher"    | sends ReserveStock to "inventory", which cannot be reached         | the ReserveStock command, as decided                                       |
      | the policy "OrderWatcher"    | sends the order a ShipOrder command, which it refuses with NotPaid | the ShipOrder command, and the refusal NotPaid in place of recorded events |
      | the policy "OrderWatcher"    | sends nothing                                                      | an empty result                                                            |
      | the reactor "OrderWatcher"   | books a shipment and sends the order a ShipmentBooked fact         | that it acted, and the fact with the event it recorded                     |
      | the reactor "OrderWatcher"   | finds the shipment already booked                                  | that it was already done, and no message                                   |
      | the projector "OrderWatcher" | writes the order's row in a database of its own                    | that it is done, and nothing else                                          |

  @C-1535
  Scenario: The wait follows what comes back to the same stream, and no other
    Given "ShipmentBooker" answers OrderCreated with a ShipmentBooked fact for the order and a command for "billing"
    And "billing" answers that command with an event that a policy turns into a fact for the order
    When a CreateOrder command is sent through HandleSync naming "ShipmentBooker" and "OrderSummary"
    Then the result of "OrderSummary" is for the event that the ShipmentBooked fact recorded
    And the answer waits neither for "billing" nor for what comes of its event

  @BUS-CALL-002
  Rule: If a handler that a caller waits for fails, is suspended or takes too long, the caller is given that handler's error beside the results of the others, and what was recorded stands

    Waiting would block the caller on a repair, and a recorded event is
    never taken back. The other handlers still run and answer. The one that
    failed leaves a dead letter, as without a caller. The caller waits one time
    for the whole call, which also ends a wait that would go on for ever. It
    sends the command again under the same id, or reads.

  @error_keys
  @C-0677
  Scenario Outline: One named handler fails or takes too long, and the others still run and answer
    Given the projector "OrderSummary" <trouble>, and "OrderAudit" and "ShipmentBooker" handle every event
    When a CreateOrder command is sent through HandleSync naming "OrderSummary", "OrderAudit" and "ShipmentBooker"
    Then the answer is accepted, holding the OrderCreated event, with the results of "OrderAudit" and "ShipmentBooker" for it
    And for "OrderSummary" it holds the error UNAVAILABLE with reason ANGZARR_REASON_SYNC_HANDLER_FAILED, arg stream naming the order stream, arg handler "OrderSummary" and arg cause naming <cause>, and no text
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
    When a command to order "order-1" is sent through HandleSync naming <handler> and "OrderAudit"
    Then the answer is accepted, holding the command's events, with the result of "OrderAudit"
    And for <handler> it holds at once the error UNAVAILABLE with reason ANGZARR_REASON_SYNC_HANDLER_FAILED and an arg handler that names it
    And the command's events stay persisted
    And <handler> is handed none of the command's events

    Examples:
      | handler                      | state                                |
      | the projector "OrderSummary" | angzarr has suspended "OrderSummary" |

    @parked
    Examples:
      | handler                      | state                                            |
      | the reactor "ShipmentBooker" | the business process of "ShipmentBooker" is away |

  @error_keys
  @C-1536
  Scenario: An exchange with the same stream that outlasts the wait ends the wait, and nothing else
    Given a reactor "OrderEcho" that answers every event of an order with a fact for that order, which records an event
    And "OrderEcho", which has no time limit of its own, is still at work on the fourth of these events when the time the coordinator waits has passed
    When a CreateOrder command is sent through HandleSync naming "OrderEcho" and "OrderSummary"
    Then once the time the coordinator waits has passed, the answer is accepted, and for "OrderEcho" it holds the error with reason ANGZARR_REASON_SYNC_HANDLER_FAILED and arg cause naming ANGZARR_REASON_HANDLER_UNAVAILABLE
    And for "OrderSummary" it holds the result of what it had handled by then
    And every event recorded stays persisted, and once "OrderEcho" is done with the fourth it is handed the next one

  @error_keys
  @C-2314
  Scenario: A caller is told that a handler he waits for has reached the limit of its chain
    Given a reactor "OrderEcho" that answers every event of an order with a fact for that order, which records an event
    And its platform sets a limit of 3 reactions
    When a CreateOrder command is sent through HandleSync naming "OrderEcho" and "OrderSummary"
    Then before the time the coordinator waits has passed, the answer is accepted, and for "OrderEcho" it holds the error with reason ANGZARR_REASON_SYNC_HANDLER_FAILED and arg cause naming ANGZARR_REASON_HOP_COUNT_EXCEEDED
    And for "OrderSummary" it holds the result of all 4 events
    And the 4 events stay persisted: the command's, and one for each of the 3 facts

  @C-1537
  Scenario: Whoever asks for an end learns which handlers have heard
    Given "OrderSummary" and "ShipmentBooker" have handled every event of order "order-1"
    And "ShipmentBooker" now answers UNAVAILABLE to all that it is handed
    When the end of order "order-1" is asked for, naming "OrderSummary" and "ShipmentBooker"
    Then it is done, and the answer holds a result for "OrderSummary" and an error for "ShipmentBooker"
    And once "ShipmentBooker" can answer and has handled the end, the same request again is answered that both had already handled it

  @C-2257
  Scenario: Whoever deletes a stream learns which handlers have heard
    Given the application is a delete build
    And "OrderSummary" and "ShipmentBooker" have handled every event of order "order-1"
    And "ShipmentBooker" now answers UNAVAILABLE to all that it is handed
    When order "order-1" is deleted by a call that names "OrderSummary" and "ShipmentBooker"
    Then it is done, and the answer holds a result for "OrderSummary" and an error for "ShipmentBooker"

  @C-1550
  Scenario: A caller is told that the stream was deleted before a named handler had the call's events
    Given the application is a delete build
    And a CreateOrder command for order "order-1" was sent through HandleSync naming "OrderSummary", and its events are recorded
    When order "order-1" is deleted, and "OrderSummary"'s coordinator hears of that before it hands them over
    Then the answer is accepted, and for "OrderSummary" it holds the error with reason ANGZARR_REASON_STREAM_PURGED, naming order "order-1"
