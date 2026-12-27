Feature: Delivery configurations - one bus feeds every event receiver, in process or over a broker
  Every event receiver (a policy, a projector, a reactor) is fed by the bus, and nothing else runs it (decision 14.171).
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

  @BUS-FEED-002
  Rule: Order, repeats, gaps and waiting follow the same rules whichever transport brings the events

    An application moves between one process and several without changing its
    business code. What arrives after an absence does differ: BUS-RUN-001.

  @delivery_configurations
  @C-1265
  Scenario Outline: A handler registered once is handed the same events in every configuration
    Given the application's components were registered once, unchanged
    And the application's event bus is <event bus>, and its handlers run <handler runs>
    When a CreateOrder command is handled
    Then "OrderSummary" is handed the OrderCreated event once, as the same request in every configuration
    And "OrderFulfillment" is handed the OrderCreated event once, as the same request in every configuration

    Examples:
      | event bus          | handler runs     |
      | the in-process bus | beside the store |

    @parked
    Examples:
      | event bus          | handler runs       |
      | NATS               | beside the store   |
      | the in-process bus | in another process |
      | NATS               | in another process |
      | RabbitMQ           | beside the store   |
      | RabbitMQ           | in another process |

  @delivery_configurations
  @parked
  @C-1266
  Scenario Outline: A handler moved to another configuration keeps its place
    Given "OrderSummary" has processed the first of an order's three events, running <handler runs>, over <event bus>
    And it now runs <new handler runs>, over <new event bus>
    When the order's next event is committed
    Then "OrderSummary" is handed each of the order's events from its position on, exactly once, in sequence order
    And it is handed no event below its position

    Examples:
      | handler runs     | event bus          | new handler runs   | new event bus      |
      | beside the store | the in-process bus | beside the store   | NATS               |
      | beside the store | NATS               | beside the store   | the in-process bus |
      | beside the store | the in-process bus | in another process | the in-process bus |
      | beside the store | the in-process bus | beside the store   | RabbitMQ           |
      | beside the store | RabbitMQ           | beside the store   | the in-process bus |

  @delivery_configurations
  @C-1475
  Scenario Outline: A handler in another process keeps the same rules as one beside the store
    Given a projector "OrderArchive" of aggregate "order", running <handler runs>, its events carried by <event bus>
    And "OrderArchive" fails INTERNAL on an OrderCreated event of one order
    When that order and another each record an OrderCreated event and a later one
    Then no later event of the first order is handed to "OrderArchive", and its dead letter is kept
    And "OrderArchive" is handed both events of the other order, once each, in sequence order

    Examples:
      | handler runs     | event bus          |
      | beside the store | the in-process bus |

    @parked
    Examples:
      | handler runs       | event bus          |
      | in another process | the in-process bus |
      | in another process | NATS               |
      | in another process | RabbitMQ           |

  @handler_failure
  @parked
  @C-1483
  Scenario Outline: Bytes a broker damaged are not taken for the event's own
    Given a policy "OrderToInventory" translating from "order" to "inventory", its events carried by <event bus>, a broker
    And the OrderPlaced event of order "order-1" is stored whole, and the broker's copy of it does not decode
    When the broker delivers it
    Then "OrderToInventory" is handed nothing, and the broker is asked to deliver the event again
    And once order "order-1" records another event, "OrderToInventory" is handed the OrderPlaced event as it is stored, and then the other

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |
