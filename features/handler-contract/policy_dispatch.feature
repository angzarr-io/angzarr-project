Feature: Order policy dispatch
  The OrderPolicy (fixture/FIXTURE.md) proves the translation-side dispatch
  mechanisms every router implements identically: React is handed one
  stream's book of events, one event or one or more as the policy
  declares (decisions 14.118 and 14.174), and a declared source event
  answers an Output holding a Cover naming the destination root, the
  payload in its arm, a command or a fact (decisions 14.91 and 14.179), and the event that
  caused it, passed through unstamped
  and unchecked (the coordinator addresses, checks and stamps it, decision
  14.42); its handler sees the triggering event's sequence, and an
  undeclared event emits nothing. Ported from angzarr-router's own
  conformance features.

  @policy
  @C-0709
  Scenario: A declared event emits a command, as a root and a payload
    Given an order policy delivering to "inventory"
    When React is handed a book holding only an Increased event at sequence 7
    Then the policy emits one output, a Reserve in the command arm with the root business code named, naming sequence 7 as its cause
    And the output carries no aggregate, no edition, no command id and no correlation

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
