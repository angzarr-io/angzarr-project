Feature: Delivery configurations - one bus feeds every event receiver, in process or over a broker
  Every event receiver (a policy, a process manager, a projector, a
  reactor) is fed by the bus, and nothing else runs it (decision 14.171).
  There is one way of running it: each component on tasks of its own,
  handed work by the bus (decision 14.198). An application runs in one of
  two configurations, in process or over a broker, and a component in
  another process is attached to either. Switching is the host's choice
  alone: a handler, its registration and what it is handed are the same,
  so an application moves between in process and distributed without
  change.

  The bus decides and a transport only moves events: what waits, in which
  order, and when it is tried again is the bus's in every configuration. A
  call answers its own events; its reactions follow. See
  docs/design/bus-interface.md §8 and docs/design/cross-process-delivery.md
  §1 and §2.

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
    # Decision 14.198: switching between in process and distributed is as
    # easy as possible; a handler that saw a different request under
    # another transport would have to change with it.
    Given the application's components were registered once, unchanged
    And the application runs <configuration>
    When a CreateOrder command is handled
    Then "OrderSummary" is handed the OrderCreated event once, as the same request in every configuration
    And "OrderFulfillment" is handed the OrderCreated event once, as the same request in every configuration

    Examples:
      | configuration |
      | in process    |
      | over a broker |

  @delivery_configurations
  @C-1266
  Scenario Outline: A handler moved to another configuration keeps its place
    # Decision 14.171: positions are the bus's, kept under the handler's
    # name whatever the transport, so a move hands nothing twice and skips
    # nothing.
    Given "OrderSummary" has processed an order's events up to a position, running <from>
    And the application now runs <to>
    When the order's next event is committed
    Then "OrderSummary" is handed each of the order's events from its position on, exactly once, in sequence order
    And it is handed no event below its position

    Examples:
      | from          | to            |
      | in process    | over a broker |
      | over a broker | in process    |

  # C-1267 C-1268 C-1269 C-1270 C-1271 C-1272 C-1273 (every reaction run
  # inside the caller's call) are retired: there is one way of running, each
  # component on tasks of its own (decision 14.198), so no answer waits for a
  # reaction but the projections HandleSync names.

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

  @delivery_configurations
  @C-1475
  Scenario Outline: A handler in another process keeps the same rules as one beside the store
    # Decision 14.198: a component is attached to one bus in one of three
    # ways, and what it may rely on is the same in each.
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

  @delivery_configurations
  @C-1476
  Scenario: A transport is told that an event is taken once its handler's trouble is saved
    # Decision 14.198: the bus holds, orders and retries; a transport that
    # redelivered on its own would count attempts no handler failed, and
    # could reach a limit and lose the event.
    Given the application runs over a broker
    And "OrderSummary" cannot yet project an order's OrderCreated event
    When the order's events are delivered
    Then the broker is told each of them is done, and delivers none of them again for the failure
    And once "OrderSummary" can project them, it is handed each of them from the store, in sequence order
