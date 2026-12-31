Feature: Catch-up - an event receiver catches a stream up when an event of it arrives
  The coordinator that keeps the receiver's positions also catches streams up
  on request, never on its own; what a crash cut off: BUS-RUN-005. See docs/design/cross-process-delivery.md §4
  and docs/design/readiness-admin.md §5.

  Background:
    Given a projector "OrderSummary" of aggregate "order"
    And order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4

  # ---------------------------------------------------------------
  # A remote source (bus-interface.md §16.10)
  # ---------------------------------------------------------------

  # C-1262 C-1263 C-1264 (a start reading a saved place in a feed of changes)
  # are retired: there is no such feed, and a start searches no stream (C-1478).

  @MANAGE-BACKFILL-001
  Rule: An operator can have a handler given everything it is behind on, for one stream or for all; a failure on one stream does not stop the others, and the operator is told how each one ended

    A stream that is new to a handler and gets no further event waits until someone asks. A
    handler that sends or acts does so for every old event, or for every one
    since its start time, if its platform gave it one. angzarr sets no time
    limit on this work. A stream on which something that only some events need
    is away (BUS-AWAY-001), such as the target of a message, does not stop the
    others either. If the handler itself can be given nothing, its
    store or its business logic being away, the work ends there.

  @catch_up @catch_up_admin
  @C-1215
  Scenario Outline: A catch-up asked for one stream hands that stream up to its head, and nothing else
    Given order "0192a6b0-0000-7000-8000-0000000000b3" holds events at sequences 0 to 3
    And <handler> of aggregate "order" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2 and nothing of order "0192a6b0-0000-7000-8000-0000000000b3"
    When the operator asks for <handler> to be caught up on order "0192a6b0-0000-7000-8000-000000000090"
    Then <handler> is handed the events at sequences 2 to 4 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order
    And it is handed nothing of order "0192a6b0-0000-7000-8000-0000000000b3"
    And the answer reports order "0192a6b0-0000-7000-8000-000000000090" caught up from position 2 to 5, 1 of 1

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @catch_up @catch_up_admin
  @C-1216
  Scenario: A catch-up asked for everything behind hands each stream behind and reports its progress
    Given order "0192a6b0-0000-7000-8000-0000000000b4" holds events at sequences 0 and 1
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3 and nothing of order "0192a6b0-0000-7000-8000-0000000000b4"
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then "OrderSummary" is handed the events at sequences 3 and 4 of order "0192a6b0-0000-7000-8000-000000000090" and 0 and 1 of order "0192a6b0-0000-7000-8000-0000000000b4", each stream in sequence order
    And the answer reports each of the two streams caught up, numbered 1 of 2 and 2 of 2 in the order they ended
    And the position of "OrderSummary" on each of the two is past its last event

  @catch_up @catch_up_admin
  @C-1217
  Scenario Outline: A catch-up that meets a failing event stops there
    Given <handler> of aggregate "order" has processed nothing
    And <handler> fails on the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for <handler> to be caught up on order "0192a6b0-0000-7000-8000-000000000090"
    Then the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090" is dead-lettered
    And the answer reports order "0192a6b0-0000-7000-8000-000000000090" failed at position 2

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @catch_up @catch_up_admin
  @C-2276
  Scenario: A stream that fails does not stop the others
    Given order "0192a6b0-0000-7000-8000-0000000000b4" holds events at sequences 0 and 1
    And "OrderSummary" has processed nothing, and fails on the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then the answer reports order "0192a6b0-0000-7000-8000-000000000090" failed at position 2, and order "0192a6b0-0000-7000-8000-0000000000b4" caught up from no position to 2
    And one dead letter holds the event that failed

  @catch_up @catch_up_admin
  @C-2482
  Scenario: A stream whose target is away does not stop the others
    Given a policy "OrderToInventory" of aggregate "order", which has processed nothing of orders "order-1", "order-2" and "order-3", each of which holds one OrderPlaced
    And it answers OrderPlaced of order "order-1" and of order "order-3" with a command for "inventory", which is stopping, and that of order "order-2" with one for "shipping"
    When the operator asks for "OrderToInventory" to be caught up on every stream it is behind on
    Then the answer reports order "order-2" caught up, and orders "order-1" and "order-3" as waiting for something that is away, each before its event
    And it says of each of the two that wait that "inventory" is stopping
    And no dead letter is written
    When "inventory" is started again, and the operator asks for the same again
    Then the answer reports orders "order-1" and "order-3" caught up, and nothing of order "order-2"

  @catch_up @catch_up_admin
  @C-2277
  Scenario: A handler that is suspended is left as it is
    Given angzarr has suspended "OrderSummary", which is behind on order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then the answer reports that order suspended
    And "OrderSummary" is handed nothing, and is still suspended

  @catch_up @catch_up_admin
  @C-2293
  Scenario: An operator who ends the call keeps what is done, and asks again for the rest
    Given order "0192a6b0-0000-7000-8000-0000000000b4" holds events at sequences 0 and 1
    And the operator asked for "OrderSummary", which has processed nothing, to be caught up on every stream it is behind on, and it is handling the first event it was handed
    When the operator ends the call
    Then "OrderSummary" finishes that event, which counts as handled, and is handed nothing more
    When the operator asks for the same again
    Then "OrderSummary" is handed every other event of the two orders, each once, each order's in sequence order

  @catch_up @catch_up_admin
  @C-2274
  Scenario Outline: A catch-up that cannot be done is refused, and says why
    When the operator <asks>
    Then the call fails <status> with reason <reason>
    And "OrderSummary" is handed nothing

    Examples:
      | asks                                                                                  | status              | reason                                     |
      | asks for "Shipping", which does not run here, to be caught up                         | NOT_FOUND           | ANGZARR_REASON_COMPONENT_NOT_FOUND         |
      | asks for "OrderSummary" to be caught up on the aggregate "payment"                    | FAILED_PRECONDITION | ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD       |
      | asks for the aggregate "order" to be caught up on every stream it is behind on        | FAILED_PRECONDITION | ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER |
      | asks for "OrderSummary" to be caught up on an order stream whose root is not 16 bytes | INVALID_ARGUMENT    | ANGZARR_REASON_CATCH_UP_REQUEST_INVALID    |

  @BUS-FEED-001
  Rule: A handler is given the events it lists, of the aggregates it names, and passes over all others; a stream new to it begins when that stream next has an event, or when an operator asks for it, at its first event, or, for a policy or a reactor that its platform gives a start time, at the first one recorded at or after it

    A handler added late still gets the history, and one that must not act on old
    events need not filter for itself. The start time is a fixed date, the
    same at every start, and each has its own. A projector has none: it needs the
    whole history. A start begins a stream too, if what a crash cut off is an event
    there that the handler has still to handle: BUS-RUN-005. An aggregate named here is a kind, not one instance.
    How many a handler may follow is the handlers' rule. For an event of a type
    that the handler does not list, its author's functions are not called and
    nothing is sent or kept; its position moves on.

  @catch_up
  @C-0994
  Scenario Outline: A handler is given the events it lists of each aggregate it names, and of no other
    Given <handler>
    When an OrderNoted event, which it does not list, and then an OrderPlaced event are recorded for order "order-1", a ReturnReceived event for returns "ret-1" and a PaymentReceived event for payment "pay-1"
    Then its author's functions are called for <events>, and for nothing else
    And nothing is sent or kept for the OrderNoted event
    And its position is past every event of the aggregates it names

    Examples:
      | handler                                                               | events                                             |
      | the policy "OrderToInventory" translating from "order" to "inventory" | the OrderPlaced event                              |
      | the reactor "ShipmentBooker" of aggregate "order"                     | the OrderPlaced event                              |
      | the projector "OrderSummary" of aggregates "order" and "returns"      | the OrderPlaced event and the ReturnReceived event |

  @catch_up @start_time
  @C-1449
  Scenario Outline: A policy or a reactor given a start time is handed nothing recorded before it
    Given order "0192a6b0-0000-7000-8000-000000000090"'s events at sequences 0 to 2 were recorded before "2026-12-01T00:00:00Z", that at 3 at that very instant, and that at 4 after it
    And <handler> of aggregate "order" has processed nothing, and its start time is "2026-12-01T00:00:00Z"
    When <asked>
    Then <handler> is handed the events at sequences 3 to <last> of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

    Examples:
      | handler                       | asked                                                                                             | last |
      | the policy "OrderToInventory" | the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for the handler   | 5    |
      | the policy "OrderToInventory" | the operator asks for the handler to be caught up on order "0192a6b0-0000-7000-8000-000000000090" | 4    |
      | the reactor "ShipmentBooker"  | the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for the handler   | 5    |

  @catch_up @start_time
  @C-1450
  Scenario Outline: A start time passes nothing of a stream the handler has already begun
    Given <handler> of aggregate "order" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And <handler>'s start time is later than the event at sequence 4 of it was recorded
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for <handler>
    Then <handler> is handed the events at sequences 2 to 5 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

    Examples:
      | handler                       |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @catch_up @start_time
  @parked
  @C-2530
  Scenario Outline: A coordinator that is given a start time which cannot be one does not run, and says why
    # Proposed. An application with several components names the one that each
    # start time is for, and a name that is no policy's or reactor's is
    # refused there as well.
    Given the coordinator of <component> is given the start time <instant>
    When it starts
    Then it hands its component nothing, and ends with an error that names <why>

    Examples:
      | component                    | instant                | why                                                                    |
      | the projector "OrderSummary" | "2026-12-01T00:00:00Z" | "OrderSummary", a projector, which needs the whole history             |
      | the aggregate "order"        | "2026-12-01T00:00:00Z" | the aggregate "order", which handles no other component's events       |
      | the reactor "ShipmentBooker" | "2026-12-01"           | the setting and its value, and that it takes a date, a time and a zone |

  @BUS-FEED-003
  Rule: A broker is told an event is done only once the event is handled; otherwise it is asked to bring the event again

    That holds for an event that failed, one too damaged to read, one of a
    suspended handler, one of an aggregate that only newer copies of the handler
    read, and one that waits behind a failed event. An event that failed for a cause
    that can pass is then tried again, so a short outage mends without a further
    event of the stream; that of a dead letter is not (BUS-STUCK-009). A failure
    that can pass never has an event given up. So a broker is given no limit to how often it
    brings one: past such a limit it would give up events that only wait.

  @delivery_configurations
  @parked
  @C-1476
  Scenario Outline: A broker is not told that an event is done while its handler may not have it
    Given events reach "OrderSummary" over <event bus>, a broker
    And "OrderSummary" <state>
    When the order's OrderConfirmed event, recorded after its OrderCreated, is delivered
    Then the broker is asked to deliver it again
    And once <mended> and the broker delivers it again, "OrderSummary" is handed OrderCreated and OrderConfirmed, in that order, and the broker is told that OrderConfirmed is done

    Examples:
      | event bus | state                                                                           | mended                  |
      | NATS      | failed on the order's OrderCreated event, for a cause that can pass and has not | it can project them     |
      | NATS      | is suspended on the order, before its OrderCreated event                        | the operator resumes it |
      | RabbitMQ  | failed on the order's OrderCreated event, for a cause that can pass and has not | it can project them     |
      | RabbitMQ  | is suspended on the order, before its OrderCreated event                        | the operator resumes it |

  @catch_up @waiting_mark
  @parked
  @C-1510
  Scenario Outline: An event whose outcome cannot be saved is brought again by whatever carried it
    Given events reach "OrderSummary" over <event bus>, a broker
    And "OrderSummary" <outcome> the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090", and the store that keeps what it has handled cannot be written
    When the broker delivers that event
    Then the broker is asked to deliver it again later, and is never told that it is done with
    And once the store can be written, the event counts as handled, with no later event of the order needed

    Examples:
      | event bus | outcome                                 |
      | NATS      | handles                                 |
      | NATS      | fails, for a cause that then passes, on |
      | RabbitMQ  | handles                                 |
      | RabbitMQ  | fails, for a cause that then passes, on |

  @catch_up @waiting_mark
  @parked
  @C-1511
  Scenario Outline: An event that arrives while its stream is being handled is not done with until that handling ends
    Given events reach "OrderSummary" over <event bus>, a broker
    And "OrderSummary" is handling the event at sequence 4 of order "0192a6b0-0000-7000-8000-000000000090", on which it never failed
    When the broker delivers the event at sequence 5 of it
    Then the broker is not told that the event is done with while "OrderSummary" is still handling the one before
    And it is told so once "OrderSummary" has handled the event at sequence 5

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @delivery_configurations
  @parked
  @C-2431
  Scenario Outline: A rolling release loses no event of an aggregate that only the new release follows
    # Proposed.
    Given a running copy of "OrderSummary" that follows "order", its events carried by <event bus>, a broker
    And a copy of its new release has started beside it, which follows "payment" too
    When payment "pay-1" records an event, and the broker brings it to the old copy
    Then the old copy hands it to nobody, and the broker is asked to bring it again
    And once the broker brings it to the new copy, "OrderSummary" is handed it, with no later event of the payment needed

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @BUS-FEED-004
  Rule: A handler is given the event that its message brought; the event store is read only for events that are missing before it

    Reading the event store for every event would swamp it as handlers and
    events grow. The handler's position is read every time, from its
    coordinator's local store. What the bus still holds while a handler is busy
    is lost at a stop, and past a limit it holds no more; both show as missing
    events later.

  @catch_up
  @C-2295
  Scenario Outline: Only missing events are read from the event store
    Given <handler> of aggregate "order" has handled the events of order "order-1" up to sequence 4
    When <what arrives>
    Then it is given <given>, each once and in that order
    And <read> was read from the event store

    Examples:
      | handler                       | what arrives                                                                         | given                              | read                                  |
      | the projector "OrderSummary"  | the event at sequence 5 arrives                                                      | the event at sequence 5            | nothing                               |
      | the projector "OrderSummary"  | the event at sequence 5 arrives, and those at 6 and 7 while it is still busy with it | the events at sequences 5, 6 and 7 | nothing                               |
      | the projector "OrderSummary"  | the event at sequence 7 arrives, those at 5 and 6 never having come                  | the events at sequences 5, 6 and 7 | the events at sequences 5 and 6 alone |
      | the projector "OrderSummary"  | the event at sequence 4 arrives once more                                            | nothing                            | nothing                               |
      | the policy "OrderToInventory" | the event at sequence 7 arrives, those at 5 and 6 never having come                  | the events at sequences 5, 6 and 7 | the events at sequences 5 and 6 alone |
      | the reactor "ShipmentBooker"  | the event at sequence 7 arrives, those at 5 and 6 never having come                  | the events at sequences 5, 6 and 7 | the events at sequences 5 and 6 alone |

  @catch_up @handler_failure
  @C-2296
  Scenario Outline: What waited behind a failed event is read once the stream's next event comes
    Given <handler> of aggregate "order" has handled the events of order "order-1" up to sequence 4
    And the events at sequences 6 and 7 of it arrived while <handler> was busy with the one at 5, which then failed for good and is a dead letter
    When <handler> can handle it, and the event at sequence 8 arrives
    Then it is given the events at sequences 5, 6, 7 and 8, each once and in that order
    And the events at sequences 5, 6 and 7 alone were read from the event store

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @catch_up
  @C-2297
  Scenario Outline: What the bus cannot hold in memory is read from the event store
    Given a projector "OrderSummary" is busy with an event of order "order-1" that <event bus> brought it
    And more events of that order arrive meanwhile than that bus may hold in memory
    When "OrderSummary" is done with the first
    Then it is given all the others, each once and in sequence order
    And only those that the bus did not hold were read from the event store

    Examples:
      | event bus          |
      | the in-process bus |

  @BUS-FEED-005
  Rule: One copy of a handler holds at most 256 of a broker's events that are not finished, or the number its platform sets for every broker alike; the rest is there for the other copies, and what cannot be handled now is given back at once

    A copy that took all that waits would keep it from one that joins
    later, for as long as it lives. The cost: a copy whose events all wait behind
    failing ones takes nothing new until some have gone back.

  @delivery_configurations
  @parked
  @C-2432
  Scenario Outline: What one copy cannot hold goes to another
    Given <event bus>, a broker, holds an event of each of 600 orders for the projector "OrderSummary", whose platform <setting>
    And its first copy holds as many as it may, and finishes none of them
    When a second copy starts
    Then the first copy holds <held>, and the second is given events that the first does not hold

    Examples:
      | event bus | setting         | held |
      | NATS      | names no number | 256  |
      | NATS      | sets 50         | 50   |
      | RabbitMQ  | names no number | 256  |
      | RabbitMQ  | sets 50         | 50   |

  @delivery_configurations
  @parked
  @C-2433
  Scenario Outline: One stream that waits does not hold up the others, however many events it has
    Given <event bus>, a broker, holds 1500 events of order "order-1" for "OrderSummary", and after them one of order "order-2"
    And <why order "order-1" waits>
    When the broker brings these events
    Then "OrderSummary" is handed the event of order "order-2" while order "order-1" still waits

    Examples:
      | event bus | why order "order-1" waits                                  |
      | NATS      | "OrderSummary" fails on the first event of order "order-1" |
      | NATS      | an event of order "order-1" is missing from the store      |
      | RabbitMQ  | "OrderSummary" fails on the first event of order "order-1" |
      | RabbitMQ  | an event of order "order-1" is missing from the store      |

  @BUS-FEED-006
  Rule: Behind a broker, a copy of a handler tries a stream that waits once for each pause, however many of its events the broker brings; an event that is new, or one put back, causes a try at once, unless a reactor's act may still be going on, or the last try crashed

    Each event that waits behind a failed one comes again after each
    pause. If each caused a try, a stream with a thousand waiting would raise a
    thousand alerts, and a reactor might act as often. A reactor whose act gave no
    answer waits longer, for a new event too: HANDLER-ACT-002. After a crash a new
    event waits for the pause as well: C-2634. A stream that stopped at
    a dead letter has no pauses, and what the broker brings again causes no try there: it takes something
    new (BUS-STUCK-009, C-2631). New is an event that was recorded after the dead letter
    was written, and never one that waited already, whichever copy it is brought to.

  @delivery_configurations
  @parked
  @C-2434
  Scenario Outline: However many events wait behind a failed one, it is tried once for each pause
    Given "OrderSummary", fed over <event bus>, a broker, failed on the event at sequence 5 of order "order-1", for a cause that can pass, and 1000 later events of the order wait
    When the broker brings them all again <when>
    Then the event at sequence 5 is tried <tries>
    And each event that is not handled is given back, and no dead letter is written

    Examples:
      | event bus | when                       | tries                         |
      | NATS      | before the next try is due | not once                      |
      | NATS      | once the next try is due   | once, though all of them come |
      | RabbitMQ  | before the next try is due | not once                      |
      | RabbitMQ  | once the next try is due   | once, though all of them come |

  @delivery_configurations
  @parked
  @C-2435
  Scenario Outline: What is new does not wait for the pause to end
    Given "OrderSummary", fed over <event bus>, a broker, failed on the event at sequence 5 of order "order-1", <so that it waits>, and can handle it now
    When <something new>
    Then "OrderSummary" is handed the event at sequence 5 at once, and what waited behind it follows

    Examples:
      | event bus | so that it waits                                           | something new                           |
      | NATS      | for a cause that can pass, and its next try is not due yet | order "order-1" records a further event |
      | NATS      | for good, which left a dead letter                         | order "order-1" records a further event |
      | NATS      | for good, which left a dead letter                         | an operator puts the dead letter back   |
      | RabbitMQ  | for a cause that can pass, and its next try is not due yet | order "order-1" records a further event |
      | RabbitMQ  | for good, which left a dead letter                         | order "order-1" records a further event |
      | RabbitMQ  | for good, which left a dead letter                         | an operator puts the dead letter back   |

  @delivery_configurations
  @parked
  @C-2631
  Scenario Outline: What a broker brings again of itself has no dead letter's event tried
    Given two copies of "OrderSummary", fed over <event bus>, a broker, which both tried the event at sequence 5 of order "order-1" until one failed for good, which left a dead letter
    And the events at sequences 6 and 7 waited behind it by then, and "OrderSummary" can handle all three now
    When the broker brings the three again and again for a day, now to the one copy and now to the other
    Then "OrderSummary" is handed none of them, the dead letter is as it was, no alert is raised, and the broker is asked each time to bring them again later
    When <something happens>
    Then "OrderSummary" is handed <events>, in that order, each once
    And the dead letter has left the DLQ

    Examples:
      | event bus | something happens                               | events                                |
      | NATS      | order "order-1" records the event at sequence 8 | the events at sequences 5, 6, 7 and 8 |
      | NATS      | one of the copies is started again              | the events at sequences 5, 6 and 7    |
      | NATS      | an operator puts the dead letter back           | the events at sequences 5, 6 and 7    |
      | RabbitMQ  | order "order-1" records the event at sequence 8 | the events at sequences 5, 6, 7 and 8 |
      | RabbitMQ  | one of the copies is started again              | the events at sequences 5, 6 and 7    |
      | RabbitMQ  | an operator puts the dead letter back           | the events at sequences 5, 6 and 7    |

  @BUS-FEED-008
  Rule: A handler works on eight streams at once, or on the number that its platform sets for it

    That goes for each copy. One that waits long for something outside, as for a mail
    server, gets through more with a higher number. Behind a broker a copy never works on
    more streams than it may hold events: BUS-FEED-005. An aggregate has no such number:
    commands are no events, and each caller waits for his own.

  @catch_up
  @C-2604
  Scenario Outline: A handler works on as many streams at once as its platform says
    Given the platform of the projector "OrderSummary" <setting>
    And "OrderSummary" is long about each event
    When each of 30 orders records an event
    Then "OrderSummary" is at work on the events of <at once> orders, and the others wait
    And when it is done with one of them, it begins with one that waited

    Examples:
      | setting         | at once |
      | names no number | 8       |
      | sets 1          | 1       |
      | sets 20         | 20      |

  @catch_up
  @C-2605
  Scenario Outline: A number of streams that means nothing is refused
    Given the platform sets <number> streams at once for <component>
    When it starts the application
    Then the start fails, and the platform is told which setting is wrong, and why

    Examples:
      | number | component                    |
      | 0      | the projector "OrderSummary" |
      | 20     | the aggregate "order"        |

  @BUS-ORDER-001
  Rule: A handler is given a stream's events in order, beginning with any it missed, and each one only when it has handled the one before

    A handler that saw events out of order would reach a wrong state. Two
    streams have no order between them. The author's function is given one
    event at a time. A call to another process that was given up at its deadline may
    still run beside the next: its logic must stop when it is told so.

  @catch_up
  @C-0958
  Scenario Outline: A handler behind on a stream is given what it missed and then the event that arrived, one at a time
    Given <handler> of aggregate "order" has processed <processed> of <stream>
    When the event at sequence 5 of that stream arrives for <handler>
    Then <handler> is handed that stream's events at sequences <first> to 5, each exactly once and only when it has handled the one before, in sequence order, and nothing of any other stream
    And nothing that it is given tells an event that was stored from the one that arrived
    And <handler> reports no condition

    Examples:
      | handler                      | stream                                       | processed                       | first |
      | the projector "OrderWatcher" | order "0192a6b0-0000-7000-8000-000000000090" | nothing                         | 0     |
      | the policy "OrderWatcher"    | order "0192a6b0-0000-7000-8000-000000000090" | the events at sequences 0 and 1 | 2     |
      | the reactor "OrderWatcher"   | order "0192a6b0-0000-7000-8000-000000000090" | nothing                         | 0     |

  @catch_up
  @C-0961
  Scenario: A projector over several aggregates catches up only the stream an event arrives on
    Given a projector "OrderBoard" of aggregates "order" and "payment", with no position recorded
    And payment "0192a6b0-0000-7000-8000-000000000091" holds events at sequences 0 and 1
    When the event at sequence 2 of payment "0192a6b0-0000-7000-8000-000000000091" arrives for "OrderBoard"
    Then "OrderBoard" is handed the events at sequences 0 to 2 of payment "0192a6b0-0000-7000-8000-000000000091", in sequence order
    And "OrderBoard" is handed nothing of order "0192a6b0-0000-7000-8000-000000000090"

  @projector_delivery
  @C-0840
  Scenario: A projector over two aggregates is given each stream on its own
    Given a projector "AuditLog" of aggregates "order" and "payment"
    And order "0192a6b0-0000-7000-8000-000000000070" and payment "0192a6b0-0000-7000-8000-000000000071" each record events
    When the coordinator delivers to "AuditLog"
    Then "AuditLog" is handed every event of both, one at a time, each stream's in sequence order

  @catch_up
  @C-1218
  Scenario Outline: Two causes to look at one stream at once hand each event once, in order
    Given <handler> of aggregate "order", fed over <event bus>, has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 1
    When the event at sequence 5 of it arrives for <handler> while <other cause>
    Then <handler> is handed the events at sequences 1 to 5 of it, each exactly once, in sequence order

    Examples:
      | handler                       | event bus          | other cause                                    |
      | the projector "OrderSummary"  | the in-process bus | the operator asks for it to be caught up on it |
      | the policy "OrderToInventory" | the in-process bus | the bus delivers the same event a second time  |
      | the reactor "ShipmentBooker"  | the in-process bus | the bus delivers the same event a second time  |

    @parked
    Examples:
      | handler                       | event bus | other cause                                   |
      | the policy "OrderToInventory" | NATS      | the bus delivers the same event a second time |
      | the policy "OrderToInventory" | RabbitMQ  | the bus delivers the same event a second time |

  @BUS-RUN-001
  Rule: When a handler starts or connects, no stream is searched: only what a stop or a crash cut off, or what waits behind a failed event, is given again, and what else it missed waits for its stream's next event, or for an operator

    A search would load everything at the moment everything restarts. What a
    broker still holds is already on its way, and is delivered: C-1532. What a
    crash cut off was noted with the event itself, for each handler that has to
    hear of it, so nothing has to be searched for it: BUS-RUN-005. A handler that
    is added later has no such notes. If later events wait behind a failed one, a start gives
    that one again first: C-2468.

  @catch_up
  @C-1478
  Scenario Outline: A start hands a handler what a crash cut off, and nothing else
    Given "OrderSummary", fed over <event bus>, is behind on order "0192a6b0-0000-7000-8000-000000000090", all of whose events were recorded before "OrderSummary" was added
    And it failed on order "0192a6b0-0000-7000-8000-0000000000b6" and left a dead letter, with no later event behind it, and its cause has passed
    And a crash cut off its work on order "0192a6b0-0000-7000-8000-0000000000b5"
    When the coordinator starts again
    Then "OrderSummary" is handed what it had not handled of order "0192a6b0-0000-7000-8000-0000000000b5", with no further event of it, and nothing of the other two
    And the start listed no stream

    Examples:
      | event bus          |
      | the in-process bus |

  @catch_up @waiting_mark
  @C-1479
  Scenario Outline: A stream that a handler is behind on waits for its next event or an operator
    Given "OrderSummary", fed over <event bus>, has processed <processed> of order "0192a6b0-0000-7000-8000-000000000090"
    And <missed>
    When the coordinator starts again, and <later>
    Then "OrderSummary" is handed every event of it that it had not handled, each once, in sequence order

    Examples:
      | event bus          | processed | missed                                              | later                                                      |
      | the in-process bus | nothing   | it was added after all of the events were committed | the operator asks for "OrderSummary" to be caught up on it |
      | the in-process bus | nothing   | it was added after all of the events were committed | the event at sequence 5 of it is committed here            |

    @parked
    Examples:
      | event bus          | processed                      | missed                                                                                                                                                               | later                                                      |
      | the in-process bus | the events at sequences 0 to 3 | it is fed by another program, with no broker between, and the coordinator of the orders crashed after the event at sequence 4 was committed and before passing it on | the event at sequence 5 of it is committed here            |
      | the in-process bus | the events at sequences 0 to 3 | it is fed by another program, with no broker between, and the coordinator of the orders crashed after the event at sequence 4 was committed and before passing it on | the operator asks for "OrderSummary" to be caught up on it |
      | the in-process bus | nothing                        | during a release an older copy of the program, which does not have it, recorded all of the events                                                                    | the event at sequence 5 of it is committed here            |

  @catch_up @remote_source
  @parked
  @C-1518
  Scenario Outline: A handler in another process is told nothing, on connecting, of what was committed while it was away
    Given a projector "OrderArchive" of aggregate "order" running <handler runs>, fed over <event bus> by the coordinator that holds "order"
    And "OrderArchive" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3, its events at sequences 3 and 4 committed while the stream was lost
    When the stream is restored
    Then no event of order "0192a6b0-0000-7000-8000-000000000090" is handed to "OrderArchive", and the connection listed no stream
    When <later>
    Then "OrderArchive" is handed the events of order "0192a6b0-0000-7000-8000-000000000090" from sequence 3 on, each once, in sequence order

    Examples:
      | handler runs       | event bus          | later                                                                        |
      | in another process | the in-process bus | order "0192a6b0-0000-7000-8000-000000000090" records the event at sequence 5 |
      | in another process | the in-process bus | an operator asks for "OrderArchive" to be caught up on that order            |

  @catch_up
  @parked
  @C-1532
  Scenario Outline: A handler that comes back is given the events its broker still holds
    Given events reach "OrderSummary" over <event bus>, a broker
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3, its events at sequences 3 and 4 committed while "OrderSummary" was away and held by the broker
    When "OrderSummary" connects again
    Then it is handed the events at sequences 3 and 4 of it, each once, in sequence order, with no later event committed

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |
