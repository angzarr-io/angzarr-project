Feature: Delivery configurations - one bus feeds every event receiver, served or driven
  In an embedded runtime every event receiver (a policy, a process manager,
  a projector) is fed by the bus, and nothing else runs it (decision
  14.171). The bus is driven one of two ways: served, a task delivering as
  events arrive, or driven, the caller's own call delivering until nothing
  more is owed. An application runs in one of three configurations: sync
  inline (driven, in process), async in-process (served, in process) or
  over a broker (served). Switching between them is the host's choice
  alone: a handler, its registration and what it is handed are the same in
  all three, so an application moves between inline and distributed
  without change.

  Sync inline runs every reaction before the call returns, yet answers
  as every runtime does: no call mode waits for reactions (decision 2.1),
  and a reaction's failure is never the caller's. Its work stays owed, run
  again when the stream's next event reaches the handler or at the next
  start; nothing is retried within the call. A permanent failure is
  dead-lettered as well, its work still owed, so a replay of the letter
  and the stream's next event can each run it, and its position decides
  once. A handler's failure setting is ignored while it runs sync inline
  and applies once it is served. See docs/design/bus-interface.md §8 and
  docs/design/cross-process-delivery.md §1 and §2.

  Background:
    Given an "order" aggregate that accepts CreateOrder
    And an "inventory" aggregate whose ReserveStock names the refusal OutOfStock
    And a projector "OrderSummary" subscribed to "order"
    And a projector "OrderAudit" subscribed to "order"
    And a projector "StockLevels" subscribed to "inventory"
    And a policy "OrderFulfillment" translating OrderCreated into a ReserveStock command for "inventory"

  @delivery_configurations
  @C-1265
  Scenario Outline: A handler registered once is handed the same events in every configuration
    # Decision 14.171: the directive is that switching between inline and
    # distributed is as easy as possible; a handler that saw a different
    # request under another transport would have to change with it.
    Given the application's components were registered once, unchanged
    And the application runs <configuration>
    When a CreateOrder command is handled
    Then "OrderSummary" is handed the OrderCreated event once, as the same request in every configuration
    And "OrderFulfillment" is handed the OrderCreated event once, as the same request in every configuration

    Examples:
      | configuration    |
      | sync inline      |
      | async in-process |
      | over a broker    |

  @delivery_configurations
  @C-1266
  Scenario Outline: A handler moved to another configuration keeps its place
    # Decision 14.171: positions are the bus's, kept under the handler's
    # name whatever the driver or transport, so a move hands nothing twice
    # and skips nothing.
    Given "OrderSummary" has processed an order's events up to a position, running <from>
    And the application now runs <to>
    When the order's next event is committed
    Then "OrderSummary" is handed each of the order's events from its position on, exactly once, in sequence order
    And it is handed no event below its position

    Examples:
      | from             | to               |
      | sync inline      | async in-process |
      | async in-process | over a broker    |
      | over a broker    | sync inline      |

  @delivery_configurations @sync_inline
  @C-1267
  Scenario: Run sync inline, every reaction has run when the call returns, and the answer is the call mode's
    # Decision 14.171: the driven bus runs on the caller's call until
    # nothing more is owed; the answer stays Handle's (decisions 2.1, 14.121).
    Given the application runs sync inline
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event with delivery APPLIED and no projections
    And before the answer was returned "OrderSummary" and "OrderAudit" had projected the OrderCreated event
    And before the answer was returned "inventory" had decided the ReserveStock command "OrderFulfillment" sent, and "StockLevels" had projected its outcome

  @delivery_configurations @sync_inline
  @C-1268
  Scenario: Run sync inline, HandleSync answers only the projectors it names, though every projector has run
    # Decision 14.171: the answer follows the call mode; that every
    # projector ran is the driver's, not the call's.
    Given the application runs sync inline
    When a CreateOrder command is sent through HandleSync naming the projector "OrderSummary"
    Then its projections hold exactly one Projection, projector "OrderSummary", covering the OrderCreated event
    And "OrderAudit" had projected the OrderCreated event before the answer was returned, and is not in the answer

  @delivery_configurations @sync_inline
  @C-1269
  Scenario Outline: Run sync inline, a reaction's failure is not the caller's, and its work stays owed
    # Decision 14.171: a downstream failure is not the caller's error; sync
    # has no retry, backoff or held delivery, and ignores the failure
    # setting. A permanent failure is dead-lettered beside the owed work; a
    # transient one is never dead-lettered (decision 14.165).
    Given the application runs sync inline
    And "OrderFulfillment" fails <failure> on every OrderCreated event
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event
    And "OrderFulfillment" was handed the OrderCreated event once, and not again within the call
    And "OrderFulfillment"'s position on the order stays at the OrderCreated event
    And "OrderFulfillment" reports degraded and not halted, with <letters> unreplayed letter and the order among its held streams

    Examples:
      | failure                    | letters |
      | with a retryable status    | 0       |
      | INTERNAL, as its own bug   | 1       |

  @delivery_configurations @sync_inline
  @C-1270
  Scenario: Run sync inline, owed work runs when its stream's next event arrives
    # Decision 14.171, by decision 14.166's catch-up: the next event reaching
    # the handler first hands it what its position owes.
    Given the application runs sync inline
    And "OrderFulfillment" failed on an order's OrderCreated event, and its position stayed there
    And "OrderFulfillment"'s business code no longer fails
    When a command to that order writes its next event
    Then "OrderFulfillment" is handed the OrderCreated event and then the new event, in sequence order, before the call returns
    And "OrderFulfillment" reports no held stream

  @delivery_configurations @sync_inline
  @C-1271
  Scenario: Run sync inline, a refusal goes back to its source before the call returns
    # Decision 14.171: both drivers use the same callbacks; a refusal is
    # downstream, so it is not the caller's answer.
    Given the application runs sync inline
    And "inventory" refuses every ReserveStock command with an OutOfStock refusal
    And "OrderFulfillment"'s refusal callback answers a compensation for the order
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event
    And before the answer was returned "OrderFulfillment"'s refusal callback had been handed the OutOfStock refusal, and its compensation had been decided on the order's stream

  @delivery_configurations @sync_inline
  @C-1272
  Scenario: A failure setting is ignored while a handler runs sync inline: a failing stream never halts it, and its other streams flow
    # Decision 14.171: the setting is accepted at start, never refused, and
    # applies only once the handler is served, so switching drivers needs
    # no configuration edit; run inline, a failure leaves that stream's
    # work owed beside its letter.
    Given the application runs sync inline, and "OrderSummary"'s failure setting is HALT
    And "OrderSummary" failed INTERNAL on an event of one order, which was dead-lettered, and its position on that order stayed there
    When a CreateOrder command for another order is handled
    Then "OrderSummary" projects the other order's OrderCreated event
    And "OrderSummary" reports degraded and not halted, with 1 unreplayed letter and only the first order among its held streams

  @delivery_configurations @sync_inline
  @C-1273
  Scenario: Run sync inline, a lettered failure replayed is not run again by its stream's next event
    # Decision 14.171: the work stays owed beside the letter, so either may
    # run it; the position decides once (event-receivers.md §4). A replay
    # that lands moves the position past the event, so the next event's
    # catch-up finds it handled.
    Given the application runs sync inline
    And "OrderFulfillment" failed INTERNAL on an order's OrderCreated event, which was dead-lettered, and its position stayed there
    And "OrderFulfillment"'s business code no longer fails
    And a replay of the letter was recorded APPLIED
    When a command to that order writes its next event
    Then "OrderFulfillment" reacted to the OrderCreated event exactly once, and is handed the new event
    And "OrderFulfillment" reports no condition
