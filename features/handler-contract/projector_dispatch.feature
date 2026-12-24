Feature: Counter projector dispatch
  The CounterProjector (fixture/FIXTURE.md) proves the read-side dispatch
  mechanisms every router implements identically. A projector lists every
  aggregate it reads; there is no wildcard aggregate (decision 14.53).

  @projector
  @C-0713
  Scenario: A delivery from an undeclared aggregate folds nothing
    Given a counter projection
    When 3 events are delivered in aggregate "inventory"
    Then the projection records nothing
