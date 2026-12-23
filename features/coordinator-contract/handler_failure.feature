Feature: Handler failure - an event handler's own failure waits, parked or halted
  A failure that may pass is tried again for as long as it takes, its
  stream waiting and the handler's others going on, unless the host set a
  time limit (decision 14.195). For what cannot pass, every event handler, a
  projector, a policy, a process manager or a reactor, has one setting,
  on_handler_failure (decisions 14.163 and 14.197): its fatal bug, an event
  that does not decode, its malformed output, its refusal callback's
  failure, and a failure at that time limit. The setting says what happens
  once the failure is dead-lettered and alerted. Nothing skips an event: it
  waits until it is handled, or a person moves past it.

  - PARK, the default, parks that stream, a mark the coordinator keeps
    beside its position: its later events are dropped as they arrive,
    while the handler's other streams flow, until a replay of the letter
    lands or the letter is deleted, when the stream is caught up from its
    position, in order (decision 14.168);
  - HALT stops the whole handler while any stream of it is parked, until
    every letter holding it is replayed or deleted: a halt clears itself,
    and no operator resumes it.

  A handler may park at most its park bound of streams (100 by default);
  while more are parked it is halted, since so many failures at once are
  systemic. A halt is never kept apart from the parks: it is read from
  the streams parked, so a handler runs again as soon as they no longer
  call for it, and a restart finds it as it was (decisions 14.165, 14.168
  and 14.176). A failure of the destination of a
  command or fact the handler sent is the destination's: the message is
  sent again until it is answered, and at a time limit it is dead-lettered,
  the sender going on and reporting undelivered.
  Only the runtime answers INVALID_ARGUMENT and ABORTED: a component's own
  is its bug. See docs/design/bus-interface.md §6,
  policies.md §4 and §5, and command-handling.md §3.

  # C-1157 (a handler set to skip moves past the event it failed on) is
  # retired: an event waits until it is handled or a person moves past it
  # (decision 14.197).

  @handler_failure
  @C-1158
  Scenario: A handler left at the default parks the failed stream, and its other streams keep flowing
    # PARK is the default: one bad event holds only its own stream, so the
    # events behind it are not handled out of order, and no other stream
    # waits for it.
    Given a projector "OrderSummary" of aggregate "order" whose failure setting is left at its default
    And "OrderSummary"'s business code fails INTERNAL on the OrderPlaced event of order "order-1"
    And order "order-1" records OrderPlaced and then OrderConfirmed
    And order "order-2" records OrderPlaced
    When "OrderSummary" is handed the events of orders "order-1" and "order-2"
    Then the OrderPlaced event of order "order-1" is dead-lettered as rejected_events, and an alert is raised
    And "OrderSummary"'s position on order "order-1" stays at the OrderPlaced event, and the OrderConfirmed event of order "order-1" is not handed to it
    And "OrderSummary" projects the OrderPlaced event of order "order-2"

  @handler_failure
  @C-1159
  Scenario: A replay of a parked stream's letter that lands releases the stream, and its waiting events run in order
    # The replay is the operator acting: it reaches the parked stream, and
    # once it is recorded applied the stream goes on from where it waited.
    Given a projector "OrderSummary" of aggregate "order" whose stream order "order-1" is parked at its OrderPlaced event, its letter unreplayed
    And order "order-1" recorded OrderConfirmed and then OrderShipped after OrderPlaced
    And "OrderSummary"'s business code was fixed
    When the letter is replayed and the replay is recorded applied
    Then "OrderSummary" projects OrderPlaced, OrderConfirmed and OrderShipped of order "order-1", in that order
    And "OrderSummary"'s position on order "order-1" passes the OrderShipped event

  @handler_failure
  @C-1160
  Scenario Outline: A parked stream stays parked until its letter is cleared
    # Only a replay that lands, or the letter's deletion, releases it; a
    # replay that fails again or is still pending leaves it parked.
    Given a projector "OrderSummary" of aggregate "order" whose stream order "order-1" is parked at its OrderPlaced event, its letter unreplayed
    And order "order-1" recorded OrderConfirmed after OrderPlaced
    When <operator action>
    Then <outcome>

    Examples:
      | operator action                                          | outcome                                                                                                                         |
      | the letter is deleted                                    | "OrderSummary"'s position on order "order-1" passes the OrderPlaced event without projecting it, and it projects OrderConfirmed |
      | the letter is replayed and the replay is recorded failed | the stream order "order-1" stays parked, and OrderConfirmed is not handed to "OrderSummary"                                     |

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
  @C-1508
  Scenario Outline: What arrived while a handler was stopped is handled once it runs again, and no other stream is looked at
    # Decision 14.199: each stream with an event waiting is known, so a
    # release costs what waited, never the number of streams there are.
    Given a policy "OrderToInventory" with a position on each of a million orders
    And "OrderToInventory" was <stopped>, and two of those orders each recorded an event meanwhile
    When <lifted>
    Then "OrderToInventory" is handed the waiting events of those two orders, in each order's sequence, with no later event needed
    And no other order's stream is read

    Examples:
      | stopped                          | lifted                                                          |
      | halted by a failure              | every letter holding it is replayed and recorded applied        |
      | suspended at aggregate "order"   | an operator resumes that suspension                             |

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
  @C-1165
  Scenario Outline: An event that does not decode is a failure like any other, held by the handler's setting
    # Decision 14.197: an event passed because one build could not read it
    # is a gap nobody asked for. The same bytes would fail again, so it is
    # not tried again by itself; a build that reads them, and a replay,
    # handle it.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is <setting>
    And order "order-1" records an OrderPlaced event whose payload does not decode, and then OrderConfirmed
    When "OrderToInventory" is handed the events of order "order-1"
    Then exactly one dead letter holds the OrderPlaced event, its reason ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event", and an alert is raised
    And the policy "OrderToInventory"'s position on order "order-1" stays at the OrderPlaced event
    And <what follows>, and the OrderConfirmed event is not handed to it

    Examples:
      | setting | what follows                                     |
      | PARK    | order "order-1" is parked for "OrderToInventory" |
      | HALT    | "OrderToInventory" is halted                     |

  @handler_failure
  @C-1483
  Scenario: Bytes a broker damaged are not taken for the event's own
    # Decision 14.197: what was stored is the event; only its bytes there
    # can call it undecodable.
    Given a policy "OrderToInventory" translating from "order" to "inventory", its events carried by a broker
    And the OrderPlaced event of order "order-1" is stored whole, and the broker's copy of it does not decode
    When the broker delivers it
    Then "OrderToInventory" is handed the OrderPlaced event as it is stored
    And nothing is dead-lettered

  @handler_failure
  @C-1166
  Scenario Outline: A command its destination fails on is sent again until it is answered, and the sender's setting never applies
    # Decision 14.195: the destination's failure is not the sender's, and
    # something outside may mend it, so nothing is given up and nothing is
    # lost; one alert says that it waits.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is <setting>, whose business code answers an OrderPlaced event with a ReserveStock command for "inventory" "inv-7"
    And no time limit is set for it
    And <destination failure>
    When order "order-1" records OrderPlaced
    Then the ReserveStock command is sent again under the same command_id, after delays that grow to at most two minutes, and is not dead-lettered
    And exactly one alert is raised, and "OrderToInventory" reports degraded and neither halted nor undelivered
    And once <mended>, "inventory" "inv-7" records the ReserveStock command once, and "OrderToInventory" reports no condition

    Examples:
      | setting | destination failure                                                                                                         | mended                               |
      | PARK    | "inventory"'s business process fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | "inventory"'s business code is fixed |
      | HALT    | "inventory"'s business process answers every ReserveStock command with an event its emits does not list                     | "inventory"'s business code is fixed |
      | PARK    | "inventory"'s business process cannot be reached                                                                            | it is reached                        |
      | HALT    | every write of the ReserveStock command loses its race until the race re-run cap                                            | a write lands                        |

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
  @C-1485
  Scenario: A handler's own failure that may pass is tried for as long as it takes, and only its stream waits
    # Decision 14.195: giving up by itself would dead-letter good events
    # because something was away for a while.
    Given a projector "OrderSummary" of aggregate "order" with no time limit set
    And "OrderSummary" fails UNAVAILABLE on every event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then "OrderSummary" projects the OrderPlaced event of order "order-2"
    And it is handed the OrderPlaced event of order "order-1" again and again, after delays that grow to at most two minutes, and nothing is dead-lettered
    And exactly one alert is raised, and "OrderSummary" reports degraded, naming the stream order "order-1" held and not parked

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
  @C-1487
  Scenario Outline: A message to a stream that is over holds nothing up
    # Decision 14.195: a purged stream or an ended edition takes nothing
    # more, ever, so waiting for it would stop the sender for good.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is HALT
    And the "inventory" stream "inv-7" is over in <edition>: it was <ended>
    And order "order-1" records, in <edition>, OrderPlaced and then OrderConfirmed, and "OrderToInventory" answers OrderPlaced with a <message> for "inv-7"
    When "OrderToInventory" is handed the events of order "order-1"
    Then <outcome>
    And "OrderToInventory" is handed the OrderConfirmed event, and is not halted

    Examples:
      | edition         | ended  | message              | outcome                                                                                       |
      | main            | purged | ReserveStock command | the command is dead-lettered with reason ANGZARR_REASON_STREAM_PURGED, and an alert is raised |
      | main            | purged | OrderShipped fact    | the fact is logged and skipped, and nothing is dead-lettered                                  |
      | edition "trial" | ended  | ReserveStock command | the command is dead-lettered with reason ANGZARR_REASON_EDITION_ENDED, and an alert is raised |
      | edition "trial" | ended  | OrderShipped fact    | the fact is logged and skipped, and nothing is dead-lettered                                  |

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
  @C-1526
  Scenario: A message that makes its target write more than its store takes waits for the target to be mended
    # Decision 14.207: one rule for every bug of a destination's. A letter
    # at once would let later messages arrive although this one did not.
    Given a policy "OrderToInventory" translating from "order" to "inventory", whose outputs are sent directly
    And "inventory" answers its ReserveStock command with more than its store takes
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then the command is sent again with a growing delay, and nothing is dead-lettered
    And "OrderToInventory" is not handed OrderConfirmed, and holds order "order-1", waiting for aggregate "inventory"
    When a new build of "inventory" answers the command with what its store takes
    Then the command is applied once, and "OrderToInventory" is handed OrderConfirmed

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
