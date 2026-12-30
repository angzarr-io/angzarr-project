Feature: A reactor asks before it acts
  A reactor is the event handler that may do I/O: it runs an effect
  outside angzarr and sends what it found. Its verdict on an event is
  DELIVER, run the effect, or SKIP, the effect is already done. See
  docs/design/reactors.md.

  Background:
    Given a reactor "ShipmentBooker" that books a carrier for each "OrderPlaced" of aggregate "order" and records "ShipmentBooked" on aggregate "shipping"
    And "ShipmentBooker" is not declared idempotent
    And order "0192a6b0-0000-7000-8000-000000000090" recorded "OrderPlaced" at sequence 3

  @HANDLER-ACT-001
  Rule: Before it acts, a reactor's own logic is asked whether the outside effect already happened, and without an answer it does not act; only one declared idempotent is not asked, and may do it twice

    angzarr cannot see the outside world, so after a crash only the reactor
    can find out. There is no answer "I cannot tell": its author chooses "not
    yet", where twice does less harm, or "already done", where never does.

  @reactor_delivery
  @C-1289
  Scenario: A DELIVER verdict runs the effect and records what it found
    Given "ShipmentBooker" holds no booking for that order
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" was asked for its verdict on it, with the trigger's key, and answered DELIVER
    And one carrier booking is made
    And shipping records "ShipmentBooked" once, under the reaction id of the trigger, "ShipmentBooker", that stream, its type and rank 0

  @reactor_delivery
  @C-1290
  Scenario Outline: An effect already done is not done again, and its messages are recorded once
    Given a carrier booking for the trigger's key exists outside, naming carrier <carrier>
    And <before>
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" answers SKIP, carrying "ShipmentBooked" naming carrier <carrier>
    And no carrier booking is made
    And shipping holds "ShipmentBooked" for the order once, naming carrier <recorded>
    And the trigger is handled: "ShipmentBooker" is past sequence 3 of the order

    Examples:
      | carrier | before                                                                                                                            | recorded |
      | "Swift" | "ShipmentBooker" crashed after making it, and shipping recorded nothing                                                           | "Swift"  |
      | "Swift" | "ShipmentBooker" made it and shipping recorded "ShipmentBooked", and it crashed before its position moved                         | "Swift"  |
      | "Heron" | "ShipmentBooker" made it with "Swift", which shipping recorded, and crashed before its position moved; it was moved outside since | "Swift"  |

  @reactor_delivery
  @C-1709
  Scenario Outline: What an effect still owes is brought by the answer that it is done, and what had arrived is not repeated
    Given "ShipmentBooker" booked a carrier for the order's "OrderPlaced", and answered "ReserveStock" for "inventory" "inv-7" and then "ShipmentBooked"
    And "inventory" "inv-7" handled "ReserveStock", and <what stopped it>
    When <it comes back>, and "ShipmentBooker" answers SKIP, carrying <messages>
    Then "ShipmentBooker" was asked for its verdict before anything was sent again, and no carrier booking is made
    And "inventory" "inv-7" holds what it recorded for "ReserveStock" once, and shipping holds "ShipmentBooked" once
    And the trigger is handled: "ShipmentBooker" is past sequence 3 of the order

    Examples:
      | what stopped it                                                         | it comes back                                | messages                                        |
      | "ShipmentBooker" crashed before "ShipmentBooked" was sent               | the order's "OrderPlaced" is delivered again | "ReserveStock" and then "ShipmentBooked"        |
      | "ShipmentBooker" crashed before "ShipmentBooked" was sent               | the order's "OrderPlaced" is delivered again | "ShipmentBooked" and then "ReserveStock"        |
      | "ShipmentBooker" crashed before "ShipmentBooked" was sent               | the order's "OrderPlaced" is delivered again | "ShipmentBooked" alone, all that it still finds |
      | shipping could not be reached for "ShipmentBooked", so the event waited | shipping can be reached                      | "ReserveStock" and then "ShipmentBooked"        |

  @reactor_delivery
  @C-1291
  Scenario Outline: Without a usable verdict the effect is not run
    Given <verdict>
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then no carrier booking is made, and nothing is sent
    And the position of "ShipmentBooker" on the order does not pass sequence 3
    And <what follows>

    Examples:
      | verdict                                                                               | what follows                                                                                                                                              |
      | every verdict of "ShipmentBooker" fails INTERNAL                                      | the trigger is dead-lettered and alerted                                                                                                                  |
      | "ShipmentBooker" answers its verdict unset                                            | the trigger is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_VERDICT_INVALID, and alerted                                                            |
      | "ShipmentBooker" answers DELIVER with a message, which only its effect may answer     | the trigger is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_VERDICT_INVALID, and alerted                                                            |
      | the carrier cannot be reached, so every verdict of "ShipmentBooker" fails UNAVAILABLE | the trigger is dead-lettered after a few tries, and alerted, and once the carrier can be reached and the dead letter is put back the booking is made once |

  @reactor_delivery
  @C-2262
  Scenario Outline: A reactor is asked before it acts on a refusal too
    Given "ShipmentBooker" booked a carrier for the order's "OrderPlaced" and answered "ReserveStock", and answers a refusal by cancelling the booking
    And "inventory" refuses "ReserveStock" with StockShort, and <before>
    When the refusal is to be handed to "ShipmentBooker"
    Then it is first asked for its verdict on that refusal, and answers <verdict>
    And <effect>

    Examples:
      | before                                                                | verdict | effect                                                               |
      | the booking still stands                                              | DELIVER | "ShipmentBooker" is handed the refusal, and cancels the booking once |
      | "ShipmentBooker" cancelled the booking and crashed before it answered | SKIP    | it is not handed the refusal, and cancels nothing                    |

  @reactor_delivery
  @C-1294
  Scenario: A reactor declared idempotent is never asked for a verdict, and its effect runs on every delivery
    Given a reactor "ReceiptMailer" declared idempotent, that sends a receipt for each "OrderPlaced" with the trigger's key and records "ReceiptSent" on aggregate "order"
    And "ReceiptMailer" sent the receipt for the order's "OrderPlaced" and its position did not move past sequence 3
    When the order's "OrderPlaced" is delivered to "ReceiptMailer" again
    Then "ReceiptMailer" is never asked for a verdict
    And its effect runs again, with the same key as the first delivery
    And the order answers "ReceiptSent" DUPLICATE and holds it once

  @HANDLER-ACT-002
  Rule: Of several copies of a reactor, one at a time is asked about an event and acts on it; the others are given the event again later, and one of them takes over once the first has answered that it failed, or can no longer be at work; copies of one declared idempotent may act side by side

    Two copies that asked at the same moment would both hear that
    nothing was done yet, and both would act. The one that takes over asks first, as
    always: HANDLER-ACT-001. An act that gave no answer may still be going on, so
    neither another copy nor the same one tries again until that can no longer
    be: only an answer that it failed frees the event at once. The cost: after
    that, and after a copy's death, the event waits for a while. A copy that was held up for longer than that, and then goes on, may
    act a second time, so the outside is given the same key with every try. A
    reactor that no broker feeds, in a program that is alone on its store, has one copy,
    and waits for none. On a database server other copies may come to its event at a look
    (BUS-RUN-005), so there it is as behind a broker, for a single copy too: C-2598.
    What is saved of two copies' work: BUS-ORDER-004.

  @reactor_delivery
  @parked
  @C-2420
  Scenario Outline: Two copies that come to one event at the same moment make one booking
    Given two copies of "ShipmentBooker", competing for its events over <event bus>
    When both come to the order's "OrderPlaced" at the same moment
    Then one of them is asked for its verdict and makes the booking, and the other is asked nothing
    And one carrier booking is made, and shipping holds "ShipmentBooked" for the order once

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @reactor_delivery
  @parked
  @C-2421
  Scenario Outline: A copy that finds another at work on an event leaves the event to it, and that is no failure
    Given two copies of "ShipmentBooker", competing for its events over <event bus>
    And the first copy is at work on the order's "OrderPlaced"
    When the second copy is given <event>
    Then the second copy is asked nothing and books nothing, and the broker is asked to bring that event again later
    And no try is counted, no dead letter is written, and no alert is raised
    And once the first copy is done, every event of the order that the broker brings again is handled or told done, with no later event needed

    Examples:
      | event bus | event                                                          |
      | NATS      | the same event                                                 |
      | NATS      | the order's next event, before which it finds this one missing |
      | RabbitMQ  | the same event                                                 |
      | RabbitMQ  | the order's next event, before which it finds this one missing |

  @reactor_delivery
  @parked
  @C-2422
  Scenario Outline: After an answer that the act failed, another copy need not wait to take the event up
    Given two copies of "ShipmentBooker", competing for its events over <event bus>
    And the first copy's logic answered the order's "OrderPlaced" with a failure, <failure>
    When the second copy is given the event
    Then it is asked for its verdict at once, and acts only if that says so

    Examples:
      | event bus | failure                                    |
      | NATS      | for a cause that can pass                  |
      | NATS      | for good, and the event left a dead letter |
      | RabbitMQ  | for a cause that can pass                  |
      | RabbitMQ  | for good, and the event left a dead letter |

  @reactor_delivery
  @parked
  @C-2437
  Scenario Outline: An act that gave no answer is not tried again, by any copy, while it may still be going on
    Given two copies of "ShipmentBooker", competing for its events over <event bus>, set to three tries
    And the first copy began the booking for the order's "OrderPlaced", and its call <ended>
    When <which copy> is given the event while that booking may still be going on
    Then that copy is asked nothing and books nothing, and only the one try that got no answer is counted
    When the booking can no longer be going on, and the broker brings the event again
    Then "ShipmentBooker" is asked for its verdict, and acts only if that says so

    Examples:
      | event bus | ended                     | which copy     |
      | NATS      | broke off                 | the first copy |
      | NATS      | broke off                 | the other copy |
      | NATS      | was given up at its limit | the first copy |
      | NATS      | was given up at its limit | the other copy |
      | RabbitMQ  | broke off                 | the first copy |
      | RabbitMQ  | broke off                 | the other copy |
      | RabbitMQ  | was given up at its limit | the first copy |
      | RabbitMQ  | was given up at its limit | the other copy |

  @reactor_delivery
  @C-2438
  Scenario Outline: A dead letter of an act that gave no answer is tried once the act can no longer be going on
    Given "ShipmentBooker", fed over <event bus>, a broker, got no answer from its last try to book for the order's "OrderPlaced", and the event left a dead letter at once
    When <something new> while that booking may still be going on
    Then "ShipmentBooker" is asked nothing, no try is counted, and the dead letter stays as it was
    When the booking can no longer be going on
    Then "ShipmentBooker" is asked for its verdict on "OrderPlaced", with nothing more for the operator to do
    And once the event is handled, its dead letter is gone

    Examples:
      | event bus | something new                         |
      | NATS      | an operator puts the dead letter back |
      | NATS      | the order records its next event      |
      | RabbitMQ  | an operator puts the dead letter back |
      | RabbitMQ  | the order records its next event      |

  @reactor_delivery
  @parked
  @C-2423
  Scenario Outline: A copy that takes over from one that died asks whether the booking was made
    Given two copies of "ShipmentBooker", competing for its events over <event bus>
    And the first copy's process ended while it was at work on the order's "OrderPlaced", <when>
    When the broker brings the event to the second copy, as often as it takes until the first can no longer be at work
    Then the second copy is asked for its verdict, and answers <verdict>
    And one carrier booking was made in all, and shipping holds "ShipmentBooked" for the order once
    And no later event of the order was needed, and nobody had to tell the second copy that the first was gone

    Examples:
      | event bus | when                       | verdict |
      | NATS      | before it made the booking | DELIVER |
      | NATS      | after it made the booking  | SKIP    |
      | RabbitMQ  | before it made the booking | DELIVER |
      | RabbitMQ  | after it made the booking  | SKIP    |

  @reactor_delivery
  @parked
  @C-2424
  Scenario Outline: Of two copies that would take over from one that died, one does
    Given three copies of "ShipmentBooker", competing for its events over <event bus>
    And the first copy's process ended while it was at work on the order's "OrderPlaced", before it made the booking, and it can no longer be at work
    When the other two come to the event at the same moment
    Then one of them is asked for its verdict and makes the booking, and the other is asked nothing

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @reactor_delivery
  @parked
  @C-2425
  Scenario Outline: Copies of a reactor declared idempotent do not wait for each other
    Given two copies of a reactor "ReceiptMailer" declared idempotent, competing for its events over <event bus>, that sends a receipt for each "OrderPlaced"
    And the first copy is at work on the order's "OrderPlaced"
    When the second copy is given the same event
    Then it sends the receipt without waiting, with the same key as the first copy

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @reactor_delivery
  @C-2598
  Scenario Outline: Of two copies that no broker feeds, one makes the booking that a third left
    Given two copies of an application over one store, a database server, with "ShipmentBooker" beside its aggregate
    And a third had recorded the order's "OrderPlaced", and was gone for good before it did anything more
    When both come to the event, and the first to ask <first>
    Then the shipment is booked once
    And the second is asked for its verdict only <when>, if at all

    Examples:
      | first                             | when                                       |
      | books it                          | after the first is done                    |
      | dies before it has booked it      | once the first can no longer be at work    |

  @reactor_delivery
  @parked
  @C-2426
  Scenario Outline: A reactor in a single program is given an event again after a crash without waiting
    Given "ShipmentBooker" runs in one program with its aggregate, its events carried by <event bus>
    And the program crashed while "ShipmentBooker" was at work on the order's "OrderPlaced"
    When the program has started again
    Then "ShipmentBooker" is asked for its verdict on "OrderPlaced" at once

    Examples:
      | event bus          |
      | the in-process bus |

  @reactor_delivery
  @parked
  @C-2427
  Scenario Outline: A copy that is still at work keeps its event, however long that takes
    Given two copies of "ShipmentBooker", competing for its events over <event bus>
    And the first copy is at work on the order's "OrderPlaced", and <what takes long> takes longer than its verdict and its booking together may
    When the second copy is given the event meanwhile
    Then the second copy is asked nothing and books nothing

    Examples:
      | event bus | what takes long                                                              |
      | NATS      | shipping, asked to record "ShipmentBooked",                                  |
      | NATS      | the cancelling of the booking, after "inventory" refused its "ReserveStock", |
      | NATS      | the booking itself, for which its platform set no limit,                     |
      | RabbitMQ  | shipping, asked to record "ShipmentBooked",                                  |
      | RabbitMQ  | the cancelling of the booking, after "inventory" refused its "ReserveStock", |
      | RabbitMQ  | the booking itself, for which its platform set no limit,                     |

  @reactor_delivery
  @parked
  @C-2428
  Scenario Outline: A stream that is deleted while one copy is at work is not held up for the others
    Given two copies of "ShipmentBooker", competing for its events over <event bus>
    And the order is deleted while the first copy is at work on its "OrderPlaced"
    When the first copy has ended its work, and the second copy is given the delete
    Then the second copy is asked for its verdict on the delete at once

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @reactor_delivery
  @parked
  @C-2429
  Scenario Outline: An operator who has a stream caught up is told that another copy is at work on it
    Given two copies of "ShipmentBooker", competing for its events over <event bus>
    And the first copy is at work on the order's "OrderPlaced"
    When an operator asks the second copy to catch up on the order
    Then the second copy is asked for no verdict, and the operator is told that another copy is at work on the order, and that asking again is safe

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |
