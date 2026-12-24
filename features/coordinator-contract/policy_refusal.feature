Feature: A refused command comes back to the handler that sent it
  A target refuses a command with an OK answer that carries a typed refusal
  of its own, and records nothing. The sender's coordinator hands the
  refusal to its one refusal callback, whose answer is sent as its answer
  to an event is. The same call is made for a command whose stated
  expected sequence its target has moved past; a policy may state none.
  See docs/design/policies.md sections 3 and 4.

  Background:
    Given a "wallet" aggregate whose HoldFunds lists the refusal InsufficientFunds, and refuses with it when funds are short
    And a "buy-in" aggregate
    And a policy "BuyInToWallet" translating from "buy-in" to "wallet" that builds HoldFunds from BuyInStarted, whose sends lists HoldFunds and the "buy-in" fact RecordHoldDecline
    And "BuyInToWallet"'s one refusal callback answers an InsufficientFunds refusal of HoldFunds with the RecordHoldDecline fact for the trigger's root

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

  @HANDLER-REFUSED-001
  Rule: A handler whose command was refused, or met a sequence error, is told so, and may answer with other messages

    Only the sender knows what to do instead, so angzarr never sends the
    command again with another sequence. After a crash a command is sent
    again, and a refusal can be told twice.

  @policy_refusal
  @C-0979
  Scenario Outline: A refusal comes back whole to the handler that sent the command, and its answer is sent as new messages
    Given <handler> answers BuyInStarted with a HoldFunds command of 100 for wallet "p-1" and then one of 500, its outputs sent directly
    And its refusal callback answers InsufficientFunds with <answer>
    And wallet "p-1" has 220 available
    When "buy-in" root "0192a6b0-0000-7000-8000-000000000021" records BuyInStarted under correlation "0192a6b0-0000-7000-8000-000000000021"
    Then wallet "p-1" records the hold of 100 and nothing of the 500
    And <handler>'s refusal callback is called once, with the BuyInStarted event, the HoldFunds command of 500 as it was sent, and an InsufficientFunds with available 120 and requested 500, and no text
    And <recorded> once, its provenance produced, naming the BuyInStarted event and <handler>, under that correlation, and no other stream records anything because of the refusal
    And neither HoldFunds command is sent again or dead-lettered

    Examples:
      | handler                      | answer                                                                 | recorded                                                                                                                                           |
      | the policy "BuyInToWallet"   | the RecordHoldDecline fact for the trigger's root                      | "buy-in" root "0192a6b0-0000-7000-8000-000000000021" records RecordHoldDecline                                                                     |
      | the policy "BuyInToWallet"   | the "wallet" fact ReleaseHold for wallet "p-1"                         | wallet "p-1" records ReleaseHold, delivery APPLIED, not taken for a repeat of the first HoldFunds                                                  |
      | the reactor "BuyInDesk"      | a FreeSeat command for "table" "t-1"                                   | "table" "t-1" handles FreeSeat                                                                                                                     |
      | the process manager "BuyIns" | a BuyInStalled event of its own and the RecordHoldDecline fact, on the state of its flow         | stream "buy-ins" root "0192a6b0-0000-7000-8000-000000000021" holds BuyInStalled, its cause the BuyInStarted event, and "buy-in" records RecordHoldDecline |

  @policy_refusal
  @C-0981
  Scenario Outline: A target that fails has refused nothing
    Given "BuyInToWallet" answers BuyInStarted with a <command> for wallet "p-1", a command that lists <refusals>
    And wallet "p-1"'s business code fails on it <how>
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then "BuyInToWallet"'s refusal callback is not called
    And the <command> is not sent again and is kept as a dead letter, its reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, and an alert is raised

    Examples:
      | command   | refusals          | how                                                   |
      | HoldFunds | InsufficientFunds | with INTERNAL                                         |
      | CloseHold | no refusal        | with its own key ACCOUNT_CLOSED, meant as a refusal   |

  @policy_refusal @expected_sequence
  @C-1489
  Scenario Outline: A command that expected a sequence its target has moved past comes back to the handler that sent it
    # A handler knows a number for the stream whose event it reacts to; a
    # policy may not command that stream, so it states none.
    Given wallet "p-1" records FundsDeposited at sequence 3, and <handler>, its outputs sent directly, answers it with a HoldFunds for wallet "p-1", expecting it to be at sequence 4
    And wallet "p-1"'s HoldFunds takes a stale expected sequence as a mismatch
    And wallet "p-1" is at sequence 6 by then, and <meanwhile>
    When <handler> is handed the FundsDeposited event
    Then <handler> is told through its refusal callback that the target has moved, expected 4 and found 6, with no refusal, and wallet "p-1"'s business code was not called
    And HoldFunds is neither sent again with that expected sequence nor dead-lettered
    And <outcome>

    Examples:
      | handler                    | meanwhile                                      | outcome                                                                                                                                                                                                                                                                                       |
      | a process manager "BuyIns" | records nothing more                           | it is told that once, and what the callback answers is sent as an answer to any refusal                                                                                                                                                                                                       |
      | a reactor "BuyInDesk"      | records nothing more                           | it is told that once, and what the callback answers is sent as an answer to any refusal                                                                                                                                                                                                       |
      | a reactor "BuyInDesk"      | records another event before each new HoldFunds reaches it | it is told so of each new HoldFunds, at most as often as the race re-run cap allows, and then reports degraded, an alert raised at every try that fails once the few quick ones are spent, until wallet "p-1" is quiet, when "BuyInDesk" is handed the FundsDeposited event again and wallet "p-1" decides on its HoldFunds |

  @policy_refusal
  @C-1521
  Scenario Outline: A refusal callback that fails before its event's step is finished leaves a letter of the event
    # A letter of the refusal alone, once cleared, would pass the event
    # without the event's other messages.
    Given <handler>, its outputs sent directly, answers an OrderPlaced event with a ReserveStock command and a NotifyWarehouse command
    And the "inventory" aggregate refuses ReserveStock with StockShort, and <handler>'s refusal callback <failure>
    When order "order-1" records OrderPlaced
    Then the OrderPlaced event is dead-lettered as rejected_events, its source_component <handler>, and an alert is raised
    And no dead letter holds the refusal, nothing <handler> answered to it is sent or recorded, and <handler>'s position does not pass the OrderPlaced event
    When <handler>'s refusal callback is mended and the letter is replayed
    Then <handler> handles the OrderPlaced event again, and is handed the refusal of ReserveStock
    And NotifyWarehouse is recorded once at its destination
    And the replay is recorded applied, and <handler>'s position passes the OrderPlaced event

    Examples:
      | handler                           | failure                                   |
      | the policy "OrderToInventory"     | fails with INTERNAL                       |
      | the policy "OrderToInventory"     | answers a fact with no payload            |
      | the process manager "Fulfillment" | fails with INTERNAL                       |
      | the reactor "ShipmentBooker"      | fails with INTERNAL                       |

  @policy_refusal
  @C-1108
  Scenario Outline: Through a message outbox, a refusal callback that fails leaves a letter of the refusal, and holds only what follows to that target
    Given <handler>, its outputs sent through a message outbox, answers OrderPlaced and OrderConfirmed each with a ReserveStock command for "inventory" "inv-7", and its refusal callback fails with INTERNAL
    And the "inventory" aggregate refuses the first ReserveStock with StockShort
    When order "order-1" records OrderPlaced and then OrderConfirmed under correlation "0192a6b0-0000-7000-8000-000000000027"
    Then one dead letter holds the refusal as rejected_refusal, its source_component <handler>, and an alert is raised and <handler> reports degraded
    And the letter holds the OrderPlaced event's book, the ReserveStock command as it was sent, that StockShort <and>
    And no dead letter holds the ReserveStock command as rejected_command or the OrderPlaced event as rejected_events, and nothing of the callback's is recorded
    And <handler> is handed the OrderConfirmed event
    And its second ReserveStock is not sent until the letter is replayed or deleted, and then is

    Examples:
      | handler                           | and                                                                                      |
      | the policy "OrderToInventory"     | and nothing more                                                                         |
      | the process manager "Fulfillment" | and the flow's stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000027"          |
