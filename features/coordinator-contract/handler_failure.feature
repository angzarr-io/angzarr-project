Feature: Handler failure - an event handler's failure leaves a letter
  Only the runtime answers INVALID_ARGUMENT and ABORTED: a component's own
  is its error. See docs/design/bus-interface.md §6, policies.md §4 and §5,
  and command-handling.md §3.

  # C-1157 (a handler set to skip moves past the event it failed on) is
  # retired: an event is tried again until it is handled or an operator skips it
  # (decision 14.197).

  @handler_failure
  @C-1456
  Scenario: A write the store refuses for its size is the component's error, not retried
    # Decision 14.189: the same bytes are refused every time, so a retry
    # would only delay the letter.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose step writes more than the store takes
    When order "order-1" records OrderPlaced
    Then the policy is handed the OrderPlaced event once, and nothing of its step is saved
    And the OrderPlaced event is dead-lettered as rejected_events with reason ANGZARR_REASON_WRITE_TOO_LARGE, and an alert is raised
    And the runtime reports its store writable

  @handler_failure @runtime_statuses
  @C-1170
  Scenario Outline: An event handler's own INVALID_ARGUMENT or ABORTED is a permanent failure, never retried
    # Remapped to INTERNAL, it is a permanent failure: an ABORTED of a projector's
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
  Rule: When a handler fails on an event, it is given no later event of that stream until that one is handled, an operator has the handler skip it, or the stream is deleted; all its other streams go on

    Order matters more than progress, and no failure may stop a whole
    handler. The handler's place stays before the failed event, so whatever
    makes the bus look at the stream again, a new event, a replay, a
    catch-up, brings that event first. A skip is final. Sent directly, the
    event's undelivered messages are skipped with it. The event itself is
    never deleted, but with its whole stream: the handler is then given the
    delete, and nothing more of that stream (C-0772, C-1347).

  @handler_failure
  @C-1158
  Scenario: The stream a handler failed on goes no further, and its other streams go on
    Given a projector "OrderSummary" of aggregate "order" whose business code fails INTERNAL on the OrderPlaced event of order "order-1"
    When order "order-1" records OrderPlaced, order "order-2" records OrderPlaced, and order "order-1" then records OrderConfirmed
    Then "OrderSummary" is handed the OrderPlaced event of order "order-1" again for OrderConfirmed, and never OrderConfirmed
    And exactly one dead letter holds that event, as rejected_events, its source_component "OrderSummary", counted twice, an alert raised each time
    And "OrderSummary" projects the OrderPlaced event of order "order-2"

  @handler_failure
  @C-1159
  Scenario Outline: Whatever has the stream looked at again, the failed event comes first and the later ones follow
    Given a projector "OrderSummary" of aggregate "order" that failed on the OrderPlaced event of order "order-1", its letter kept
    And order "order-1" recorded OrderConfirmed after it
    And "OrderSummary"'s business code was fixed
    When <cause>
    Then "OrderSummary" projects <events> of order "order-1", in that order, each once
    And the letter is flagged as processed, and stays until it is deleted

    Examples:
      | cause                                                      | events                                       |
      | the letter is replayed                                     | OrderPlaced and OrderConfirmed               |
      | the operator asks for "OrderSummary" to be caught up on it | OrderPlaced and OrderConfirmed               |
      | order "order-1" records OrderShipped                       | OrderPlaced, OrderConfirmed and OrderShipped |

  @handler_failure
  @C-1160
  Scenario Outline: Only a skip moves the handler past an event it has not handled
    Given a projector "OrderSummary" of aggregate "order" that failed on the OrderPlaced event of order "order-1", its letter kept
    And order "order-1" recorded OrderConfirmed after it
    When <operator action>
    Then <outcome>

    Examples:
      | operator action                                        | outcome                                                                                                    |
      | the operator has "OrderSummary" skip the event         | "OrderSummary" projects OrderConfirmed, and is never handed OrderPlaced again                              |
      | the letter is deleted                                  | "OrderSummary" is handed nothing, and at the order's next event OrderPlaced first                          |
      | the letter is replayed, and "OrderSummary" fails again | the letter counts one failure more, an alert is raised, and OrderConfirmed is not handed to "OrderSummary" |

  @catch_up @remote_source
  @C-1519
  Scenario: An event that cannot be upcast stops one stream of a handler in another process
    Given a projector "OrderArchive" of aggregate "order" run by another process, fed by the stream of the coordinator that holds "order"
    And an event of order "order-1" cannot be upcast where it is held
    When that event is committed, and then an event of order "order-2"
    Then "OrderArchive" is handed the event of order "order-2"
    And its letter names that event of order "order-1", and no later event of that order is handed to it
    And its connection to the coordinator was not dropped

  @BUS-STUCK-002
  Rule: A permanent failure leaves a letter at once, and a failure that can pass, a crash or a hang included, after a few tries; nothing then tries it again by itself, unless its platform has such letters put back by age, but the stream's next event, or an operator, has the failed event given first

    A short outage ends within the few tries. Repeating a permanent failure repeats its
    harm, for nothing. Waiting longer would need saved work and a schedule;
    the stream's next event mends the rest. The same holds for the handler's
    own failure and for that of the target of a message it sent. An
    exception that nobody caught is a crash. A failure that nothing explains
    is a permanent failure. If the logic ends the whole process, nothing is saved: C-1479.
    A target stream that is over gives an answer, not a failure:
    BUS-ORDER-003.

  @handler_failure
  @C-1485
  Scenario Outline: A handler that cannot answer now is tried a few times, and again at the stream's next event
    Given a projector "OrderSummary" of aggregate "order", set to three tries, that <fault> each time it is handed an event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then "OrderSummary" is handed the event of order "order-1" three times in quick succession, each failed try logged, and then no more
    And one dead letter holds that event with the cause, and an alert is raised once
    And meanwhile "OrderSummary" projects the OrderPlaced event of order "order-2"
    When it can answer, and order "order-1" records OrderConfirmed
    Then it projects OrderPlaced and then OrderConfirmed of order "order-1", each once, and the letter is flagged as processed

    Examples:
      | fault                                                        |
      | answers UNAVAILABLE                                          |
      | crashes, its coordinator living on                           |
      | does not answer before its deadline, in a process of its own |

  @handler_failure
  @C-1538
  Scenario: Logic that hangs in the application's own process is not called again until its call has ended
    Given a projector "OrderSummary" of aggregate "order", in the application's own process, whose call for the OrderPlaced event of order "order-1" runs on past its deadline
    Then a dead letter says so at once, an alert is raised, and "OrderSummary" is not called a second time
    When order "order-1" records OrderConfirmed while that call runs
    Then "OrderSummary" is handed nothing of order "order-1", and the letter counts one failure more
    And meanwhile it projects the events of other orders
    When that call has ended, and order "order-1" records OrderShipped
    Then "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped of it, in that order

  @handler_failure
  @C-1166
  Scenario Outline: A message its target cannot take now is sent again a few times, and then leaves a letter
    Given <handler> of "order", set to three tries, its outputs <composition>, answers OrderPlaced with a <message> for "inventory" "inv-7" and OrderShipped with a command for "shipping"
    And <target>
    When order "order-1" records OrderPlaced
    Then the <message> is sent three times under the same id, and the handler's business code is asked nothing meanwhile, neither for a verdict nor through its refusal callback
    And one dead letter of the handler names "inventory", and an alert is raised once
    And its position <position> the OrderPlaced event, and when order "order-2" records OrderShipped, "shipping" handles the command that answers it
    And once <mended> and the letter is replayed, "inventory" "inv-7" records it once, its position is past the OrderPlaced event, and the letter is flagged as processed

    Examples:
      | handler                       | message                     | composition                   | position        | target                                                                           | mended        |
      | the policy "OrderToInventory" | ReserveStock command        | sent directly                 | does not pass   | "inventory"'s business process cannot be reached                                 | it is reached |
      | the reactor "ShipmentBooker"  | ReserveStock command        | sent directly                 | does not pass   | "inventory"'s business process cannot be reached                                 | it is reached |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | sent through a message outbox | is already past | "inventory"'s business process cannot be reached                                 | it is reached |
      | the policy "OrderToInventory" | ReserveStock command        | sent directly                 | does not pass   | every write of the ReserveStock command loses its race until the race re-run cap | a write lands |

  @handler_failure
  @C-1165
  Scenario Outline: A failure that does not say it can pass is not tried again
    Given a policy "OrderToInventory" translating from "order" to "inventory"
    And <failure> on the OrderPlaced event of order "order-1"
    When "OrderToInventory" is handed that event
    Then exactly one dead letter holds the OrderPlaced event, its reason <reason>, its retry_count 0, and an alert is raised once
    And "OrderToInventory"'s business code is asked for the event <times>

    Examples:
      | failure                                                            | reason                                                                | times    |
      | the payload does not decode, in the store's own copy either,       | ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event"              | not once |
      | its business code fails INTERNAL with its own code LEDGER_MISMATCH | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR with arg cause LEDGER_MISMATCH | once     |
      | its business code fails UNKNOWN, giving no cause,                  | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR                                | once     |

  @handler_failure
  @C-1526
  Scenario Outline: A message whose target fails permanently leaves a letter at once
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent directly, that answers OrderPlaced with a <message> and <another>
    And "inventory" <error>
    When order "order-1" records OrderPlaced
    Then the <message> is not sent again, one dead letter of "OrderToInventory" holds it as <kept as>, and an alert is raised once
    And the letter names aggregate "inventory", and the position of "OrderToInventory" does not pass the event
    When "inventory"'s business code is fixed, the event is <cleared>, and order "order-1" records OrderConfirmed
    Then the <message> is applied <times>, <what became of the other>, and "OrderToInventory" is handed OrderConfirmed

    Examples:
      | message                     | another                                           | error                                                                                               | kept as                         | cleared                                                                 | times | what became of the other                                             |
      | ReserveStock command        | no other                                          | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        | rejected_command                | replayed                                                                | once  | with no other to send                                                |
      | RecordStockHoldRequest fact | no other                                          | fails every RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | rejected_fact, with its fact_id | replayed                                                                | once  | with no other to send                                                |
      | ReserveStock command        | no other                                          | answers every ReserveStock command with an event its emits does not list                            | rejected_command                | skipped                                                                 | never | with no other to send                                                |
      | ReserveStock command        | no other                                          | answers every ReserveStock command with more than its store takes                                   | rejected_command                | replayed                                                                | once  | with no other to send                                                |
      | ReserveStock command        | a command for "shipping", which cannot be reached | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        | rejected_command                | skipped, the operator told first that neither message will ever be sent | never | "shipping" is never sent its command, though it can be reached again |

  @handler_failure
  @C-1168
  Scenario Outline: Through a message outbox, a message that meets a permanent failure holds only what follows it to the same target
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent through a message outbox, that answers OrderPlaced and OrderConfirmed with a ReserveStock command for "inventory" "inv-7" and OrderShipped with one for "inventory" "inv-8"
    And "inventory" answers the command OrderPlaced caused <error>
    When order "order-1" records OrderPlaced, OrderConfirmed and OrderShipped
    Then one dead letter is kept for that command, and an alert is raised
    And "OrderToInventory" is handed all three events, and "inventory" "inv-8" handles its command
    And "inventory" "inv-7" is not sent the command OrderConfirmed caused until that command is <cleared>, and then is, with no further event

    Examples:
      | error                                         | cleared  |
      | INVALID_ARGUMENT, as malformed                | skipped  |
      | INTERNAL, an error of its own that is then fixed | replayed |

  @BUS-STUCK-005
  Rule: If its platform sets an age, the letter of a failure that can pass is put back by itself once its last failure is that old, again and again until its event is handled or its message taken; the letter of a permanent failure never is

    A quiet stream then mends without an operator; an alarm whose target was
    away is not left to one. The letter takes the ordinary way back, as when
    an operator replays it. It is off unless the platform sets an age, for after a
    long outage many letters come back together.

  @handler_failure
  @C-1547
  Scenario Outline: A letter is put back by itself once it is as old as its platform allows, unless a permanent failure left it
    Given a projector "OrderSummary" of aggregate "order", its platform having failures that can pass put back after an hour
    And "OrderSummary" <failure> on the OrderPlaced event of order "order-1", which left a letter, and can handle it now
    When an hour has passed since that failure, and order "order-1" records nothing more
    Then <outcome>

    Examples:
      | failure              | outcome                                                                          |
      | answered UNAVAILABLE | "OrderSummary" projects OrderPlaced, and the letter is flagged as processed      |
      | failed INTERNAL      | "OrderSummary" is handed nothing of order "order-1", and the letter is as it was |
