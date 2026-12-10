# Allocated: EU-1400 .. EU-1439
Feature: Wallet
  A person's wallet (the "wallet" aggregate; decision 14.38) holds every chip
  that is not on a table. Their player, the bot that decides their moves,
  is the "player" aggregate and shares the wallet's root (see
  blackjack-framework/bot_play.feature). Money reaches
  a table in two steps: first part of the bankroll is held for a specific
  table, then the hold is spent once the table has the chips. A hold that
  does not go through is released and nothing has moved. Chips come back
  from a table only when the player cashes out.

  Why this matters:
  - a player can never buy in or top up with money they do not have
  - money on its way to a table can be neither withdrawn nor spent twice
  - every transfer is safe to repeat, because the services that ask for it
    may deliver the same request more than once
  - the wallet always explains its own balance: deposits minus withdrawals,
    minus what went to tables, plus what came back (ledger rule L1)

  Amounts are chips. "Available" is the bankroll minus open holds.

  Top-ups, cash-out credits, a hold the wallet refuses for a buy-in, loyalty
  awards for players who never enrolled, and undoing a recorded round result
  wait on rulings in docs/design/blackjack-latest-proto-rulings.md.

  # ==========================================================================
  # Identity
  # ==========================================================================
  # Rule: N/A — wallet identity is an application concept, not a house rule

  @EU-1400
  Scenario: Registering opens an empty wallet
    Given wallet "Alice" has not registered
    When "Alice" registers with display name "Alice" and email "alice@example.com"
    Then "Alice" is registered as "Alice"
    And "Alice" has a bankroll of 0 with 0 available

  @EU-1401
  Scenario: A player cannot register twice
    Given wallet "Alice" is registered
    When "Alice" registers with display name "Alice" and email "alice@example.com"
    Then the registration is refused because "Alice" already exists

  @EU-1402
  Scenario: A player needs a display name
    Given wallet "Alice" has not registered
    When "Alice" registers with display name "" and email "alice@example.com"
    Then the registration is refused because a display name is required

  @EU-1403
  Scenario: A player can change their display name
    Given wallet "Alice" is registered
    When "Alice" changes her display name to "Ace"
    Then "Alice" is registered as "Ace"

  @EU-1404
  Scenario: An unregistered player cannot change their profile
    Given wallet "Alice" has not registered
    When "Alice" changes her display name to "Ace"
    Then the change is refused because "Alice" is not registered

  @EU-1405
  Scenario: A player migrated from the old system keeps their identity but no money
    Given wallet "Carol" has not registered
    When "Carol" is imported from the old system as "Carol" with email "carol@example.com" and legacy id "L-77"
    Then "Carol" is registered as "Carol"
    And "Carol" has a bankroll of 0 with 0 available

  @EU-1406
  Scenario: An existing player cannot be imported over
    Given wallet "Alice" is registered
    When "Alice" is imported from the old system as "Alice" with email "alice@example.com" and legacy id "L-1"
    Then the import is refused because "Alice" already exists

  # ==========================================================================
  # Deposits and withdrawals
  # ==========================================================================
  # Rule: L1

  @EU-1407
  Scenario: Deposits increase the bankroll
    Given wallet "Alice" is registered
    When "Alice" deposits 1000
    Then "Alice" has a bankroll of 1000 with 1000 available
    And the wallet of "Alice" balances

  @EU-1408
  Scenario Outline: A deposit must be positive
    Given wallet "Alice" is registered
    When "Alice" deposits <amount>
    Then the deposit is refused because the amount must be positive

    Examples:
      | amount |
      | 0      |
      | -50    |

  @EU-1409
  Scenario: An unregistered player cannot deposit
    Given wallet "Alice" has not registered
    When "Alice" deposits 1000
    Then the deposit is refused because "Alice" is not registered

  @EU-1410
  Scenario: Withdrawals decrease the bankroll
    Given wallet "Alice" is registered with 1000 deposited
    When "Alice" withdraws 400
    Then "Alice" has a bankroll of 600 with 600 available
    And the wallet of "Alice" balances

  @EU-1411
  Scenario: A withdrawal cannot touch held funds
    Given wallet "Alice" is registered with 1000 deposited
    And 700 of "Alice"'s funds are held for a buy-in at table "Main"
    When "Alice" withdraws 400
    Then the withdrawal is refused because "Alice" has only 300 available
    And "Alice" has a bankroll of 1000 with 300 available

  @EU-1412
  Scenario: A withdrawal must be positive
    Given wallet "Alice" is registered with 1000 deposited
    When "Alice" withdraws 0
    Then the withdrawal is refused because the amount must be positive

  # ==========================================================================
  # Buy-in holds (requested by the buy-in process)
  # ==========================================================================
  # Rule: L1

  @EU-1413
  Scenario: Holding funds reduces what is available but not the bankroll
    Given wallet "Alice" is registered with 1000 deposited
    When 500 of "Alice"'s funds are held for buy-in "B1" at table "Main"
    Then "Alice" has a bankroll of 1000 with 500 available
    And "Alice" has an open hold "B1" of 500 for table "Main"
    And the wallet of "Alice" balances

  @EU-1415
  Scenario: Repeating an identical hold changes nothing
    # The buy-in process may deliver the same request twice.
    Given wallet "Alice" is registered with 1000 deposited
    And 500 of "Alice"'s funds are held for buy-in "B1" at table "Main"
    When 500 of "Alice"'s funds are held for buy-in "B1" at table "Main"
    Then the request succeeds without any change to the wallet
    And "Alice" has a bankroll of 1000 with 500 available

  @EU-1417
  Scenario: Capturing a hold spends it
    Given wallet "Alice" is registered with 1000 deposited
    And 500 of "Alice"'s funds are held for buy-in "B1" at table "Main"
    When the hold "B1" of "Alice" is captured
    Then "Alice" has a bankroll of 500 with 500 available
    And "Alice" has no open hold "B1"
    And "Alice" has sent 500 to tables in total
    And the wallet of "Alice" balances

  @EU-1418
  Scenario: Capturing the same hold again changes nothing
    Given wallet "Alice" is registered with 1000 deposited
    And 500 of "Alice"'s funds were held for buy-in "B1" at table "Main" and captured
    When the hold "B1" of "Alice" is captured
    Then the request succeeds without any change to the wallet
    And "Alice" has a bankroll of 500 with 500 available

  @EU-1419
  Scenario: Capturing a hold that was never placed records nothing
    # CaptureFunds is a fact (decision 14.69): the wallet never refuses it.
    # A capture of a hold the wallet does not have is a bug of whoever sent
    # it: the wallet records nothing (decision 14.75), and the bug is
    # dead-lettered (decision 14.72).
    Given wallet "Alice" is registered with 1000 deposited
    When the hold "B9" of "Alice" is captured
    Then the wallet of "Alice" records nothing
    And "Alice" has a bankroll of 1000 with 1000 available

  @EU-1420
  Scenario: Releasing a hold restores what is available
    Given wallet "Alice" is registered with 1000 deposited
    And 500 of "Alice"'s funds are held for buy-in "B1" at table "Main"
    When the hold "B1" of "Alice" is released because "the seat was refused"
    Then "Alice" has a bankroll of 1000 with 1000 available
    And "Alice" has no open hold "B1"
    And the wallet of "Alice" balances

  @EU-1421
  Scenario: Releasing a hold that is already closed changes nothing
    Given wallet "Alice" is registered with 1000 deposited
    And 500 of "Alice"'s funds were held for buy-in "B1" at table "Main" and released
    When the hold "B1" of "Alice" is released because "the seat was refused"
    Then the request succeeds without any change to the wallet

  @EU-1422
  Scenario: A captured hold cannot be held again
    # A late duplicate of the original request must not earmark the money a
    # second time.
    Given wallet "Alice" is registered with 1000 deposited
    And 500 of "Alice"'s funds were held for buy-in "B1" at table "Main" and captured
    When 500 of "Alice"'s funds are held for buy-in "B1" at table "Main"
    Then the request succeeds without any change to the wallet
    And "Alice" has a bankroll of 500 with 500 available

  # ==========================================================================
  # Round history and loyalty (reported by the table after each round)
  # ==========================================================================
  # Rule: N/A — loyalty and round history are application concepts

  @EU-1431
  Scenario: A player can join the loyalty programme
    Given wallet "Alice" is registered
    When "Alice" enrolls in the loyalty programme
    Then "Alice" is a loyalty member with 0 points

  @EU-1432
  Scenario: Loyalty points are awarded to members
    Given wallet "Alice" is registered and enrolled in the loyalty programme
    When "Alice" is awarded 20 loyalty points for round 1 at table "Main"
    Then "Alice" is a loyalty member with 20 points

  @EU-1434
  Scenario: The same round's points are awarded only once
    Given wallet "Alice" is registered and enrolled in the loyalty programme
    And "Alice" was awarded 20 loyalty points for round 1 at table "Main"
    When "Alice" is awarded 20 loyalty points for round 1 at table "Main"
    Then the request succeeds without any change to the wallet
    And "Alice" is a loyalty member with 20 points

  @EU-1435
  Scenario: A round result is recorded once per round
    Given wallet "Alice" is registered
    And the result of round 1 at table "Main" was recorded for "Alice" as a net 20 on a wager of 20
    When the result of round 1 at table "Main" is recorded for "Alice" as a net 20 on a wager of 20
    Then the request succeeds without any change to the wallet
    And "Alice" has 1 recorded round result

  # ==========================================================================
  # History written by older versions
  # ==========================================================================
  # Rule: L1

  @EU-1437
  Scenario: A deposit recorded by an older version still counts
    # Older versions stored deposits in a previous shape; it is converted to
    # the current shape whenever history is read.
    Given wallet "Alice" is registered
    And "Alice"'s history holds a deposit of 300 in the previous shape
    When "Alice" deposits 200
    Then "Alice" has a bankroll of 500 with 500 available
    And the wallet of "Alice" balances
