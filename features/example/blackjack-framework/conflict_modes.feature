# Allocated: EU-1620 .. EU-1639
Feature: A lobby profile edited from stale screens
  A person's lobby profile (the "lobby" aggregate, rooted at their player
  root) holds their preferred seat and their favourite tables, in their
  order. They edit it from a settings screen, which sends what it showed
  as the expected sequence, so two screens open at once decide from views
  that may have moved on (decision 14.122).

  Why this matters:
  - an edit from a stale screen that cannot lose anyone's change goes
    through, so a person is not sent back for nothing
  - an edit that would overwrite a change the screen never showed is sent
    back to be decided again, never applied blind
  - every edit is still decided on the profile as it is now

  Each edit names its conflict mode. Adding and removing a favourite and
  setting the preferred seat are COMMUTATIVE: the events written since the
  screen's view are checked against the edit's events, pair by declared
  pair. A preferred seat set does not commute with another preferred seat
  set: two screens setting it would lose one of the two. Reordering the
  favourites is AGGREGATE_HANDLES: the profile is handed what changed
  since the screen's view and merges it.

  Background:
    Given "Alice"'s lobby profile prefers seat 2 and has favourites "t-1" and "t-2"

  # ==========================================================================
  # COMMUTATIVE
  # ==========================================================================

  @EU-1620
  Scenario: A favourite added from a stale screen goes through when every change since commutes with it
    Given "Alice"'s screen showed her profile before her other screen added favourite "t-3" and set her preferred seat to 4
    When the stale screen adds favourite "t-4"
    Then "Alice"'s favourites are "t-1", "t-2", "t-3" and "t-4"
    And her preferred seat is 4

  @EU-1621
  Scenario: A preferred seat set from a stale screen is sent back when another screen set it since
    Given "Alice"'s screen showed her profile before her other screen set her preferred seat to 4
    When the stale screen sets her preferred seat to 5
    Then the edit is sent back to be decided again, because a preferred seat set does not commute with a preferred seat set
    And her preferred seat is 4

  @EU-1622
  Scenario: A preferred seat set from a stale screen goes through when only her favourites changed since
    Given "Alice"'s screen showed her profile before her other screen removed favourite "t-1"
    When the stale screen sets her preferred seat to 5
    Then her preferred seat is 5
    And her favourites are "t-2"

  @EU-1623
  Scenario: A favourite added from a stale screen is still decided on her profile as it is now
    Given "Alice" may keep at most 3 favourites
    And "Alice"'s screen showed her profile before her other screen added favourite "t-3"
    When the stale screen adds favourite "t-4"
    Then the edit is refused: her favourites are full at 3
    And her favourites are "t-1", "t-2" and "t-3"

  # ==========================================================================
  # AGGREGATE_HANDLES
  # ==========================================================================

  @EU-1624
  Scenario: Reordering from a stale screen keeps the favourites added since and drops those removed since
    Given "Alice"'s screen showed her favourites "t-1" and "t-2"
    And her other screen then added favourite "t-3" and removed favourite "t-1"
    When the stale screen reorders her favourites to "t-2" then "t-1"
    Then the profile is handed the changes since the screen's view to merge
    And her favourites are "t-2" then "t-3"

  @EU-1625
  Scenario: Reordering from a screen that shows the profile as it is applies the order as given
    When "Alice"'s screen reorders her favourites to "t-2" then "t-1"
    Then the profile is handed no change to merge
    And her favourites are "t-2" then "t-1"
