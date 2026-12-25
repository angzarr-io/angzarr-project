Feature: A reactor asks before it acts, and what angzarr keeps for a reactor or a projector
  A reactor is the event handler that may do I/O: it runs an effect
  outside angzarr and sends what it found. Its verdict on an event is
  DELIVER, run the effect, or SKIP, the effect is already done. An entry is
  the one thing angzarr keeps for a reactor or a projector about one
  stream. See docs/design/reactors.md.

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

    @parked
    Examples:
      | verdict                                                                          | what follows                                                                                   |
      | "ShipmentBooker" keeps an entry for each order, and answers DELIVER with one, which only its effect may answer | the trigger is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_VERDICT_INVALID, and alerted |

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

  @parked
  @reactor_delivery
  @C-1463
  Scenario: A dead letter of a reactor is put back on its current entry, its verdict first
    # The outside system has moved on since the dead letter.
    Given "ShipmentBooker" keeps an entry for each order: the carriers it has booked for it
    And "ShipmentBooker" failed on an event of the order, which was dead-lettered
    And "ShipmentBooker" handled the events before it, and none after, its entry naming carrier "Heron"
    When the operator puts back the dead letter
    Then "ShipmentBooker" is asked for its verdict on it with the entry naming carrier "Heron", and answers DELIVER
    And its effect runs, and the entry it returns is its entry for the order
    And its position on the order passes the event
    And the dead letter has left the DLQ

  @HANDLER-ENTRY-001
  Rule: With each event, a projector or a reactor is given what it last kept for that one stream; a read model across several streams, of one aggregate or more, is the projector's own to keep

    angzarr can then keep it anywhere, and find it by one stream's cover.

  @entry
  @C-1410
  Scenario Outline: An entry is handed over with the stream's next event, and replaced by what the handler answers
    Given <handler> keeps an entry for each order, and answered the order's "OrderPlaced" with one naming carrier "Swift"
    And the order recorded "OrderAmended" at sequence 4 and "OrderShipped" at sequence 5
    And <meanwhile>
    When the order's "OrderAmended" is delivered to <handler>, which answers <answer>
    Then it was handed the entry naming carrier "Swift" with that event
    And <outcome>

    Examples:
      | handler                      | meanwhile                                                                                                     | answer                  | outcome                                                   |
      | the projector "OrderSummary" | nothing else happened                                                                                         | an entry naming "Heron" | it is handed the entry naming "Heron" with "OrderShipped" |
      | the projector "OrderSummary" | it had answered "OrderAmended" with an entry naming "Wren", and its coordinator crashed before that was saved | an entry naming "Heron" | it is handed the entry naming "Heron" with "OrderShipped" |

    @parked
    Examples:
      | handler                      | meanwhile                                                                                                     | answer                                    | outcome                                                                                                                                                                                            |
      | the reactor "ShipmentBooker" | nothing else happened                                                                                         | an entry naming "Heron"                   | it is handed the entry naming "Heron" with "OrderShipped"                                                                                                                                          |
      | the reactor "ShipmentBooker" | it had answered "OrderAmended" with an entry naming "Wren", and its coordinator crashed before that was saved | an entry naming "Heron"                   | it is handed the entry naming "Heron" with "OrderShipped"                                                                                                                                          |
      | the reactor "ShipmentBooker" | nothing else happened                                                                                         | "ShipmentBooked" and leaves the entry out | nothing is sent, "OrderAmended" is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_STATE_UNSET and alerted, "OrderShipped" is not handed to it, and its entry for the order still names "Swift" |

  @entry
  @C-1413
  Scenario Outline: An entry is one handler's for one stream, and nothing else's
    Given <handler> keeps an entry for each stream it follows, and that of order "0192a6b0-0000-7000-8000-000000000090" names carrier "Swift"
    And <beside>
    When <event>
    Then <outcome>
    And the entry of <handler> for order "0192a6b0-0000-7000-8000-000000000090" still names carrier "Swift"

    Examples:
      | handler                                                        | beside                                                                                  | event                                   | outcome                       |
      | the projector "OrderBoard" of aggregates "order" and "payment" | payment "0192a6b0-0000-7000-8000-000000000090" recorded "PaymentCaptured" at sequence 0 | that event is delivered to "OrderBoard" | it is handed no entry with it |

    @parked
    Examples:
      | handler                      | beside                                                                            | event                                                                                                | outcome                                                                                      |
      | the reactor "ShipmentBooker" | order "0192a6b0-0000-7000-8000-000000000091" recorded "OrderPlaced" at sequence 0 | that event is delivered to "ShipmentBooker"                                                          | it is handed no entry with it                                                                |
      | the reactor "ShipmentBooker" | the reactor "ReceiptMailer" keeps an entry for that order naming receipt "R-1"    | "OrderAmended" at sequence 4 of that order is delivered to "ReceiptMailer", which answers with "R-2" | "ReceiptMailer" was handed the entry naming receipt "R-1", and its entry now names "R-2"     |
      | the reactor "ShipmentBooker" | the order's aggregate wrote a snapshot of the order at sequence 3                 | the order is next handed a command                                                                   | the order's aggregate is offered its own snapshot at sequence 3                              |
      | the reactor "ShipmentBooker" | the order's aggregate wrote a snapshot of the order at sequence 3                 | the order records "OrderAmended" at sequence 4, and its aggregate a snapshot there                   | the order's aggregate is offered that snapshot, at sequence 4, with the order's next command |

  @parked
  @reactor_delivery @entry
  @C-1441
  Scenario Outline: A SKIP leaves the entry as it is, or replaces it with the one it carries
    # A verdict that runs nothing may still find a change made outside that
    # the reactor must remember.
    Given "ShipmentBooker" keeps an entry for each order, and that of the order names carrier "Swift"
    And the order recorded "OrderAmended" at sequence 4
    When "ShipmentBooker" answers SKIP for the order's "OrderAmended", <with>
    Then no carrier booking is made
    And the trigger is handled: "ShipmentBooker" is past sequence 4 of the order
    And its entry for the order names carrier <carrier>

    Examples:
      | with                                                                          | carrier |
      | with no entry                                                                 | "Swift" |
      | with an entry naming "Heron", the carrier the booking has since been moved to | "Heron" |

  @parked
  @reactor_delivery @entry
  @C-1462
  Scenario: An answer made on an entry replaced meanwhile is not stored over it
    Given "ShipmentBooker" keeps an entry for each order: the carriers it has booked for it
    And "ShipmentBooker" was handed the order's "OrderAmended" with its entry for the order naming carrier "Swift"
    And that entry was replaced by one naming carrier "Heron" before it answered
    When "ShipmentBooker" answers with an entry of its own
    Then nothing of that answer is stored or sent
    And "ShipmentBooker" is asked for its verdict on it again, with the entry naming carrier "Heron"

  @HANDLER-ENTRY-002
  Rule: What a reactor keeps is always saved; the platform chooses whether what a projector keeps is saved, or is in memory and may be lost at any time, and is then made again from its stream

    A reactor's entry says what it has done outside, and nothing could make
    it again. Not built yet: until it is, a reactor that declares an entry
    is refused. The choice for a projector changes no logic: an entry in memory
    is lost at a restart, and may be dropped to make room. A handler's
    position in a stream is always saved.

  @entry
  @C-1411
  Scenario Outline: A saved entry is there after a restart
    Given <kept>
    And <handler> handled the order to sequence 3, its entry naming carrier "Swift", and has since restarted
    When the order records "OrderAmended" at sequence 4
    Then <handler> is handed that event alone, with the entry naming carrier "Swift"

    Examples:
      | handler                      | kept                                                 |
      | the projector "OrderSummary" | the platform has the entries of "OrderSummary" saved |

    @parked
    Examples:
      | handler                      | kept                                                        |
      | the reactor "ShipmentBooker" | the platform has chosen nothing for entries                 |
      | the reactor "ShipmentBooker" | the platform keeps the entries of projectors in memory only |

  @entry
  @C-1700
  Scenario Outline: A projector's entry kept in memory and lost is made again from its stream
    Given the platform keeps the entries of the projector "OrderSummary" in memory only
    And "OrderSummary" handled the order to sequence 3
    And <lost>
    When the order records "OrderAmended" at sequence 4
    Then "OrderSummary" is handed the events at sequences 0 to 3 again, the first with no entry and each other with the entry it answered to the one before, and then "OrderAmended" with the entry it answered last
    And its position on the order stays past sequence 3 until it passes sequence 4

    Examples:
      | lost                                     |
      | its process has since restarted          |
      | the entry was since dropped to make room |

  @entry
  @C-2263
  Scenario: An entry is made again from the first event since the handler's start time
    Given the platform keeps the entries of the projector "OrderSummary" in memory only, with a start time after the event at sequence 1 of the order was recorded
    And "OrderSummary" handled the order's events at sequences 2 and 3, and its process has since restarted
    When the order records "OrderAmended" at sequence 4
    Then "OrderSummary" is handed the events at sequences 2 and 3 again, the first with no entry, and then "OrderAmended"
    And it is handed neither of the events at sequences 0 and 1

  @entry
  @C-1711
  Scenario: A failure while an entry is made again fails what needed the entry, and the next need begins again
    Given the platform keeps the entries of the projector "OrderSummary" in memory only
    And "OrderSummary" handled the order to sequence 3, its process has since restarted, and it now fails INTERNAL on the event at sequence 2
    When a reader looks up the order with "OrderSummary"
    Then the reader is answered that it cannot be loaded, an alert is raised, and nothing is dead-lettered
    When the order records "OrderAmended" at sequence 4
    Then one dead letter holds "OrderAmended", its cause naming the event at sequence 2, and an alert is raised
    And "OrderSummary" is not handed "OrderAmended", and its position on the order stays past sequence 3
    When its business code is fixed, and the order records "OrderShipped" at sequence 5
    Then "OrderSummary" is handed the events at sequences 0 to 3 again, and then "OrderAmended" and "OrderShipped"
    And the dead letter has left the DLQ

  @entry
  @C-1439
  Scenario Outline: An entry that a newer release finds is read, or is a failure, or is made again, and never read as nothing kept
    Given <handler> handled the order to sequence 3, its entry kept durably and naming carrier "Swift"
    And that entry <condition>
    When the order records "OrderAmended" at sequence 4
    Then <outcome>

    Examples:
      | handler                      | condition                                                                   | outcome                                                                                                                                              |
      | the projector "OrderSummary" | is of an older type, which the upcaster of "OrderSummary" brings up to date | "OrderSummary" is handed "OrderAmended" with the entry in its present form, naming carrier "Swift", and none of the events at sequences 0 to 3 again |
      | the projector "OrderSummary" | is of a type "OrderSummary" no longer declares, with no upcaster            | "OrderSummary" is handed the events at sequences 0 to 3 again, the first with no entry, and then "OrderAmended", and nothing is dead-lettered        |

    @parked
    Examples:
      | handler                      | condition                                                                     | outcome                                                                                                                                                                                                                               |
      | the reactor "ShipmentBooker" | was written under rules version "1.4.0", and the reactor now reports "2.0.0"  | "ShipmentBooker" is handed "OrderAmended" with the entry naming carrier "Swift"                                                                                                                                                       |
      | the reactor "ShipmentBooker" | is of an older type, which the upcaster of "ShipmentBooker" brings up to date | "ShipmentBooker" is handed "OrderAmended" with the entry in its present form, naming carrier "Swift"                                                                                                                                  |
      | the reactor "ShipmentBooker" | is of a type "ShipmentBooker" no longer declares, with no upcaster            | no carrier booking is made and nothing is sent, "OrderAmended" is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_STATE_UNREADABLE and alerted, "ShipmentBooker" does not pass sequence 4 of the order, and the entry is as it was |
      | the reactor "ShipmentBooker" | does not decode                                                               | no carrier booking is made and nothing is sent, "OrderAmended" is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_STATE_UNREADABLE and alerted, "ShipmentBooker" does not pass sequence 4 of the order, and the entry is as it was |
