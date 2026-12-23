Feature: Policy refusals - a refused command comes back to the policy, which answers it with outputs
  A policy's target refuses a policy's command the way it refuses any
  command: an OK answer whose refused arm carries a TYPED refusal of its own
  aggregate, one of the command's refuses types, and it records nothing
  (decision 14.124). A business refusal is final and never retried. There
  is ONE refusal path (decision 46 #5): the policy's coordinator calls
  PolicyService.HandleRefusal with the triggering event, the refused command as
  it was sent (a CommandBook whose provenance is produced) and the typed
  refusal, read from the answer's body. The policy's one refusal callback
  (decision 14.126) answers as React does (decision 14.140): outputs,
  commands or facts, to any aggregate its sends lists. A compensation back
  to the source is one such output, so the source's fact is in the sends.
  The coordinator checks, addresses and stamps them as React's outputs.
  A reactor's or a process manager's callback is told one thing besides a
  refusal: that a command which stated the sequence it expected on its
  target found the target moved; a policy may state none (decision 14.196). No other status reaches it: a destination that is away
  or has a bug has not answered, and the command is sent again until it does
  (decision 14.195). Only a command takes this path: a fact is never refused
  (policy_facts.feature). See docs/design/policies.md §2 to §7.

  Background:
    Given a "wallet" aggregate whose HoldFunds lists the refusal InsufficientFunds, and refuses with it when funds are short
    And a "buy-in" aggregate
    And a policy "BuyInToWallet" translating from "buy-in" to "wallet" that builds HoldFunds from BuyInStarted, whose sends lists HoldFunds and the "buy-in" fact RecordHoldDecline
    And "BuyInToWallet"'s one refusal callback answers an InsufficientFunds refusal of HoldFunds with the RecordHoldDecline fact for the trigger's root

  @policy_refusal
  @C-0979
  Scenario: A refused command is answered by the policy's one callback, its compensation an output back to the source
    Given wallet "p-1" has too little available to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1" under correlation "0192a6b0-0000-7000-8000-000000000021"
    Then wallet "p-1" answers HoldFunds refused, carrying InsufficientFunds, and records nothing
    And "BuyInToWallet"'s HandleRefusal is called once, with a book holding the BuyInStarted event, the HoldFunds CommandBook as it was sent, and that InsufficientFunds
    And HandleRefusal answers one output: the RecordHoldDecline fact for the trigger's root, its cause the BuyInStarted event
    And a RecordHoldDecline fact is recorded on "buy-in" root "0192a6b0-0000-7000-8000-000000000021"

  @policy_refusal
  @C-0833
  Scenario: A refused policy command has one path, HandleRefusal, and nothing else
    # Decision 46 #5: one refusal path. The coordinator builds no refusal
    # fact of its own, the source dispatches nothing by the refused
    # command's type, and the policy cannot decline.
    Given wallet "p-1" has too little available to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then exactly one fact is recorded on "buy-in" for the refusal, and it is the output HandleRefusal answered
    And the coordinator builds no fact of its own from the refusal
    And no handler of "buy-in" is chosen by the refused command's type HoldFunds

  @policy_refusal
  @C-0980
  Scenario: A refusal answer's output is stamped as a reaction: an id derived from the refused command, produced provenance naming the trigger
    Given wallet "p-1" has too little available to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1" under correlation "0192a6b0-0000-7000-8000-000000000022"
    Then the RecordHoldDecline fact's fact_id is derived from the refused HoldFunds command's id, the component "BuyInToWallet" and its index
    And its provenance is produced, naming the BuyInStarted event and the component "BuyInToWallet"
    And its correlation_id is "0192a6b0-0000-7000-8000-000000000022"
    And its edition is the BuyInStarted event's

  @policy_refusal
  @C-1088
  Scenario: A refusal answer's output to a stream a reaction output reached still lands
    # Owner ruling 2026-12-10 (refusal output ids): a refusal callback's
    # outputs take their ids from the refused command, not the trigger, so
    # the callback's output 0 never shares an id with React's output 0 of
    # the same trigger, and a compensation is never answered DUPLICATE.
    Given "BuyInToWallet" answers BuyInStarted with two outputs to wallet "p-1": HoldFunds for the stake, then HoldFunds for the fee
    And its sends lists the "wallet" fact ReleaseHold, and its refusal callback answers a refusal of the fee's HoldFunds with ReleaseHold of the stake's hold, for wallet "p-1"
    And wallet "p-1" has enough available to hold the stake and too little left to hold the fee
    When "buy-in" records BuyInStarted from wallet "p-1"
    Then wallet "p-1" records the stake's hold and refuses the fee's HoldFunds with InsufficientFunds
    And HandleRefusal answers one output, ReleaseHold for wallet "p-1", its cause the BuyInStarted event
    And wallet "p-1" records ReleaseHold, answered APPLIED, not DUPLICATE
    And the stake's hold is released

  @policy_refusal
  @C-0616
  Scenario: Through a message outbox, a crash while a refusal is being answered sends the command again, and its compensation once
    # Decision 14.194: with a message outbox the refusal is a step of its
    # own, and the command stays saved until the answer's outputs are.
    Given "BuyInToWallet"'s outputs go through a message outbox
    And wallet "p-1" has too little available to hold 500
    And the policy's coordinator crashes after HandleRefusal answers and before its answer is saved
    When the coordinator restarts
    Then HoldFunds is sent again and refused again
    And "buy-in" records the RecordHoldDecline fact once

  @policy_refusal
  @C-1488
  Scenario: Sent directly, a refusal is answered before the event that caused the command counts as handled
    # Decision 14.194: the policy's business is done when everything it
    # answered, the answer to a refusal included, has been taken.
    Given "BuyInToWallet"'s outputs are sent directly
    And wallet "p-1" has too little available to hold 500
    And "buy-in" cannot be reached for the RecordHoldDecline fact
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then "BuyInToWallet"'s position does not pass the BuyInStarted event
    And once "buy-in" can be reached, it records the RecordHoldDecline fact once, and the position passes the BuyInStarted event

  @policy_refusal
  @C-0981
  Scenario Outline: Only a refused answer reaches HandleRefusal; a destination that fails does not
    # Decision 14.124: an OK body is the business's answer, final and never
    # retried; a status is no business answer. Decision 14.195: a target
    # that has not answered is asked again until it does.
    Given wallet "p-1" answers HoldFunds <answer>
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then "BuyInToWallet"'s HandleRefusal <callback>
    And <outcome>

    Examples:
      | answer                              | callback                   | outcome                                                                              |
      | refused, carrying InsufficientFunds | is called with the refusal | HoldFunds is neither sent again nor dead-lettered                                    |
      | UNAVAILABLE                         | is not called              | HoldFunds is sent again under the same command_id until it is answered               |
      | INTERNAL, as its own bug            | is not called              | HoldFunds is sent again under the same command_id until it is answered               |

  @policy_refusal @expected_sequence
  @C-1489
  Scenario Outline: A command that expected a sequence its target has moved past comes back to the handler that sent it
    # Decision 14.196: the handler decided on what it knew of the target.
    # Only it can say what the command should be now, so the coordinator
    # never raises the number and tries again for it. A handler knows a
    # number for the stream whose event it reacts to; a policy may not
    # command that stream (14.71), so it states none.
    Given wallet "p-1" records FundsDeposited at sequence 3, and <handler> answers it with a HoldFunds for wallet "p-1", expecting it to be at sequence 4
    And wallet "p-1"'s HoldFunds takes a stale expected sequence as a mismatch
    And wallet "p-1" is at sequence 6 by then
    When <handler> is handed the FundsDeposited event
    Then wallet "p-1" records nothing, and its business code is not called
    And <handler> is told once, through its refusal callback, that the target has moved, expected 4 and found 6, with no refusal
    And HoldFunds is neither sent again with that expected sequence nor dead-lettered
    And the outputs the callback answers are sent as an answer to any refusal

    Examples:
      | handler                    |
      | a process manager "BuyIns" |
      | a reactor "BuyInDesk"      |

  @policy_refusal @expected_sequence
  @C-1490
  Scenario Outline: A handler's expected sequence is judged by the command's own conflict mode
    # Decision 14.196: the command's type already says how a stale number
    # is judged; who stated it changes nothing.
    Given a reactor "BuyInDesk" answers wallet "p-1"'s FundsDeposited at sequence 3 with a HoldFunds for wallet "p-1", expecting it to be at sequence 4, and HoldFunds declares <mode>
    And <since>
    When "BuyInDesk" is handed the FundsDeposited event
    Then <outcome>

    Examples:
      | mode              | since                                                                      | outcome                                                                       |
      | STRICT            | wallet "p-1" is at sequence 4                                              | wallet "p-1" decides on HoldFunds                                             |
      | AGGREGATE_HANDLES | wallet "p-1" recorded a deposit at sequence 4                              | wallet "p-1" decides on HoldFunds, handed the deposit as what it has not seen |
      | COMMUTATIVE       | wallet "p-1" recorded an event at sequence 4 that commutes with the hold   | wallet "p-1" records the hold                                                 |
      | COMMUTATIVE       | wallet "p-1" recorded an event at sequence 4 that does not commute with it | "BuyInDesk"'s HandleRefusal is told that the target has moved                 |

  @policy_refusal @expected_sequence
  @C-1491
  Scenario: A command already applied is answered as applied, though its target has moved since
    # Decision 14.196: the id is looked up before the number is judged, or
    # a command run again after a crash would be told of its own effect.
    Given a reactor "BuyInDesk" answered wallet "p-1"'s FundsDeposited with a HoldFunds expecting sequence 4, and wallet "p-1" applied it and is now at sequence 5
    And "BuyInDesk"'s coordinator crashed before the FundsDeposited event counted as handled
    When the coordinator is handed the FundsDeposited event again, and "BuyInDesk" answers the same HoldFunds
    Then wallet "p-1" answers HoldFunds DUPLICATE, and records nothing more
    And "BuyInDesk"'s HandleRefusal is not called

  @policy_refusal @expected_sequence
  @C-1492
  Scenario Outline: A late copy of a refused command is accepted only if it stated no expected sequence
    # Decision 14.196, the risk accepted and documented: a refusal records
    # nothing, so nothing stops a copy delayed on the way once the target
    # could accept it. A stated number stops that copy; a command should
    # state one where its handler can. What a crash can leave standing is
    # another case, which no number closes.
    Given wallet "p-1" at sequence 4 refused a reactor "BuyInDesk"'s HoldFunds, sent because of wallet "p-1"'s own FundsDeposited, which <stated>
    And wallet "p-1" has since recorded a deposit that would cover it
    When a copy of that HoldFunds, delayed on the way, reaches wallet "p-1"
    Then <outcome>

    Examples:
      | stated                                      | outcome                                                           |
      | expected sequence 4, HoldFunds being STRICT | it is answered that the target has moved, and nothing is recorded |
      | stated no expected sequence                 | wallet "p-1" decides on it, and may record the hold               |

  @policy_refusal @expected_sequence
  @C-1493
  Scenario: An expected sequence stated for a fact is the handler's bug
    # Decision 14.196: a fact is never refused, so there is nothing a
    # number could make its destination do.
    Given "BuyInToWallet" answers BuyInStarted with a fact for wallet "p-1" that states an expected sequence
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then nothing is sent to wallet "p-1"
    And the BuyInStarted trigger is dead-lettered as rejected_events, an alert is raised, and "BuyInToWallet"'s failure setting applies

  @policy_refusal @expected_sequence
  @C-1513
  Scenario: A command whose target moves every time it is sent waits, and is tried again later
    # Decisions 14.195 and 14.196: only the handler can end such a round,
    # so one attempt makes a bounded number of them; the event then waits
    # as after any failure that may pass, and nothing is given up.
    Given a reactor "BuyInDesk", its outputs sent directly, answers wallet "p-1"'s FundsDeposited with a HoldFunds expecting where wallet "p-1" then stands
    And each time it is told that the target has moved, it looks at wallet "p-1" again and answers a HoldFunds expecting where it finds it
    And wallet "p-1" records another event before each HoldFunds reaches it
    When "BuyInDesk" is handed the FundsDeposited event
    Then it is told that the target has moved at most as many times as the race re-run cap allows, and that attempt ends
    And nothing is dead-lettered, an alert says once that the event waits, and "BuyInDesk" reports degraded
    And once wallet "p-1" is quiet, "BuyInDesk" is handed the FundsDeposited event again, and wallet "p-1" decides on its HoldFunds

  @policy_refusal
  @C-0618
  Scenario: A hand-written policy with no refusal callback answers a refusal as a bug
    # Only a policy written by hand can lack the callback: a generated one
    # has it, typed to the refusals of the commands it sends (decision
    # 14.126; reason-keys.md §8.8).
    Given "BuyInToWallet" is written by hand and its router has no refusal callback
    And wallet "p-1" has too little available to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then "BuyInToWallet"'s HandleRefusal fails INTERNAL with reason ANGZARR_REASON_NO_REFUSAL_HANDLER, naming command_type HoldFunds
    And the policy step is dead-lettered and alerted at the policy
    And nothing is recorded in "buy-in" or "wallet"

  @policy_refusal
  @C-0619
  Scenario: A failing refusal callback is dead-lettered and alerted
    Given "BuyInToWallet"'s refusal callback fails with INTERNAL
    And wallet "p-1" has too little available to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then the policy step is dead-lettered and an alert is raised
    And nothing is recorded in "buy-in"

  @policy_refusal
  @C-1521
  Scenario Outline: A refusal callback that fails before its event's step is finished leaves a letter of the event
    # Decision 14.204: sent directly, the event's other messages and the
    # handler's own record are as unfinished as the refusal. A letter of
    # the refusal alone, once cleared, would pass the event without them.
    Given <handler>, its outputs sent directly, answers an OrderPlaced event with a ReserveStock command and a NotifyWarehouse command
    And the "inventory" aggregate refuses ReserveStock with StockShort, and <handler>'s refusal callback fails with INTERNAL
    When order "order-1" records OrderPlaced
    Then the OrderPlaced event is dead-lettered as rejected_events, its source_component <handler>, and an alert is raised
    And no dead letter holds the refusal, and <handler>'s position does not pass the OrderPlaced event
    When <handler>'s refusal callback is mended and the letter is replayed
    Then <handler> handles the OrderPlaced event again, and is handed the refusal of ReserveStock
    And NotifyWarehouse is recorded once at its destination
    And the replay is recorded applied, and <handler>'s position passes the OrderPlaced event

    Examples:
      | handler                            |
      | the policy "OrderToInventory"      |
      | the process manager "Fulfillment"  |
      | the reactor "ShipmentBooker"       |

  @policy_refusal
  @C-1108
  Scenario: A refusal callback that fails after its event's step is saved leaves a letter of the request it was handed
    # The owner's ruling of 2026-12-10 (decision 14.151): the letter is the
    # failed callback's input, whole, so a redrive re-runs exactly that
    # callback, not the command and not React.
    Given "BuyInToWallet"'s outputs go through a message outbox
    And "BuyInToWallet"'s refusal callback fails with INTERNAL
    And wallet "p-1" has too little available to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then the policy step is dead-lettered as rejected_refusal, its source_component "BuyInToWallet", a policy
    And the letter holds the book of the BuyInStarted event, the HoldFunds command as it was sent and the InsufficientFunds refusal
    And no dead letter holds the HoldFunds command as rejected_command or the BuyInStarted book as rejected_events

  @policy_refusal
  @C-1076
  Scenario: A HandleRefusal output with no payload is the policy's bug, handled by its failure setting
    # A policy's bad output is its bug (the owner's ruling Q9, reframed, as
    # C-0978 and C-1068): the source's router answers the fact as one no
    # handler takes, and the trigger follows the policy's failure setting
    # (decision 14.163). C-0982 (retried, never dead-lettered) is retired.
    Given "BuyInToWallet"'s HandleRefusal answers a fact output with no payload for "buy-in"
    And wallet "p-1" has too little available to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then recording that fact on "buy-in" fails INTERNAL with reason ANGZARR_REASON_NO_FACT_HANDLER
    And the fact is not sent again, and no dead letter holds it
    And the BuyInStarted trigger is dead-lettered as rejected_events with that reason, and an alert is raised
    And "BuyInToWallet"'s position follows its failure setting
    And nothing is recorded in "buy-in"

  @policy_refusal
  @C-0983
  Scenario: A process manager's refused command comes back to the process manager's refusal callback
    # A refusal of a command a process manager sent comes back to it, which
    # asked; it records the refusal on its own stream as it records any
    # event it reacts to, and never refuses it (decision 14.168).
    Given a process manager "Fulfillment" handling "order" events that sends ReserveStock to "inventory" on OrderPlaced
    And the "inventory" aggregate refuses ReserveStock with StockShort
    When "order" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000025"
    Then "Fulfillment"'s refusal callback is handed the refusal once, with the OrderPlaced event, the ReserveStock command as it was sent, and that StockShort, over the state of instance "0192a6b0-0000-7000-8000-000000000025"

  @policy_refusal @process_manager
  @C-1062
  Scenario: A process manager's answer to a refusal is recorded as its answer to an event is: its own events, its state and its outputs
    # The owner's ruling Q3, 2026-12-09: no fact to its own stream. The
    # refusal is recorded through the one pipeline its events take
    # (decision 14.168), and its outputs are taken as any of its outputs
    # are (decision 14.194).
    Given a process manager "Fulfillment" handling "order" events that sends ReserveStock to "inventory" and the fact RecordBackorder to "order"
    And "Fulfillment" answers a refusal of ReserveStock with a FulfillmentStalled event and an RecordBackorder fact for "order" "order-1"
    And the "inventory" aggregate refuses ReserveStock with StockShort
    When "order" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000026"
    Then stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000026" holds FulfillmentStalled
    And "order" "order-1" records RecordBackorder once, its provenance produced by "Fulfillment"
    And FulfillmentStalled's cause is the OrderPlaced event that caused the refused ReserveStock

  @policy_refusal @process_manager
  @C-1109
  Scenario: A process manager's failing refusal callback is dead-lettered with the refused command it was handed
    # Decision 14.151: a process manager's letter is a policy's,
    # rejected_refusal, with the instance's stream named in it; its history
    # is not kept, so a redrive reads it afresh.
    Given a process manager "Fulfillment" handling "order" events that answers OrderPlaced with a ReserveStock to "inventory" and no event of its own, its outputs going through a message outbox
    And "Fulfillment"'s refusal callback fails with INTERNAL
    And the "inventory" aggregate refuses ReserveStock with StockShort
    When "order" records OrderPlaced under correlation "0192a6b0-0000-7000-8000-000000000027"
    Then the process manager step is dead-lettered as rejected_refusal, its source_component "Fulfillment", a process manager, and an alert is raised
    And the letter holds the book of the OrderPlaced event, the ReserveStock command as it was sent, that StockShort and the instance's stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000027"
    And nothing is appended to stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000027"

  @policy_refusal
  @C-0984
  Scenario: A command handler's typed refusal reaches the policy's HandleRefusal whole, and carries no text
    Given wallet "p-1" has 120 available and is asked to hold 500
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then wallet "p-1" answers HoldFunds refused, carrying InsufficientFunds with available 120 and requested 500
    And "BuyInToWallet"'s HandleRefusal receives a refusal that unpacks to InsufficientFunds with available 120 and requested 500
    And the refusal carries no text

  @policy_refusal
  @error_keys
  @C-0674
  Scenario: A target command that lists no refusal cannot refuse, so nothing reaches HandleRefusal
    # Decision 14.95: typed refusals only. A command whose refuses names
    # nothing cannot refuse; the handler's rejection under its own untyped
    # key is a bug, ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, the target's,
    # which a fix may mend, so the command waits for it (decision 14.195).
    Given the "wallet" aggregate's CloseHold lists no refusal
    And a policy "BuyInToWallet" that builds CloseHold from BuyInCancelled
    And wallet "p-1"'s CloseHold handler fails with its own key ACCOUNT_CLOSED and arg wallet "p-1"
    When "buy-in" records BuyInCancelled for wallet "p-1"
    Then CloseHold is answered INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, cause ACCOUNT_CLOSED and cause.wallet "p-1"
    And "BuyInToWallet"'s HandleRefusal is not called
    And an alert is raised, and the CloseHold command is sent again until wallet "p-1" answers it

  @policy_refusal
  @C-0835
  Scenario: A reaction refused as not forked in its edition never reaches HandleRefusal, and waits for the fork
    # docs/design/edition-meta-events.md §2: the framework's key, a status,
    # not a typed refusal; the stream may yet be forked, so the command is
    # sent again until it is (decisions 14.107 and 14.195).
    Given "buy-in" root "0192a6b0-0000-7000-8000-000000000024" is forked in edition "what-if" and wallet "p-1" is not
    When "buy-in" records BuyInStarted for 500 from wallet "p-1" in edition "what-if" under correlation "0192a6b0-0000-7000-8000-000000000024"
    Then HoldFunds fails FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream wallet "p-1" in edition "what-if" and edition "what-if"
    And "BuyInToWallet"'s HandleRefusal is not called, and nothing is recorded in "buy-in" or "wallet"
    And once wallet "p-1" is forked in edition "what-if", it decides on HoldFunds once
