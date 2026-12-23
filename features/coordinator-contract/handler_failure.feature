Feature: Handler failure - an event handler's own failure waits
  Only the runtime answers INVALID_ARGUMENT and ABORTED: a component's own
  is its bug. See docs/design/bus-interface.md §6, policies.md §4 and §5,
  and command-handling.md §3.

  # C-1157 (a handler set to skip moves past the event it failed on) is
  # retired: an event waits until it is handled or a person moves past it
  # (decision 14.197).

  @handler_failure
  @C-1161
  Scenario: A handler set to halt stops every stream of it on one failure
    # HALT is for a handler that must never run past a failure: every
    # stream waits, not only the one that failed.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is HALT
    And "OrderToInventory"'s business code fails INTERNAL on the OrderPlaced event of order "order-1"
    And order "order-1" records OrderPlaced
    And order "order-2" records OrderPlaced
    When "OrderToInventory" is handed the OrderPlaced event of order "order-1"
    Then the OrderPlaced event of order "order-1" is dead-lettered as rejected_events, and an alert is raised
    And "OrderToInventory" is halted, and no event of order "order-1" or order "order-2" is handed to it

  @handler_failure
  @C-1162
  Scenario Outline: A halted handler runs again once its parked streams no longer call for the halt
    # No resume call and nothing remembered: the halt is read from the
    # streams parked, so the release that brings them back within the
    # bound runs the handler again, the stream still parked waiting on its
    # own letter, and a release that lands nothing keeps it halted.
    Given a policy "OrderToInventory" whose failure setting is PARK and whose park bound is 1, its stream order "order-3" parked by a letter
    And "OrderToInventory" was halted by a failure on order "order-1" past its park bound, kept as a letter
    And order "order-2" recorded OrderPlaced while it was halted
    When <cleared>
    Then <outcome>

    Examples:
      | cleared                                                                       | outcome                                                                                           |
      | the letter for order "order-1" is replayed and the replay is recorded failed  | "OrderToInventory" stays halted, and the OrderPlaced event of order "order-2" is not handed to it |
      | the letter for order "order-1" is replayed and the replay is recorded applied | "OrderToInventory" runs again, and it is handed the OrderPlaced event of order "order-2"          |
      | both letters are replayed and each replay is recorded applied                 | "OrderToInventory" runs again, and it is handed the OrderPlaced event of order "order-2"          |
      | both letters are deleted                                                      | "OrderToInventory" runs again, and it is handed the OrderPlaced event of order "order-2"          |

  @handler_failure
  @C-1206
  Scenario Outline: After a restart a handler is halted again while its parked streams still call for it
    # The halt is read from the streams parked, never kept apart from
    # them: a restart finds what the running runtime found, so a halt the
    # parked streams still call for survives the restart.
    Given a policy "OrderToInventory" whose failure setting is <setting> and whose park bound is 1
    And "OrderToInventory" was halted, with <letters> still holding it
    And order "order-9" recorded OrderPlaced while it was halted
    When the runtime restarts
    Then "OrderToInventory" is halted, and the OrderPlaced event of order "order-9" is not handed to it

    Examples:
      | setting | letters                                                    |
      | HALT    | the letter of order "order-1"                              |
      | PARK    | the letters of order "order-1" and order "order-2"         |

  @handler_failure
  @C-1207
  Scenario: A restart finds running a handler a release brought back within its park bound
    # One rule, running and at a restart: the release that brought the
    # parked streams back within the bound ran the handler again, and a
    # restart neither halts it again nor loses what it was handed, the
    # stream left parked still held by its letter.
    Given a policy "OrderToInventory" whose failure setting is PARK and whose park bound is 1
    And "OrderToInventory" was halted past its park bound, and order "order-9" recorded OrderPlaced while it was halted
    And its letters were then cleared until only the letter of order "order-1" was left
    When the runtime restarts
    Then "OrderToInventory" is not halted, and it is handed the OrderPlaced event of order "order-9"
    And the stream order "order-1" stays parked until its letter is cleared

  @handler_failure
  @C-1163
  Scenario: A failure past the park bound halts the handler
    # Many streams failing at once is systemic, a bad deploy, not bad data:
    # parking each would hide it behind a growing list.
    Given a projector "OrderSummary" of aggregate "order" whose failure setting is PARK and whose park bound is 2
    And "OrderSummary" has streams order "order-1" and order "order-2" parked
    And "OrderSummary"'s business code fails INTERNAL on the OrderPlaced event of order "order-3"
    When "OrderSummary" is handed the OrderPlaced event of order "order-3"
    Then the OrderPlaced event of order "order-3" is dead-lettered as rejected_events
    And "OrderSummary" is halted, and an alert is raised naming the park bound
    And no event of any stream is handed to "OrderSummary"

  @handler_failure
  @C-1164
  Scenario: A park bound of 0 is refused when the configuration is loaded
    # A bound of 0 would halt on every failure, which is HALT's to say.
    When a projector "OrderSummary" is configured with failure setting PARK and park bound 0
    Then the configuration is refused, and "OrderSummary" does not start

  @handler_failure
  @C-1484
  Scenario: At a time limit its host set, a message is given up on and the sender goes on
    # Decision 14.195: a host that would rather lose the order of messages
    # than wait says so, and the letter is the record to send again.
    Given a policy "OrderToInventory" translating from "order" to "inventory", its host's time limit for it reached in seconds
    And "inventory"'s business process cannot be reached
    And order "order-1" records OrderPlaced and then OrderConfirmed, each of which "OrderToInventory" answers with a command for "inventory" "inv-7"
    When the time limit passes for the command caused by OrderPlaced
    Then that command is dead-lettered as rejected_command with the key it was last answered, and an alert is raised
    And the OrderPlaced event is not dead-lettered, and "OrderToInventory" is handed the OrderConfirmed event
    And "OrderToInventory" reports undelivered, with 1 undelivered output, and is not halted

  @handler_failure
  @C-1486
  Scenario Outline: A handler's time limit is refused or read as its host wrote it
    # Decision 14.195: one number, in seconds, with the two ends spelled
    # out so that neither is reached by accident.
    When a projector "OrderSummary" is configured with a time limit of <limit>
    Then <outcome>

    Examples:
      | limit | outcome                                                                        |
      | -1    | a failure of it that may pass is never given up on                             |
      | 0     | a failure of it that may pass is dead-lettered at the first failed attempt     |
      | -2    | the configuration is refused, and "OrderSummary" does not start                |

  @handler_failure
  @C-1456
  Scenario Outline: A write the store refuses for its size is the component's bug, not retried
    # Decision 14.189: the same bytes are refused every time, so a retry
    # would only delay the letter.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is <setting>, whose step writes more than the store takes
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then the policy is handed the OrderPlaced event once, and nothing of its step is saved
    And the OrderPlaced event is dead-lettered as rejected_events with reason ANGZARR_REASON_WRITE_TOO_LARGE, and an alert is raised
    And <what follows>
    And the runtime reports its store writable

    Examples:
      | setting | what follows                                     |
      | PARK    | order "order-1" is parked for "OrderToInventory" |
      | HALT    | "OrderToInventory" is halted                     |

  @handler_failure
  @C-1472
  Scenario: A caller whose command makes a write the store refuses for its size is answered the component's bug
    # Decision 14.200: a key of its own, so nobody looks for a full disk.
    Given an "order" aggregate whose answer to AddItem is larger than the store takes
    When an AddItem command for order "order-1" is sent awaiting the decision
    Then the caller is answered INTERNAL with reason ANGZARR_REASON_WRITE_TOO_LARGE, naming "order" and the stream
    And nothing is persisted, and the runtime reports its store writable

  @handler_failure
  @C-1530
  Scenario: An error too long for the answer that carries it keeps its key, its longest argument shortened
    # Decision 14.210: an answer past what the transport carries would lose
    # its key, or arrive as a failure to be tried again.
    Given the store of the "order" aggregate fails with an error of another library whose text is longer than an answer may carry
    When an AddItem command for order "order-1" is sent awaiting the decision
    Then the caller is answered with the status and the reason that failure always has, every arg named, the library's text shortened
    And the coordinator's log holds that text whole

  @handler_failure
  @C-1167
  Scenario Outline: An output its destination rejects as the sender's own follows the sender's setting
    # A status of the caller's class, an unknown command type or an input
    # not on its stream is the sender's malformed output, so its own
    # failure: the setting applies, and the message is never sent again.
    # Sent directly, it is found before the position moves, so the stream
    # is parked at the trigger (decision 14.194).
    Given a policy "OrderToInventory" translating from "order" to "inventory", whose failure setting is PARK, whose outputs are sent directly
    And "inventory"'s coordinator rejects the policy's ReserveStock command <rejection>
    When an OrderPlaced event is recorded for order "order-1"
    Then the failure is dead-lettered with the destination's reason, and an alert is raised
    And the stream order "order-1" is parked at the OrderPlaced event for "OrderToInventory"

    Examples:
      | rejection                                                           |
      | INVALID_ARGUMENT as malformed                                       |
      | INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE            |
      | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM          |

  @handler_failure
  @C-1168
  Scenario: A failure a message outbox finds parks the stream at the position already past its trigger
    # Through a message outbox the position moved past the trigger in the
    # write that saved the outputs; it stays there. PARK is state the
    # coordinator writes when the step fails, at the position as it finds
    # it (decision 14.168), so the stream's later events wait for the
    # letter as they would for a failure found before the write.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is PARK, whose outputs go through a message outbox
    And "OrderToInventory"'s ReserveStock command for its OrderPlaced trigger on order "order-1" is saved, its position past the trigger
    And "inventory"'s coordinator rejects the ReserveStock command INVALID_ARGUMENT as malformed
    And order "order-1" records OrderConfirmed after OrderPlaced
    When the saved command is sent
    Then the failure is dead-lettered, and an alert is raised
    And the policy "OrderToInventory"'s position on order "order-1" stays past the OrderPlaced event, and the stream is parked there
    And the OrderConfirmed event is not handed to "OrderToInventory" until the letter is cleared

  @handler_failure @runtime_statuses
  @C-1169
  Scenario Outline: A component's own INVALID_ARGUMENT or ABORTED is answered to its caller as the component's bug
    # Only the runtime answers these: INVALID_ARGUMENT would blame the
    # caller for the handler's own decision, and ABORTED would tell it to
    # re-read and decide again. A handler that means bad input refuses
    # with a typed refusal.
    Given an "order" aggregate whose AddItem handler answers <status> with its own key ITEM_REJECTED and arg item "apple"
    When an AddItem command for order "order-1" is sent awaiting the decision
    Then the caller is answered INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And its arg cause is "ITEM_REJECTED", its arg cause.item is "apple" and its arg cause.status is "<status>"
    And nothing is persisted

    Examples:
      | status           |
      | INVALID_ARGUMENT |
      | ABORTED          |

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
  Rule: While a handler is stuck on an event, it is given no later event of that stream, until the event is handled or a person has the handler skip it; all its other streams go on

    Order matters more than progress, and no failure may stop a whole handler. A
    bug leaves a dead letter, a record of the failed event for a person.
    Replaying it handles the event; deleting it has the handler skip the event,
    which itself is never deleted.

  @handler_failure
  @C-1158
  Scenario: The stream a handler failed on waits, and its other streams go on
    Given a projector "OrderSummary" of aggregate "order" whose business code fails INTERNAL on the OrderPlaced event of order "order-1" in the main history
    And order "order-1" records OrderPlaced and then OrderConfirmed, and order "order-2", and order "order-1" in edition "trial", each record OrderPlaced
    When "OrderSummary" is handed the events of all three streams, and the bus delivers the failed event a second time
    Then "OrderSummary" is asked for the failed event once, and exactly one dead letter holds it, as rejected_events
    And "OrderSummary" is not handed the OrderConfirmed event
    And "OrderSummary" projects the OrderPlaced events of the other two

  @handler_failure
  @C-1159
  Scenario: Once the event is handled, the waiting ones follow in order
    Given a projector "OrderSummary" of aggregate "order" stuck on the OrderPlaced event of order "order-1", its letter kept
    And order "order-1" recorded OrderConfirmed and then OrderShipped after it
    And "OrderSummary"'s business code was fixed
    When the letter is replayed and the replay is recorded applied
    Then "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped of order "order-1", in that order, with no further event of it arriving

  @handler_failure
  @C-1160
  Scenario Outline: A person has the handler skip an event, and a replay that fails moves nothing
    Given a projector "OrderSummary" of aggregate "order" stuck on the OrderPlaced event of order "order-1", its letter kept
    And order "order-1" recorded OrderConfirmed after it
    When <operator action>
    Then <outcome>

    Examples:
      | operator action                                          | outcome                                                                          |
      | the letter is deleted                                    | "OrderSummary" projects OrderConfirmed, and never OrderPlaced                    |
      | the letter is replayed and the replay is recorded failed | an alert is raised, and OrderConfirmed is not handed to "OrderSummary"           |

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
  Rule: A failure that says it can pass is tried again, with growing pauses, until it succeeds; any other, an unexplained one included, is a bug: it is not tried again, and waits for a person

    An outage ends by itself, and giving up would lose an event. Repeating a bug
    repeats its harm, for nothing. The same holds for the handler's own failure
    and for that of the target of a message it sent. Business code
    that crashes or hangs on the same event again and again has a bug.

  @handler_failure
  @C-1485
  Scenario: A handler that cannot answer now is tried until it does
    Given a projector "OrderSummary" of aggregate "order" that answers UNAVAILABLE on every event of order "order-1"
    When order "order-1" records OrderPlaced
    Then "OrderSummary" is handed the event again a few times at once, each failed try logged
    And then again and again, after delays that grow to at most two minutes, an alert raised at every try that fails, and nothing is dead-lettered
    And "OrderSummary" reports degraded, naming the stream order "order-1" held and not parked
    And once it can answer, it projects the OrderPlaced event once, and reports no condition

  @handler_failure
  @C-1533
  Scenario Outline: Business code that dies on the same event again and again waits for a person
    Given a projector "OrderSummary" of aggregate "order" whose business code <fault> each time it is handed the OrderPlaced event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then after a few tries "OrderSummary" is not handed that event again, exactly one dead letter holds it, and an alert is raised
    And "OrderSummary" projects the OrderPlaced event of order "order-2"

    Examples:
      | fault                                 |
      | crashes its process                   |
      | does not answer before its deadline   |

  @handler_failure
  @C-1166
  Scenario Outline: A message its target cannot take now is sent again until it is answered
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent directly, that answers OrderPlaced with a <message> for "inventory" "inv-7"
    And <target>
    When order "order-1" records OrderPlaced
    Then the <message> is sent again under the same id, after delays that grow to at most two minutes, an alert raised at every try that fails once the stream is stuck, and nothing is dead-lettered
    And "OrderToInventory" reports degraded and not undelivered, and neither its business code nor its refusal callback is asked meanwhile
    And once <mended>, "inventory" "inv-7" records it once, "OrderToInventory"'s position passes the OrderPlaced event, and it reports no condition

    Examples:
      | message              | target                                                                            | mended                       |
      | ReserveStock command | "inventory"'s business process cannot be reached                                  | it is reached                |
      | RecordStockHoldRequest fact | "inventory"'s business process cannot be reached                           | it is reached                |
      | ReserveStock command | the "inventory" component's inbox stays full                                      | it has room                  |
      | ReserveStock command | the "inventory" component stays stopped                                           | it is started                |
      | ReserveStock command | every write of the ReserveStock command loses its race until the race re-run cap  | a write lands                |
      | ReserveStock command | order "order-1" records in edition "what-if", in which "inventory" "inv-7" is not forked | it is forked there    |

  @handler_failure
  @C-1165
  Scenario Outline: A failure that does not say it can pass is not tried again
    Given a policy "OrderToInventory" translating from "order" to "inventory"
    And <failure> on the OrderPlaced event of order "order-1", which records OrderConfirmed after it
    When "OrderToInventory" is handed the events of order "order-1"
    Then exactly one dead letter holds the OrderPlaced event, its reason <reason>, its retry_count 0, and an alert is raised once
    And "OrderToInventory"'s business code is asked for the event <times>, and never for OrderConfirmed

    Examples:
      | failure                                                                               | reason                                                           | times    |
      | the payload does not decode, in the store's own copy either,                          | ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event"         | not once |
      | its business code fails INTERNAL with the cause UNKNOWN_EVENT_VERSION                 | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR with arg cause UNKNOWN_EVENT_VERSION | once     |
      | its business code fails UNKNOWN, giving no cause,                                     | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR                           | once     |

  @handler_failure
  @C-1526
  Scenario Outline: A message whose target has a bug waits for a person
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent directly, that answers OrderPlaced with a ReserveStock command
    And "inventory" <bug>
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then the command is not sent again, one dead letter holds it as rejected_command, and an alert is raised once
    And "OrderToInventory" is not handed OrderConfirmed, and holds order "order-1", waiting for aggregate "inventory"
    When "inventory"'s business code is fixed and the letter is replayed
    Then the command is applied once, and "OrderToInventory" is handed OrderConfirmed

    Examples:
      | bug                                                                                        |
      | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | answers every ReserveStock command with an event its emits does not list                   |
      | answers every ReserveStock command with more than its store takes                          |
