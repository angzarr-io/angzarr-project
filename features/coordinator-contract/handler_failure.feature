Feature: Handler failure - an event handler's own failure is skipped, parked or halted
  Every served event handler, a projector, a policy or a process manager,
  has one setting for its own failures, on_handler_failure (the owner's ruling of
  2026-12-14, decision 14.163): its fatal bug, its retryable failure at the
  retry cap, its malformed output, and its refusal callback's failure. The
  retry policy applies first; the setting says what happens once the
  failure is dead-lettered and alerted:

  - SKIP moves the position past the failed event;
  - PARK, the default, parks that stream, a mark the coordinator keeps
    beside its position: its later events are dropped as they arrive,
    while the handler's other streams flow, until a replay of the letter
    lands or the letter is deleted, when the stream is caught up from its
    position, in order (decision 14.168);
  - HALT stops the whole handler until every letter holding it is
    replayed or deleted: a halt clears itself, and no operator resumes
    it.

  A handler may park at most its park bound of streams (100 by default);
  a failure past it halts the handler, since so many failures at once are
  systemic. A halt is held in the runtime's memory: after a restart it is
  re-derived from the streams still parked, which the position store
  keeps (decisions 14.165 and 14.168). Two failures are never held, whatever the setting: an input
  that does not decode, because bad parsing never retries, and a failure
  of the destination of a command or fact the handler sent, which is the
  destination's and moves the sender past while it reports undelivered.
  Only the runtime answers INVALID_ARGUMENT and ABORTED: a component's own
  is its bug. A handler run inline, fed by a bus its caller's call drives,
  is not retried and ignores its setting while sync, the setting applying
  once it is served: a permanent failure is dead-lettered and its work
  left owed, run at its stream's next event, a replay of its letter or the
  next start, the position deciding once (decision 14.171;
  delivery_configurations.feature). See docs/design/bus-interface.md §6,
  policies.md §4 and §5, and command-handling.md §3.

  @handler_failure
  @C-1157
  Scenario: A handler set to skip moves past the event it failed on
    # SKIP is the one mode in which a handler's own failure leaves its
    # stream flowing at once: the letter is the record to replay.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is SKIP
    And "OrderToInventory"'s business code fails INTERNAL on the OrderPlaced event of order "order-1"
    And order "order-1" records OrderPlaced and then OrderConfirmed
    When "OrderToInventory" is handed the events of order "order-1"
    Then the OrderPlaced event is dead-lettered as rejected_events, and an alert is raised
    And the policy "OrderToInventory"'s position on order "order-1" passes the OrderPlaced event
    And the policy is handed the OrderConfirmed event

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
      | operator action                                         | outcome                                                                                                                    |
      | the letter is deleted                                   | "OrderSummary"'s position on order "order-1" passes the OrderPlaced event without projecting it, and it projects OrderConfirmed |
      | the letter is replayed and the replay is recorded failed | the stream order "order-1" stays parked, and OrderConfirmed is not handed to "OrderSummary"                                |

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
  Scenario Outline: A halted handler runs again only once every letter holding it is cleared
    # No resume call: the letters are the record of what stopped it, and
    # clearing the last of them is the operator's signal.
    Given a policy "OrderToInventory" whose failure setting is PARK and whose park bound is 1, its stream order "order-3" parked by a letter
    And "OrderToInventory" was halted by a failure on order "order-1" past its park bound, kept as a letter
    And order "order-2" recorded OrderPlaced while it was halted
    When <cleared>
    Then <outcome>

    Examples:
      | cleared                                                                  | outcome                                                                                         |
      | the letter for order "order-1" is replayed and the replay is recorded applied | "OrderToInventory" stays halted, and the OrderPlaced event of order "order-2" is not handed to it |
      | both letters are replayed and each replay is recorded applied            | "OrderToInventory" runs again, and it is handed the OrderPlaced event of order "order-2"          |
      | both letters are deleted                                                 | "OrderToInventory" runs again, and it is handed the OrderPlaced event of order "order-2"          |

  @handler_failure
  @C-1206
  Scenario Outline: After a restart a handler is halted again while its letters still call for it
    # The halt is the runtime's memory, never stored: a restart re-derives
    # it from the letters that hold the handler, so a halt the letters
    # still justify survives the restart.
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
  Scenario: A restart lifts a park-bound halt once the letters left are within the bound
    # The owner accepts it: the bound measures failures at once, and the
    # letters left are within it, each still parking its own stream.
    Given a policy "OrderToInventory" whose failure setting is PARK and whose park bound is 1
    And "OrderToInventory" was halted past its park bound, with only the letter of order "order-1" still holding it
    And order "order-9" recorded OrderPlaced while it was halted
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
  Scenario Outline: A trigger that does not decode is dead-lettered once and moved past, whatever the setting
    # Bad parsing never retries: a held trigger would be handed again and
    # fail again for ever, so it parks nothing and halts nothing.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is <setting>
    And order "order-1" records an OrderPlaced event whose payload does not decode, and then OrderConfirmed
    When "OrderToInventory" is handed the events of order "order-1"
    Then exactly one dead letter holds the OrderPlaced event, its reason ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event"
    And the policy "OrderToInventory"'s position on order "order-1" passes the OrderPlaced event, which is not handed to it again
    And the policy is handed the OrderConfirmed event
    And "OrderToInventory" has no parked stream and is not halted

    Examples:
      | setting |
      | SKIP    |
      | PARK    |
      | HALT    |

  @handler_failure
  @C-1166
  Scenario Outline: A command its destination fails on moves the sender past, which reports undelivered
    # The destination's failure is not the sender's: the letter is for the
    # destination's operators, and the sender did nothing wrong.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is <setting>, whose business code answers an OrderPlaced event with a ReserveStock command for "inventory" "inv-7"
    And <destination failure>
    And order "order-1" records OrderPlaced and then OrderConfirmed
    When "OrderToInventory" is handed the events of order "order-1"
    Then the ReserveStock command is dead-lettered as rejected_command with reason <reason>, and an alert is raised
    And the OrderPlaced event is not dead-lettered
    And the policy "OrderToInventory"'s position on order "order-1" passes the OrderPlaced event, and the policy is handed the OrderConfirmed event
    And "OrderToInventory" reports undelivered, with 1 undelivered output, and is not halted

    Examples:
      | setting | destination failure                                                                         | reason                                  |
      | PARK    | "inventory"'s business process fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR  |
      | HALT    | "inventory"'s business process answers every ReserveStock command with an event its emits does not list | ANGZARR_REASON_UNDECLARED_EVENT         |
      | PARK    | "inventory"'s business process cannot be reached until the retry cap                      | the retryable key it was answered       |
      | HALT    | every write of the ReserveStock command loses its race until the race re-run cap           | ANGZARR_REASON_RETRY_CAP_EXHAUSTED      |

  @handler_failure
  @C-1456
  Scenario Outline: A write the store refuses for its size is the component's bug, not retried
    # Decision 14.189: the same bytes are refused every time, so a retry
    # would only delay the letter.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is <setting>, whose answer to an OrderPlaced event is larger than the store takes
    When order "order-1" records OrderPlaced and then OrderConfirmed
    Then the policy is handed the OrderPlaced event once, and nothing of its answer is saved or sent
    And the OrderPlaced event is dead-lettered as rejected_events, and an alert is raised
    And <what follows>
    And the runtime reports its store writable

    Examples:
      | setting | what follows                                        |
      | SKIP    | the policy is handed the OrderConfirmed event       |
      | PARK    | order "order-1" is parked for "OrderToInventory"    |
      | HALT    | "OrderToInventory" is halted                        |

  @handler_failure
  @C-1167
  Scenario Outline: An output its destination rejects as the sender's own follows the sender's setting
    # A status of the caller's class, an unknown command type or an input
    # not on its stream is the sender's malformed output, so its own
    # failure: the setting applies. Every policy step writes its outputs
    # through the outbox first (decision 14.168), and only a served policy
    # has a setting (decision 14.171), so the stream is parked past the
    # trigger, where the write left the position.
    Given a policy "OrderToInventory" translating from "order" to "inventory" that is served, whose failure setting is PARK
    And "inventory"'s coordinator rejects the policy's ReserveStock command <rejection>
    When an OrderPlaced event is recorded for order "order-1"
    Then the failure is dead-lettered with the destination's reason, and an alert is raised
    And the stream order "order-1" is parked past the OrderPlaced event for "OrderToInventory"

    Examples:
      | rejection                                                           |
      | INVALID_ARGUMENT as malformed                                       |
      | INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE            |
      | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM          |

  @handler_failure
  @C-1168
  Scenario: A failure found after the outbox write parks the stream at the position already past its trigger
    # The outbox write moved the position past the trigger with the
    # outputs; it stays there. PARK is state the coordinator writes when
    # the step fails, at the position as it finds it (decision 14.168), so
    # the stream's later events wait for the letter as they would for a
    # failure found before the write.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is PARK, whose outputs go through the outbox
    And "OrderToInventory" wrote a ReserveStock command for its OrderPlaced trigger on order "order-1" to the outbox, its position past the trigger
    And "inventory"'s coordinator rejects the ReserveStock command INVALID_ARGUMENT as malformed
    And order "order-1" records OrderConfirmed after OrderPlaced
    When the outbox is relayed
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
    # Remapped to INTERNAL, it is a fatal bug: ABORTED from a projector is
    # no longer retried as the runtime's own re-read would be.
    Given a projector "OrderSummary" of aggregate "order" whose failure setting is SKIP, whose business code answers <status> with its own key VIEW_REJECTED
    When an OrderCreated event for "order-1" is delivered to the projector
    Then the handler is attempted once
    And the dead letter's why is the reason arm, code ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, arg cause VIEW_REJECTED and arg cause.status "<status>"

    Examples:
      | status           |
      | INVALID_ARGUMENT |
      | ABORTED          |
