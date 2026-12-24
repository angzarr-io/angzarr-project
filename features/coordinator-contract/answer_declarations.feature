Feature: Answer declarations - every answer is checked against what its component declares
  The coordinator checks every answer against the component's registered
  descriptor, always, before anything is recorded or sent. An answer outside
  it is the component's bug. An event handler's event then waits
  (BUS-STUCK-002).

  Background:
    Given an "order" aggregate registered with rules version "1.4.2+build.7"
    And its command AddItem lists ItemAdded in its emits
    And its fact RecordPayment lists PaymentRecorded in its emits

  @answer_declarations @process_manager
  @C-1092
  Scenario: A process manager answered with an event of its own it does not declare is refused as a bug
    # A process manager's own events are the events it folds; its
    # descriptor lists them. Its event waits.
    Given a process manager "Fulfillment" owning aggregate "fulfillment", handling OrderPlaced of "order", whose own events are FulfillmentStarted and FulfillmentStalled
    And "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ShipmentBooked event
    When order "order-1" records OrderPlaced
    Then "Fulfillment"'s answer fails INTERNAL with reason ANGZARR_REASON_UNDECLARED_EVENT, component "Fulfillment", input_type OrderPlaced and event_type ShipmentBooked
    And nothing is appended to stream "fulfillment" and nothing is sent
    And the OrderPlaced event is dead-lettered with that reason as rejected_events, and an alert is raised
    And "Fulfillment"'s position on order "order-1" does not pass the OrderPlaced event

  @AGG-DECIDE-003
  Rule: An aggregate records and refuses only what it has declared; any other answer is its bug, and nothing is recorded

    A wrong event would stay for ever, while its sender can send again once
    the bug is mended.

  @answer_declarations
  @C-1089
  Scenario Outline: An answer outside what the aggregate declared is a bug
    # The version is judged first, so that a report names the true cause, a
    # copy the coordinator did not register.
    Given its command CancelOrder lists OrderCancelled in its emits and OrderUnknown in its refuses, AddItem lists no refusal, and NoteSeen lists no event
    When business logic answers <message> for order "order-1" with <answer>
    Then the client is answered INTERNAL with reason <reason>
    And nothing is recorded, no snapshot either, and an alert is raised

    Examples:
      | message               | answer                                                                        | reason                                                                                                                    |
      | an AddItem command    | an ItemAdded event and an OrderClosed event                                   | ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type AddItem and event_type OrderClosed                         |
      | a RecordPayment fact  | an OrderClosed event                                                          | ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type RecordPayment and event_type OrderClosed                   |
      | a NoteSeen command    | an ItemAdded event                                                            | ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type NoteSeen and event_type ItemAdded                          |
      | an AddItem command    | an ItemAdded event and a StreamClosed, which only a wipe records              | ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type AddItem and event_type io.angzarr.v1.StreamClosed          |
      | an AddItem command    | an ItemAdded event that names the event at sequence 0 as its cause            | ANGZARR_REASON_CAUSE_NOT_IN_BOOK, component "order"                                                                       |
      | a CancelOrder command | an OrderLocked refusal                                                        | ANGZARR_REASON_UNDECLARED_REFUSAL, command_type CancelOrder and refusal_type OrderLocked                                  |
      | an AddItem command    | a rejection under its own code ORDER_CLOSED                                   | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, cause "ORDER_CLOSED"                                                              |
      | a RecordPayment fact  | an OrderUnknown refusal                                                       | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its cause naming OrderUnknown                                                     |
      | an AddItem command    | an ItemAdded event and a state of type LegacyOrderState                       | ANGZARR_REASON_STATE_TYPE_MISMATCH, component "order", registered OrderState and state_type LegacyOrderState               |
      | an AddItem command    | an ItemAdded event, reporting rules version "1.4.2+build.8"                   | ANGZARR_REASON_RULES_VERSION_MISMATCH, component "order", registered "1.4.2+build.7" and reported "1.4.2+build.8"         |
      | an AddItem command    | an ItemAdded event, reporting no rules version                                | ANGZARR_REASON_RULES_VERSION_MISMATCH, component "order", registered "1.4.2+build.7" and reported ""                      |
      | a CancelOrder command | an OrderLocked refusal, reporting rules version "1.5.0+build.9"               | ANGZARR_REASON_RULES_VERSION_MISMATCH, component "order", registered "1.4.2+build.7" and reported "1.5.0+build.9"         |
      | a CancelOrder command | an OrderArchived event, reporting rules version "1.5.0+build.9"               | ANGZARR_REASON_RULES_VERSION_MISMATCH, component "order", registered "1.4.2+build.7" and reported "1.5.0+build.9"         |
