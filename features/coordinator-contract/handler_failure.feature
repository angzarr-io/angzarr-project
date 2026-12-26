Feature: Handler failure - an event handler's failure leaves a dead letter
  Only the runtime answers INVALID_ARGUMENT and ABORTED: a component's own
  is its error. See docs/design/bus-interface.md §6, policies.md §4 and §5,
  and command-handling.md §3.

  @PLATFORM-FAIL-001
  Rule: A failure of business logic is a transient only if the logic says so, or if it crashed, hung or was not reached, in the same process or another; any other is permanent, an answer that is not fit to be recorded included

    To try again what will fail again only repeats the harm. A refusal is an
    answer, and no failure. What follows a failure: AGG-FAIL-001 for a client,
    BUS-STUCK-002 for a handler.

  @C-2123
  Scenario Outline: What a failure is does not depend on where the business logic runs
    Given the business logic of "order", running <logic runs>, <failure> on every AddItem command
    When a client sends an AddItem command
    Then the client is told that sending the same again <may help>
    And nothing is recorded

    Examples:
      | logic runs                       | failure                                       | may help      |
      | in the application's own process | fails, saying that this may pass,             | may help      |
      | in the application's own process | crashes, that process living on,              | may help      |
      | in the application's own process | hangs past the time that the platform allows  | may help      |
      | in the application's own process | fails, and does not say that this may pass,   | will not help |
      | in the application's own process | answers with an event that it did not declare | will not help |

    @parked
    Examples:
      | logic runs         | failure                                       | may help      |
      | in a child process | fails, saying that this may pass,             | may help      |
      | in a child process | crashes, and its process ends                 | may help      |
      | in a child process | hangs past the time that the platform allows  | may help      |
      | in a child process | cannot be reached                             | may help      |
      | in a child process | fails, and does not say that this may pass,   | will not help |
      | in a child process | answers with an event that it did not declare | will not help |
      | across a network   | fails, saying that this may pass,             | may help      |
      | across a network   | crashes, and its process ends                 | may help      |
      | across a network   | hangs past the time that the platform allows  | may help      |
      | across a network   | cannot be reached                             | may help      |
      | across a network   | fails, and does not say that this may pass,   | will not help |
      | across a network   | answers with an event that it did not declare | will not help |

  @handler_failure
  @C-1456
  Scenario Outline: A write the store refuses for its size is the component's error, not retried
    # Decision 14.189: the same bytes are refused every time, so a retry
    # would only delay the dead letter.
    Given a projector "OrderSummary" of aggregate "order" whose new entry is larger than the store, <store>, takes
    When order "order-1" records OrderPlaced
    Then "OrderSummary" is handed the OrderPlaced event once, and nothing of its step is saved
    And the OrderPlaced event is dead-lettered with reason ANGZARR_REASON_WRITE_TOO_LARGE, and an alert is raised
    And the runtime reports its store writable

    Examples:
      | store  |
      | SQLite |

  @handler_failure @runtime_statuses
  @C-1170
  Scenario Outline: An event handler's own INVALID_ARGUMENT or ABORTED is a permanent failure, never retried
    # Remapped to INTERNAL, it is a permanent failure: an ABORTED of a projector's
    # own is not a re-read the runtime would make again.
    Given <handler> of aggregate "order", whose business code answers <status> with its own key VIEW_REJECTED
    When an OrderCreated event for "order-1" is delivered to it
    Then the handler is attempted once
    And the reason of the dead letter is VIEW_REJECTED

    Examples:
      | handler                       | status           |
      | the projector "OrderSummary"  | INVALID_ARGUMENT |
      | the projector "OrderSummary"  | ABORTED          |
      | the policy "OrderToInventory" | INVALID_ARGUMENT |
      | the policy "OrderToInventory" | ABORTED          |
      | the reactor "ShipmentBooker"  | INVALID_ARGUMENT |
      | the reactor "ShipmentBooker"  | ABORTED          |

  @BUS-STUCK-001
  Rule: When a handler fails on an event, it is given no later event of that stream until that one is handled, or the stream is deleted; its other streams go on, unless permanent failures or crashes have stopped too many

    Order matters more than progress. How many streams are too many:
    BUS-STUCK-006. The handler's place stays before the failed event, so whatever
    makes the bus look at the stream again, a new event, a dead letter put
    back, a catch-up, brings that event first. Nobody can have the handler pass over
    it: logic that copes with the event, or an upcaster, does that for every
    stream at once. The event itself is never deleted, but with its whole
    stream: the handler is then given the
    delete, and nothing more of that stream (C-0772, C-1347).

  @handler_failure
  @C-1158
  Scenario Outline: The stream a handler failed on goes no further, and its other streams go on
    Given <handler> of aggregate "order" whose business code fails INTERNAL on the OrderPlaced event of order "order-1"
    When order "order-1" records OrderPlaced, order "order-2" records OrderPlaced, and order "order-1" then records OrderConfirmed
    Then <handler> is handed the OrderPlaced event of order "order-1" again for OrderConfirmed, and never OrderConfirmed
    And exactly one dead letter holds that event, naming <handler> and counting two failures, an alert raised each time
    And <handler> handles the OrderPlaced event of order "order-2"

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @handler_failure
  @C-1159
  Scenario Outline: Whatever has the failed event given again, it comes first, and the later ones follow with the stream's next event or a backfill
    Given <handler> of aggregate "order" that failed on the OrderPlaced event of order "order-1", its dead letter kept
    And order "order-1" recorded OrderConfirmed after it
    And <handler>'s business code was fixed
    When <cause>
    Then <handler> handles <events> of order "order-1", in that order, each once
    And the dead letter has left the DLQ, nobody having removed it

    Examples:
      | handler                       | cause                                                   | events                                       |
      | the projector "OrderSummary"  | the dead letter is put back                             | OrderPlaced                                  |
      | the projector "OrderSummary"  | the operator asks for the handler to be caught up on it | OrderPlaced and OrderConfirmed               |
      | the projector "OrderSummary"  | order "order-1" records OrderShipped                    | OrderPlaced, OrderConfirmed and OrderShipped |
      | the policy "OrderToInventory" | order "order-1" records OrderShipped                    | OrderPlaced, OrderConfirmed and OrderShipped |
      | the reactor "ShipmentBooker"  | order "order-1" records OrderShipped                    | OrderPlaced, OrderConfirmed and OrderShipped |

  @handler_failure
  @C-1160
  Scenario Outline: A dead letter put back that fails again moves the handler past nothing
    Given <handler> of aggregate "order" that failed on the OrderPlaced event of order "order-1", its dead letter kept
    And order "order-1" recorded OrderConfirmed after it
    When the dead letter is put back, and <handler> fails again
    Then the dead letter stays, counting one failure more, and an alert is raised
    And OrderConfirmed is not handed to <handler>

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @catch_up @remote_source
  @parked
  @C-1519
  Scenario Outline: An event that cannot be upcast stops one stream of a handler in another process
    Given a projector "OrderArchive" of aggregate "order" running <handler runs>, fed over <event bus> by the coordinator that holds "order"
    And an event of order "order-1" cannot be upcast where it is held
    When that event is committed, and then an event of order "order-2"
    Then "OrderArchive" is handed the event of order "order-2"
    And its dead letter names that event of order "order-1", and no later event of that order is handed to it
    And its connection to the coordinator was not dropped

    Examples:
      | handler runs       | event bus          |
      | in another process | the in-process bus |

  @BUS-STUCK-002
  Rule: A permanent failure puts the event on the DLQ at once, and a failure that can pass, a crash or a hang included, after a few tries, but a hang in the application's own process at once; nothing then tries it again by itself, unless its platform has such dead letters put back by age, but the stream's next event, or an operator, has the failed event given first

    A short outage ends within the few tries. Repeating a permanent failure repeats its
    harm, for nothing. Waiting longer would need saved work and a schedule;
    the stream's next event mends the rest. The same holds for the handler's
    own failure and for that of the target of a message it sent. An
    exception that nobody caught is a crash. A call that hangs in the
    application's own process cannot be ended, and keeps its thread: C-1538. A failure that nothing explains
    is a permanent failure. If the logic ends the whole process, no dead letter
    can be saved, and the stream's next event brings the event again: C-1715.
    A target stream that is over gives an answer, not a failure:
    BUS-ORDER-003. A broker is asked to bring the event again: BUS-FEED-003.

  @handler_failure
  @C-2251
  Scenario Outline: A failure that passes within the few tries leaves no trace
    Given <handler> of aggregate "order", set to three tries, that answers OrderPlaced with a RecordStockHoldRequest fact for "inventory" "inv-7"
    And <what fails> twice, and then not again
    When order "order-1" records OrderPlaced
    Then "inventory" "inv-7" records the fact once, and the position of <handler> is past the OrderPlaced event
    And no dead letter is written, and no alert is raised

    Examples:
      | handler                       | what fails                                   |
      | the policy "OrderToInventory" | the handler answers UNAVAILABLE to the event |
      | the policy "OrderToInventory" | "inventory" cannot be reached for the fact   |
      | the reactor "ShipmentBooker"  | the handler answers UNAVAILABLE to the event |
      | the reactor "ShipmentBooker"  | "inventory" cannot be reached for the fact   |

  @handler_failure
  @C-1485
  Scenario Outline: A handler that cannot answer now is tried a few times, and again at the stream's next event
    Given <handler> of aggregate "order", its business logic running <logic runs>, set to three tries, that <fault> each time it is handed an event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then <handler> is handed the event of order "order-1" three times in quick succession, each failed try logged, and then no more
    And one dead letter holds that event with the reason, counting three failures, and an alert is raised once
    And meanwhile <handler> handles the OrderPlaced event of order "order-2"
    When it can answer, and order "order-1" records OrderConfirmed
    Then it handles OrderPlaced and then OrderConfirmed of order "order-1", each once, and the dead letter has left the DLQ

    Examples:
      | handler                      | logic runs                       | fault                              |
      | the projector "OrderSummary" | in the application's own process | answers UNAVAILABLE                |
      | the projector "OrderSummary" | in the application's own process | crashes, its coordinator living on |

    @parked
    Examples:
      | handler                      | logic runs         | fault                               |
      | the projector "OrderSummary" | in a child process | does not answer before its deadline |
      | the projector "OrderSummary" | across a network   | does not answer before its deadline |

    Examples:
      | handler                       | logic runs                       | fault               |
      | the policy "OrderToInventory" | in the application's own process | answers UNAVAILABLE |
      | the reactor "ShipmentBooker"  | in the application's own process | answers UNAVAILABLE |

  @handler_failure
  @C-2256
  Scenario Outline: A few tries are three, unless the platform says otherwise
    Given an application whose platform <setting>, with <handler> of aggregate "order" that answers UNAVAILABLE to every event
    When order "order-1" records OrderPlaced
    Then <handler> is handed the event <times>, and then one dead letter holds it

    Examples:
      | handler                       | setting                  | times       |
      | the projector "OrderSummary"  | names no number of tries | three times |
      | the projector "OrderSummary"  | sets the tries to five   | five times  |
      | the policy "OrderToInventory" | names no number of tries | three times |
      | the reactor "ShipmentBooker"  | names no number of tries | three times |

  @handler_failure
  @C-1715
  Scenario Outline: An event whose logic ends the whole process is met again whenever its stream is looked at, until a corrected release
    Given a projector "OrderSummary" of aggregate "order", running <logic runs>, whose logic ends that process at the OrderPlaced event of order "order-1"
    When order "order-1" records OrderPlaced, the application is started again, and the order records OrderConfirmed
    Then "OrderSummary" is handed OrderPlaced each time, and no dead letter is written
    When a corrected release is started, and the order records OrderShipped
    Then "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped, in that order, each once

    Examples:
      | logic runs                       |
      | in the application's own process |

  @handler_failure
  @C-1538
  Scenario Outline: Logic that hangs in the application's own process is not called again until its call has ended
    Given a projector "OrderSummary" of aggregate "order" that takes the events of several streams at once, running <logic runs>, whose call for the OrderPlaced event of order "order-1" runs on past its deadline
    Then a dead letter says so at once, an alert is raised, and "OrderSummary" is not called a second time
    When order "order-1" records OrderConfirmed while that call runs
    Then "OrderSummary" is handed nothing of order "order-1", and the dead letter is as it was
    And meanwhile it projects the events of other orders
    When that call has ended, and order "order-1" records OrderShipped
    Then "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped of it, in that order

    Examples:
      | logic runs                       |
      | in the application's own process |

  @handler_failure
  @C-1166
  Scenario Outline: A message its target cannot take now is sent again a few times, and then leaves a dead letter
    Given <handler> of "order", set to three tries, answers OrderPlaced with a <message> for "inventory" "inv-7" and OrderShipped with a command for "shipping"
    And <target>
    When order "order-1" records OrderPlaced
    Then the <message> is sent three times under the same id, and the handler's business code is asked nothing meanwhile, neither for a verdict nor through its refusal callback
    And one dead letter of the handler holds the OrderPlaced event, with <reason>, and an alert is raised once
    And its position does not pass the OrderPlaced event, and when order "order-2" records OrderShipped, "shipping" handles the command that answers it
    And once <mended> and the dead letter is put back, "inventory" "inv-7" records it once, its position is past the OrderPlaced event, and the dead letter has left the DLQ

    Examples:
      | handler                       | message              | target                                                                           | reason                             | mended            |
      | the policy "OrderToInventory" | ReserveStock command | "inventory" has too much to do and turns the command away                        | ANGZARR_REASON_COMPONENT_BUSY      | it has less to do |
      | the policy "OrderToInventory" | ReserveStock command | "inventory" is stopped                                                           | ANGZARR_REASON_COMPONENT_STOPPED   | it is started     |
      | the policy "OrderToInventory" | ReserveStock command | every write of the ReserveStock command loses its race until the race re-run cap | ANGZARR_REASON_RETRY_CAP_EXHAUSTED | a write lands     |

    @parked
    Examples:
      | handler                       | message                     | target                                           | reason                             | mended        |
      | the policy "OrderToInventory" | ReserveStock command        | "inventory"'s business process cannot be reached | ANGZARR_REASON_HANDLER_UNAVAILABLE | it is reached |
      | the reactor "ShipmentBooker"  | ReserveStock command        | "inventory"'s business process cannot be reached | ANGZARR_REASON_HANDLER_UNAVAILABLE | it is reached |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | "inventory"'s business process cannot be reached | ANGZARR_REASON_HANDLER_UNAVAILABLE | it is reached |

  @handler_failure
  @C-1165
  Scenario Outline: A failure that does not say it can pass is not tried again
    Given <handler> of aggregate "order"
    And <failure> on the OrderPlaced event of order "order-1"
    When <handler> is handed that event
    Then exactly one dead letter holds the OrderPlaced event, its reason <reason>, counting one failure, and an alert is raised once
    And <handler>'s business code is asked for the event <times>

    Examples:
      | handler                       | failure                                                            | reason                                                   | times    |
      | the policy "OrderToInventory" | the payload does not decode, in the store's own copy either,       | ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event" | not once |
      | the policy "OrderToInventory" | its business code fails INTERNAL with its own code LEDGER_MISMATCH | LEDGER_MISMATCH                                          | once     |
      | the policy "OrderToInventory" | its business code fails UNKNOWN, giving no cause,                  | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR                   | once     |
      | the projector "OrderSummary"  | its business code fails INTERNAL with its own code LEDGER_MISMATCH | LEDGER_MISMATCH                                          | once     |
      | the reactor "ShipmentBooker"  | its business code fails INTERNAL with its own code LEDGER_MISMATCH | LEDGER_MISMATCH                                          | once     |

  @handler_failure
  @C-1526
  Scenario Outline: A message whose target fails permanently leaves a dead letter at once
    Given <handler> of aggregate "order" that answers OrderPlaced with a <message>
    And "inventory" <error>
    When order "order-1" records OrderPlaced
    Then the <message> is not sent again, one dead letter of <handler> holds the OrderPlaced event with the target's own reason, and an alert is raised once
    And the position of <handler> does not pass the event
    When "inventory"'s business code is fixed, the dead letter is put back, and order "order-1" records OrderConfirmed
    Then the <message> is applied once, and <handler> is handed OrderConfirmed

    Examples:
      | handler                       | message                     | error                                                                                               |
      | the policy "OrderToInventory" | ReserveStock command        | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | fails every RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | the policy "OrderToInventory" | ReserveStock command        | answers every ReserveStock command with an event its emits does not list                            |
      | the policy "OrderToInventory" | ReserveStock command        | answers every ReserveStock command with more than its store takes                                   |
      | the reactor "ShipmentBooker"  | ReserveStock command        | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        |
      | the reactor "ShipmentBooker"  | RecordStockHoldRequest fact | fails every RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @BUS-AWAY-001
  Rule: While something that every event needs is away, such as the store or the handler's business logic, no event has failed: the streams wait, nothing goes on the DLQ, an operator is alerted, and the work goes on by itself once it is back

    What sends events to a broker needs the broker. What only some events need,
    such as the coordinator that recorded them, holds up only those, and what
    follows them in their streams. The target of a message is not such a thing:
    BUS-STUCK-002. A store that cannot be written: STORE-FAIL-001.

  @readiness
  @C-2288
  Scenario Outline: While the store is away, no event has failed
    Given a projector "OrderSummary" of aggregate "order", which has yet to handle an event of each of three orders
    And the store, <store>, which was there when the application started, does not answer
    When "OrderSummary" is due to be given these events
    Then it is handed none of them, no dead letter is written, and an alert is raised at each try that fails, once the few quick ones are spent
    And once the store is back, "OrderSummary" projects all three, with no later event needed

    Examples:
      | store  |
      | SQLite |

  @readiness
  @parked
  @C-1540
  Scenario Outline: While what every event needs is away, no event has failed
    Given a projector "OrderSummary" of aggregate "order", and <away>
    When three orders each record an event
    Then "OrderSummary" is handed none of them, no dead letter is written, and an alert is raised at each try to connect that fails, once the few quick ones are spent
    And once it is back, "OrderSummary" projects all three, with no later event needed

    Examples:
      | away                                                        |
      | its business process cannot be reached                      |
      | it runs in a process with a store of its own, which is away |

  @readiness
  @parked
  @C-1549
  Scenario Outline: While the coordinator that recorded an event is away, a handler that has to read there waits
    # Proposed.
    Given a projector "OrderSummary" of aggregate "order" fed over <event bus>, a broker, which has yet to handle two events of order "order-1"
    And the coordinator that holds "order" is away
    When the broker brings the second of them
    Then "OrderSummary" is handed nothing of order "order-1", an alert is raised and no dead letter is written
    And once that coordinator is back, it projects both events, in that order

    Examples:
      | event bus |
      | NATS      |

  @parked
  @C-1506
  Scenario Outline: Events that a broker cannot be sent leave no dead letter, and are sent in order when it is back
    Given a runtime that publishes its events to <event bus>, a broker, which is away
    When an order records three events
    Then an alert is raised at every try to connect that fails, once the few quick ones are spent, and no dead letter is written
    When the broker comes back
    Then the broker is sent the order's three events, once each, in sequence order

    Examples:
      | event bus |
      | NATS      |

  @readiness
  @parked
  @C-2305
  Scenario Outline: While its upcaster is away, a handler waits only where an event is in an old form
    Given a projector "OrderSummary" of aggregate "order", whose upcaster runs <upcaster runs> and cannot be reached
    And "OrderSummary" has yet to handle an event of order "order-1" in an old form, and after it one in the current form
    When order "order-2", all of whose events are in the current form, records an event
    Then "OrderSummary" projects the event of order "order-2", and is handed nothing of order "order-1"
    And an alert is raised, and no dead letter is written
    And once the upcaster is back, "OrderSummary" projects both events of order "order-1", in that order, with no later event needed

    Examples:
      | upcaster runs      |
      | in a child process |
      | across a network   |

  @BUS-STUCK-005
  Rule: If its platform sets an age, the dead letter of a failure that can pass is put back by itself once its last failure is that old, again and again until it is handled; that of a permanent failure never is

    A quiet stream then mends without an operator; an alarm whose target was
    away is not left to one. The dead letter takes the ordinary way back, as when
    an operator puts it back. It is off unless the platform sets an age, for after a
    long outage many dead letters come back together.

  @handler_failure
  @C-1547
  Scenario Outline: A dead letter is put back by itself once it is as old as its platform allows, unless a permanent failure left it
    Given <handler> of aggregate "order", its platform having failures that can pass put back after an hour
    And <handler> <failure> on the OrderPlaced event of order "order-1", which left a dead letter, and can handle it now
    When an hour has passed since that failure, and order "order-1" records nothing more
    Then <outcome>

    Examples:
      | handler                       | failure              | outcome                                                                            |
      | the projector "OrderSummary"  | answered UNAVAILABLE | the handler handles OrderPlaced, and the dead letter has left the DLQ              |
      | the projector "OrderSummary"  | failed INTERNAL      | the handler is handed nothing of order "order-1", and the dead letter is as it was |
      | the policy "OrderToInventory" | answered UNAVAILABLE | the handler handles OrderPlaced, and the dead letter has left the DLQ              |
      | the reactor "ShipmentBooker"  | answered UNAVAILABLE | the handler handles OrderPlaced, and the dead letter has left the DLQ              |

  @handler_failure
  @C-1725
  Scenario Outline: A dead letter is put back again and again, each time that long after its last failure
    Given a handler of "order", its platform having failures that can pass put back after an hour
    And <failed> at 10:00, and left a dead letter
    When the dead letter is put back at 11:00 and that fails again at 11:05
    Then it is not put back before 12:05, and then it is
    And if that succeeds, the dead letter has left the DLQ and is not put back any more

    Examples:
      | failed                                                                                      |
      | the projector "OrderSummary" answered UNAVAILABLE for an event of order "order-1"           |
      | "inventory", the target of a command of the policy "OrderToInventory", could not be reached |

  @BUS-STUCK-006
  Rule: While permanent failures or crashes have a handler stopped on 128 streams at once, or on the number its platform sets, the whole handler is suspended and an operator is alerted; a failure that the logic itself calls passing, an outage, and a call that ran out of time do not count, other handlers go on, and only an operator resumes it

    One bad release would otherwise leave a dead letter for every stream, or
    repeat a wrong act without end. After an outage nobody is needed. The
    suspension is like an operator's (BUS-STUCK-004). It does not matter
    whether the handler or the target of its message failed. A stream counts until
    its failed event is handled. One that was deleted does not count, not even
    if the handler fails on the delete. After a resume only streams that stop
    the handler since then count.

  @handler_failure
  @C-1716
  Scenario Outline: A handler stopped on too many streams at once is suspended everywhere, and others go on
    Given a projector "OrderSummary" of aggregates "order" and "payment", <number>, and a policy "OrderToInventory" from "order" to "inventory"
    And "OrderSummary" <failure> on the OrderPlaced event of each order from "order-1" to "order-<last>", but handles every other event
    When order "order-<last>" records OrderPlaced, the others having done so before
    Then "OrderSummary", not suspended until then, is suspended on "order" and on "payment", and an alert of its own says so
    And when order "order-900" and payment "pay-1" record an event, "OrderSummary" is handed neither, and "OrderToInventory" is handed the order's
    And after a restart "OrderSummary" is still suspended

    Examples:
      | number                       | failure         | last |
      | its platform setting none    | fails INTERNAL  | 128  |
      | its platform setting none    | crashes         | 128  |
      | its platform setting three   | fails INTERNAL  | 3    |

  @handler_failure
  @C-1723
  Scenario: A target that fails for good on what a handler sends counts like the handler's own failure
    Given a policy "OrderToInventory" from "order" to "inventory" and "shipping", its platform setting three
    And "inventory" fails INTERNAL on every ReserveStock command
    When three orders each record OrderPlaced, which "OrderToInventory" answers with a ReserveStock command
    Then "OrderToInventory" is suspended on "order", and an alert of its own says so
    And when a further order records OrderShipped, which it would answer with a command for "shipping", it is handed nothing

  @handler_failure
  @C-1717
  Scenario Outline: What does not stop a handler for good does not count
    Given a projector "OrderSummary" of aggregate "order", its business logic running <logic runs>, its platform setting three
    And two orders on whose events "OrderSummary" failed INTERNAL
    When <what happens> of a third order
    Then "OrderSummary" is not suspended, and is handed the events of further orders as soon as it can be reached

    Examples:
      | logic runs                       | what happens                                                                                            |
      | in the application's own process | "OrderSummary" answers UNAVAILABLE for an event                                                         |
      | in the application's own process | one of the two dead letters is put back and handled, and "OrderSummary" then fails INTERNAL on an event |
      | in the application's own process | one of the two orders is deleted, and "OrderSummary" then fails INTERNAL on an event                    |
      | in the application's own process | "OrderSummary" fails INTERNAL on the delete                                                             |

    @parked
    Examples:
      | logic runs         | what happens                                                    |
      | in a child process | "OrderSummary" cannot be reached for an event                   |
      | in a child process | "OrderSummary" does not answer before its deadline for an event |
      | across a network   | "OrderSummary" cannot be reached for an event                   |
      | across a network   | "OrderSummary" does not answer before its deadline for an event |

  @handler_failure
  @C-1718
  Scenario Outline: Only a resume ends it, and streams that were stopped before it no longer count
    Given a projector "OrderSummary" of aggregate "order", suspended because it failed INTERNAL on the OrderPlaced events of 128 orders, "order-1" among them
    And <release>
    When an operator resumes "OrderSummary", and order "order-1" records OrderConfirmed
    Then it is handed the OrderPlaced event of "order-1" first, and <outcome>
    And it is handed nothing of the other 127

    Examples:
      | release                                   | outcome                                                                                    |
      | a corrected release runs                  | projects it and then OrderConfirmed, and that dead letter has left the DLQ                  |
      | the release that fails on them still runs | fails, with an alert, that dead letter counting one failure more, and is not suspended     |
