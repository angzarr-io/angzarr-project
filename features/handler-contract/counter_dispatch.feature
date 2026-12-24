Feature: Counter aggregate dispatch
  The CounterAggregate (fixture/FIXTURE.md) proves the dispatch mechanisms
  every router implements identically, the Rust one and the Python one:
  prior events fold into state, commands emit events with historical
  context (answered as payloads only, HandleResponse.events: the
  coordinator wraps them and stamps sequences and meta, decision 14.78),
  business rules refuse with a typed refusal (decision 14.95), and
  unclassified or unknown commands surface as coded errors. Ported from angzarr-router's
  own conformance features, so this tier is the router's complete contract
  (decision 14.42). The router guards no envelope: the coordinator builds
  every delivery well formed.

  @counter
  @C-0699
  Scenario: A fresh counter supplies no prior-history evidence to the handler
    Given a new counter
    When the operator increases the counter by 1
    Then the handler saw no prior history, at next sequence 0

  @counter
  @C-0700
  Scenario: Prior events are reported to the handler as historical evidence
    Given a counter that has already recorded 2 increases
    When the operator increases the counter by 1
    Then the handler saw prior history, at next sequence 2

  @counter
  @C-0702
  Scenario Outline: Commands and events route by fully-qualified name under any type-URL prefix
    Given a counter that has already recorded 2 increases under the "<prefix>" type-URL prefix
    When the operator increases the counter by 1 under the "<prefix>" type-URL prefix
    Then the handler saw a counter of 2, at next sequence 2

    Examples:
      | prefix               |
      | type.googleapis.com/ |
      | /                    |
      | example.com/types/   |
