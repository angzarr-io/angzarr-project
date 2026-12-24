Feature: Order policy dispatch
  The OrderPolicy (fixture/FIXTURE.md) proves the translation-side dispatch
  mechanisms every router implements identically. What a policy sends is
  HANDLER-SEND-001.

  @policy
  @C-0710
  Scenario: An undeclared event emits nothing
    Given an order policy delivering to "inventory"
    When a Reserve event is dispatched
    Then the policy emits no commands

  @policy
  @C-0711
  Scenario: A policy handler sees the triggering event's sequence
    Given an order policy delivering to "inventory"
    When an Increased event at sequence 7 is dispatched
    Then the policy handler saw source sequence 7
