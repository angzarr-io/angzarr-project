Feature: A reactor - an effect outside angzarr, a verdict before each
  A reactor is the event handler that may do I/O (decision 14.173): woken
  by angzarr events, delivered at least once, it runs an effect outside
  angzarr and feeds back only commands and facts, each keyed by its
  reaction id, so a resend is a duplicate. One that declares a kept state
  is handed it with every call and returns it with each answer, one per
  source stream, stored with its position (decision 14.181). Before every effect a verdict
  is taken on the trigger, DELIVER or SKIP: a reactor not declared
  idempotent answers ReactorService.Verdict; for one declared idempotent
  the coordinator answers DELIVER itself, never calling it. Nothing is
  written before the effect. See docs/design/reactors.md.

  Background:
    Given a reactor "ShipmentBooker" that books a carrier for each "OrderPlaced" of aggregate "order" and records "ShipmentBooked" on aggregate "shipping"
    And "ShipmentBooker" is not declared idempotent
    And order "0192a6b0-0000-7000-8000-000000000090" recorded "OrderPlaced" at sequence 3

  @reactor_delivery
  @C-1289
  Scenario: A DELIVER verdict runs the effect and records what it found
    # Decision 14.173: the verdict is asked before every effect, with the
    # trigger and its stable key, and DELIVER runs it.
    Given "ShipmentBooker" holds no booking for that order
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" was asked for its verdict on it, with the trigger's key, and answered DELIVER
    And one carrier booking is made
    And shipping records "ShipmentBooked" once, under the reaction id of the trigger, "ShipmentBooker" and index 0

  @reactor_delivery
  @C-1290
  Scenario: A SKIP verdict does not run the effect, and the trigger is handled
    # Decision 14.173: SKIP says the effect is already applied; the
    # outputs it carries are sent under their usual keys.
    Given a carrier booking for the trigger's key already exists outside
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" answers SKIP, carrying "ShipmentBooked"
    And no carrier booking is made
    And shipping holds "ShipmentBooked" for the order once
    And the trigger is handled: "ShipmentBooker" is past sequence 3 of the order

  @reactor_delivery
  @C-1291
  Scenario Outline: A verdict that fails is a failure, under the reactor's failure setting
    # Decision 14.173: nothing is guessed; a verdict the reactor cannot
    # give is its failure, handled as any handler's.
    Given every verdict of "ShipmentBooker" fails INTERNAL
    And "ShipmentBooker"'s failure setting is <setting>
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then no carrier booking is made
    And the trigger is dead-lettered and alerted
    And <outcome>

    Examples:
      | setting | outcome                                                             |
      | PARK    | the order's stream is parked for "ShipmentBooker" at sequence 3     |
      | HALT    | "ShipmentBooker" is halted, the order's stream parked at sequence 3 |

  @reactor_delivery
  @C-1507
  Scenario: A verdict that cannot be asked for now waits, and no effect is run on a guess
    # Decision 14.195: an outside system that is away may come back.
    Given the carrier cannot be reached, so every verdict of "ShipmentBooker" fails UNAVAILABLE
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then no carrier booking is made and nothing is dead-lettered
    And "ShipmentBooker" reports degraded, holding the order's stream, and an alert is raised once
    And once the carrier can be reached, "ShipmentBooker" is asked its verdict again and the trigger is handled

  @reactor_delivery
  @C-1292
  Scenario: A verdict that is neither DELIVER nor SKIP is the reactor's bug
    # Decision 14.173: the verdict has two values; anything else is never
    # read as either.
    Given "ShipmentBooker" answers its verdict unset
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then no carrier booking is made
    And the trigger is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_VERDICT_INVALID
    And the order's stream is parked for "ShipmentBooker" at sequence 3

  @reactor_delivery
  @C-1293
  Scenario: A trigger handed again after its effect records its outputs once
    # Decision 14.173: no "started" mark is written; the redelivery is
    # verdicted again, and its outputs keep their reaction ids.
    Given "ShipmentBooker" booked a carrier for the order's "OrderPlaced" and shipping recorded "ShipmentBooked"
    And "ShipmentBooker"'s position did not move past sequence 3
    When the order's "OrderPlaced" is delivered to "ShipmentBooker" again
    Then "ShipmentBooker" answers SKIP, carrying "ShipmentBooked"
    And shipping answers "ShipmentBooked" DUPLICATE and holds it once
    And one carrier booking exists

  @reactor_delivery
  @C-1294
  Scenario: A reactor declared idempotent is never asked for a verdict, and its effect runs on every delivery
    # Decision 14.173: its declaration selects the coordinator's own
    # DELIVER in Verdict's place; the effect tolerates running again, and
    # its outputs' reaction ids make the resend a duplicate.
    Given a reactor "ReceiptMailer" declared idempotent, that sends a receipt for each "OrderPlaced" with the trigger's key and records "ReceiptSent" on aggregate "order"
    And "ReceiptMailer" sent the receipt for the order's "OrderPlaced" and its position did not move past sequence 3
    When the order's "OrderPlaced" is delivered to "ReceiptMailer" again
    Then "ReceiptMailer" is never asked for a verdict
    And its effect runs again, with the same key as the first delivery
    And the order answers "ReceiptSent" DUPLICATE and holds it once

  @reactor_delivery
  @C-1295
  Scenario: Rebuilding a reactor's private state runs no effect
    # Decision 14.173: a reactor's state is its own and rebuildable; only
    # a new or redelivered trigger does work.
    Given "ShipmentBooker" handled the order's events to sequence 3, booking one carrier
    When "ShipmentBooker" restarts and rebuilds its private state
    Then no carrier booking is made
    And "ShipmentBooker" is handed nothing of the order below sequence 4

  @reactor_delivery
  @C-1296
  Scenario: A reactor's output its sends do not list is refused, nothing sent
    # Decision 14.173: a reactor's answers are checked as a policy's,
    # whichever answered them, React or a SKIP verdict.
    Given "ShipmentBooker" answers SKIP carrying "InvoiceIssued", which its sends do not list
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then nothing is sent
    And the trigger is dead-lettered with INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT

  @reactor_delivery
  @C-1311
  Scenario: A SKIP carrying outputs that differ from those first fed back leaves what was recorded standing
    # Decision 14.173 Q6: the verdict reports what the outside system
    # says now, which may have changed since the effect; sent under
    # their usual reaction ids, what was already recorded dedupes.
    Given "ShipmentBooker" booked a carrier for the order's "OrderPlaced" and shipping recorded "ShipmentBooked" naming that carrier
    And "ShipmentBooker"'s position did not move past sequence 3
    And the booking has since been moved to another carrier outside
    When the order's "OrderPlaced" is delivered to "ShipmentBooker" again
    Then "ShipmentBooker" answers SKIP, carrying "ShipmentBooked" naming the other carrier
    And shipping answers it DUPLICATE
    And shipping holds "ShipmentBooked" once, naming the carrier first booked
    And no carrier booking is made

  @reactor_delivery
  @C-1436
  Scenario Outline: A reactor reports back to the stream that triggered it
    # Decision 14.184: the stream that asked is the usual one to report
    # to. A policy's output to its trigger's stream is still a bug
    # (C-0784).
    Given "ShipmentBooker" may also send the <arm> <output> to aggregate "order"
    When the order's "OrderPlaced" is delivered to "ShipmentBooker", which <answer> <output> for that same order
    Then the order handles <output> once, what it decides recorded after sequence 3
    And the trigger is handled: "ShipmentBooker" is past sequence 3 of the order
    And nothing is dead-lettered

    Examples:
      | arm     | output        | answer                      |
      | fact    | RecordBooking | runs its effect and answers |
      | command | ConfirmOrder  | runs its effect and answers |
      | fact    | RecordBooking | answers SKIP, carrying      |

  # ---------------------------------------------------------------
  # A reactor's kept state (decision 14.181): declared, handed with
  # every call and returned with each answer, one per source stream,
  # written with its position.
  # ---------------------------------------------------------------

  @reactor_delivery
  @C-1410
  Scenario: A reactor's kept state is handed to it with each delivery and replaced by what it returns
    # Decision 14.181: state in, state out; there is no fold, so the
    # state a delivery is handed is what the last answer on the stream
    # returned.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And the order recorded "OrderAmended" at sequence 4
    When the order's "OrderAmended" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" is handed the state naming carrier "Swift" with the trigger, its verdict included
    And the state it returns is the state handed with its next delivery of the order

  @reactor_delivery
  @C-1411
  Scenario: A reactor's kept state survives its restart
    # Decision 14.181: the state is stored by the coordinator, not held
    # by the reactor, so a restart loses nothing of it.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And "ShipmentBooker" has since restarted
    And the order recorded "OrderAmended" at sequence 4
    When the order's "OrderAmended" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" is handed the state naming carrier "Swift" with the trigger

  @reactor_delivery
  @C-1412
  Scenario: After a crash between an effect and its record, the trigger is handed again with the state last stored
    # Decision 14.181: the state is written with the position and the
    # outputs, all or none, so nothing of the unrecorded answer is handed
    # back as if it had been.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And the order recorded "OrderAmended" at sequence 4
    And "ShipmentBooker" ran its effect for the order's "OrderAmended", and stopped before its answer was recorded
    When the order's "OrderAmended" is delivered to "ShipmentBooker" again
    Then "ShipmentBooker" is asked for its verdict with the state naming carrier "Swift" alone
    And once its answer is recorded, its state and its position on the order both stand past sequence 4

  @reactor_delivery
  @C-1413
  Scenario: One stream's kept state is never handed for another stream's trigger
    # Decision 14.181: one state per source stream, keyed by the reactor
    # and the stream, as its position is.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And order "0192a6b0-0000-7000-8000-000000000091" recorded "OrderPlaced" at sequence 0
    When order "0192a6b0-0000-7000-8000-000000000091"'s "OrderPlaced" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" is handed no state with it
    And its state for order "0192a6b0-0000-7000-8000-000000000090" still names carrier "Swift"

  @reactor_delivery
  @C-1414
  Scenario: A reactor's kept state on a stream it shares with the aggregate leaves the aggregate's own snapshot as it is
    # Decision 14.181: the reactor's state for a stream is its own, kept
    # apart from the aggregate's snapshot of that stream.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And the order's aggregate wrote a snapshot of the order at sequence 3
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    When the order is next handed a command
    Then the order's aggregate is offered its own snapshot at sequence 3
    And "ShipmentBooker"'s state for the order still names carrier "Swift"

  @reactor_delivery
  @C-1415
  Scenario: A purged source stream takes the reactor's kept state for it
    # Decision 14.181 with 14.174: a purge erases what every reactor kept
    # of the stream with every handler's position on it, so nothing a
    # reactor kept of an erased stream outlives it.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And "ShipmentBooker" holds a kept state for another order
    When the order is purged
    Then no kept state of "ShipmentBooker" for the order remains
    And its kept state for the other order is as it was

  @reactor_delivery
  @C-1433
  Scenario: A later snapshot of the aggregate leaves a reactor's kept state for its stream as it is
    # Decision 14.181: C-1414 the other way round. The aggregate's newest
    # snapshot replaces its own older one, never what a reactor kept.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And the order recorded "OrderAmended" at sequence 4, its aggregate's snapshot taken there
    When the order's "OrderAmended" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" is handed the state naming carrier "Swift" with the trigger

  @reactor_delivery
  @C-1434
  Scenario: Two reactors on one stream each keep a state of their own
    # Decision 14.181: one state per reactor and source stream, so one
    # reactor's answer never replaces, or is handed as, another's state.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And a reactor "ReceiptMailer" on aggregate "order" declares a kept state: the receipts it has mailed for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And "ReceiptMailer" handled the order's "OrderPlaced", returning a state naming receipt "R-1"
    And the order recorded "OrderAmended" at sequence 4
    When the order's "OrderAmended" is delivered to "ShipmentBooker" and to "ReceiptMailer"
    Then "ShipmentBooker" is handed the state naming carrier "Swift" with the trigger
    And "ReceiptMailer" is handed the state naming receipt "R-1" with it

  @reactor_delivery
  @C-1438
  Scenario: A state an older release kept is handed to the reactor all the same
    # Decision 14.181: nothing can rebuild a reactor's state, so a newer
    # rules version never discards it, as it does an aggregate's snapshot.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And "ShipmentBooker" has since moved from rules version "1.4.0" to "2.0.0"
    And the order recorded "OrderAmended" at sequence 4
    When the order's "OrderAmended" is delivered to "ShipmentBooker"
    Then "ShipmentBooker" is handed the state naming carrier "Swift" with the trigger

  @reactor_delivery
  @C-1439
  Scenario Outline: A kept state the reactor cannot read is its failure, never no state
    # Decision 14.181: handed as no state, the reactor would act as if it
    # had done nothing for the order.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And "ShipmentBooker"'s failure setting is PARK
    And the state kept for the order <fault>
    And the order recorded "OrderAmended" at sequence 4
    When the order's "OrderAmended" is delivered to "ShipmentBooker"
    Then no carrier booking is made and nothing is sent
    And the trigger is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_STATE_UNREADABLE and alerted
    And the order's stream is parked for "ShipmentBooker" at sequence 4
    And the state kept for the order is as it was

    Examples:
      | fault                                                              |
      | is of a type "ShipmentBooker" no longer declares, with no upcaster |
      | does not decode                                                    |

  @reactor_delivery
  @C-1440
  Scenario: An answer that leaves out the declared state is refused whole
    # Decision 14.181: leaving the state out is no way to keep or to clear
    # it; clearing is returning an empty state.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And "ShipmentBooker"'s failure setting is PARK
    And the order recorded "OrderAmended" at sequence 4
    When "ShipmentBooker" answers the order's "OrderAmended" with "ShipmentBooked" and no state
    Then nothing is sent
    And the trigger is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_STATE_UNSET and alerted
    And the order's stream is parked for "ShipmentBooker" at sequence 4
    And its state for the order still names carrier "Swift"

  @reactor_delivery
  @C-1441
  Scenario: A SKIP that returns no state leaves the kept one as it is
    # Decision 14.190: a SKIP's state is optional; leaving it out is no bug,
    # as it is for an effect's answer (C-1440).
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And the order recorded "OrderAmended" at sequence 4
    When "ShipmentBooker" answers SKIP for the order's "OrderAmended", with no state

    Then the trigger is handled: "ShipmentBooker" is past sequence 4 of the order
    And its state for the order still names carrier "Swift"

  @reactor_delivery
  @C-1460
  Scenario: A SKIP that returns a state replaces the kept one, no effect run
    # Decision 14.190: reactors deal with nondeterministic external
    # systems, so a verdict that runs nothing may still find a change made
    # outside that the reactor must remember.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" handled the order's "OrderPlaced", returning a state naming carrier "Swift"
    And the booking has since been moved outside to carrier "Heron"
    And the order recorded "OrderAmended" at sequence 4
    When "ShipmentBooker" answers SKIP for the order's "OrderAmended", with a state naming carrier "Heron"
    Then no carrier booking is made
    And the trigger is handled: "ShipmentBooker" is past sequence 4 of the order
    And its state for the order names carrier "Heron"

  @reactor_delivery
  @C-1461
  Scenario: A verdict that returns a state and skips nothing is the reactor's bug
    # Decision 14.190: the effect returns the state it leaves; two answers
    # for one trigger would leave no saying which stands.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    When "ShipmentBooker" answers DELIVER for the order's "OrderPlaced", with a state
    Then no carrier booking is made
    And the trigger is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_VERDICT_INVALID
    And no state is kept for the order

  @reactor_delivery
  @C-1462
  Scenario Outline: An answer made on a state replaced meanwhile is not stored over it
    # Decision 14.190: a refusal's answer and a replay's move no position,
    # so only the state itself can tell that another answer landed first.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" was handed <input> with its state for the order naming carrier "Swift"
    And that state was replaced by one naming carrier "Heron" before it answered
    When "ShipmentBooker" answers with a state of its own
    Then nothing of that answer is stored or sent
    And "ShipmentBooker" is asked for its verdict on it again, with the state naming carrier "Heron"

    Examples:
      | input                                   |
      | the order's "OrderAmended"              |
      | a refusal of a command it sent          |
      | the replay of one of its letters        |

  # ---------------------------------------------------------------
  # Replays of a reactor's letters (decision 14.190)
  # ---------------------------------------------------------------

  @reactor_delivery
  @C-1463
  Scenario Outline: A letter of a reactor is replayed on its current state, its verdict first
    # Decision 14.190: the outside system has moved on since the letter,
    # so the reactor judges it again and remembers what it does now.
    Given "ShipmentBooker" declares a kept state: the carriers it has booked for an order
    And "ShipmentBooker" failed on <input> of the order, which was dead-lettered
    And "ShipmentBooker" has since handled later events of the order, its state naming carrier "Heron"
    When the operator replays the letter
    Then "ShipmentBooker" is asked for its verdict on it with the state naming carrier "Heron", and answers DELIVER
    And its effect runs, and the state it returns is its state for the order
    And its position on the order is unchanged
    And the replay is recorded applied, with the warning that it ran out of order

    Examples:
      | input                          |
      | an event                       |
      | a refusal of a command it sent |
