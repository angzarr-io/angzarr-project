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
  the named projectors' projections) or refused (the typed refusal, one of
  the command's refuses types). A refusal is the business's final answer:
  it records nothing and is never retried. A fact's answer is accepted
  only. A status means there was no business answer: a bug, infrastructure
  trouble, a bad request, or a lost race on an explicit expected sequence.

  The synchronous forms take the registered names of the projectors to wait
  for (decision 14.107). The list is required: an empty one is
  INVALID_ARGUMENT ANGZARR_REASON_SYNC_NO_PROJECTORS, and a named projector
  not subscribed to the input's aggregate, an unknown name included, is
  INVALID_ARGUMENT ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED (args aggregate,
  projector), both before anything runs. A name listed twice is waited for
  once. A named projector that fails after the decision commits fails the
  whole call UNAVAILABLE ANGZARR_REASON_SYNC_PROJECTION_FAILED (args stream,
  projector, cause): the decision stays committed, there is no partial
  answer, and a retry with the same id deduplicates (DUPLICATE), answers the
  same events and waits on the named projectors again (decision 14.121).
  A named projector is handed the stream from its position, as any
  delivery hands it (decision 14.188): what it still owed first, and
  nothing twice.
  No mode waits for reactions (decision 2.1): no answer carries a
  policy's or a process manager's outcome, and their failure never fails
  the call. No runtime promises a caller that they have run, or have not,
  when its call returns (decision 14.198;
  delivery_configurations.feature).

  Background:
    Given an "order" aggregate that accepts CreateOrder, and whose CancelOrder names the refusal OrderUnknown, refused for an unknown order
    And the "order" aggregate declares the fact RecordPaymentCapture
    And a projector "OrderSummary" subscribed to "order"
    And a projector "OrderAudit" subscribed to "order"
    And a projector "StockLevels" subscribed to "inventory" only
    And a policy "OrderFulfillment" translating OrderCreated into a ReserveStock command for "inventory"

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

  @C-0429
  Scenario: HandleSync waits for the projectors it names, and only for them
    When a CreateOrder command is sent through HandleSync naming the projector "OrderSummary"
    Then the answer is accepted, holding the OrderCreated event with delivery APPLIED
    And its projections hold exactly one Projection, projector "OrderSummary", covering the OrderCreated event
    And the OrderAudit projector is not waited for
    And the answer carries nothing of the OrderFulfillment policy
    And the OrderCreated event is published to the bus

  @C-0989
  Scenario: HandleSync answers a refused command refused, waiting for nothing
    When a CancelOrder command for an unknown order is sent through HandleSync naming the projector "OrderSummary"
    Then the answer is refused, carrying the OrderUnknown refusal
    And no projection is answered and no events are persisted

  @C-0808
  Scenario: HandleSync answers one projection per named projector, a name listed twice waited for once
    When a CreateOrder command is sent through HandleSync naming the projectors "OrderSummary", "OrderAudit" and "OrderSummary"
    Then the answer is accepted, holding the OrderCreated event
    And its projections hold exactly one Projection for "OrderSummary" and one for "OrderAudit"
    And the OrderSummary projector projects the OrderCreated event once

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

  @C-0990
  Scenario: Record answers a fact accepted, with its events and the delivery
    When a RecordPaymentCapture fact is sent through Record
    Then the answer is accepted, holding the PaymentCaptured event with delivery APPLIED

  @C-0991
  Scenario: RecordSync waits for the projectors it names
    When a RecordPaymentCapture fact is sent through RecordSync naming the projector "OrderSummary"
    Then the answer is accepted, holding the PaymentCaptured event
    And its projections hold exactly one Projection, projector "OrderSummary", covering it

  @error_keys
  @C-0677
  Scenario: A named projector that fails after the decision commits fails the synchronous call with a retryable key
    # Decision 14.121: no partial answer; the decision stays committed.
    Given the projector "OrderSummary" fails UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause VIEW_STORE_UNAVAILABLE
    When a CreateOrder command with command_id "0192f3a4-5b6c-7d8e-9f01-23456789ac77" is sent through HandleSync naming the projector "OrderSummary"
    Then the call fails UNAVAILABLE with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED, arg stream naming the order stream, arg projector "OrderSummary" and arg cause ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And the failure carries no text
    And the OrderCreated event stays persisted
    And nothing is dead-lettered

  @error_keys
  @C-0811
  Scenario: A retry after a failed synchronous projection deduplicates and waits on the projectors again
    Given a CreateOrder command with command_id "0192f3a4-5b6c-7d8e-9f01-23456789ac77" was sent through HandleSync naming the projector "OrderSummary", committed, and failed ANGZARR_REASON_SYNC_PROJECTION_FAILED
    And the projector "OrderSummary" now projects successfully
    When the caller resends the command with the same command_id through HandleSync naming the projector "OrderSummary"
    Then business code is not invoked
    And the answer is accepted, holding the same OrderCreated event with delivery DUPLICATE
    And its projections hold the "OrderSummary" Projection covering the OrderCreated event

  @C-1457
  Scenario: A named projector behind on the stream is caught up before the call's events
    # Decision 14.188: one path feeds a projector, so a waiting caller
    # never makes it project out of order.
    Given "OrderSummary" has not yet projected the first two events of order "order-1"
    When a command that records a third is sent through HandleSync naming the projector "OrderSummary"
    Then "OrderSummary" projects the first two events and then the third, each once
    And the answer is accepted, its projections holding the "OrderSummary" Projection covering the third

  @C-1522
  Scenario: A synchronous call does not wait behind other streams
    # Decision 14.205: catching the call's stream up does whatever was
    # waiting for it, so a caller never pays for other streams' backlog.
    Given "OrderSummary" handles one stream at a time, and a thousand other orders each have events waiting for it
    And "OrderSummary" has not yet projected the first two events of order "order-1", which wait behind them
    When a command that records a third is sent through HandleSync naming the projector "OrderSummary"
    Then the next stream "OrderSummary" is handed is order "order-1"'s: the first two events and then the third, each once
    And the call is answered before the other orders' waiting events are all projected
    And those events are then projected, each once

  @error_keys
  @C-1458
  Scenario Outline: A named projector that cannot be handed the call's events fails the call, and the command stands
    # Decision 14.188: waiting would block the caller on an operator.
    Given <state>
    When a command to order "order-1" is sent through HandleSync naming the projector "OrderSummary"
    Then the call fails UNAVAILABLE with reason ANGZARR_REASON_SYNC_PROJECTION_FAILED and arg projector "OrderSummary"
    And the command's events stay persisted
    And "OrderSummary" is handed nothing

    Examples:
      | state                                          |
      | order "order-1" is parked for "OrderSummary"   |
      | "OrderSummary" is halted                       |
      | "OrderSummary" is suspended on order "order-1" |

  @C-1459
  Scenario: A named projector already past the call's events is not handed them again
    # Decision 14.188: an event handled is never handed again, a waiting
    # caller included.
    Given a CreateOrder command sent through HandleSync naming the projector "OrderSummary" committed, and "OrderSummary" has since projected its events
    When the caller resends the command with the same command_id through HandleSync naming the projector "OrderSummary"
    Then the answer is accepted with delivery DUPLICATE, its "OrderSummary" Projection at the position "OrderSummary" holds
    And "OrderSummary" is handed nothing
