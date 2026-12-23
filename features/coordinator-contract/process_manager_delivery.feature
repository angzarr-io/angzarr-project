Feature: Process manager delivery - an event handler with its own stream, deciding as an aggregate does
  A process manager's coordinator receives EVENTS ONLY, from one or more
  source aggregates, as every event receiver's does, and never takes a
  command or a fact from anyone (decision 14.118). Each event it receives
  is recorded on the instance's stream as an always-accepted FACT, through
  the aggregate pipeline: the instance's state is loaded from its snapshot
  and the events after it, the process manager decides on it, and its own
  events and its position on the event's stream land in one write
  (decision 14.168). An instance takes one turn at a time, whichever
  sources its events come from (decision 14.194). It acts or does nothing; it never refuses what
  already happened, so the rules that can refuse stay in the aggregates its
  commands reach. Its stream keeps only the events it decided, each naming
  the event it reacted to as its cause. Its instance is the one the
  triggering event's correlation names. Which events may start an instance
  is its declaration, ProcessManagerDecl.starting_types, copied into its
  descriptor (decision 14.132). Its outputs are taken before its own
  events are recorded, so nobody reads a decision whose commands were
  lost; or, where its host composes a message outbox, they are written in
  the one write with its events and sent after (decision 14.194). Each
  output's provenance is produced, and it may state an expected sequence
  (decision 14.196). A refusal of a command it sent comes back to it
  (policy_refusal.feature). What every receiver's coordinator does, the
  process manager's included, is event_receiver.feature. The correlation
  ids below are UUIDs, as in every scenario (decision 14.18).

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
  Scenario: A process manager sends its commands itself, each with produced provenance
    Given "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command for "inventory" "inv-7"
    When order "order-1" records OrderPlaced at sequence 3 under correlation "0192a6b0-0000-7000-8000-000000000013"
    Then "inventory" "inv-7" handles ReserveStock
    And the ReserveStock command's provenance is produced, naming the OrderPlaced event of order "order-1" at sequence 3 and the component "Fulfillment"
    And it carries the correlation "0192a6b0-0000-7000-8000-000000000013", and no expected sequence, since "Fulfillment" stated none

  @process_manager @pm_output
  @C-1498
  Scenario: Sent directly, a process manager's outputs are taken before its own events exist
    # Decision 14.194: no reader may see that the process manager decided
    # something whose commands were lost.
    Given "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command for "inventory" "inv-7", its outputs sent directly
    And "inventory" "inv-7" cannot be reached
    When order "order-1" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000018"
    Then stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000018" holds nothing, and "Fulfillment" reports degraded
    And once "inventory" "inv-7" can be reached, it handles ReserveStock once, and stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000018" holds FulfillmentStarted once

  @process_manager @pm_output
  @C-1499
  Scenario: Run again after a crash, a process manager that answers differently leaves its first command standing
    # Decision 14.194, the cost accepted: a target already took the first
    # answer under the id both answers share. A host that will not accept
    # it composes a message outbox (C-1000).
    Given "Fulfillment"'s outputs are sent directly
    And "Fulfillment" answered OrderPlaced with a ReserveStock command of 2 for "inventory" "inv-7", which handled it, and the coordinator crashed before "Fulfillment"'s own events were recorded
    When "Fulfillment" is handed the OrderPlaced event again, and now answers with a ReserveStock command of 3 for "inventory" "inv-7"
    Then "inventory" "inv-7" answers the command DUPLICATE, its reservation still of 2
    And "Fulfillment"'s own events of the second answer are recorded

  @process_manager @pm_output
  @C-1077
  Scenario: Each of a process manager's own events records the event it reacted to as its cause, and the stream holds nothing else
    # A process manager decides on each event it receives on its own
    # (decision 14.168), so each of its events is caused by the event it
    # reacted to, never by a command or a fact (the owner's ruling,
    # 2026-12-10). The fact its coordinator recorded is never stored: the
    # stream keeps the process manager's decisions only.
    Given "Fulfillment" also handles OrderAmended of "order"
    And "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and OrderAmended with a FulfillmentAmended event
    When order "order-1" records OrderPlaced at sequence 3 and OrderAmended at sequence 4 under correlation "0192a6b0-0000-7000-8000-00000000001b", and both arrive for "Fulfillment" together
    Then the FulfillmentStarted event's cause is the OrderPlaced event of order "order-1" at sequence 3
    And the FulfillmentAmended event's cause is the OrderAmended event of order "order-1" at sequence 4
    And each cause's provenance is produced, naming the component "Fulfillment" and a depth one more than its event's
    And stream "fulfillment" root "0192a6b0-0000-7000-8000-00000000001b" holds FulfillmentStarted and FulfillmentAmended and no other event

  @process_manager @pm_output
  @C-1079
  Scenario Outline: A process manager's output whose cause is not the event it reacted to is the process manager's bug
    # An output names its cause (decision 14.141); a process manager
    # decides on one event at a time (decision 14.168), so the one cause
    # it can name is that event. Any other is malformed output: the
    # handler's bug, and the trigger follows its failure setting as
    # C-0978's does.
    Given "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command for "inventory" "inv-7" whose cause is <cause>
    When order "order-1" records OrderPlaced at sequence 3 under correlation "0192a6b0-0000-7000-8000-00000000001c"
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
  Scenario: Through a message outbox, a process manager's outputs are written with its own events, and a restart sends one saved but never sent, without deciding again
    # Decision 14.194: a host's choice, for a process manager that may not
    # deliver an answer it would not give again, or that runs in two
    # processes over one store.
    Given "Fulfillment"'s outputs go through a message outbox
    And "Fulfillment" answers OrderPlaced with a FulfillmentStarted event and a ReserveStock command for "inventory" "inv-7"
    And the coordinator records FulfillmentStarted and the ReserveStock output in one write, then crashes before sending it
    When the coordinator restarts
    Then the ReserveStock command is sent to "inventory" "inv-7" once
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

  @process_manager @pm_state
  @C-1232
  Scenario: A process manager decides on its state loaded from its snapshot and the events after it
    # A process manager's state is an aggregate's: loaded by the one
    # snapshot mechanism (decision 14.166), through the aggregate pipeline
    # (decision 14.168), never rebuilt from its first event on every call.
    Given "Fulfillment" has an instance for correlation "0192a6b0-0000-7000-8000-000000000040" whose stream holds 40 events, with a valid snapshot after its 38th
    When payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000040"
    Then "Fulfillment" decides on the snapshot's state with the 2 events after it folded in
    And it is not handed the 38 events the snapshot covers

  @process_manager @pm_noop
  @C-1233
  Scenario: A process manager that does nothing for an event records nothing and moves past it
    # It acts or does nothing; it never refuses (decision 14.168). Doing
    # nothing is an answer, and its position records it, so the event is
    # never decided again.
    Given "Fulfillment" also handles OrderNoted of "order", and answers it with no event and no output
    And "Fulfillment" has an instance for correlation "0192a6b0-0000-7000-8000-000000000041"
    When order "order-1" records OrderNoted under correlation "0192a6b0-0000-7000-8000-000000000041"
    Then nothing is appended to stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000041" and nothing is sent
    And nothing is dead-lettered and no alert is raised
    And "Fulfillment"'s position on order "order-1" passes the OrderNoted event
    When the bus delivers that OrderNoted event again
    Then "Fulfillment" is not handed it

  @process_manager @pm_failure
  @C-1234
  Scenario Outline: A process manager's failure is dead-lettered and follows its failure setting
    # Its handler acts or does nothing and never refuses, so a failure is
    # its bug, dead-lettered as any event handler's (decisions 14.163 and
    # 14.168): the event it received is the letter, never the fact its
    # coordinator wrapped.
    Given "Fulfillment"'s failure setting is <setting>, and its handler fails INTERNAL on the OrderPlaced event of order "order-1"
    And order "order-1" records OrderPlaced and then OrderConfirmed under correlation "0192a6b0-0000-7000-8000-000000000042"
    And order "order-2" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000043"
    When the events of order "order-1" and order "order-2" arrive for "Fulfillment"
    Then the OrderPlaced event of order "order-1" is dead-lettered as rejected_events, its source_component "Fulfillment", a process manager, and an alert is raised
    And nothing is appended to stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000042"
    And <after>

    Examples:
      | setting | after                                                                                                                                                           |
      | PARK    | the stream order "order-1" is parked for "Fulfillment", the OrderConfirmed event is not handed to it, and it is handed the OrderPlaced event of order "order-2" |
      | HALT    | "Fulfillment" is halted, and no event of order "order-1" or order "order-2" is handed to it                                                                     |

  @process_manager @pm_dedup
  @C-1235
  Scenario: Two deliveries of one event at once are decided once
    # The process manager's position is written in the write that holds
    # its events, on condition of the position it read (decision 14.168),
    # so the delivery that loses decides nothing.
    Given "Fulfillment" has an instance for correlation "0192a6b0-0000-7000-8000-000000000044"
    And "Fulfillment" answers PaymentCaptured with a PaymentNoted event and a ShipOrder command for "shipping" "ship-1"
    When payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000044", and the bus delivers it to "Fulfillment" twice at once
    Then stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000044" holds PaymentNoted once
    And "shipping" "ship-1" handles ShipOrder once

  @process_manager @pm_concurrency
  @C-1236
  Scenario: Two events of one instance from two sources at once are decided one after the other
    # An instance takes one turn at a time (decision 14.194), so neither
    # event is decided on a state that misses the other. What a turn has
    # already sent may still stand beside a decision made after it: C-1514.
    Given "Fulfillment" has an instance for correlation "0192a6b0-0000-7000-8000-000000000045" in state "awaiting stock and payment"
    When order "order-1" records StockAllocated and payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000045", and both arrive for "Fulfillment" at once
    Then "Fulfillment" decides one of them on state "awaiting stock and payment", and is handed the other only then, on the state the first left
    And stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000045" holds the events of both decisions, once each

  @process_manager @pm_concurrency
  @C-1514
  Scenario: While one of a turn's commands waits, another event decided meanwhile can leave the first turn's sent command standing
    # Decision 14.194, a cost accepted of sending directly, with no crash:
    # nothing of a turn is recorded until all it sent is taken, and an
    # instance does not stop for one destination. A host that will not
    # accept it composes a message outbox.
    Given "Fulfillment", its outputs sent directly, has an instance for correlation "0192a6b0-0000-7000-8000-000000000046" in state "awaiting stock and payment"
    And it answers payment "pay-1"'s PaymentCaptured with a ShipOrder for "shipping" "ship-1" and then a CountSale for "sales" "s-1", which cannot be reached
    And "shipping" "ship-1" handled ShipOrder, and the PaymentCaptured event waits
    When order "order-1" records OrderCancelled under the same correlation, and "Fulfillment" records OrderAbandoned for it
    And "sales" "s-1" can be reached again
    Then "Fulfillment" is handed the PaymentCaptured event again, on the state OrderAbandoned left, and decides anew
    And the ShipOrder "shipping" "ship-1" handled stands, whatever "Fulfillment" now answers

  @process_manager @pm_never_refuses
  @C-1237
  Scenario: A process manager never refuses an event it receives
    # The fact delineation (decision 14.168): what it receives already
    # happened. Its answer has no refused arm, so a process manager that
    # finds an event unwelcome records that it does, or does nothing; the
    # rule that could refuse belongs to an aggregate.
    Given "Fulfillment" has a completed instance for correlation "0192a6b0-0000-7000-8000-000000000046"
    And "Fulfillment" answers PaymentCaptured on a completed instance with a LatePaymentNoted event and a RefundPayment fact for "payment" "pay-1"
    When payment "pay-1" records PaymentCaptured under correlation "0192a6b0-0000-7000-8000-000000000046"
    Then stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000046" records LatePaymentNoted
    And payment "pay-1" records the RefundPayment fact, its provenance produced by "Fulfillment"
    And nothing is refused and nothing is dead-lettered
