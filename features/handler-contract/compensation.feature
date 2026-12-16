Feature: Compensation - a process manager's rollback, kept by the client library
  A process manager that cannot finish undoes what it did (decision 14.74).
  It handles events only (decision 14.118), each recorded as a fact
  (decision 14.168), so each of its steps completes when the step's
  destination records the event that says so, and a rollback starts from
  either of the two things it records: an event that means the work cannot
  finish, or the refusal of a command it sent (the owner's ruling Q6,
  2026-12-09). Each step is paired
  in code with its undo, never in proto (decision 2.3): a fact output to
  the step's destination, so an undo is never refused and compensation
  never loops (decision 14.83). The journal is the PM's own events, folded
  into its state. The client library keeps the pairing and builds the
  rollback, so authors never write it twice: the PM's failed event, then
  one undo per completed step, newest first, answered as any of its
  answers is, in one outbox write.

  Bound by each client library's process-manager tooling, angzarr-embedded's
  markup (Rust) and client-python, so the two agree; it is no router's
  dispatch. The fixture is fixture/compensation.proto: the shipment process
  manager, whose steps are, in order, "reserve stock" (it sends
  ReserveStock; completed by the inventory's StockReserved, which it
  records as ReservationRecorded; undone by the fact ReleaseStock) and
  "charge payment" (ChargePayment; the payment aggregate's PaymentCharged,
  recorded as ChargeRecorded; undone by RefundPayment); its failed event
  is ShipmentFailed.

  Background:
    Given the shipment process manager's steps, registered at startup

  @C-1071
  Scenario: A step completes when its destination records the event that says so
    Given the shipment has sent ReserveStock
    When the inventory's StockReserved event is handed to the shipment
    Then it records ReservationRecorded alone, and sends nothing

  @C-1072
  Scenario: A rollback from an event records the failure, then sends each completed step's undo, newest first
    Given the shipment has completed "reserve stock" and "charge payment"
    When the shipping aggregate's AddressUndeliverable event is handed to the shipment
    Then its answer records ShipmentFailed "address undeliverable"
    And its answer sends the facts RefundPayment then ReleaseStock, in one write with ShipmentFailed

  @C-1073
  Scenario: A rollback from a refusal undoes only the steps that completed
    Given the shipment has completed "reserve stock" and sent ChargePayment
    When the payment aggregate refuses ChargePayment with PaymentDeclined
    Then the shipment's answer to the refusal records ShipmentFailed "payment declined"
    And it sends the fact ReleaseStock alone

  @C-1074
  Scenario: A rollback before any step completed records the failure alone
    Given the shipment has completed no step and sent ReserveStock
    When the inventory refuses ReserveStock with OutOfStock
    Then the shipment's answer to the refusal records ShipmentFailed "out of stock" alone, and sends nothing

  @C-1075
  Scenario: A step that completes after the rollback is recorded and undone at once
    # The one subtle case (steps in flight together): the tooling owns it,
    # so no author reinvents it.
    Given the shipment has completed "reserve stock", sent ChargePayment, and rolled back
    When the payment aggregate's PaymentCharged event is handed to the shipment
    Then it records ChargeRecorded and sends the fact RefundPayment at once

  # C-0787 to C-0791 (a rollback recorded as the PM's own undo events,
  # each turned into its destination's fact by an outbound policy, and
  # replies arriving as commands) are retired: a process manager handles
  # events only and sends its undos itself (decision 14.118; the owner's
  # ruling Q6), C-1071 to C-1075.

  @C-0792
  Scenario Outline: Registering a step checks that its undo's target is a fact
    # Decision 14.74, the owner's rulings 6 and Q10: which event undoes which
    # step is known only in code, so the library checks at startup, when the
    # step is registered. An undo targeting a command is refused, not
    # warned of (decision 14.83), under the spec's key, as every
    # misconfiguration is in every client library (decision 14.157).
    Given "reserve stock" is registered with an undo that sends <target>
    When the shipment process manager starts
    Then <outcome>

    Examples:
      | target                           | outcome                                                                                                                                                                      |
      | "test.compensation.ReleaseStock" | registration succeeds                                                                                                                                                        |
      | "test.compensation.RestockItems" | registration is refused with reason ANGZARR_REASON_UNDO_TARGETS_COMMAND, naming the step "reserve stock" and its undo's target, the command "test.compensation.RestockItems" |

  # C-0793 (a refused undo recorded as CompensationFailed) and C-0796 (that
  # handling succeeding, nothing dead-lettered) are retired: an undo's target
  # must be a fact, so no undo can be refused, and CompensationFailed is
  # deleted (decision 14.83; owner decision 38 is moot).
