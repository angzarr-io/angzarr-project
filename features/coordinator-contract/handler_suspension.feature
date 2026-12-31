Feature: Handler suspension - what holds a handler back until an operator resumes it
  Suspending by hand is not built now, so the scenarios that need it carry the
  tag for parked work. angzarr's own suspension of a whole handler
  (BUS-STUCK-006), and its resume, are built.

  SuspendStream and SuspendAggregate suspend one event handler at one stream,
  or a whole aggregate, lifted only by its explicit ResumeSuspension. A step already in flight finishes,
  atomically. A suspension writes no dead letter. It is kept in
  the runtime's operational store, beside its positions, so a restart keeps it
  and an export and import carry it (decision 14.165). See
  docs/design/bus-interface.md §6.1.

  @handler_suspension
  @parked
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
  @parked
  @C-1177
  Scenario: A suspension of an aggregate stops every stream of that domain
    # The whole domain waits for the handler; its other sources flow.
    Given a projector "AuditLog" of aggregates "order" and "payment"
    And an operator suspended "AuditLog" at aggregate "order"
    When order "order-1" and order "order-2" each record OrderPlaced, and payment "pay-1" records PaymentReceived
    Then no event of aggregate "order" is handed to "AuditLog"
    And "AuditLog" projects the PaymentReceived event of payment "pay-1"

  @handler_suspension
  @parked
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
  @parked
  @C-1180
  Scenario: An event put back during a suspension waits for the resume
    # A suspension is commanded, and only its explicit resume revokes it.
    Given a projector "OrderSummary" of aggregate "order" that failed on the OrderPlaced event of order "order-1", its dead letter kept
    And an operator suspended "OrderSummary" at order "order-1"
    When the dead letter is put back
    Then the operator is told that it is put back, and it is on the DLQ no more
    And "OrderSummary" is handed nothing, and is still suspended at order "order-1"
    When an operator resumes "OrderSummary" there, and the application is started again
    Then "OrderSummary" is handed the OrderPlaced event of order "order-1"

  # C-1182 (one suspension for every handler of an aggregate) is retired: a
  # suspension names one handler.

  @handler_suspension
  @parked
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

  @MANAGE-RESUME-001
  Rule: A handler that angzarr suspended goes on only when an operator resumes it; it then takes up what it missed on a stream, in order, when that stream next has an event, the program next starts, or an operator asks for it, or sooner on a shared database

    angzarr cannot know whether the cause is gone. The resume itself hands over
    nothing. While the handler is suspended, what it has yet to handle stays noted
    (BUS-RUN-005), so the first start after the resume gives it, or on a
    shared database the look of a copy that stands: C-2597. A failed event
    that is a dead letter with nothing behind it is not among this: neither the resume nor a
    start brings it, as if there had been no suspension (C-1478). One that was put
    back meanwhile waits as any other: C-2623. When it suspends a handler:
    BUS-STUCK-006.

  @handler_suspension
  @C-1905
  Scenario Outline: Nothing but a resume lets a handler go on that angzarr suspended
    Given <handler> of aggregate "order", its platform setting three, which angzarr suspended because it failed INTERNAL on the OrderPlaced events of orders "order-1", "order-2" and "order-3"
    And a corrected release of <handler> runs
    When <what happens>
    Then <handler> is handed nothing, and is still suspended

    Examples:
      | handler                       | what happens                                                                |
      | the projector "OrderSummary"  | order "order-1" and order "order-4" each record an event                    |
      | the projector "OrderSummary"  | an operator puts back the dead letter of order "order-1"                    |
      | the projector "OrderSummary"  | order "order-1" is deleted, so that fewer than three orders have stopped it |
      | the projector "OrderSummary"  | the application is started again                                            |
      | the policy "OrderToInventory" | order "order-1" and order "order-4" each record an event                    |
      | the reactor "ShipmentBooker"  | order "order-1" and order "order-4" each record an event                    |

  @handler_suspension
  @C-1906
  Scenario Outline: One resume frees the whole handler, and it takes up a stream where it stopped
    Given a projector "OrderSummary" of aggregates "order" and "payment", which angzarr suspended after it had failed on the OrderPlaced event of order "order-1" and had handled the PaymentTaken event of payment "pay-1"
    And order "order-1" then recorded OrderConfirmed, and payment "pay-1" PaymentSettled
    And a corrected release of "OrderSummary" runs
    When an operator resumes "OrderSummary", and then <what happens>
    Then it is handed <events>, in that order, each once, and nothing else

    Examples:
      | what happens                                                  | events                                                          |
      | order "order-1" records OrderShipped                          | OrderPlaced, OrderConfirmed and OrderShipped of order "order-1" |
      | the operator puts back the dead letter of order "order-1"     | OrderPlaced and OrderConfirmed of order "order-1"               |
      | the operator asks for it to be caught up on payment "pay-1"   | PaymentSettled of payment "pay-1"                               |

  @handler_suspension
  @C-2287
  Scenario Outline: A resume leaves a quiet stream alone
    # In an application that is alone on its store. With several copies: C-2597.
    Given <handler> of aggregate "order", which angzarr suspended after it had failed on the OrderPlaced event of order "order-1"
    And order "order-2" recorded OrderPlaced while it was suspended
    And a corrected release of <handler> runs
    When an operator resumes <handler>, and neither order records an event
    Then <handler> is not suspended, and is handed nothing
    And the dead letter of order "order-1" is as it was

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @handler_suspension
  @C-2475
  Scenario Outline: What waited during a suspension comes at the first start after the resume
    Given <handler> of aggregate "order", which angzarr suspended after it had failed on the OrderPlaced event of order "order-1", OrderConfirmed being recorded after it
    And order "order-2" recorded OrderPlaced while it was suspended, and a corrected release of <handler> runs
    When an operator resumes <handler>, and the application is then started again, no order recording anything more
    Then <handler> is handed OrderPlaced and then OrderConfirmed of order "order-1", and OrderPlaced of order "order-2", each once

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @handler_suspension
  @C-2477
  Scenario: A dead letter with nothing behind it is brought by neither a resume nor a start
    Given a projector "OrderSummary" of aggregate "order", which angzarr suspended after it had failed on the last event of order "order-1"
    And a corrected release of "OrderSummary" runs
    When an operator resumes "OrderSummary", and the application is then started again
    Then "OrderSummary" is handed nothing of order "order-1", and the dead letter is as it was
    When the dead letter is put back
    Then "OrderSummary" handles that event

  @handler_suspension
  @C-2623
  Scenario: An event put back while its handler is suspended comes at the first start after the resume
    Given a projector "OrderSummary" of aggregate "order", which angzarr suspended after it had failed on the last event of order "order-1"
    And a corrected release of "OrderSummary" runs
    When the dead letter of that event is put back
    Then it is on the DLQ no more, and "OrderSummary" is handed nothing, and is still suspended
    When an operator resumes "OrderSummary", and the application is then started again
    Then "OrderSummary" is handed that event

  @handler_suspension
  @C-2597
  Scenario: With several copies, what waited during a suspension comes by itself after the resume
    Given two copies of an application over one shared database, with the projector "OrderSummary" of aggregate "order", which angzarr suspended
    And order "order-2" recorded OrderPlaced while it was suspended
    When an operator resumes "OrderSummary", no copy is started, and no order records anything more
    Then "OrderSummary" is handed OrderPlaced of order "order-2", once

  @BUS-STUCK-004
  Rule: A person can suspend a handler on one stream, or on all streams of one kind of aggregate; it is given nothing from there until it is resumed, even after a restart, and then everything that waited comes, in order, at each stream's next event or the program's next start, or sooner on a shared database; a caller waiting for it is told at once

    Only an operator may stop more than one stream, and stopping must lose nothing.
    That a caller is told is shown by C-1458, what a start brings after a
    resume by C-2475, and what comes without one on a shared database by C-2597.

  @handler_suspension
  @parked
  @C-1178
  Scenario Outline: Events from before and during a suspension wait, and run in order after its resume, at the next event
    Given a projector "OrderSummary" of aggregate "order"
    And order "order-1" recorded OrderPlaced and OrderConfirmed, <where they stand>
    When an operator suspends "OrderSummary" at <scope>, order "order-1" records OrderShipped, and the runtime is restarted
    Then "OrderSummary" is handed none of the three events while the suspension holds
    And after an operator resumes that suspension, and order "order-1" records OrderDelivered, "OrderSummary" projects OrderPlaced, OrderConfirmed, OrderShipped and OrderDelivered, in that order

    Examples:
      | where they stand                                                                                      | scope             |
      | neither handed to "OrderSummary" yet                                                                  | aggregate "order" |
      | "OrderSummary" failed on OrderPlaced, its dead letter kept, for a cause that passes before the resume | order "order-1"   |

  @handler_suspension
  @parked
  @C-2282
  Scenario: Suspending what is suspended already changes nothing, and says since when it is
    Given a projector "OrderSummary" of aggregate "order", which an operator suspended at order "order-1" at 10:00
    When another operator suspends "OrderSummary" at order "order-1" at 11:00
    Then the operator is told that it is suspended there since 10:00
    And one resume ends the suspension
