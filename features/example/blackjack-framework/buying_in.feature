# Allocated: EU-1550 .. EU-1564, EU-1610 .. EU-1619
Feature: Buying in
  A buy-in needs two things from two places: a seat at the table and money
  from the wallet. Neither side can decide alone, so a buy-in is an aggregate
  of its own, which joins the two. It holds the seat, then the money, then
  confirms the seat, then spends the money. It remembers where it is, so every
  step happens once even when messages arrive twice.

  Why this matters:
  - a player is seated only when their money is secured, and their money is
    spent only once they are seated
  - two buy-ins in flight at the same time never mix up their steps
  - the buy-in only coordinates; the table and the wallet make every
    decision

  A buy-in moves through: waiting for funds, waiting for the seat, waiting for
  the money to be spent, then completed.

  The buy-in is told what the table and the wallet recorded, as facts, which it
  cannot refuse. It records what follows, and policies that follow it ask the
  table and the wallet for the next step. A refusal comes back to the policy
  that asked, which tells the buy-in; the side that refuses records nothing.
  Two failures are specified: the wallet cannot fund the buy-in, so the buy-in
  fails and the held seat is released; and the table cannot confirm the seat,
  so the buy-in fails and both the held money and the held seat are released.

  Each step of a failed buy-in is undone by news that its side records and
  cannot refuse, so undoing can never fail or loop. Money held after the buy-in
  failed, and a seat that comes once the buy-in is over, are recorded apart
  and released at once.
  Which refusals are business refusals, and which are bugs, waits on the
  buy-in refusal ruling in docs/design/blackjack-latest-proto-rulings.md.
  See docs/design/integration-aggregates.md.

  # ==========================================================================
  # The happy path
  # ==========================================================================

  @EU-1550
  Scenario: A held seat starts a buy-in and asks the wallet to hold the money
    Given buy-in "B1" has not started
    When seat 0 at table "Main" is held for "Alice" by buy-in "B1" of 500
    Then buy-in "B1" is waiting for funds
    And the wallet of "Alice" is asked to hold 500 for buy-in "B1" at table "Main"

  @EU-1551
  Scenario: Held money leads to confirming the seat
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for funds
    When the wallet of "Alice" holds 500 for buy-in "B1"
    Then buy-in "B1" is waiting for the seat
    And table "Main" is asked to confirm buy-in "B1"

  @EU-1552
  Scenario: A confirmed seat leads to spending the money
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for the seat
    When "Alice" is seated at seat 0 of table "Main" through buy-in "B1" with a stack of 500
    Then buy-in "B1" is waiting for the money to be spent
    And the wallet of "Alice" is told to spend the hold for buy-in "B1"

  @EU-1553
  Scenario: Spent money completes the buy-in
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for the money to be spent
    When the wallet of "Alice" spends 500 for buy-in "B1"
    Then buy-in "B1" is completed
    And nothing more is asked of the table or the wallet

  # ==========================================================================
  # A refusal
  # ==========================================================================

  @EU-1562
  Scenario: A wallet that cannot fund the buy-in fails it and frees the seat
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for funds
    And the wallet of "Alice" has less than 500 available
    When the wallet of "Alice" refuses to hold 500 for buy-in "B1"
    Then the wallet of "Alice" records nothing for buy-in "B1"
    And buy-in "B1" has failed because the funds were insufficient
    And table "Main" is told to release seat 0 for buy-in "B1"

  @EU-1563
  Scenario: A table that cannot confirm the seat fails the buy-in and frees the money
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for the seat
    And seat 0 of table "Main" is no longer held for buy-in "B1"
    When table "Main" refuses to confirm buy-in "B1"
    Then table "Main" records nothing for buy-in "B1"
    And buy-in "B1" has failed because the seat could not be confirmed
    And the wallet of "Alice" is told to release the hold for buy-in "B1"

  @EU-1610
  Scenario: A failed buy-in undoes every step it completed
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for the seat
    When table "Main" refuses to confirm buy-in "B1"
    Then buy-in "B1" has failed because the seat could not be confirmed
    And the wallet of "Alice" is told to release the hold for buy-in "B1"
    And table "Main" is told to release seat 0 for buy-in "B1"
    And neither can refuse what it is told

  @EU-1611
  Scenario: Money held after the buy-in failed is released at once
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" has failed because the funds were insufficient
    When the wallet of "Alice" holds 500 for buy-in "B1"
    Then buy-in "B1" has still failed
    And the wallet of "Alice" is told to release the hold for buy-in "B1"
    And table "Main" is not asked to confirm buy-in "B1"

    @EU-1614
  Scenario: A seat confirmed after the buy-in failed is freed at once
    # A crash can have the table asked again about a seat that it refused, and
    # by then it may agree. Without this the player would sit without paying.
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" has failed because the seat could not be confirmed
    When "Alice" is seated at seat 0 of table "Main" through buy-in "B1" with a stack of 500
    Then buy-in "B1" has still failed
    And table "Main" is told to release seat 0 for buy-in "B1"
    And the wallet of "Alice" is not told to spend anything for buy-in "B1"

  @EU-1615
  Scenario Outline: A seat held for a buy-in that is over is freed at once
    # A client may use the id of an old buy-in again.
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" <is over>
    When seat 1 at table <table> is held for "Alice" by buy-in "B1" of 500
    Then buy-in "B1" <still>
    And table <table> is told to release seat 1 for buy-in "B1"
    And the wallet of "Alice" is not asked to hold anything for buy-in "B1"

    Examples:
      | is over                                       | table  | still                  |
      | has failed because the funds were insufficient | "Main" | has still failed       |
      | is completed                                  | "Main" | is still completed     |
      | is completed                                  | "Side" | is still completed     |

  @EU-1612
  Scenario: A seat released twice is released once
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" has failed because the seat could not be confirmed
    And table "Main" was told to release seat 0 for buy-in "B1"
    When table "Main" is told again to release seat 0 for buy-in "B1"
    Then table "Main" records nothing more for buy-in "B1"

  # ==========================================================================
  # Robustness
  # ==========================================================================

  @EU-1557
  Scenario: News about a different buy-in is ignored
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for funds
    When the wallet of "Alice" holds 500 for buy-in "B7"
    Then buy-in "B1" is still waiting for funds
    And nothing is asked of the table or the wallet

  @EU-1558
  Scenario: The same news delivered twice moves the buy-in once
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for the seat
    And table "Main" was asked to confirm buy-in "B1"
    When the wallet of "Alice" holds 500 for buy-in "B1"
    Then buy-in "B1" is still waiting for the seat
    And table "Main" is not asked to confirm buy-in "B1" again

  @EU-1559
  Scenario: Two buy-ins do not interfere
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for funds
    And buy-in "B2" for "Bob" at seat 1 of table "Main" is waiting for funds
    When the wallet of "Bob" holds 500 for buy-in "B2"
    Then buy-in "B2" is waiting for the seat
    And buy-in "B1" is still waiting for funds

  @EU-1560
  Scenario: The buy-in remembers its progress from its own history
    Given the history of buy-in "B1" is:
      | step                                                   |
      | buy-in "B1" started for "Alice" at seat 0 of "Main" for 500 |
      | funds held for buy-in "B1"                             |
      | seat confirmed for buy-in "B1" with a stack of 500     |
    When the buy-in is rebuilt from its history
    Then buy-in "B1" is waiting for the money to be spent
    And it belongs to "Alice", seat 0 of table "Main", for 500

  @EU-1561
  Scenario: The buy-in's requests carry the conversation they belong to
    # The buy-in never names the conversation itself; the framework carries
    # it from the news that led to the request, so that a person can follow
    # one conversation through every aggregate.
    Given buy-in "B1" for "Alice" at seat 0 of table "Main" is waiting for funds in conversation "C1"
    When the wallet of "Alice" holds 500 for buy-in "B1"
    Then the request to confirm buy-in "B1" belongs to conversation "C1"
