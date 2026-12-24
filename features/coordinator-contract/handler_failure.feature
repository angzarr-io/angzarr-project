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
  Scenario Outline: An output its destination rejects as the sender's own is the sender's bug
    # A status of the caller's class, an unknown command type or an input
    # not on its stream is the sender's malformed output, so its own
    # failure: the message is never sent again, and its event waits.
    # Sent directly, it is found before the position moves, so the stream
    # is parked at the trigger (decision 14.194).
    Given a policy "OrderToInventory" translating from "order" to "inventory", whose outputs are sent directly
    And "inventory"'s coordinator rejects the policy's ReserveStock command <rejection>
    When an OrderPlaced event is recorded for order "order-1"
    Then the failure is dead-lettered with the destination's reason, and an alert is raised
    And the stream order "order-1" is parked at the OrderPlaced event for "OrderToInventory"

    Examples:
      | rejection                                                           |
      | INVALID_ARGUMENT as malformed                                       |
      | INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE            |
      | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM          |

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
  Rule: While a handler is stuck on an event, it is given no later event of that stream, until the event is handled, a person has the handler skip it, or the stream is wiped; all its other streams go on

    Order matters more than progress, and no failure may stop a whole handler. A
    bug leaves a dead letter, a record of the failed event for a person.
    Replaying it handles the event; deleting it has the handler skip the event.
    An event that is still tried again has no letter, and a person can have the
    handler skip it too. The event itself is never deleted, but by a wipe: the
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
    When the letter is replayed and the replay is recorded applied
    Then "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped of order "order-1", in that order, with no further event of it arriving

  @handler_failure
  @C-1160
  Scenario Outline: A person has the handler skip an event, and a replay that fails moves nothing
    Given a projector "OrderSummary" of aggregate "order" stuck on the OrderPlaced event of order "order-1", <why it waits>
    And order "order-1" recorded OrderConfirmed after it
    When <operator action>
    Then <outcome>

    Examples:
      | why it waits                         | operator action                                          | outcome                                                                       |
      | its letter kept                      | the letter is deleted                                    | "OrderSummary" projects OrderConfirmed, and never OrderPlaced                 |
      | still tried again and with no letter | a person has "OrderSummary" skip the event               | "OrderSummary" projects OrderConfirmed, and is never handed OrderPlaced again |
      | its letter kept                      | the letter is replayed and the replay is recorded failed | an alert is raised, and OrderConfirmed is not handed to "OrderSummary"        |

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

    An outage ends by itself, and giving up would lose an event. Repeating a bug
    repeats its harm, for nothing. The same holds for the handler's own failure
    and for that of the target of a message it sent. Business code
    may crash or hang for ever on one event: every failed try alerts, so nobody
    misses it. A failure that nothing explains is a bug. A target stream that is over gives an answer, not a failure:
    BUS-ORDER-003.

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
      | fault                               |
      | answers UNAVAILABLE                 |
      | crashes                             |
      | does not answer before its deadline |

  @handler_failure
  @C-1166
  Scenario Outline: A message its target cannot take now is sent again until it is answered
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs <composition>, that answers OrderPlaced with a <message> for "inventory" "inv-7" and OrderShipped with a command for "shipping"
    And <target>
    When order "order-1" records OrderPlaced
    Then the <message> is sent again under the same id, after delays that grow to at most two minutes, an alert raised at every try that fails once the few quick ones are spent, and nothing is dead-lettered
    And "OrderToInventory" reports degraded and not undelivered, and neither its business code nor its refusal callback is asked meanwhile
    And its position <position> the OrderPlaced event meanwhile, and when order "order-2" records OrderShipped, "shipping" handles the command that answers it
    And once <mended>, "inventory" "inv-7" records it once, "OrderToInventory"'s position is past the OrderPlaced event, and it reports no condition

    Examples:
      | message                     | composition                   | position        | target                                                                                   | mended             |
      | ReserveStock command        | sent directly                 | does not pass   | "inventory"'s business process cannot be reached                                         | it is reached      |
      | RecordStockHoldRequest fact | sent through a message outbox | is already past | "inventory"'s business process cannot be reached                                         | it is reached      |
      | ReserveStock command        | sent directly                 | does not pass   | the "inventory" component's inbox stays full                                             | it has room        |
      | ReserveStock command        | sent directly                 | does not pass   | the "inventory" component stays stopped                                                  | it is started      |
      | ReserveStock command        | sent directly                 | does not pass   | every write of the ReserveStock command loses its race until the race re-run cap         | a write lands      |
      | ReserveStock command        | sent directly                 | does not pass   | order "order-1" records in edition "what-if", in which "inventory" "inv-7" is not forked | it is forked there |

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
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent directly, that answers OrderPlaced with a <message>
    And "inventory" <bug>
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then the <message> is not sent again, one dead letter in "angzarr.dlq.inventory" holds it as <kept as>, and an alert is raised once
    And "OrderToInventory" is not handed OrderConfirmed, and holds order "order-1", waiting for aggregate "inventory"
    When "inventory"'s business code is fixed and the letter is <cleared>
    Then the <message> is applied <times>, and "OrderToInventory" is handed OrderConfirmed

    Examples:
      | message                     | bug                                                                                                 | kept as                         | cleared  | times |
      | ReserveStock command        | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        | rejected_command                | replayed | once  |
      | RecordStockHoldRequest fact | fails every RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | rejected_fact, with its fact_id | replayed | once  |
      | ReserveStock command        | answers every ReserveStock command with an event its emits does not list                            | rejected_command                | deleted  | never |
      | ReserveStock command        | answers every ReserveStock command with more than its store takes                                   | rejected_command                | replayed | once  |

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
