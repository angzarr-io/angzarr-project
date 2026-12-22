Feature: Answer declarations - every answer is checked against what its component declares
  A component's declarations bound what it may answer: a command's or a
  fact's emits the events it records, a command's refuses its refusals,
  an event handler's sends its outputs, and a process manager's own events
  what it records on its own stream. The coordinator checks every answer
  against the registered descriptor, always, before anything is recorded
  or sent; there is no setting that turns a check off (the owner's ruling
  of 2026-12-10, run-time declaration checks). An undeclared answer is the
  component's bug, INTERNAL, under one of three keys with one behaviour:
  ANGZARR_REASON_UNDECLARED_EVENT, ANGZARR_REASON_UNDECLARED_REFUSAL,
  ANGZARR_REASON_UNDECLARED_OUTPUT. It takes the component's existing
  fatal-bug path: a waiting caller is answered the status, and an input
  nobody waits for is dead-lettered and alerted, as for
  ANGZARR_REASON_FOLD_FAILED_EMITTED. An event handler's follows its
  failure setting (C-0978; handler_failure.feature). An empty emits means the input records no events, as an
  empty refuses means it cannot refuse. The coordinator compares the
  answer's rules version first, so the declarations an answer is checked
  against are always those of the build that answered.

  Background:
    Given an "order" aggregate registered with rules version "1.4.2+build.7"
    And its command AddItem lists ItemAdded in its emits
    And its fact RecordPayment lists PaymentRecorded in its emits

  @answer_declarations
  @C-1089
  Scenario Outline: A command answered with an event its emits does not list is refused as a bug
    # The undeclared event would be stored forever; refusing sacrifices the
    # one input, which can be sent again once the component is fixed.
    When business code answers an AddItem command for order "order-1" sent <how> with an ItemAdded event and an OrderClosed event
    Then no events are persisted
    And <consequence>

    Examples:
      | how                   | consequence                                                                                                                                                |
      | awaiting the decision | the caller is answered INTERNAL with reason ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type AddItem and event_type OrderClosed             |
      | without waiting       | the command is dead-lettered with reason ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type AddItem and event_type OrderClosed, and an alert is raised |

  @answer_declarations
  @C-1090
  Scenario: A fact answered with an event its emits does not list is refused as a bug
    When business code answers a RecordPayment fact for order "order-1", recorded awaiting the decision, with an OrderClosed event
    Then no events are persisted
    And the caller is answered INTERNAL with reason ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type RecordPayment and event_type OrderClosed

  @answer_declarations
  @C-1091
  Scenario Outline: An empty emits means the input records no events
    # emits is required, as refuses and sends are: empty means none, never
    # "any of the aggregate's events".
    Given the command NoteSeen lists nothing in its emits
    When business code answers a NoteSeen command for order "order-1", sent awaiting the decision, with <events>
    Then <outcome>

    Examples:
      | events            | outcome                                                                                                                                     |
      | no events         | the command is accepted and no events are persisted                                                                                         |
      | an ItemAdded event | no events are persisted, and the caller is answered INTERNAL with reason ANGZARR_REASON_UNDECLARED_EVENT, input_type NoteSeen and event_type ItemAdded |

  @answer_declarations
  @C-1447
  Scenario: An aggregate cannot declare its own stream purged
    # Decision 14.177: an aggregate may end its stream, but only a purge
    # writes a StreamClosed, which says the data was erased.
    When business code answers an AddItem command for order "order-1", sent awaiting the decision, with an ItemAdded event and a StreamClosed
    Then no events are persisted
    And the caller is answered INTERNAL with reason ANGZARR_REASON_UNDECLARED_EVENT, component "order", input_type AddItem and event_type io.angzarr.v1.StreamClosed

  @answer_declarations
  @C-1448
  Scenario: An aggregate's answer that names a cause for its event is refused as a bug
    # Decision 14.174: only a process manager's events name their causes;
    # an aggregate's are caused by the input it decided.
    When business code answers an AddItem command for order "order-1", sent awaiting the decision, with an ItemAdded event that names sequence 0 as its cause
    Then no events are persisted
    And the caller is answered INTERNAL with reason ANGZARR_REASON_CAUSE_NOT_IN_BOOK, component "order", its stream and sequence empty

  @answer_declarations @process_manager
  @C-1092
  Scenario: A process manager answered with an event of its own it does not declare is refused as a bug
    # A process manager's own events are the events it folds; its
    # descriptor lists them. Its bug follows its failure setting (C-0978).
    Given a process manager "Fulfillment" owning aggregate "fulfillment", handling OrderPlaced of "order", whose own events are FulfillmentStarted and FulfillmentStalled
    And "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ShipmentBooked event
    When order "order-1" records OrderPlaced
    Then "Fulfillment"'s answer fails INTERNAL with reason ANGZARR_REASON_UNDECLARED_EVENT, component "Fulfillment", input_type OrderPlaced and event_type ShipmentBooked
    And nothing is appended to stream "fulfillment" and nothing is sent
    And the OrderPlaced event is dead-lettered with that reason as rejected_events, and an alert is raised
    And "Fulfillment"'s position on order "order-1" follows its failure setting

  @answer_declarations @rules_version
  @C-1093
  Scenario Outline: An answer from another build is reported as a version mismatch, not as an undeclared answer
    # The declarations belong to the registered build; an answer from
    # another build is judged by its version first, so the report names the
    # true cause, a build the coordinator did not register.
    Given the command CancelOrder lists OrderUnknown in its refuses and OrderCancelled in its emits
    When business code answers a CancelOrder command for order "order-1", sent awaiting the decision, <answer>, reporting rules version "1.5.0+build.9"
    Then no events are persisted
    And the caller is answered INTERNAL with reason ANGZARR_REASON_RULES_VERSION_MISMATCH, stream the stream of order "order-1", component "order", registered "1.4.2+build.7" and reported "1.5.0+build.9"
    And the caller is not answered ANGZARR_REASON_UNDECLARED_REFUSAL or ANGZARR_REASON_UNDECLARED_EVENT

    Examples:
      | answer                                  |
      | refused with an OrderLocked refusal     |
      | accepted with an OrderArchived event    |
