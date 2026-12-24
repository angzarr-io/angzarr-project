Feature: Call modes - how much of a command's or a fact's processing the caller waits for
  How much the caller waits for is a call-level choice, never part of the
  input: one coordinator RPC per mode (decision 14.121;
  docs/design/command-handling.md §1). Commands: Handle, HandleAsync,
  HandleSync. Facts: Record and RecordSync only, with no asynchronous form,
  because a fact's sender retries and so must learn the outcome (decision
  14.120). Every mode persists the decision's events before answering, and
  publishes them downstream.

  A command's answer is OK and is one of two (decision 14.124): accepted
  (its events and the delivery, APPLIED or DUPLICATE, and for HandleSync
  the result of each named handler, or its error) or refused (the typed refusal, one of
  the command's refuses types). A refusal is the business's final answer:
  it records nothing and is never retried. A fact's answer is accepted
  only. A status means there was no business answer: a bug, infrastructure
  trouble, a bad request, or a lost race on an explicit expected sequence.

  The synchronous forms take the registered names of the handlers to wait
  for: projectors, policies, reactors and process managers. The list is
  required: an empty one is INVALID_ARGUMENT
  ANGZARR_REASON_SYNC_NO_PROJECTORS, and a named handler not subscribed to
  the input's aggregate, an unknown name included, is INVALID_ARGUMENT
  ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED (args aggregate, projector),
  both before anything runs. A command sent again under the same id is
  answered as already applied. A named handler's failure never fails the
  call. A handler that is not named is not waited for: no runtime promises a
  caller that it has run, or has not, when its call returns (decision
  14.198; delivery_configurations.feature).

  Background:
    Given an "order" aggregate that accepts CreateOrder, and whose CancelOrder names the refusal OrderUnknown, refused for an unknown order
    And the "order" aggregate declares the fact RecordPaymentCapture
    And a projector "OrderSummary" subscribed to "order"
    And a projector "OrderAudit" subscribed to "order"
    And a projector "StockLevels" subscribed to "inventory" only
    And a policy "OrderFulfillment" translating OrderCreated into a ReserveStock command for "inventory"
    And a policy "StockToOrder" translating from "inventory" to "order"
    And a reactor "ShipmentBooker" subscribed to "order"

  @C-0425
  Scenario: HandleAsync returns once the command is enqueued, with nothing of the decision
    When a CreateOrder command is sent through HandleAsync
    Then the answer is google.protobuf.Empty
    And the command is processed later, its OrderCreated event persisted
    And the OrderCreated event is published to the bus
    And the OrderSummary projector and the OrderFulfillment policy receive it from the bus

  @C-0985
  Scenario: Handle answers an accepted command with its events and the delivery
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event with delivery APPLIED and no projections

  @C-0427
  Scenario: Handle surfaces acceptance synchronously and defers downstream work
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event
    And the OrderSummary projector has not necessarily run when the answer is returned
    And the OrderCreated event is published to the bus

  @C-0986
  Scenario: Handle answers a refused command OK, with the typed refusal and nothing recorded
    # Decision 14.124: a refusal is the business's answer, not an error;
    # the coordinator adds no text of its own.
    Given the CancelOrder handler refuses an unknown order with an OrderUnknown refusal with order "o-9"
    When a CancelOrder command for order "o-9" is sent through Handle
    Then the call does not fail
    And the answer is refused, carrying the OrderUnknown refusal with order "o-9"
    And no events are persisted

  @C-0987
  Scenario: A refusal the command does not declare is a bug the coordinator reports
    # Decision 14.124: the command's refuses is the whole set it may answer.
    Given the CancelOrder handler refuses with an OrderLocked refusal, which CancelOrder does not list
    When a CancelOrder command is sent through Handle
    Then the call fails INTERNAL with reason ANGZARR_REASON_UNDECLARED_REFUSAL, arg command_type naming CancelOrder and arg refusal_type naming OrderLocked
    And no events are persisted

  @C-0988
  Scenario: The coordinator counts refusals per command and refusal type
    # Status metrics no longer show refusals (decision 14.124).
    Given the CancelOrder handler refuses an unknown order with an OrderUnknown refusal
    When a CancelOrder command for an unknown order is sent through Handle
    Then the coordinator's refusal count for CancelOrder and OrderUnknown rises by one

  @C-0989
  Scenario: HandleSync answers a refused command refused, waiting for nothing
    When a CancelOrder command for an unknown order is sent through HandleSync naming the projector "OrderSummary"
    Then the answer is refused, carrying the OrderUnknown refusal
    And no projection is answered and no events are persisted

  @C-0809
  Scenario: A synchronous call naming no handler is refused before anything runs
    # Decision 14.107: a caller that waits for no handler calls Handle or
    # Record; an empty list would be a second path to it.
    When a CreateOrder command is sent through HandleSync naming no handlers
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_NO_PROJECTORS and no args
    And business code is not invoked
    And no events are persisted

  @C-0810
  Scenario Outline: A synchronous call naming a handler not subscribed to the input's aggregate is refused before anything runs
    When a CreateOrder command is sent through HandleSync naming "OrderSummary" and "<handler>"
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED, arg aggregate "order" and arg projector "<handler>"
    And business code is not invoked
    And no events are persisted

    Examples:
      | handler       |
      | StockLevels   |
      | StockToOrder  |
      | NoSuchHandler |

  @C-0990
  Scenario: Record answers a fact accepted, with its events and the delivery
    When a RecordPaymentCapture fact is sent through Record
    Then the answer is accepted, holding the PaymentCaptured event with delivery APPLIED

  @BUS-CALL-001
  Rule: A caller that waits for handlers, of any kind, is served before the streams nobody waits for, and is answered with what each made of the events recorded on that stream because of its call; a message to another stream is not waited for; a repeated call that finds the events already handled is told so, without the result

    The caller needs to see its own write, or to know who has heard, and must
    not pay for other streams' backlog. A message that a handler sends back to
    the same stream is waited for, and so are the named handlers of what it
    records there. One to another stream is answered as decided: whether it
    arrives is not told. A request that writes to several streams, such as a
    purge with its forks, is answered for each of them. What a handler made at
    an earlier event is not kept.

  @C-1522
  Scenario: A synchronous call does not wait behind other streams
    Given "OrderSummary" handles one stream at a time, and a thousand other orders each have events waiting for it
    And "OrderSummary" has not yet projected the first two events of order "order-1", which wait behind them
    When a command that records a third is sent through HandleSync naming the projector "OrderSummary"
    Then the next stream "OrderSummary" is handed is order "order-1"'s: the first two events and then the third, each once
    And the call is answered before the other orders' waiting events are all projected
    And those events are then projected, each once

  @C-1457
  Scenario: A named projector behind on the stream is caught up before the call's events
    Given "OrderSummary" has not yet projected the first two events of order "order-1"
    When a command that records a third and a fourth is sent through HandleSync naming the projector "OrderSummary"
    Then "OrderSummary" projects the first two events, then the third and the fourth, each once
    And the answer is accepted, its projections holding the "OrderSummary" Projection covering the fourth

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
      | kind            | does                                                              | result                                                              |
      | policy          | sends ReserveStock to "inventory", whose business process is away | the ReserveStock command, as decided                                |
      | policy          | sends nothing                                                     | an empty result                                                     |
      | reactor         | books a shipment and sends the order a ShipmentBooked fact        | that it acted, and the fact with the event it recorded              |
      | reactor         | finds the shipment already booked                                 | that it was already done, and no message                            |
      | process manager | records FulfillmentStarted and sends ReserveStock to "inventory"  | its flow, the FulfillmentStarted event and the ReserveStock command |

  @C-1535
  Scenario: The wait follows what comes back to the same stream, and no other
    Given "ShipmentBooker" answers OrderCreated with a ShipmentBooked fact for the order and a command for "billing"
    And "billing" answers that command with an event that a policy turns into a fact for the order
    When a CreateOrder command is sent through HandleSync naming "ShipmentBooker" and "OrderSummary"
    Then the "OrderSummary" Projection covers the event that the ShipmentBooked fact recorded
    And the answer waits neither for "billing" nor for what comes of its event

  @BUS-CALL-002
  Rule: If a handler that a caller waits for fails, is stuck or takes too long, the caller is given that handler's error beside the results of the others, and what was recorded stands

    Waiting would block the caller on a repair, and a recorded event is never
    taken back. The other handlers still run and answer. The one that failed is
    tried again, or waits for a person, as without a caller. The caller waits
    one time for the whole call, which also ends a wait that would go on for
    ever. It sends the command again under the same id, or reads.

  @error_keys
  @C-0677
  Scenario Outline: One named handler fails or takes too long, and the others still run and answer
    Given the projector "OrderSummary" <trouble>, and "OrderAudit" and "ShipmentBooker" handle every event
    When a CreateOrder command is sent through HandleSync naming "OrderSummary", "OrderAudit" and "ShipmentBooker"
    Then the answer is accepted, holding the OrderCreated event, with the results of "OrderAudit" and "ShipmentBooker" for it
    And for "OrderSummary" it holds the error UNAVAILABLE with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED, arg stream naming the order stream, arg projector "OrderSummary" and arg cause naming <cause>, and no text
    And the OrderCreated event stays persisted, and <afterwards>

    Examples:
      | trouble                                                              | cause                                  | afterwards                                                                 |
      | fails UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | once "OrderSummary" can, it projects the event, with no later event needed |
      | is still at work when the time the coordinator waits has passed      | ANGZARR_REASON_HANDLER_UNAVAILABLE     | once "OrderSummary" can, it projects the event, with no later event needed |
      | fails INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR    | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | one dead letter holds the event for "OrderSummary"                         |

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
      | handler        | state                                                                       |
      | OrderSummary   | order "order-1" is parked for "OrderSummary"                                |
      | OrderSummary   | "OrderSummary" is stuck on order "order-1" by a failure that has not passed |
      | OrderSummary   | "OrderSummary" is suspended on order "order-1"                              |
      | ShipmentBooker | order "order-1" is parked for "ShipmentBooker"                              |

  @error_keys
  @C-1536
  Scenario: An endless exchange with the same stream ends the wait, and nothing else
    Given a reactor "OrderEcho" that answers every event of an order with a fact for that order, which records an event
    When a CreateOrder command is sent through HandleSync naming "OrderEcho" and "OrderSummary"
    Then once the time the coordinator waits has passed, the answer is accepted, and for "OrderEcho" it holds the error with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED and arg cause naming ANGZARR_REASON_HANDLER_UNAVAILABLE
    And for "OrderSummary" it holds the Projection of what it had handled by then
    And every event recorded stays persisted, and "OrderEcho" is handed the next one

  @C-1537
  Scenario Outline: Whoever asks for a purge, an end or a shred learns which handlers have heard, on every stream it wrote to
    Given "OrderSummary" and "ShipmentBooker" have handled every event of the orders "order-1", "order-2" and "order-3"
    And order "order-1" is forked into edition "what-if", and orders "order-2" and "order-3" hold personal data of "Alice"
    And the business process of "ShipmentBooker" is away
    When <request> is asked for, naming "OrderSummary" and "ShipmentBooker"
    Then it is done, and for each of <streams> the answer holds a result for "OrderSummary" and an error for "ShipmentBooker"
    And once "ShipmentBooker" is back and has handled what it was not given, the same request again is answered that both had already handled it, on each of them

    Examples:
      | request                                          | streams                                |
      | a purge of order "order-1"                       | order "order-1" and its fork "what-if" |
      | the end of the fork "what-if" of order "order-1" | the fork "what-if" of order "order-1"  |
      | a shred of the personal data of "Alice"          | orders "order-2" and "order-3"         |
