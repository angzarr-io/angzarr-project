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
      | what stopped it                                                                  | it comes back                                            | messages                                        |
      | "ShipmentBooker" crashed before "ShipmentBooked" was sent                        | the order's "OrderPlaced" is delivered again             | "ReserveStock" and then "ShipmentBooked"        |
      | "ShipmentBooker" crashed before "ShipmentBooked" was sent                        | the order's "OrderPlaced" is delivered again             | "ShipmentBooked" and then "ReserveStock"        |
      | "ShipmentBooker" crashed before "ShipmentBooked" was sent                        | the order's "OrderPlaced" is delivered again             | "ShipmentBooked" alone, all that it still finds |
      | shipping could not be reached, so the event left a dead letter after a few tries | shipping can be reached, and the dead letter is put back | "ReserveStock" and then "ShipmentBooked"        |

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
