Feature: What a policy, a reactor and a process manager follow, and what a process manager remembers
  A process manager gathers the events of several aggregates into flows. A
  flow is one run of it: a stream of its own, named by the correlation id
  its events carry. See docs/design/process-managers.md. The correlation
  ids below are UUIDs, as in every scenario.

  Background:
    Given a process manager "Fulfillment" owning aggregate "fulfillment", handling OrderPlaced of "order" and PaymentCaptured of "payment"

  @HANDLER-FOLLOW-001
  Rule: A policy and a reactor each follow the events of exactly one aggregate; only a process manager reacts to several, and a projector may follow several, with no order promised between them

    Each aggregate is a domain of its own, and reacting across domains is
    what a process manager is for. A projector decides nothing and sends
    nothing. Where any of them runs makes no difference. A policy or a
    reactor that names two aggregates is refused when its code is generated.

  @process_manager @remote_source
  @C-1452
  Scenario Outline: A handler of two aggregates is given the events of both, though another process holds one of them
    Given aggregate "order" is held by a coordinator in another process
    And <handler> follows aggregates "order" and "payment"
    When order "order-1" records OrderPlaced and payment "pay-1" records PaymentCaptured
    Then <handler> is handed the OrderPlaced event and the PaymentCaptured event, once each

    Examples:
      | handler                           |
      | the process manager "Fulfillment" |
      | the projector "OrderBoard"        |

  @HANDLER-FLOW-001
  Rule: A process manager remembers a flow by recording events of its own; it is given every event with what it has recorded so far for that flow, even if that is nothing, and cannot refuse it

    Its memory is a record like any other, and what has happened cannot be
    refused. Events of different aggregates come in no fixed order, so the
    one that comes first may not be the one its author expected; passing it
    over would lose it. A flow that is over takes none (HANDLER-END-001).

  @process_manager @pm_output
  @C-1077
  Scenario: A flow's stream holds what the process manager decided, each event naming the one it answers, and nothing else
    Given "Fulfillment" is registered with rules version "2.0.1" and also handles OrderAmended of "order"
    And "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command, and OrderAmended with a FulfillmentAmended event
    And a projector "FulfillmentBoard" of aggregate "fulfillment"
    When order "order-1" records OrderPlaced at sequence 3 and OrderAmended at sequence 4 under correlation "0192a6b0-0000-7000-8000-00000000001b"
    Then stream "fulfillment" root "0192a6b0-0000-7000-8000-00000000001b" holds FulfillmentStarted and FulfillmentAmended and no other event
    And the cause of FulfillmentStarted is the event of order "order-1" at sequence 3, and that of FulfillmentAmended the one at sequence 4
    And the provenance of each is produced, naming "Fulfillment" and a depth one more than its cause's, and each records rules version "2.0.1"
    And "FulfillmentBoard" is handed both, as the events of any aggregate

  @process_manager @pm_never_refuses
  @C-1237
  Scenario Outline: On a flow it had completed, a process manager still acts, or does nothing
    Given "Fulfillment" has completed its flow for correlation "0192a6b0-0000-7000-8000-000000000046"
    And "Fulfillment" answers PaymentCaptured on a completed flow with <answer>
    When payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000046"
    Then <outcome>
    And nothing is refused or dead-lettered, and the position of "Fulfillment" on payment "pay-1" passes the PaymentCaptured event

    Examples:
      | answer                                                                | outcome                                                                                                                                                                                    |
      | a LatePaymentNoted event and a RefundPayment fact for payment "pay-1" | stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000046" records LatePaymentNoted, and payment "pay-1" records the RefundPayment fact, its provenance produced by "Fulfillment" |
      | nothing                                                               | nothing is recorded in stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000046" and nothing is sent                                                                              |

  @process_manager @pm_start
  @C-0998
  Scenario Outline: An event that finds no flow is given with an empty state, whichever aggregate it is of
    Given "Fulfillment" has no flow for correlation "0192a6b0-0000-7000-8000-000000000011", and answers <event> with <answer>
    When <event> is recorded under correlation "0192a6b0-0000-7000-8000-000000000011"
    Then "Fulfillment" is handed it with an empty state
    And stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000011" <flow>
    And nothing is dead-lettered, and the position of "Fulfillment" passes the event

    Examples:
      | event                              | answer                        | flow                                                     |
      | order "order-1"'s OrderPlaced      | a FulfillmentStarted event    | holds FulfillmentStarted, its first event                |
      | payment "pay-1"'s PaymentCaptured  | a PaymentHeldForOrder event   | holds PaymentHeldForOrder, its first event               |
      | payment "pay-1"'s PaymentCaptured  | nothing                       | holds nothing, and the next event finds no flow either   |

  @editions @process_manager
  @C-1110
  Scenario: A flow that has nothing in the event's fork is given the event there with an empty state
    # What the flow knows on the main timeline is not seen in the fork.
    Given a process manager "BuyIn" owning aggregate "buy-in", handling PlayerReady of "player", with a flow for correlation "0192a6b0-0000-7000-8000-000000000031" on the main timeline in state "awaiting player"
    And "player" "p-1" is forked into edition "what-if", and that flow is not
    When "player" "p-1" records PlayerReady in edition "what-if" under correlation "0192a6b0-0000-7000-8000-000000000031"
    Then "BuyIn" is handed it with an empty state, and nothing waits for a fork of the flow
    And what "BuyIn" records for it is the first event of the flow in edition "what-if"
    And the flow on the main timeline is unchanged

  @process_manager @pm_output
  @C-1498
  Scenario Outline: Until a process manager's step is whole, none of its own events is recorded
    # No reader may see that the process manager decided something whose
    # commands were lost.
    Given "Fulfillment", its outputs sent directly, answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command for "inventory" "inv-7"
    And <trouble>
    When order "order-1" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000018"
    Then stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000018" holds nothing, "Fulfillment" reports degraded, and <letter>
    And once <mended>, "inventory" "inv-7" handles ReserveStock once, and stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000018" holds FulfillmentStarted once

    Examples:
      | trouble                                          | letter                                                                                                              | mended                                                  |
      | "inventory" "inv-7" cannot be reached            | nothing is dead-lettered                                                                                            | "inventory" "inv-7" can be reached                      |
      | that business code has a bug, and fails INTERNAL  | the OrderPlaced event is dead-lettered as rejected_events, its source_component "Fulfillment", a process manager    | that code is mended and the letter is replayed          |

  @HANDLER-FLOW-002
  Rule: The events of one flow, whichever aggregates they come from, are given to its process manager one at a time

    Two decisions at once would each miss the other. While an event waits
    for a target that is away, another of the flow may still be decided.

  @process_manager
  @C-0997
  Scenario: Events of several aggregates reach the one flow of their correlation, with what each process manager recorded in it
    Given "Fulfillment" began a flow at an OrderPlaced event under correlation "0192a6b0-0000-7000-8000-000000000010", whose stream holds 40 events, with a valid snapshot after its 38th
    And a process manager "Billing" owning aggregate "billing", handling PaymentCaptured of "payment", has a flow of its own under that correlation in state "awaiting payment"
    When payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000010"
    Then "Fulfillment" is handed it once, with the snapshot's state and the 2 events after it folded in, and none of the 38 events the snapshot covers
    And "Billing" is handed it once, with its state "awaiting payment"
    And the events each answers are appended to its own stream of root "0192a6b0-0000-7000-8000-000000000010", and to no other

  @process_manager @pm_concurrency
  @C-1236
  Scenario: Two events of one flow from two sources at once are decided one after the other
    Given "Fulfillment" has a flow for correlation "0192a6b0-0000-7000-8000-000000000045" in state "awaiting stock and payment"
    When order "order-1" records StockAllocated and payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000045", and both arrive for "Fulfillment" at once
    Then "Fulfillment" decides one of them on state "awaiting stock and payment", and is handed the other only then, on the state the first left
    And stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000045" holds the events of both decisions, once each
