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

  @BUS-FEED-007
  Rule: Two running copies of a program never send one event to a broker side by side; one whose sending could not be saved is sent again, and each handler skips it

    (The first half of this title is no longer so, and is open with the owner.)
    Every event reaches the broker, whichever copy recorded it, and no copy waits
    for another. So one may be sent twice: by two copies at the same moment, or
    again if a copy ended before it had saved that the broker has it. A broker may
    drop a repeat itself, but none need: each handler knows the event by its place
    in the stream. An event that the broker did not take stops none after it, so
    a later one may be there first; the handler reads the missing one from its
    source, and has them in order all the same. A sweep of what waits ends once a
    broker takes none of 64 events (proposed). A broker that is new to a store is sent what is
    recorded from then on. The limit: a copy that had just read an event may
    still send it after another copy deleted its stream. Handlers pass over it, but
    the broker has had what was deleted.
    What a copy leaves behind when it ends, as each does in a rolling release,
    goes without a further event of the stream and without a start: every copy looks again
    every ten seconds (proposed) for streams on which nothing has moved since its last
    look, and sends what waits there. Two that look at the same time seldom
    send the same, but no promise is made. Handlers beside the store need no such look:
    what they had still to handle is given at the next start (BUS-RUN-005).

  # C-2472, that two copies send each event once, is retired: they may both send
  # it. Its id is never reused.

  @delivery_configurations
  @parked
  @C-2478
  Scenario Outline: An event recorded while another copy sends is sent too, with no further event
    Given two copies of an application over one store, <store>, whose events go to <event bus>, a broker, and a projector "OrderSummary" in another program
    And the first copy is sending the event at sequence 5 of order "order-1", having found nothing after it
    When the second copy records the event at sequence 6, and the order records nothing more
    Then the broker is sent both events
    And "OrderSummary" handles each of them once, in sequence order

    Examples:
      | store    | event bus |
      | Postgres | NATS      |
      | Postgres | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2490
  Scenario Outline: What a copy leaves unsent when it ends is sent by another that runs, with no start and no further event
    Given two copies of an application over one store, <store>, whose events go to <event bus>, a broker, and a projector "OrderSummary" in another program
    And <the broker>
    When the first copy records the event at sequence 5 of order "order-1", and ends before it could send it
    And no order records anything more, and no copy is started
    Then the second copy sends that event once the broker can be reached, and "OrderSummary" handles it once

    Examples:
      | store    | event bus | the broker                         |
      | Postgres | NATS      | the broker can be reached          |
      | Postgres | NATS      | the broker is away for ten minutes |
      | Postgres | RabbitMQ  | the broker can be reached          |
      | Postgres | RabbitMQ  | the broker is away for ten minutes |

  @delivery_configurations
  @parked
  @C-2491
  Scenario Outline: A stream that another copy is getting on with is left to it
    Given two copies of an application over one store, <store>, whose events go to <event bus>, a broker that takes a second for each event
    And 100 events of order "order-1" wait to be sent, and the first copy alone is sending them
    When both run on until all are sent, and the order records nothing more
    Then the broker was sent each of the 100 events once, all by the first copy

    Examples:
      | store    | event bus |
      | Postgres | NATS      |
      | Postgres | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2473
  Scenario Outline: An event whose sending could not be saved is sent again, and handled once
    Given two copies of an application over one store, <store>, whose events go to <event bus>, a broker, and a projector "OrderSummary" in another program
    And the first copy <fails> after the broker had the event at sequence 5 of order "order-1", and before it had saved that
    When the second copy records the order's event at sequence 6
    Then the broker is sent the events at sequences 5 and 6
    And "OrderSummary" handles each of them once, in sequence order

    Examples:
      | store    | event bus | fails              |
      | Postgres | NATS      | dies               |
      | Postgres | NATS      | loses its database |
      | Postgres | RabbitMQ  | dies               |
      | Postgres | RabbitMQ  | loses its database |

  @delivery_configurations
  @parked
  @C-2479
  Scenario Outline: An event that the broker does not take stops none after it, and its handlers still have them in order
    Given an application over a store, <store>, whose events go to <event bus>, a broker, and a projector "OrderSummary" in another program
    And the broker does not take the event at sequence 5 of order "order-1", though it is there
    When order "order-1" records the event at sequence 6, which the broker takes, and nothing more
    Then "OrderSummary" handles the events at sequences 5 and 6, in that order, each once
    And the event at sequence 5 is sent to the broker again, until it takes it

    Examples:
      | store    | event bus |
      | SQLite   | NATS      |
      | SQLite   | RabbitMQ  |
      | Postgres | NATS      |
      | Postgres | RabbitMQ  |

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
    # Proposed.
    Given a platform whose events are carried by <event bus>, a broker, with a limit so low that even a reference to an event is over it
    When order "order-1" records two events
    Then the broker is sent neither of them, an alert says that the limit is too low, and no dead letter is written
    When the application is started with a limit that is large enough
    Then the broker is sent both, with no further event of the order

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @PLATFORM-FORMAT-001
  Rule: The platform chooses how business messages are turned into bytes, protobuf if it says nothing; each is turned into bytes once, for the store, the bus and every further try, and the name of its format stands beside it wherever it is kept or sent

    Business logic sees messages and never bytes. Since the name stands beside
    them, a platform can change its choice and still read what it wrote before.
    What only carries a message passes the bytes and the name on, and never
    converts. See docs/design/distributed-transport.md §4.

  @delivery_configurations
  @parked
  @C-2375
  Scenario Outline: Business logic is told no difference between two ways to turn messages into bytes
    Given an application whose platform has business messages written in <format>, its events carried by <event bus>, a broker
    When order "order-1" records an event, and then one that is larger than the broker carries
    Then "OrderSummary" is handed both, the same as in every other format
    And what the store keeps and the broker is sent names <format> for each of the two

    Examples:
      | format                         | event bus |
      | protobuf                       | NATS      |
      | protobuf                       | RabbitMQ  |
      | a format of the platform's own | NATS      |
      | a format of the platform's own | RabbitMQ  |
      | json                           | NATS      |
      | json                           | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2376
  Scenario Outline: An event in a format that the handler's logic does not have is asked for again
    # Proposed.
    Given a projector "OrderSummary" of aggregate "order", fed over <event bus>, a broker, whose business logic was not given a format of the platform's own
    When the broker delivers it an event that names that format
    Then "OrderSummary" is handed nothing, and an alert with reason ANGZARR_REASON_FORMAT_UNSUPPORTED names the format that is missing
    And the broker is asked to deliver the event again later, and no dead letter is written
    When the business logic is given that format, and the broker delivers the event again
    Then "OrderSummary" is handed the event

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2377
  Scenario Outline: What was stored in one format is still read after the platform changes to another
    Given order "order-1" holds events that <store> keeps in <format>, <named>
    And the platform now has business messages written in <new format>, and still has <format>
    When order "order-1" is sent an AddItem command
    Then business logic decides it on all of its earlier events
    And the event that it records is kept in the new format, and the earlier ones as they were

    Examples:
      | store             | format   | named                               | new format                     |
      | SQLite            | protobuf | each naming that                    | a format of the platform's own |
      | SQLite            | protobuf | written before any format was named | a format of the platform's own |
      | a database server | protobuf | each naming that                    | a format of the platform's own |
      | SQLite            | protobuf | each naming that                    | json                           |
      | SQLite            | protobuf | written before any format was named | json                           |
      | SQLite            | json     | each naming that                    | protobuf                       |
      | a database server | protobuf | each naming that                    | json                           |
      | a database server | json     | each naming that                    | protobuf                       |

  @delivery_configurations
  @parked
  @C-2380
  Scenario Outline: While business logic does not have the format of a stored event, whatever needs the event waits
    # Proposed.
    Given order "order-1" holds an event that <store> keeps in a format which the application's business logic does not have
    And the projector "OrderSummary" has yet to handle that event
    When a client sends order "order-1" an AddItem command, and an operator asks for "OrderSummary" to be caught up on it
    Then the client is told, with reason ANGZARR_REASON_FORMAT_UNSUPPORTED, that sending the same again may help, and nothing is recorded
    And "OrderSummary" is handed nothing of the order, no dead letter is written, and an alert names the format that is missing
    When the application is started with that format, and both ask again
    Then the command is decided on all of the order's events, and "OrderSummary" is handed the event

    Examples:
      | store             |
      | SQLite            |
      | a database server |

  @delivery_configurations
  @parked
  @C-2383
  Scenario Outline: A client's command and a fact are decided on the same content in every format
    # Proposed.
    Given an application whose platform has business messages written in <format>, its business logic running across a network
    And order "order-1" holds events
    When a client sends order "order-1" <message>
    Then business logic is handed <message> with what the client put in it, and all of the order's earlier events
    And what it records is kept in <format>, and names it

    Examples:
      | message                   | format   |
      | an AddItem command        | protobuf |
      | an AddItem command        | json     |
      | a RecordItemDelivery fact | protobuf |
      | a RecordItemDelivery fact | json     |

  @delivery_configurations
  @parked
  @C-2384
  Scenario Outline: Each kind of handler is handed an event with the content that was recorded, in every format
    # Proposed.
    Given an application whose platform has business messages written in <format>, its business logic running across a network
    And <handler> of aggregate "order"
    When order "order-1" records OrderPlaced
    Then <handler> is handed OrderPlaced with the content that the order recorded

    Examples:
      | handler                       | format   |
      | the projector "OrderSummary"  | protobuf |
      | the projector "OrderSummary"  | json     |
      | the policy "OrderToInventory" | protobuf |
      | the policy "OrderToInventory" | json     |
      | the reactor "ShipmentBooker"  | protobuf |
      | the reactor "ShipmentBooker"  | json     |

  @delivery_configurations
  @parked
  @C-2385
  Scenario Outline: An event of an old type is brought up to date from every format
    # Proposed.
    Given order "order-1" holds an OrderPlacedV1 event kept in <format>, and the upcaster of "order" makes it an OrderPlaced, running <upcaster runs>
    When a client sends order "order-1" an AddItem command
    Then business logic decides it on an OrderPlaced event, with the content that the upcaster gave it
    And the stored event is as it was, and still names <format>

    Examples:
      | upcaster runs                    | format   |
      | in the application's own process | protobuf |
      | in the application's own process | json     |
      | across a network                 | protobuf |
      | across a network                 | json     |

  @delivery_configurations
  @parked
  @C-2386
  Scenario Outline: A snapshot is used in the format that it was kept in, whatever is written now
    # Proposed.
    Given order "order-1" has a snapshot at its last event, its state kept in <format>
    And the platform now has business messages written in <new format>
    When a client sends order "order-1" an AddItem command
    Then business logic decides it on that snapshot, and no event is read

    Examples:
      | format   | new format |
      | protobuf | protobuf   |
      | json     | json       |
      | protobuf | json       |
      | json     | protobuf   |

  @delivery_configurations
  @parked
  @C-2387
  Scenario Outline: A refusal comes back, and is compensated, in every format
    # Proposed.
    Given an application whose platform has business messages written in <format>, its business logic running across a network
    And a policy "BuyInToWallet" that answered BuyInStarted with a HoldFunds command
    When wallet "p-1" refuses the command with InsufficientFunds
    Then "BuyInToWallet"'s refusal callback is handed the command as the policy sent it and the refusal as the wallet gave it
    And the RecordHoldDecline fact that it compensates with is recorded by the buy-in, and kept in <format>

    Examples:
      | format   |
      | protobuf |
      | json     |

  @delivery_configurations
  @parked
  @C-2388
  Scenario Outline: An event sent as a reference reaches its handler whole in every format
    # Proposed.
    Given an application whose platform has business messages written in <format>, its events carried by <event bus>, a broker that is set to carry messages up to a limit
    When order "order-1" records an event larger than that limit
    Then the broker was sent a reference to the event, which names <format>
    And the projector "OrderSummary" is handed the event with the content that the order recorded

    Examples:
      | event bus | format   |
      | NATS      | protobuf |
      | NATS      | json     |
      | RabbitMQ  | protobuf |
      | RabbitMQ  | json     |

  @delivery_configurations
  @parked
  @C-2389
  Scenario Outline: A handler of an earlier release reads an event that has a field it does not know
    # Proposed.
    Given a projector "OrderSummary" of an earlier release, whose OrderPlaced has no field "gift_note"
    When order "order-1" of a newer release records an OrderPlaced with a gift note, in <format>
    Then "OrderSummary" is handed OrderPlaced with every field that it knows, and no dead letter is written

    Examples:
      | format   |
      | protobuf |
      | json     |
