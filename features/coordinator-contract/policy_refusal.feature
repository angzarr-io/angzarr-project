Feature: A refused command comes back to the handler that sent it
  A target refuses a command with an OK answer that carries a typed refusal
  of its own, and records nothing. The sender's coordinator hands the
  refusal to its one refusal callback, whose answer is sent as its answer
  to an event is. The same call is made for a command whose stated
  expected sequence its target has moved past.
  See docs/design/policies.md sections 3 and 4.

  Background:
    Given a "wallet" aggregate whose HoldFunds lists the refusal InsufficientFunds, and refuses with it when funds are short
    And a "buy-in" aggregate
    And a policy "BuyInToWallet" translating from "buy-in" to "wallet" that builds HoldFunds from BuyInStarted, whose sends lists HoldFunds and the "buy-in" fact RecordHoldDecline
    And "BuyInToWallet"'s one refusal callback answers an InsufficientFunds refusal of HoldFunds with the RecordHoldDecline fact for the trigger's root

  @HANDLER-REFUSED-001
  Rule: A handler whose command was refused, or met a sequence error, is told so, and may answer with other messages

    Only the sender knows what to do instead, so angzarr never sends the
    command again with another sequence. After a crash a command is sent
    again, and a refusal can be told twice.

  @policy_refusal
  @C-0979
  Scenario Outline: A refusal comes back whole to the handler that sent the command, and its answer is sent as new messages
    Given <handler> answers BuyInStarted with a HoldFunds command of 100 for wallet "p-1" and then one of 500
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
      | the reactor "BuyInDesk"      | a FreeSeat command for "table" "t-1", and a new entry                                   | "table" "t-1" handles FreeSeat, and its entry for the stream is replaced                                                                                                                     |

  @policy_refusal
  @C-2252
  Scenario: After a crash a refusal is told again, and its answer is still recorded once
    Given a policy "BuyInToWallet" that answers BuyInStarted with a HoldFunds command, which wallet "p-1" refuses with InsufficientFunds
    And its refusal callback answered with the RecordHoldDecline fact for the buy-in, which recorded it, and the coordinator crashed before the BuyInStarted event was saved as handled
    When the coordinator starts again
    Then HoldFunds is sent again under the same id and refused again, and the refusal callback is called again
    And the buy-in holds one RecordHoldDecline, and the position of "BuyInToWallet" is past the BuyInStarted event

  @policy_refusal
  @C-0981
  Scenario Outline: A target that fails has refused nothing
    Given "BuyInToWallet" answers BuyInStarted with a <command> for wallet "p-1", a command that lists <refusals>
    And wallet "p-1"'s business code fails on it <how>
    When "buy-in" records BuyInStarted for 500 from wallet "p-1"
    Then "BuyInToWallet"'s refusal callback is not called
    And the <command> is not sent again, a dead letter holds the BuyInStarted event, its reason <reason>, and an alert is raised

    Examples:
      | command   | refusals          | how                                                 | reason                                 |
      | HoldFunds | InsufficientFunds | with INTERNAL                                       | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | CloseHold | no refusal        | with its own key ACCOUNT_CLOSED, meant as a refusal | ACCOUNT_CLOSED                         |

  @policy_refusal @expected_sequence
  @C-1489
  Scenario Outline: A command that expected a sequence its target has moved past comes back to the handler that sent it
    # A handler knows a number for the stream whose event it reacts to.
    Given wallet "p-1" records FundsDeposited at sequence 3, and <handler> answers it with a HoldFunds for wallet "p-1", expecting it to be at sequence 4
    And wallet "p-1"'s HoldFunds takes a stale expected sequence as a mismatch
    And wallet "p-1" is at sequence 6 by then, and <meanwhile>
    When <handler> is handed the FundsDeposited event
    Then <handler> is told through its refusal callback that the target has moved, expected 4 and found 6, with no refusal, and wallet "p-1"'s business code was not called
    And HoldFunds is neither sent again with that expected sequence nor dead-lettered
    And <outcome>

    Examples:
      | handler                  | meanwhile                                                  | outcome                                                                                                                                                                                                                                                                                                               |
      | a policy "HoldOnDeposit" | records nothing more                                       | it is told that once, and what the callback answers is sent as an answer to any refusal                                                                                                                                                                                                                               |
      | a reactor "BuyInDesk"    | records nothing more                                       | it is told that once, and what the callback answers is sent as an answer to any refusal                                                                                                                                                                                                                               |
      | a reactor "BuyInDesk"    | records another event before each new HoldFunds reaches it | it is told so of each new HoldFunds, at most as often as the race re-run cap allows, and then one dead letter holds the FundsDeposited event and an alert is raised; and once wallet "p-1" is quiet and the dead letter is put back, "BuyInDesk" is handed that event again and wallet "p-1" decides on its HoldFunds |

  @policy_refusal
  @C-1521
  Scenario Outline: A refusal callback that fails before its event's step is finished leaves a dead letter of the event
    # A dead letter of the refusal alone, once put back, would pass the event
    # without the event's other messages.
    Given <handler> answers an OrderPlaced event with a ReserveStock command and a NotifyWarehouse command
    And the "inventory" aggregate refuses ReserveStock with StockShort, and <handler>'s refusal callback <failure>
    When order "order-1" records OrderPlaced
    Then the OrderPlaced event is dead-lettered for <handler>, and an alert is raised
    And NotifyWarehouse is not sent, nothing is recorded for ReserveStock, and <handler>'s position does not pass the OrderPlaced event
    When <handler>'s refusal callback is mended and the dead letter is put back
    Then <handler> handles the OrderPlaced event again, and is handed the refusal of ReserveStock
    And NotifyWarehouse is recorded once at its destination
    And <handler>'s position passes the OrderPlaced event, and the dead letter has left the DLQ

    Examples:
      | handler                           | failure                                   |
      | the policy "OrderToInventory"     | fails with INTERNAL                       |
      | the policy "OrderToInventory"     | answers a fact with no payload            |
      | the reactor "ShipmentBooker"      | fails with INTERNAL                       |
