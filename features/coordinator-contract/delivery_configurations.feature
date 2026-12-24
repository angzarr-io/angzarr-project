Feature: Delivery configurations - one bus feeds every event receiver, in process or over a broker
  Every event receiver (a policy, a process manager, a projector, a
  reactor) is fed by the bus, and nothing else runs it (decision 14.171).
  There is one way of running it: each component on tasks of its own,
  handed work by the bus (decision 14.198). An application runs in one of
  two configurations, in process or over a broker, and a component in
  another process is attached to either. A call answers its own events; its
  reactions follow. See
  docs/design/bus-interface.md §8 and docs/design/cross-process-delivery.md
  §1 and §2.

  Background:
    Given an "order" aggregate that accepts CreateOrder
    And an "inventory" aggregate whose ReserveStock names the refusal OutOfStock
    And a projector "OrderSummary" subscribed to "order"
    And a projector "OrderAudit" subscribed to "order"
    And a projector "StockLevels" subscribed to "inventory"
    And a policy "OrderFulfillment" translating OrderCreated into a ReserveStock command for "inventory"

  # C-1267 C-1268 C-1269 C-1270 C-1271 C-1272 C-1273 (every reaction run
  # inside the caller's call) are retired: there is one way of running, each
  # component on tasks of its own (decision 14.198), so no answer waits for a
  # reaction but those of the handlers HandleSync names.

  @delivery_configurations
  @C-1474
  Scenario Outline: A call is answered with its own events, whatever its reactions do
    # Decision 14.198: an application must not learn to rely, in one
    # process, on a reaction having run when the call returns: distributed,
    # it has not.
    Given the application runs <configuration>
    And "OrderFulfillment" cannot finish its reaction to any OrderCreated event
    When a CreateOrder command is sent through Handle
    Then the answer is accepted, holding the OrderCreated event with delivery APPLIED and no projections
    And "OrderFulfillment" goes on trying its reaction after the answer was returned

    Examples:
      | configuration |
      | in process    |
      | over a broker |

  @BUS-FEED-002
  Rule: Order, repeats, gaps and waiting follow the same rules whichever transport brings the events

    An application moves between one process and several without changing its
    business code. What arrives after an absence does differ: BUS-RUN-001.

  @delivery_configurations
  @C-1265
  Scenario Outline: A handler registered once is handed the same events in every configuration
    Given the application's components were registered once, unchanged
    And the application runs <configuration>
    When a CreateOrder command is handled
    Then "OrderSummary" is handed the OrderCreated event once, as the same request in every configuration
    And "OrderFulfillment" is handed the OrderCreated event once, as the same request in every configuration

    Examples:
      | configuration                                                                              |
      | in process                                                                                 |
      | over a broker                                                                              |
      | with its handlers in another process, following the bus of the process that owns the store |

  @delivery_configurations
  @C-1266
  Scenario Outline: A handler moved to another configuration keeps its place
    Given "OrderSummary" has processed the first of an order's three events, running <from>
    And the application now runs <to>
    When the order's next event is committed
    Then "OrderSummary" is handed each of the order's events from its position on, exactly once, in sequence order
    And it is handed no event below its position

    Examples:
      | from          | to                                                                                         |
      | in process    | over a broker                                                                              |
      | over a broker | in process                                                                                 |
      | in process    | with its handlers in another process, following the bus of the process that owns the store |

  @delivery_configurations
  @C-1475
  Scenario Outline: A handler in another process keeps the same rules as one beside the store
    Given a projector "OrderArchive" of aggregate "order", attached <attachment>
    And "OrderArchive" fails INTERNAL on an OrderCreated event of one order
    When that order and another each record an OrderCreated event and a later one
    Then the first order waits at the failed event for "OrderArchive", its dead letter kept
    And "OrderArchive" is handed both events of the other order, once each, in sequence order

    Examples:
      | attachment                                              |
      | in the process that owns the store                      |
      | in another process, following the owning process's bus  |
      | in another process, over a broker                       |

  @handler_failure
  @C-1483
  Scenario: Bytes a broker damaged are not taken for the event's own
    Given a policy "OrderToInventory" translating from "order" to "inventory", its events carried by a broker
    And the OrderPlaced event of order "order-1" is stored whole, and the broker's copy of it does not decode
    When the broker delivers it
    Then "OrderToInventory" is handed the OrderPlaced event as it is stored
    And nothing is dead-lettered
