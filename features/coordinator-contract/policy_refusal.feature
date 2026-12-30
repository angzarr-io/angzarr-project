Feature: A refused command comes back to the handler that sent it
  A target refuses a command with an OK answer that carries a typed refusal
  of its own, and records nothing. The sender's coordinator hands the
  refusal to its one refusal callback, whose answer is a compensation: one
  fact, or none, for the stream whose event caused the command.
  See docs/design/policies.md sections 3 and 4.

  Background:
    Given a "wallet" aggregate whose HoldFunds lists the refusal InsufficientFunds, and refuses with it when funds are short
    And a "buy-in" aggregate
    And a policy "BuyInToWallet" translating from "buy-in" to "wallet" that builds HoldFunds from BuyInStarted, whose sends lists HoldFunds and the "buy-in" fact RecordHoldDecline
    And "BuyInToWallet"'s one refusal callback answers an InsufficientFunds refusal of HoldFunds with the RecordHoldDecline fact for the trigger's root

  @HANDLER-REFUSED-001
  Rule: A handler whose command was refused is told so, and may compensate with one fact for the stream whose event caused the command

    Its callback translates the refusal, as it translates an event; it
    decides nothing. It is given the whole event that led to the command, so
    nothing need be copied into the command for its sake. Of an event whose
    stream was deleted it is told only that: a deleted stream's contents are
    given to nobody, and so on no dead letter either: what the handler
    compensates with there raises an alert only. Its aggregate decides what
    follows, and who else must
    know hears it from that aggregate's event.

  @policy_refusal
  @C-0979
  Scenario Outline: A refusal comes back whole to the handler that sent the command, and its compensation is recorded by the stream whose event caused the command
    Given <handler> answers BuyInStarted with a HoldFunds command of 100 for wallet "p-2" and one of 500 for wallet "p-1"
    And its refusal callback compensates InsufficientFunds with the RecordHoldDecline fact, naming no target
    And each of the two wallets has 220 available
    When "buy-in" root "0192a6b0-0000-7000-8000-000000000021" records BuyInStarted under correlation "0192a6b0-0000-7000-8000-000000000021"
    Then wallet "p-2" records the hold of 100, and wallet "p-1" nothing of the 500
    And <handler>'s refusal callback is called once, with the BuyInStarted event and all its contents, the HoldFunds command of 500 as it was sent, and an InsufficientFunds with available 220 and requested 500, and no text
    And "buy-in" root "0192a6b0-0000-7000-8000-000000000021" records RecordHoldDecline once, its provenance produced, naming the BuyInStarted event and <handler>, under that correlation, and no other stream records anything because of the refusal
    And neither HoldFunds command is sent again or dead-lettered

    Examples:
      | handler                    |
      | the policy "BuyInToWallet" |
      | the reactor "BuyInDesk"    |

  @policy_refusal
  @C-2298
  Scenario Outline: A refusal is told even if the stream of the event was deleted meanwhile, and then without the event's contents
    Given <handler> answered a BuyInStarted event with a HoldFunds command, and the buy-in was then deleted
    When wallet "p-1" refuses HoldFunds with InsufficientFunds
    Then <handler>'s refusal callback is called with the HoldFunds command as it was sent, that refusal, and that the event was deleted, and nothing that the BuyInStarted event held
    And it compensates with its RecordHoldDecline fact, of which the deleted buy-in records nothing, which is logged and alerted, and no dead letter is written
    And <handler> is then handed the delete of the buy-in

    Examples:
      | handler                    |
      | the policy "BuyInToWallet" |
      | the reactor "BuyInDesk"    |

  @policy_refusal
  @C-2448
  Scenario: A reactor's verdict on a refusal is asked without the contents of an event deleted meanwhile
    Given the reactor "BuyInDesk" answered a BuyInStarted event with a HoldFunds command, and the buy-in was then deleted
    When wallet "p-1" refuses HoldFunds with InsufficientFunds
    Then "BuyInDesk" is asked for its verdict with the HoldFunds command as it was sent, that refusal, and that the event was deleted, and nothing that the BuyInStarted event held

  @policy_refusal
  @parked
  @C-2449
  Scenario Outline: A handler in another process than the stream's is told of a refusal without the event's contents once the delete is known there
    # It is the same moment from which it is given no older event of the stream
    # (HANDLER-DELETE-001).
    Given <handler>, in another process than the "buy-in" aggregate, answered a BuyInStarted event with a HoldFunds command
    And the buy-in was then deleted, and the news of it <news>
    When wallet "p-1" refuses HoldFunds with InsufficientFunds
    Then <handler>'s refusal callback is called with the HoldFunds command as it was sent, that refusal, and <event>
    And the deleted buy-in records nothing of what it compensates with, which is logged and alerted
    And <handler> is handed the delete of the buy-in once the news of it is there

    Examples:
      | handler                    | news                             | event                                           |
      | the policy "BuyInToWallet" | has reached that process         | that the event was deleted, and nothing it held |
      | the reactor "BuyInDesk"    | has reached that process         | that the event was deleted, and nothing it held |
      | the policy "BuyInToWallet" | has not reached that process yet | the BuyInStarted event                          |
      | the reactor "BuyInDesk"    | has not reached that process yet | the BuyInStarted event                          |

  @policy_refusal
  @C-2450
  Scenario Outline: A refusal that a crash kept from being answered is not told again once the event's stream is deleted
    Given <handler> answered a BuyInStarted event with a HoldFunds command, which wallet "p-1" refused with InsufficientFunds
    And the coordinator crashed before <handler>'s refusal callback had answered, and the buy-in was deleted
    When the coordinator runs again
    Then <handler> is handed the delete of the buy-in, and neither the BuyInStarted event nor the refusal
    And HoldFunds is not sent again

    Examples:
      | handler                    |
      | the policy "BuyInToWallet" |
      | the reactor "BuyInDesk"    |

  @policy_refusal
  @meta_events
  @C-2451
  Scenario Outline: A refused command that the end of a stream led to comes back with that end
    # A delete as the event itself: C-1465.
    Given <handler> answers the end of a buy-in with a HoldFunds command for wallet "p-1"
    When the buy-in is ended, and wallet "p-1" refuses HoldFunds with InsufficientFunds
    Then <handler>'s refusal callback is called with the HoldFunds command as it was sent, that refusal, and the end of the buy-in, which has no contents
    And the ended buy-in records nothing of what it compensates with: a dead letter of <handler> holds that end, with reason ANGZARR_REASON_STREAM_ENDED, and an alert is raised

    Examples:
      | handler                    |
      | the policy "BuyInToWallet" |
      | the reactor "BuyInDesk"    |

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

  @policy_refusal
  @C-1521
  Scenario Outline: A refusal callback that fails before its event's step is finished leaves a dead letter of the event
    # A dead letter of the refusal alone, once put back, would pass the event
    # without the event's other messages.
    Given <handler> answers an OrderPlaced event with a ReserveStock command and a NotifyWarehouse command
    And the "inventory" aggregate refuses ReserveStock with StockShort, and <handler>'s refusal callback <failure>
    When order "order-1" records OrderPlaced
    Then the OrderPlaced event is dead-lettered for <handler>, and an alert is raised
    And NotifyWarehouse is recorded once at its destination, nothing is recorded for ReserveStock, and <handler>'s position does not pass the OrderPlaced event
    When <handler>'s refusal callback is mended and the dead letter is put back
    Then <handler> handles the OrderPlaced event again, and is handed the refusal of ReserveStock
    And NotifyWarehouse, sent again under the same id, is still recorded once
    And <handler>'s position passes the OrderPlaced event, and the dead letter has left the DLQ

    Examples:
      | handler                           | failure                                   |
      | the policy "OrderToInventory"     | fails with INTERNAL                       |
      | the policy "OrderToInventory"     | answers a fact with no payload            |
      | the reactor "ShipmentBooker"      | fails with INTERNAL                       |

  @HANDLER-REFUSED-002
  Rule: A command whose refusal was compensated is not sent again

    A target records nothing when it refuses, and could accept the same
    command later: then the command and its compensation would both stand.
    So the stream whose event caused the command serves as the saga log: its
    events say what was compensated.

  @policy_refusal
  @C-2252
  Scenario Outline: A command whose refusal was compensated is not sent again when its event is handled again
    Given a policy "BuyInToWallet" that answers BuyInStarted with a HoldFunds command, which wallet "p-1" refused with InsufficientFunds
    And its refusal callback compensated with the RecordHoldDecline fact, which the buy-in recorded, and <before>
    And wallet "p-1" has since recorded a deposit that would cover the hold
    When <again>
    Then HoldFunds is not sent again, and the refusal callback is not called again
    And wallet "p-1" holds nothing for it, the buy-in holds one RecordHoldDecline, and the position of "BuyInToWallet" is past the BuyInStarted event

    Examples:
      | before                                                                                                  | again                                                          |
      | the coordinator crashed before the BuyInStarted event was saved as handled                              | the coordinator starts again                                   |
      | the BuyInStarted event left a dead letter, since another message that answers it could not be delivered | that message can be delivered, and the dead letter is put back |

  @policy_refusal
  @C-2299
  Scenario Outline: A command whose refusal was not compensated is decided afresh
    # Nobody has acted on the refusal, so nothing contradicts an acceptance.
    Given a policy "BuyInToWallet" that answers BuyInStarted with a HoldFunds command, which wallet "p-1" refused with InsufficientFunds
    And <before>, and the coordinator crashed before the BuyInStarted event was saved as handled
    And wallet "p-1" has since recorded a deposit that covers the hold
    When the coordinator starts again
    Then HoldFunds is sent again under the same id, and wallet "p-1" records the hold once
    And the buy-in holds no RecordHoldDecline, and the position of "BuyInToWallet" is past the BuyInStarted event

    Examples:
      | before                                                                |
      | its refusal callback had not answered yet                             |
      | its refusal callback had compensated with nothing                     |
      | its compensation had not been recorded yet                            |

  @policy_refusal
  @parked
  @C-2381
  Scenario Outline: A command whose refusal one copy of a policy compensated is not sent again by another copy
    # The same holds for copies that no broker feeds, over one database server (BUS-RUN-005).
    Given two copies of a policy "BuyInToWallet", competing for its events over <event bus>, that answer BuyInStarted with a HoldFunds command
    And the first copy was given the BuyInStarted event, wallet "p-1" refused its HoldFunds with InsufficientFunds, and the buy-in recorded the compensation, a RecordHoldDecline fact
    And the first copy <then>, and wallet "p-1" has since recorded a deposit that would cover the hold
    When the second copy, never given that event before, is given it
    Then HoldFunds is not sent again, and the refusal callback is not called again
    And wallet "p-1" holds nothing for it, the buy-in holds one RecordHoldDecline, and the position of "BuyInToWallet" is past the BuyInStarted event

    Examples:
      | event bus | then                                            |
      | NATS      | ended before the event was saved as handled     |
      | NATS      | is slow, and has not saved the event as handled |
      | RabbitMQ  | ended before the event was saved as handled     |
      | RabbitMQ  | is slow, and has not saved the event as handled |
