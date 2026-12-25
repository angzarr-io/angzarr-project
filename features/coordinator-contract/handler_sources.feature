Feature: What a policy, a reactor and a projector follow, and what joins several aggregates
  An aggregate that joins several others is an ordinary aggregate. Policies
  that follow the others feed it with facts, it records events of its own,
  and policies that follow it send. See docs/design/integration-aggregates.md.
  The ids below are UUIDs, as in every scenario.

  @HANDLER-FOLLOW-001
  Rule: A policy and a reactor each follow the events of exactly one aggregate, and a projector one or several, with no order promised between them; what joins several aggregates is an aggregate of its own, fed with facts

    Each aggregate is a domain of its own. A decision over several needs a
    record of its own, which is what an aggregate is. A projector decides
    nothing and sends nothing. Where any of them runs makes no difference. A
    policy or a reactor that names two aggregates is refused when its code is
    generated (GEN-FOLLOW-001).

  @projector_delivery @remote_source
  @parked
  @C-1452
  Scenario: A projector of two aggregates is given the events of both, though another process holds one of them
    Given aggregate "order" is held by a coordinator in another process
    And the projector "OrderBoard" follows aggregates "order" and "payment"
    When order "order-1" records OrderPlaced and payment "pay-1" records PaymentCaptured
    Then "OrderBoard" is handed the OrderPlaced event and the PaymentCaptured event, once each

  @integration_aggregate
  @C-1727
  Scenario: Two facts that two policies send to one stream at once are decided one after the other
    # Two decisions at once would each miss the other.
    Given an aggregate "fulfillment", its stream "0192a6b0-0000-7000-8000-000000000045" awaiting stock and payment
    And a policy "OrderToFulfillment" that answers StockAllocated of "order" with a RecordStockAllocated fact for that stream
    And a policy "PaymentToFulfillment" that answers PaymentCaptured of "payment" with a RecordPaymentCaptured fact for it
    When order "order-1" records StockAllocated and payment "pay-1" records PaymentCaptured, and both facts arrive at once
    Then the "fulfillment" business logic decides one of them knowing only that both were awaited, and the other knowing what the first recorded
    And the stream holds the events of both decisions, once each

  @integration_aggregate
  @C-1729
  Scenario Outline: The first fact to arrive for a stream with no events is given to the business logic with an empty state, whichever aggregate it tells of
    # Events of different aggregates come in no fixed order, so the first may
    # not be the one that the author expected.
    Given an aggregate "fulfillment", whose stream "0192a6b0-0000-7000-8000-000000000011" has no events, and which answers <fact> with <answer>
    When <policy> sends that stream <fact> first
    Then the "fulfillment" business logic is given the fact with an empty state
    And that stream holds <stream>
    And nothing is dead-lettered, and the position of <policy> passes the event that it answered

    Examples:
      | policy                            | fact                         | answer                      | stream                                                      |
      | the policy "OrderToFulfillment"   | a RecordOrderPlaced fact     | a FulfillmentStarted event  | FulfillmentStarted, its first event                         |
      | the policy "PaymentToFulfillment" | a RecordPaymentCaptured fact | a PaymentHeldForOrder event | PaymentHeldForOrder, its first event                        |
      | the policy "PaymentToFulfillment" | a RecordPaymentCaptured fact | nothing                     | nothing, and the next fact is given with an empty state too |
