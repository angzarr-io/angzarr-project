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

  @C-0988
  Scenario: The coordinator counts refusals per command and refusal type
    # Status metrics no longer show refusals (decision 14.124).
    Given the CancelOrder handler refuses an unknown order with an OrderUnknown refusal
    When a CancelOrder command for an unknown order is sent through Handle
    Then the coordinator's refusal count for CancelOrder and OrderUnknown rises by one

  @C-0809
  Scenario: A synchronous call naming no projector is refused before anything runs
    # Decision 14.107: a caller that waits for no projector calls Handle or
    # Record; an empty list would be a second path to it.
    When a CreateOrder command is sent through HandleSync naming no projectors
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_NO_PROJECTORS and no args
    And business code is not invoked
    And no events are persisted

  @C-0810
  Scenario Outline: A synchronous call naming a projector not subscribed to the input's aggregate is refused before anything runs
    When a CreateOrder command is sent through HandleSync naming the projectors "OrderSummary" and "<projector>"
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED, arg aggregate "order" and arg projector "<projector>"
    And business code is not invoked
    And no events are persisted

    Examples:
      | projector       |
      | StockLevels     |
      | NoSuchProjector |

  @AGG-DECIDE-001
  Rule: A command is accepted, and all its events are recorded together, or it is refused, and nothing is recorded; a sender that waits is told which, but does not wait for what others do with the events, unless it names projectors

    The sender learns what became of its command, and half a decision never
    stands. A sender that does not wait: AGG-ASYNC-001.

  @C-0985
  Scenario Outline: An accepted command is answered with the events it recorded, in order
    Given <stream> holds <held> events
    When a client sends it <command> through Handle
    Then the answer is accepted, with delivery APPLIED, holding <events>
    And those events are the stream's next, from sequence <held> on, and it holds nothing after them

    Examples:
      | stream                                                    | held | command                                                       | events                                       |
      | order "order-1"                                           | 0    | a CreateOrder command                                         | one OrderCreated event                       |
      | order "order-1"                                           | 0    | a CreateOrder command listing two items                       | an OrderCreated and then two ItemAdded events |
      | order "order-1"                                           | 3    | an AddItem command                                            | one ItemAdded event                          |
      | order "order-1"                                           | 3    | a command its business logic answers with no event            | no event                                     |
      | the "inventory" stream that the sku "SKU-42" names        | 0    | a ReserveStock command whose content names it by sku "SKU-42" | one StockReserved event                      |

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
      | sender                                                      | command                                | refusal                                                    |
      | a client through Handle                                     | a CancelOrder for the unknown order "o-9" | OrderUnknown with order "o-9"                           |
      | a client through HandleSync, naming "OrderSummary"          | a CancelOrder for the unknown order "o-9" | OrderUnknown with order "o-9"                           |
      | a client through Handle                                     | an AddItem for an item whose price moved  | PriceMoved, which asks it to look and decide again      |
      | a policy                                                    | an AddItem for an order that is closed    | OrderClosed                                             |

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
      | where                | command                                          | answer                                                                                   | recorded                            | logged                                             |
      | in one process       | a CreateOrder command                            | the call succeeds, and its answer is empty                                               | its OrderCreated event is recorded  | the command's log line says accepted               |
      | in one process       | a CancelOrder command for the unknown order "o-9" | the call succeeds, and its answer is empty                                               | nothing is recorded                 | the command's log line says refused, OrderUnknown  |
      | in one process       | a CreateOrder command that does not say who sent it | the call fails INVALID_ARGUMENT, naming the provenance field                          | nothing is recorded                 | the error is logged                                |
      | in one process       | a CreateOrder command while the store is away    | the call fails UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE                  | nothing is recorded                 | the command's log line says failed, with that reason |
      | in several processes | a CreateOrder command                            | the call fails UNIMPLEMENTED                                                             | nothing is recorded                 | the business logic is not asked                    |

  @BUS-CALL-001
  Rule: A caller that waits for a projector is served before the streams nobody waits for, and is answered with what the projector made of the caller's events; a repeated call that finds them already handled is told that the projection is unavailable

    The caller needs to see its own write, and must not pay for other streams'
    backlog. What a projector made at an earlier event is not kept, so a late
    repeat reads the read model instead.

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
  Scenario Outline: A synchronous command sent again is answered as already applied, and waits only for a projector still to handle it
    Given a CreateOrder command sent through HandleSync naming the projector "OrderSummary" recorded its OrderCreated event, and <ended>
    When the caller sends the command again with the same command_id through HandleSync naming the projector "OrderSummary"
    Then business code is not invoked, and nothing is recorded
    And the answer is accepted, holding that event with delivery DUPLICATE, <projection>
    And "OrderSummary" projected the event once in all

    Examples:
      | ended                                                                                                        | projection                                                                |
      | the call failed ANGZARR_REASON_SYNC_PROJECTION_FAILED, for a cause that passes while the repeated call waits | and, once "OrderSummary" has projected the event, what it answered for it |
      | "OrderSummary" has handled the event                                                                         | and the "OrderSummary" projection marked unavailable                      |

  @BUS-CALL-002
  Rule: If a projector that a caller waits for fails, is stuck or takes too long, the call fails, and what its command recorded stands

    Waiting would block the caller on a repair, and a recorded event is never
    taken back. The caller sends the command again under the same id, or reads.

  @error_keys
  @C-0677
  Scenario Outline: A named projector that fails or takes too long fails the call, and the command stands
    Given the projector "OrderSummary" <trouble>, and "OrderAudit" projects every event
    When a CreateOrder command is sent through HandleSync naming the projectors "OrderAudit" and "OrderSummary"
    Then the call fails UNAVAILABLE with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED, arg stream naming the order stream, arg projector "OrderSummary" and arg cause naming <cause>
    And the failure carries no text
    And the OrderCreated event stays persisted, and <afterwards>

    Examples:
      | trouble                                                                | cause                                  | afterwards                                                                 |
      | fails UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR   | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | once "OrderSummary" can, it projects the event, with no later event needed |
      | is still at work when the time the coordinator waits for it has passed | ANGZARR_REASON_HANDLER_UNAVAILABLE     | once "OrderSummary" can, it projects the event, with no later event needed |
      | fails INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR      | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | one dead letter holds the event for "OrderSummary"                         |

  @error_keys
  @C-1458
  Scenario Outline: A named projector that cannot be handed the call's events fails the call, and the command stands
    Given <state>
    When a command to order "order-1" is sent through HandleSync naming the projector "OrderSummary"
    Then the call fails at once, UNAVAILABLE with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED and arg projector "OrderSummary"
    And the command's events stay persisted
    And "OrderSummary" is handed none of the command's events

    Examples:
      | state                                          |
      | order "order-1" is parked for "OrderSummary"   |
      | "OrderSummary" is stuck on order "order-1" by a failure that has not passed |
      | "OrderSummary" is suspended on order "order-1" |
