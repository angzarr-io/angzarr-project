Feature: A reactor - an effect outside angzarr, a verdict before each
  A reactor is the event handler that may do I/O (decision 14.173): woken
  by angzarr events, delivered at least once, it runs an effect outside
  angzarr and feeds back only commands and facts, each keyed by its
  reaction id, so a resend is a duplicate. Before every effect a verdict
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
    Given the carrier cannot be reached, so every verdict of "ShipmentBooker" fails UNAVAILABLE
    And "ShipmentBooker"'s failure setting is <setting> and its retry cap is reached
    When the order's "OrderPlaced" is delivered to "ShipmentBooker"
    Then no carrier booking is made
    And the trigger is dead-lettered and alerted
    And <outcome>

    Examples:
      | setting | outcome                                                                  |
      | SKIP    | "ShipmentBooker" is past sequence 3 of the order                         |
      | PARK    | the order's stream is parked for "ShipmentBooker" at sequence 3           |
      | HALT    | "ShipmentBooker" is halted, the order's stream parked at sequence 3       |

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

  # PROPOSAL for the owner (decision 14.173 Q6), not adopted: no ID until
  # it is. A SKIP's outputs are the verdict's current knowledge, not a
  # replay of what the applied effect fed back.
  #
  # @reactor_delivery
  # Scenario: A SKIP carrying outputs that differ from those first fed back leaves what was recorded standing
  #   # Decision 14.173 Q6: the verdict reports what the outside system
  #   # says now, which may have changed since the effect; sent under
  #   # their usual reaction ids, what was already recorded dedupes.
  #   Given "ShipmentBooker" booked a carrier for the order's "OrderPlaced" and shipping recorded "ShipmentBooked" naming that carrier
  #   And "ShipmentBooker"'s position did not move past sequence 3
  #   And the booking has since been moved to another carrier outside
  #   When the order's "OrderPlaced" is delivered to "ShipmentBooker" again
  #   Then "ShipmentBooker" answers SKIP, carrying "ShipmentBooked" naming the other carrier
  #   And shipping answers it DUPLICATE
  #   And shipping holds "ShipmentBooked" once, naming the carrier first booked
  #   And no carrier booking is made
