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

  @BUS-SIZE-001
  Rule: An event larger than its broker carries travels as a reference, and its handler is given the whole event all the same; while what the reference names cannot be read, the event waits

    A handler's author, and a client, need not know what a broker carries. The
    store always has the whole event, so the reference can name it there. The
    cost: for each such event the handler's side has to reach the aggregate it
    came from. A command over a bus has no such way: C-2300 and what follows it.

  @delivery_configurations
  @parked
  @C-2370
  Scenario Outline: An event larger than its broker carries reaches its handler whole
    Given <handler> of aggregate "order", fed over <event bus>, a broker that is set to carry messages up to a limit
    When order "order-1" records an event that is <size>
    Then the broker was sent <sent>
    And <handler> is handed the same event, whole, once
    And order "order-1" holds the event with its whole payload

    Examples:
      | handler                       | event bus | size                       | sent                     |
      | the projector "OrderSummary"  | NATS      | larger than the limit      | a reference to the event |
      | the policy "OrderToInventory" | NATS      | larger than the limit      | a reference to the event |
      | the reactor "ShipmentBooker"  | NATS      | larger than the limit      | a reference to the event |
      | the projector "OrderSummary"  | NATS      | just as large as the limit | the event                |
      | the projector "OrderSummary"  | RabbitMQ  | larger than the limit      | a reference to the event |
      | the policy "OrderToInventory" | RabbitMQ  | larger than the limit      | a reference to the event |
      | the reactor "ShipmentBooker"  | RabbitMQ  | larger than the limit      | a reference to the event |
      | the projector "OrderSummary"  | RabbitMQ  | just as large as the limit | the event                |

  @delivery_configurations
  @parked
  @C-2371
  Scenario Outline: An event sent as a reference waits while its aggregate is away
    Given a projector "OrderSummary" of aggregate "order", fed over <event bus>, a broker
    And the broker holds a reference to an event of order "order-1", too large for it, and the coordinator that holds "order" is away
    When the broker delivers it
    Then "OrderSummary" is handed nothing of order "order-1", no dead letter is written, and an alert is raised
    And the broker is asked to deliver it again later
    When that coordinator is back, and the broker delivers it again
    Then "OrderSummary" is handed the event whole, with no later event of the order needed

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2372
  Scenario Outline: A handler sent a reference to an event of a stream deleted meanwhile is given the delete
    Given a projector "OrderSummary" of aggregate "order", fed over <event bus>, a broker
    And the broker holds a reference to an event of order "order-1", too large for it, and order "order-1" was deleted since
    When the broker delivers it
    Then "OrderSummary" is handed the delete of order "order-1", and no dead letter is written

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2373
  Scenario Outline: Where no broker is between them, a handler is given an event of any size as it is
    Given a projector "OrderArchive" of aggregate "order", running <handler runs>, its events carried by <event bus>
    When order "order-1" records an event larger than any broker of the platform would carry
    Then "OrderArchive" is handed the event whole, and no reference was made

    Examples:
      | handler runs       | event bus          |
      | beside the store   | the in-process bus |
      | in another process | the in-process bus |

  @delivery_configurations
  @parked
  @C-2379
  Scenario Outline: An event too large even as a reference is not sent, and an operator is alerted
    Given a platform whose events are carried by <event bus>, a broker, with a limit so low that even a reference to an event is over it
    When order "order-1" records two events
    Then the broker is sent neither of them, an alert says that the limit is too low, and no dead letter is written
    When the platform sets a limit that is large enough
    Then the broker is sent both, in sequence order

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @PLATFORM-FORMAT-001
  Rule: The platform chooses how business messages are turned into bytes, protobuf if it says nothing; each is turned into bytes once, for the store, the bus and every further try, and the name of its format stands beside it wherever it is kept or sent

    Business logic sees messages and never bytes. Since the name stands beside
    them, a platform can change its choice and still read what it wrote before.

  @delivery_configurations
  @parked
  @C-2374
  Scenario Outline: An event is turned into bytes once, however often it is sent
    Given a platform whose events are carried by <event bus>, a broker
    When order "order-1" records an event that is <size>, and the broker takes it only at the third try
    Then the event's business message was turned into bytes once, for the store and all three tries together

    Examples:
      | event bus | size                           |
      | NATS      | small enough for the broker    |
      | NATS      | larger than the broker carries |
      | RabbitMQ  | small enough for the broker    |
      | RabbitMQ  | larger than the broker carries |

  @delivery_configurations
  @parked
  @C-2375
  Scenario Outline: Business logic is told no difference between two ways to turn messages into bytes
    Given an application whose platform hands in <serializer>, its events carried by <event bus>, a broker
    When order "order-1" records an event, and then one that is larger than the broker carries
    Then "OrderSummary" is handed both, the same as with every other serializer
    And what the store keeps and the broker is sent names <format> for each of the two

    Examples:
      | serializer                | event bus | format                 |
      | protobuf                  | NATS      | protobuf               |
      | protobuf                  | RabbitMQ  | protobuf               |
      | one of the platform's own | NATS      | that serializer's name |
      | one of the platform's own | RabbitMQ  | that serializer's name |

  @delivery_configurations
  @parked
  @C-2376
  Scenario Outline: An event in a format that the receiver does not have is asked for again
    Given a projector "OrderSummary" of aggregate "order", fed over <event bus>, a broker, on a platform that has only protobuf
    When the broker delivers it an event that names another format
    Then "OrderSummary" is handed nothing, and an alert names the format that is missing
    And the broker is asked to deliver the event again later, and no dead letter is written
    When the platform is given that format, and the broker delivers the event again
    Then "OrderSummary" is handed the event

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2377
  Scenario Outline: What was stored in one format is still read after the platform changes to another
    Given order "order-1" holds events that <store> keeps in protobuf, <named>
    And the platform now writes in a format of its own, and still has protobuf
    When order "order-1" is sent an AddItem command
    Then business logic decides it on all of its earlier events
    And the event that it records is kept in the new format, and the earlier ones as they were

    Examples:
      | store             | named                               |
      | SQLite            | each naming that                    |
      | SQLite            | written before any format was named |
      | a database server | each naming that                    |

  @delivery_configurations
  @parked
  @C-2380
  Scenario Outline: While a process does not have the format of a stored event, whatever needs the event waits
    Given order "order-1" holds an event that <store> keeps in a format which this process does not have
    And the projector "OrderSummary" has yet to handle that event
    When a client sends order "order-1" an AddItem command, and an operator asks for "OrderSummary" to be caught up on it
    Then the client is told that sending the same again may help, and nothing is recorded
    And "OrderSummary" is handed nothing of the order, no dead letter is written, and an alert names the format that is missing
    When the application is started with that format, and both ask again
    Then the command is decided on all of the order's events, and "OrderSummary" is handed the event

    Examples:
      | store             |
      | SQLite            |
      | a database server |
