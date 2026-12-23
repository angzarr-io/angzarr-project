Feature: Handler suspension - an operator suspends a stream or an aggregate
  SuspendStream and SuspendAggregate suspend one event handler,
  or every handler reading the scope, at one stream, in its edition
  (decision 14.180), or a whole aggregate, lifted only by its
  explicit ResumeSuspension, never by clearing letters. A step already in
  flight finishes, atomically. A suspension keeps no letter. It is kept in the runtime's operational store, beside its
  positions, so a restart keeps it and an export and import carry it
  (decision 14.165). See docs/design/bus-interface.md §6.1.

  @handler_suspension
  @C-1176
  Scenario: A suspension of one aggregate root stops that stream only
    # An operator can freeze one stream under investigation and leave the
    # rest of the handler's work running.
    Given a projector "OrderSummary" of aggregate "order"
    And an operator suspended "OrderSummary" at order "order-1"
    When order "order-1" records OrderPlaced and order "order-2" records OrderPlaced
    Then "OrderSummary" projects the OrderPlaced event of order "order-2"
    And no event of order "order-1" is handed to "OrderSummary"
    And no dead letter is written and no alert is raised

  @handler_suspension
  @C-1446
  Scenario: A suspension of a stream in one edition leaves its other editions running
    # Decision 14.180: a suspension names one stream by its Cover, and a
    # stream in another edition is another stream.
    Given a projector "OrderSummary" of aggregate "order"
    And order "order-1" is forked into edition "what-if"
    And an operator suspended "OrderSummary" at order "order-1" in edition "what-if"
    When order "order-1" records OrderConfirmed in main and OrderCancelled in edition "what-if"
    Then "OrderSummary" projects the OrderConfirmed event of order "order-1" in main
    And no event of order "order-1" in edition "what-if" is handed to "OrderSummary"

  @handler_suspension
  @C-1177
  Scenario: A suspension of an aggregate stops every stream of that domain
    # The whole domain waits for the handler; its other sources flow.
    Given a projector "AuditLog" of aggregates "order" and "payment"
    And an operator suspended "AuditLog" at aggregate "order"
    When order "order-1" and order "order-2" each record OrderPlaced, and payment "pay-1" records PaymentReceived
    Then no event of aggregate "order" is handed to "AuditLog"
    And "AuditLog" projects the PaymentReceived event of payment "pay-1"

  @handler_suspension
  @C-1179
  Scenario: A step in flight when a suspension lands finishes, whole
    # A cancelled step would only run again at the resume, and its business
    # code may already have acted.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose step on the OrderPlaced event of order "order-1" is running
    And order "order-1" recorded OrderConfirmed after OrderPlaced
    When an operator suspends "OrderToInventory" at order "order-1"
    Then the step on OrderPlaced finishes, its outputs taken and its position past OrderPlaced
    And the suspension is answered only once that step has finished
    And the OrderConfirmed event is not handed to "OrderToInventory" while the suspension holds

  @handler_suspension
  @C-1180
  Scenario Outline: A suspension is not lifted by clearing letters
    # A suspension is commanded, and only its explicit resume revokes it.
    Given a projector "OrderSummary" of aggregate "order" whose stream order "order-1" is parked at its OrderPlaced event, its letter unreplayed
    And order "order-1" recorded OrderConfirmed after OrderPlaced
    And an operator suspended "OrderSummary" at order "order-1"
    When <action>
    Then <outcome>
    And "OrderSummary" is still suspended at order "order-1", and OrderConfirmed is not handed to it

    Examples:
      | action                 | outcome                                                                    |
      | the letter is replayed | the replay is recorded PENDING, and nothing is delivered to "OrderSummary" |
      | the letter is deleted  | the letter is deleted and the stream is no longer parked                   |

  @handler_suspension
  @C-1181
  Scenario: An explicit resume lifts the suspension, its pending replay delivered first
    # What waited runs in order from the stream's position; the replay the
    # operator asked for during the suspension is the parked event's, so it
    # comes first.
    Given a projector "OrderSummary" of aggregate "order" whose stream order "order-1" is parked at its OrderPlaced event
    And order "order-1" recorded OrderConfirmed after OrderPlaced
    And an operator suspended "OrderSummary" at order "order-1", and then replayed the letter, recorded PENDING
    And "OrderSummary"'s business code was fixed
    When an operator resumes the suspension of "OrderSummary" at order "order-1"
    Then the replay is delivered, and recorded applied
    And "OrderSummary" then projects OrderConfirmed of order "order-1"
    And "OrderSummary" is not suspended

  @handler_suspension
  @C-1182
  Scenario: A suspension for every handler covers each handler reading the scope
    # One command freezes a domain for all its readers, without listing them.
    Given a projector "OrderSummary" and a policy "OrderToInventory", each reading aggregate "order"
    And an operator suspended every event handler at aggregate "order"
    When order "order-1" records OrderPlaced
    Then the OrderPlaced event is handed to neither "OrderSummary" nor "OrderToInventory"
    And both report suspended, naming aggregate "order"

  @handler_suspension
  @C-1183
  Scenario Outline: A suspension command that has nothing to act on is refused, by key
    # The operator is told what was wrong, never a silent success.
    Given a projector "OrderSummary" of aggregate "order" with no suspension in place
    When an operator <command>
    Then the operation fails <status> with reason <reason>

    Examples:
      | command                                                     | status              | reason                                 |
      | resumes the suspension of "OrderSummary" at order "order-1" | NOT_FOUND           | ANGZARR_REASON_SUSPENSION_NOT_FOUND    |
      | suspends "OrderSummary" at aggregate "payment"              | FAILED_PRECONDITION | ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD |

  @handler_suspension
  @C-1209
  Scenario: A suspension survives a restart of the runtime
    # A suspension is the operator's command, kept with the positions in
    # the runtime's operational store; only its explicit resume lifts it.
    Given a projector "OrderSummary" of aggregate "order"
    And an operator suspended "OrderSummary" at order "order-1"
    And order "order-1" recorded OrderPlaced while it was suspended
    When the runtime restarts
    Then "OrderSummary" is still suspended at order "order-1", and OrderPlaced is not handed to it

  @handler_suspension
  @C-1210
  Scenario: A store exported and imported keeps its suspensions
    # A suspension is operational state, never an aggregate's event: an
    # export carries it with the positions, and an import restores it.
    Given a projector "OrderSummary" of aggregate "order"
    And an operator suspended "OrderSummary" at order "order-1"
    And order "order-1" recorded OrderPlaced while it was suspended
    When the store is exported and imported into another runtime
    Then "OrderSummary" is suspended at order "order-1" in that runtime, and OrderPlaced is not handed to it

  @BUS-STUCK-004
  Rule: A person can suspend a handler on one stream, or on all streams of one kind of aggregate; it is given nothing from there until it is resumed, even after a restart, and then everything that waited, in order; a caller waiting for it is told at once

    Only a person may stop more than one stream, and stopping must lose nothing.
    That a caller is told is shown by C-1458.

  @handler_suspension
  @C-1178
  Scenario Outline: Events from before and during a suspension wait, and run in order after its resume
    Given a projector "OrderSummary" of aggregate "order"
    And order "order-1" recorded OrderPlaced and OrderConfirmed, <where> before "OrderSummary" handled either
    When an operator suspends "OrderSummary" at <scope>, order "order-1" records OrderShipped, and the runtime is restarted
    Then "OrderSummary" is handed none of the three events while the suspension holds
    And after an operator resumes that suspension, "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped, in that order, with no later event needed
    And the resume reads no stream on which nothing waited

    Examples:
      | where                                                   | scope             |
      | queued for "OrderSummary"                               | order "order-1"   |
      | read ahead by "OrderSummary"'s subscription             | aggregate "order" |
      | waiting in "OrderSummary"'s catch-up of order "order-1" | order "order-1"   |
