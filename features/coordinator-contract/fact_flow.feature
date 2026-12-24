Feature: Recording facts
  A fact is something that already happened, which its aggregate records and
  cannot refuse. It travels in a reference book, not a CommandBook, and is
  recorded through Record or RecordSync, never Handle (decisions 14.119 and
  14.121); a refused fact cannot be expressed. Its page names where it came
  from in its provenance: external (an outside system's FactOrigin) or
  produced (the event that caused it, the component that produced it, and
  the causation depth). Every event it records carries its fact cause:
  its fact_id and that provenance (decision 14.127). The receiving
  component declares each fact type with the (io.angzarr.v1.fact) option
  (decision 14.91); its handler records the fact and may add events that
  flag it.

  A fact that cannot be recorded means infrastructure trouble or a bug,
  never a business answer: the sender is answered an error status and
  SHOULD retry (decision 14.120). angzarr dead-letters no fact a caller
  sends and keeps no state about one that failed; the sender keeps the
  state and notices. (An event handler's fact rejected as malformed is the
  handler's bug, and its event waits; any other an event handler sent is
  sent again until it is recorded, and dead-lettered as rejected_fact only
  when its target has a bug (BUS-STUCK-002): policy_facts.feature.) The coordinator logs enough to diagnose each failure.

  Sequences are 0-based: an aggregate with N events has next_sequence N.

  Background:
    Given the order aggregate declares RecordShipmentDispatch and RecordPaymentCapture facts, each with the (fact) option

  @C-0973
  Scenario: An external fact's events carry its origin as their cause
    When a RecordShipmentDispatch fact with external_id "ship-S1" and description "carrier webhook" is recorded on "order" root "order-1"
    Then its events record the fact cause: a fact_id derived from "ship-S1", and the external provenance with that origin

  @C-0974
  Scenario: A produced fact's events carry the event that caused it as their cause
    # A policy's fact for its destination (decision 14.69), and the refusal
    # fact a policy's HandleRefusal answers, are both produced facts.
    When a policy "shipping-to-order" records a RecordShipmentDispatch fact on "order" root "order-1", caused by the event at sequence 4 of shipping "ship-1"
    Then the fact is recorded at the order's next sequence
    And its events record the fact cause: the fact's derived fact_id, and the produced provenance naming that event, "shipping-to-order" and the causation depth

  @C-0975
  Scenario: A fact is never sent as a command, nor a command as a fact
    # Changing one into the other is a redesign, not a conversion (decision
    # 14.121).
    When a client sends a RecordShipmentDispatch fact through Handle
    Then the call fails INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, naming its type_url
    And nothing is recorded

  @C-0492
  Scenario: A fact of a type the aggregate does not declare fails, is logged, and is not dead-lettered
    Given an "order" aggregate with 3 existing events
    When an RecordOrderRefund fact with external_id "refund-R1" is recorded on the "order" aggregate
    Then the sender is answered INTERNAL with reason ANGZARR_REASON_NO_FACT_HANDLER, naming its type_url
    And the "order" aggregate still has 3 events
    And no dead letter is written
    And the failure is logged with the stream, the fact's type and its fact_id

  @C-0786
  Scenario Outline: A fact that cannot be recorded is answered a status its sender retries, and is never dead-lettered
    Given an "order" aggregate with 3 existing events
    And <trouble>
    When a RecordShipmentDispatch fact is recorded
    Then the sender is answered <status>
    And the "order" aggregate still has 3 events
    And no dead letter is written
    And the failure is logged with the stream, the fact's type and its fact_id

    Examples:
      | trouble                                                                    | status      |
      | the "order" business process cannot be reached                             | UNAVAILABLE |
      | the "order" business process answers every RecordShipmentDispatch INTERNAL | INTERNAL    |

  @C-1069
  Scenario Outline: An input whose page has no provenance arm is malformed
    # Commands and facts alike (the owner's ruling Q10, 2026-12-09): a
    # page states who sent it, or it is refused.
    Given an "order" aggregate with 3 existing events
    When a client sends <input> whose page sets neither provenance arm
    Then it is answered INVALID_ARGUMENT, naming the provenance field
    And business code is not invoked
    And the "order" aggregate still has 3 events

    Examples:
      | input                                        |
      | an AddItem command through Handle            |
      | a RecordShipmentDispatch fact through Record |

  @C-0976
  Scenario: A fact sent again after a failure is recorded once
    Given a RecordShipmentDispatch fact with external_id "ship-S2" was answered UNAVAILABLE
    When the sender records the same fact again
    Then the fact is recorded at the order's next sequence
    And it is recorded once, however many times it was sent

  @C-0190
  Scenario: A duplicate fact with the same external_id is idempotent
    Given a fact with external_id "shipment-S1-dispatched"
    When the same fact is recorded twice
    Then only one event is stored in the aggregate
    And the second is answered with delivery DUPLICATE and the stored events

  @AGG-DECIDE-002
  Rule: A fact has already happened, so the business logic may not refuse it, even where it would refuse a command asking for the same

    Refusing what has happened would make the record wrong; doing so is a bug
    (AGG-DECIDE-003). The aggregate may record that it did not expect the
    fact. The errors of AGG-FAIL-001, AGG-STATE-001 and AGG-OVER-001 meet a
    fact too.

  @C-0186
  Scenario Outline: A fact is recorded even when a command asking for the same would be refused
    Given order "order-2" was cancelled, its OrderCancelled event at sequence 3 its last
    And a CapturePayment command for order "order-2" is refused
    When a RecordPaymentCapture fact is recorded on order "order-2", and its business logic answers <events>
    Then the answer is accepted, with delivery APPLIED, holding <events>
    And order "order-2" holds <events> from sequence 4 on, and nothing after

    Examples:
      | events                                                                        |
      | a PaymentCaptured event                                                       |
      | a PaymentCaptured event and then a PaymentUnexpected event, which flags the fact |
