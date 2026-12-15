Feature: Handler suspension - an operator resumes a halt, and suspends a stream or an aggregate
  An operator commands what a failure does not (the owner's ruling of
  2026-12-14, decision 14.163). ResumeHalt lifts a failure halt without
  waiting for every letter to clear: parked streams stay parked, each
  until its own letter clears, and the park bound gets no fresh
  allowance. SuspendStream and SuspendAggregate suspend one event handler,
  or every handler reading the scope, at one aggregate root or a whole
  aggregate: a state apart from a halt, commanded, lifted only by its
  explicit ResumeSuspension, never by clearing letters. It takes effect at
  once on everything of the scope not yet handled, events already queued,
  read ahead or waiting in a catch-up pass included; a step already in
  flight finishes, atomically. A suspension keeps no letter: the events
  wait. See docs/design/bus-interface.md §6.1.

  @handler_suspension
  @C-1173
  Scenario: Resuming a halt lets the handler run again while its parked streams stay parked
    # A resume is for the operator who has mended the cause and need not
    # clear every letter first; each parked stream still waits for its own.
    Given a projector "OrderSummary" of aggregate "order" whose failure setting is PARK and whose park bound is 1
    And "OrderSummary" has stream order "order-1" parked by a letter
    And "OrderSummary" was halted by a failure on order "order-2" past its park bound, kept as a letter
    And order "order-3" recorded OrderPlaced while it was halted
    When an operator resumes the halt of "OrderSummary"
    Then "OrderSummary" is not halted
    And "OrderSummary" projects the OrderPlaced event of order "order-3"
    And the streams order "order-1" and order "order-2" stay parked, each until its own letter is cleared

  @handler_suspension
  @C-1174
  Scenario: A handler resumed with as many streams parked as its bound halts again at its next failure
    # The bound measures systemic failure; a resume is no fresh allowance,
    # or parked streams would grow without limit across resumes.
    Given a projector "OrderSummary" of aggregate "order" whose failure setting is PARK and whose park bound is 1
    And "OrderSummary" was halted past its park bound and then resumed, with streams order "order-1" and order "order-2" parked
    And "OrderSummary"'s business code fails INTERNAL on the OrderPlaced event of order "order-3"
    When "OrderSummary" is handed the OrderPlaced event of order "order-3"
    Then "OrderSummary" is halted, and an alert is raised naming the park bound

  @handler_suspension
  @C-1175
  Scenario: Resuming a handler that is not halted is refused
    # There is no halt to lift: the operator is told so, by key.
    Given a projector "OrderSummary" of aggregate "order" that is not halted
    When an operator resumes the halt of "OrderSummary"
    Then the operation fails FAILED_PRECONDITION with reason ANGZARR_REASON_HANDLER_NOT_HALTED and arg component "OrderSummary"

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
  @C-1177
  Scenario: A suspension of an aggregate stops every stream of that domain
    # The whole domain waits for the handler; its other sources flow.
    Given a projector "AuditLog" of aggregates "order" and "payment"
    And an operator suspended "AuditLog" at aggregate "order"
    When order "order-1" and order "order-2" each record OrderPlaced, and payment "pay-1" records PaymentReceived
    Then no event of aggregate "order" is handed to "AuditLog"
    And "AuditLog" projects the PaymentReceived event of payment "pay-1"

  @handler_suspension
  @C-1178
  Scenario Outline: Events backlogged before a suspension are not handled while it holds, and run in order after its resume
    # The owner: "explicit halt should prevent queued/backlogged events
    # from processing as well". A suspension takes effect at once on
    # everything not yet handled, wherever it waits.
    Given a projector "OrderSummary" of aggregate "order"
    And order "order-1" recorded OrderPlaced, OrderConfirmed and OrderShipped, <where> before "OrderSummary" handled any of them
    When an operator suspends "OrderSummary" at order "order-1"
    Then none of the three events is handed to "OrderSummary" while the suspension holds
    And after an operator resumes that suspension, "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped of order "order-1", in that order

    Examples:
      | where                                                     |
      | queued for "OrderSummary"                                 |
      | read ahead by "OrderSummary"'s subscription               |
      | waiting in "OrderSummary"'s catch-up pass                 |

  @handler_suspension
  @C-1179
  Scenario: A step in flight when a suspension lands finishes, atomically
    # A cancelled step would only run again at the resume, and its business
    # code may already have acted; it lands whole, or not at all.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose step on the OrderPlaced event of order "order-1" is running
    And order "order-1" recorded OrderConfirmed after OrderPlaced
    When an operator suspends "OrderToInventory" at order "order-1"
    Then the step on OrderPlaced finishes, its outputs and its position past OrderPlaced written together
    And the suspension is answered only once that step has finished
    And the OrderConfirmed event is not handed to "OrderToInventory" while the suspension holds

  @handler_suspension
  @C-1180
  Scenario Outline: A suspension is not lifted by clearing letters or by resuming a halt
    # A suspension is commanded, and only its explicit resume revokes it.
    Given a projector "OrderSummary" of aggregate "order" whose stream order "order-1" is parked at its OrderPlaced event, its letter unreplayed
    And order "order-1" recorded OrderConfirmed after OrderPlaced
    And an operator suspended "OrderSummary" at order "order-1"
    When <action>
    Then <outcome>
    And "OrderSummary" is still suspended at order "order-1", and OrderConfirmed is not handed to it

    Examples:
      | action                                     | outcome                                                                  |
      | the letter is replayed                     | the replay is recorded PENDING, and nothing is delivered to "OrderSummary" |
      | the letter is deleted                      | the letter is deleted and the stream is no longer parked                  |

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
      | command                                                     | status              | reason                                  |
      | resumes the suspension of "OrderSummary" at order "order-1"  | NOT_FOUND           | ANGZARR_REASON_SUSPENSION_NOT_FOUND     |
      | suspends "OrderSummary" at aggregate "payment"               | FAILED_PRECONDITION | ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD  |
