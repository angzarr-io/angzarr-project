Feature: Handler failure - an event handler's own failure waits
  Only the runtime answers INVALID_ARGUMENT and ABORTED: a component's own
  is its bug. See docs/design/bus-interface.md §6, policies.md §4 and §5,
  and command-handling.md §3.

  # C-1157 (a handler set to skip moves past the event it failed on) is
  # retired: an event waits until it is handled or a person moves past it
  # (decision 14.197).

  @handler_failure
  @C-1456
  Scenario: A write the store refuses for its size is the component's bug, not retried
    # Decision 14.189: the same bytes are refused every time, so a retry
    # would only delay the letter.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose step writes more than the store takes
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then the policy is handed the OrderPlaced event once, and nothing of its step is saved
    And the OrderPlaced event is dead-lettered as rejected_events with reason ANGZARR_REASON_WRITE_TOO_LARGE, and an alert is raised
    And order "order-1" is parked for "OrderToInventory"
    And the runtime reports its store writable

  @handler_failure @runtime_statuses
  @C-1170
  Scenario Outline: An event handler's own INVALID_ARGUMENT or ABORTED is its fatal bug, never retried
    # Remapped to INTERNAL, it is a fatal bug: an ABORTED of a projector's
    # own is not a re-read the runtime would make again.
    Given a projector "OrderSummary" of aggregate "order", whose business code answers <status> with its own key VIEW_REJECTED
    When an OrderCreated event for "order-1" is delivered to the projector
    Then the handler is attempted once
    And the dead letter's why is the reason arm, code ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, arg cause VIEW_REJECTED and arg cause.status "<status>"

    Examples:
      | status           |
      | INVALID_ARGUMENT |
      | ABORTED          |

  @BUS-STUCK-001
  Rule: While a handler is stuck on an event, it is given no later event of that stream, until the event is handled, a person has the handler skip it, or the stream is wiped; all its other streams go on

    Order matters more than progress, and no failure may stop a whole handler. A
    bug leaves a dead letter, a record of the failed event for an operator.
    Replaying it handles the event; deleting it has the handler skip the event.
    An event that is still tried again has no letter, and an operator can have the
    handler skip it too. Sent directly, the event's undelivered messages are skipped
    with it. The event itself is never deleted, but by a wipe: the
    handler is then given the wipe, and nothing older (C-0772, C-1347).

  @handler_failure
  @C-1158
  Scenario: The stream a handler failed on waits, and its other streams go on
    Given a projector "OrderSummary" of aggregate "order" whose business code fails INTERNAL on the OrderPlaced event of order "order-1" in the main history
    And order "order-1" records OrderPlaced and then OrderConfirmed, and order "order-2", and order "order-1" in edition "trial", each record OrderPlaced
    When "OrderSummary" is handed the events of all three streams, and the bus delivers the failed event a second time
    Then "OrderSummary" is asked for the failed event once, and exactly one dead letter holds it, as rejected_events, its source_component "OrderSummary"
    And "OrderSummary" is not handed the OrderConfirmed event
    And "OrderSummary" projects the OrderPlaced events of the other two

  @handler_failure
  @C-1159
  Scenario: Once the event is handled, the waiting ones follow in order
    Given a projector "OrderSummary" of aggregate "order" stuck on the OrderPlaced event of order "order-1", its letter kept
    And order "order-1" recorded OrderConfirmed and then OrderShipped after it
    And "OrderSummary"'s business code was fixed
    When the letter is replayed
    Then "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped of order "order-1", in that order, with no further event of it arriving, and the letter is gone

  @handler_failure
  @C-1160
  Scenario Outline: An operator has the handler skip an event, and a replay that fails moves nothing
    Given a projector "OrderSummary" of aggregate "order" stuck on the OrderPlaced event of order "order-1", <why it waits>
    And order "order-1" recorded OrderConfirmed after it
    When <operator action>
    Then <outcome>

    Examples:
      | why it waits                         | operator action                                        | outcome                                                                                  |
      | its letter kept                      | the letter is deleted                                  | "OrderSummary" projects OrderConfirmed, and never OrderPlaced                            |
      | still tried again and with no letter | the operator has "OrderSummary" skip the event         | "OrderSummary" projects OrderConfirmed, and is never handed OrderPlaced again            |
      | its letter kept                      | the letter is replayed, and "OrderSummary" fails again | an alert is raised, the letter stays, and OrderConfirmed is not handed to "OrderSummary" |

  @catch_up @remote_source
  @C-1519
  Scenario: An event that cannot be upcast holds one stream of a handler in another process
    Given a projector "OrderArchive" of aggregate "order" run by another process, fed by the stream of the coordinator that holds "order"
    And an event of order "order-1" cannot be upcast where it is held
    When that event is committed, and then an event of order "order-2"
    Then "OrderArchive" is handed the event of order "order-2"
    And it is held on order "order-1", at that event
    And its connection to the coordinator was not dropped

  @BUS-STUCK-002
  Rule: A failure that can pass, a crash or a hang included, is tried again, with growing pauses, until it succeeds; any other is a bug: it is not tried again, and waits for a person

    An outage ends by itself, and giving up would lose an event. Repeating a
    bug repeats its harm, for nothing. The same holds for the handler's own
    failure and for that of the target of a message it sent. Business code may
    crash or hang for ever on one event: every failed try alerts. In the
    application's own process a hang is not called a second time while its
    first call runs. If the logic ends the whole process on its first tries,
    nothing was saved yet, and nobody is alerted: C-1479. An exception that
    nobody caught is a crash. A failure that nothing explains is a bug. A
    target stream that is over gives an answer, not a failure: BUS-ORDER-003.

  @handler_failure
  @C-1485
  Scenario Outline: A handler that cannot answer now is tried until it does
    Given a projector "OrderSummary" of aggregate "order", set to three quick tries, that <fault> each time it is handed an event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then "OrderSummary" is handed the event of order "order-1" three times in quick succession, each failed try logged, with no alert
    And then again and again, after delays that grow to at most two minutes, an alert raised at every try that fails, and nothing is dead-lettered
    And meanwhile "OrderSummary" projects the OrderPlaced event of order "order-2", and reports degraded, naming the stream order "order-1" held and not parked
    And once it can answer, it projects the OrderPlaced event of order "order-1" once, and reports no condition

    Examples:
      | fault                                                        |
      | answers UNAVAILABLE                                          |
      | crashes, its coordinator living on                           |
      | does not answer before its deadline, in a process of its own |

  @handler_failure
  @C-1538
  Scenario: Logic that hangs in the application's own process is not called again until its call has ended
    Given a projector "OrderSummary" of aggregate "order", in the application's own process, whose first call for an event of order "order-1" runs on past its deadline
    When order "order-1" and order "order-2" each record OrderPlaced
    Then while that call runs, "OrderSummary" is handed nothing more of order "order-1", and an alert is raised each time a try is due once the few quick ones are spent
    And meanwhile "OrderSummary" projects the OrderPlaced event of order "order-2", and reports degraded, naming the stream order "order-1" held and not parked
    And once that call has ended, "OrderSummary" is handed the event again, projects it, and reports no condition

  @handler_failure
  @C-1166
  Scenario Outline: A message its target cannot take now is sent again until it is answered
    Given <handler> of "order", its outputs <composition>, answers OrderPlaced with a <message> for "inventory" "inv-7" and OrderShipped with a command for "shipping"
    And <target>
    When order "order-1" records OrderPlaced
    Then the <message> is sent again under the same id, after delays that grow to at most two minutes, an alert raised at every try that fails once the few quick ones are spent, and nothing is dead-lettered
    And the handler reports degraded and not undelivered, and its business code is asked nothing meanwhile, neither for a verdict nor through its refusal callback
    And the handler's position <position> the OrderPlaced event meanwhile, and when order "order-2" records OrderShipped, "shipping" handles the command that answers it
    And once <mended>, "inventory" "inv-7" records it once, the handler's position is past the OrderPlaced event, and it reports no condition

    Examples:
      | handler                       | message                     | composition                   | position        | target                                                                                   | mended             |
      | the policy "OrderToInventory" | ReserveStock command        | sent directly                 | does not pass   | "inventory"'s business process cannot be reached                                         | it is reached      |
      | the reactor "ShipmentBooker"  | ReserveStock command        | sent directly                 | does not pass   | "inventory"'s business process cannot be reached                                         | it is reached      |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | sent through a message outbox | is already past | "inventory"'s business process cannot be reached                                         | it is reached      |
      | the policy "OrderToInventory" | ReserveStock command        | sent directly                 | does not pass   | every write of the ReserveStock command loses its race until the race re-run cap         | a write lands      |
      | the policy "OrderToInventory" | ReserveStock command        | sent directly                 | does not pass   | order "order-1" records in edition "what-if", in which "inventory" "inv-7" is not forked | it is forked there |

  @handler_failure
  @C-1165
  Scenario Outline: A failure that does not say it can pass is not tried again
    Given a policy "OrderToInventory" translating from "order" to "inventory"
    And <failure> on the OrderPlaced event of order "order-1", which records OrderConfirmed after it
    When "OrderToInventory" is handed the events of order "order-1"
    Then exactly one dead letter holds the OrderPlaced event, its reason <reason>, its retry_count 0, and an alert is raised once
    And "OrderToInventory"'s business code is asked for the event <times>, and never for OrderConfirmed

    Examples:
      | failure                                                            | reason                                                                | times    |
      | the payload does not decode, in the store's own copy either,       | ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event"              | not once |
      | its business code fails INTERNAL with its own code LEDGER_MISMATCH | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR with arg cause LEDGER_MISMATCH | once     |
      | its business code fails UNKNOWN, giving no cause,                  | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR                                | once     |

  @handler_failure
  @C-1526
  Scenario Outline: A message whose target has a bug waits for an operator
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent directly, that answers OrderPlaced with a <message> and <another>
    And "inventory" <bug>
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then the <message> is not sent again, one dead letter of "OrderToInventory" holds it as <kept as>, and an alert is raised once
    And "OrderToInventory" is not handed OrderConfirmed, and holds order "order-1", waiting for aggregate "inventory"
    When "inventory"'s business code is fixed and the letter is <cleared>
    Then the <message> is applied <times>, <what became of the other>, and "OrderToInventory" is handed OrderConfirmed

    Examples:
      | message                     | another                                           | bug                                                                                                 | kept as                         | cleared                                                                 | times | what became of the other                                             |
      | ReserveStock command        | no other                                          | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        | rejected_command                | replayed                                                                | once  | with no other to send                                                |
      | RecordStockHoldRequest fact | no other                                          | fails every RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | rejected_fact, with its fact_id | replayed                                                                | once  | with no other to send                                                |
      | ReserveStock command        | no other                                          | answers every ReserveStock command with an event its emits does not list                            | rejected_command                | deleted                                                                 | never | with no other to send                                                |
      | ReserveStock command        | no other                                          | answers every ReserveStock command with more than its store takes                                   | rejected_command                | replayed                                                                | once  | with no other to send                                                |
      | ReserveStock command        | a command for "shipping", which cannot be reached | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        | rejected_command                | deleted, the operator told first that neither message will ever be sent | never | "shipping" is never sent its command, though it can be reached again |

  @handler_failure
  @C-1168
  Scenario Outline: Through a message outbox, a message that meets a bug holds only what follows it to the same target
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent through a message outbox, that answers OrderPlaced and OrderConfirmed with a ReserveStock command for "inventory" "inv-7" and OrderShipped with one for "inventory" "inv-8"
    And "inventory" answers the command OrderPlaced caused <bug>
    When order "order-1" records OrderPlaced, OrderConfirmed and OrderShipped
    Then that command is not sent again, one dead letter is kept for it, and an alert is raised
    And "OrderToInventory" is handed all three events, and "inventory" "inv-8" handles its command
    And "inventory" "inv-7" is not sent the command OrderConfirmed caused until the letter is <cleared>, and then is, with no further event

    Examples:
      | bug                                           | cleared  |
      | INVALID_ARGUMENT, as malformed                | deleted  |
      | INTERNAL, a bug of its own that is then fixed | replayed |
