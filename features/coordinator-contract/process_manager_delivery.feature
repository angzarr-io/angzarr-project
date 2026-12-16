Feature: Process manager delivery - an event handler with its own state and its own stream
  A process manager handles EVENTS ONLY, from one or more source aggregates,
  and never takes a command or a fact (decision 14.118). It is handed one
  stream's book of events with its instance's state, and answers its own
  events, recorded on its own stream, and the commands and facts it sends,
  each naming the handed event that caused it, which an event records as
  its cause. Its instance is the one its triggering event's correlation
  names. Which events may start an instance is its declaration,
  ProcessManagerDecl.starting_types, copied into its descriptor (decision
  14.132). Its outputs use a transactional outbox:
  written in the same write as its own events, sent after, and found again
  rather than decided again on a re-run (decision 14.118). Each output's
  provenance is produced, so it never carries an expected sequence
  (decision 14.122). A refusal of a command it sent comes back to its
  refusal callback (policy_refusal.feature). The correlation ids below are
  UUIDs, as in every scenario (decision 14.18).

  Background:
    Given a process manager "Fulfillment" owning aggregate "fulfillment", handling OrderPlaced of "order" and PaymentCaptured of "payment"
    And its starting_types lists OrderPlaced

  @process_manager
  @C-0997
  Scenario: Events of several aggregates reach the one instance of their correlation, with its state
    Given "Fulfillment" has an instance for correlation "0192a6b0-0000-7000-8000-000000000010" in state "awaiting payment"
    When payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000010"
    Then "Fulfillment" is handed that PaymentCaptured event with its state "awaiting payment"
    And its answer's events are appended to stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000010"

  @process_manager @pm_start
  @C-0998
  Scenario: A starting event for a correlation with no instance starts one, with an empty state
    Given "Fulfillment" has no instance for correlation "0192a6b0-0000-7000-8000-000000000011"
    When order "order-1" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000011"
    Then "Fulfillment" is handed that OrderPlaced event with an empty state
    And its answer's events are appended to stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000011"

  @process_manager @pm_start
  @C-1061
  Scenario: A non-starting event for a correlation with no instance is skipped, logged and counted
    # Skipped, never dead-lettered (the owner's ruling Q2, 2026-12-09), as
    # Axon ignores and NServiceBus discards a message for no saga.
    Given "Fulfillment" has no instance for correlation "0192a6b0-0000-7000-8000-000000000014"
    When payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000014"
    Then "Fulfillment" is not handed it
    And the coordinator logs it at debug with reason ANGZARR_REASON_PM_NO_INSTANCE
    And its count of skipped events for "Fulfillment" and PaymentCaptured goes up by one
    And nothing is appended to stream "fulfillment" and nothing is dead-lettered
    And "Fulfillment"'s position moves past the event

  @process_manager
  @C-0578
  Scenario: Two process managers handling one event each get their own delivery and state
    Given a process manager "Billing" owning aggregate "billing", handling OrderPlaced of "order"
    And "Fulfillment" is in state "awaiting stock" and "Billing" in state "awaiting payment" for correlation "0192a6b0-0000-7000-8000-000000000012"
    When order "order-1" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000012"
    Then "Fulfillment" is handed it with its state "awaiting stock" and "Billing" with its state "awaiting payment"
    And each answer's events are appended to that process manager's own stream

  @process_manager @pm_output
  @C-0999
  Scenario: A process manager sends its commands itself, each with produced provenance and no expected sequence
    Given "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command for "inventory" "inv-7"
    When order "order-1" records OrderPlaced at sequence 3 under correlation "0192a6b0-0000-7000-8000-000000000013"
    Then "inventory" "inv-7" handles ReserveStock
    And the ReserveStock command's provenance is produced, naming the OrderPlaced event of order "order-1" at sequence 3 and the component "Fulfillment"
    And it carries no Handling and the correlation "0192a6b0-0000-7000-8000-000000000013"

  @process_manager @pm_output
  @C-1077
  Scenario: Each of a process manager's own events records the handed event that caused it
    # A process manager takes events only, so its events are caused by an
    # event (the owner's ruling, 2026-12-10), never by a command or a fact.
    # Its answer names each event's cause as an output's, so one book of
    # several events gives each event its own.
    Given "Fulfillment" also handles OrderAmended of "order"
    And "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and OrderAmended with a FulfillmentAmended event, each naming the event it answers as its cause
    When order "order-1" records OrderPlaced at sequence 3 and OrderAmended at sequence 4 under correlation "0192a6b0-0000-7000-8000-00000000001b", handed to "Fulfillment" in one book
    Then the FulfillmentStarted event's cause is the OrderPlaced event of order "order-1" at sequence 3
    And the FulfillmentAmended event's cause is the OrderAmended event of order "order-1" at sequence 4
    And each cause's provenance is produced, naming the component "Fulfillment" and a depth one more than its event's

  @process_manager @pm_output
  @C-1079
  Scenario Outline: A process manager's event whose cause is not a page of its book is the process manager's bug
    # Each answered event pairs its payload with its cause (decision
    # 14.141). A cause that is missing, or names a page the handed book
    # does not hold, is malformed output: the handler's bug, and the
    # trigger follows its failure setting as C-0978's does.
    Given "Fulfillment" answers OrderPlaced with a FulfillmentStarted event whose cause is <cause>
    When order "order-1" records OrderPlaced at sequence 3 under correlation "0192a6b0-0000-7000-8000-00000000001c", handed to "Fulfillment" in a book holding only that event
    Then "Fulfillment"'s answer is refused INTERNAL with reason ANGZARR_REASON_CAUSE_NOT_IN_BOOK, naming component "Fulfillment", stream order "order-1" and sequence "<sequence>"
    And nothing is appended to stream "fulfillment" root "0192a6b0-0000-7000-8000-00000000001c" and nothing is sent
    And the OrderPlaced trigger is dead-lettered as rejected_events with that reason, and an alert is raised
    And "Fulfillment"'s position on order "order-1" follows its failure setting

    Examples:
      | cause         | sequence |
      | unset         |          |
      | sequence 7    | 7        |

  @process_manager @pm_outbox
  @C-1000
  Scenario: A process manager's outputs are written with its own events, and a restart sends one recorded but never sent, without deciding again
    # Decision 14.166: sending the outbox's pending entries is the one
    # thing a start does; it reads those entries and no event.
    Given "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command for "inventory" "inv-7"
    And the coordinator records FulfillmentStarted and the ReserveStock output in one write, then crashes before sending it
    When the coordinator restarts
    Then the ReserveStock command is sent to "inventory" "inv-7" once, with no event of any stream read
    And "Fulfillment" is not handed the OrderPlaced event again
    And stream "fulfillment" holds FulfillmentStarted once

  @process_manager @pm_dedup
  @C-1001
  Scenario: An event redelivered to a process manager is handled once
    Given "Fulfillment" has handled the OrderPlaced event at sequence 0 of order "order-1"
    When the bus delivers that OrderPlaced event again
    Then "Fulfillment" is not handed it
    And no output is sent again

  @process_manager @pm_output
  @C-1002
  Scenario: An output whose type the process manager does not list in its sends is a bug
    Given "Fulfillment"'s sends lists ReserveStock only
    And "Fulfillment" answers OrderPlaced with a CreateShipment command for "shipping"
    When order "order-1" records OrderPlaced
    Then "Fulfillment"'s answer fails INTERNAL with reason ANGZARR_REASON_UNDECLARED_OUTPUT, naming component "Fulfillment" and output_type CreateShipment
    And nothing is appended to stream "fulfillment" and nothing is sent
    And the OrderPlaced event is dead-lettered with that reason as rejected_events, and an alert is raised

  @process_manager @pm_failure
  @C-0599
  Scenario: A process manager that fails is dead-lettered with the events it could not handle
    Given "Fulfillment"'s handler fails INTERNAL
    When order "order-1" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000017"
    Then the OrderPlaced event is dead-lettered as rejected_events, its reason the handler failure's key, its source_component_kind COMPONENT_KIND_PROCESS_MANAGER, and an alert is raised
    And nothing is appended to stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000017"

  @process_manager @pm_output
  @C-0603
  Scenario: A process manager's own events reach other handlers like any aggregate's
    Given "Fulfillment" answers OrderPlaced with a ShipmentRequested event
    And a projector "FulfillmentBoard" of aggregate "fulfillment"
    When order "order-1" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-00000000001a"
    Then "FulfillmentBoard" is handed the ShipmentRequested event of stream "fulfillment" root "0192a6b0-0000-7000-8000-00000000001a"
