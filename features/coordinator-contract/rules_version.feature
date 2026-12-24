Feature: Rules version - recording who decided, and choosing snapshots
  A business binary's version is fixed when it is built, given when its
  coordinator asks it to describe its component, and reported with every
  answer. How versions are compared: docs/design/snapshots.md §4. A query is
  judged by the same rule against the answering coordinator's own
  registration, and uses no snapshot while that coordinator holds none.

  Background:
    Given an "order" aggregate registered with state type "orders.v1.OrderState" and rules version "1.4.2+build.7"

  # ===========================================================================
  # Recording the version
  # ===========================================================================

  @rules_version
  @C-0521
  Scenario: A process manager's own events record the version it reported
    Given a process manager "Fulfillment" registered with rules version "2.0.1"
    When the process manager handles an OrderPlaced event with a FulfillmentStarted event, reporting rules version "2.0.1"
    Then the FulfillmentStarted event records rules version "2.0.1"

  # ===========================================================================
  # Queries
  # ===========================================================================

  @snapshot_selection @query
  @C-0554
  Scenario Outline: A query returns a snapshot only if it passes the registered component's rule
    Given order "order-1" has a snapshot at sequence 5 of state type "/orders.v1.OrderState" recorded under rules version "<snapshot version>"
    And order "order-1" has events at sequences 0 to 7
    When a client queries the events of order "order-1"
    Then the result <carries>

    Examples:
      | snapshot version | carries                                             |
      | 1.4.0            | carries the snapshot at sequence 5 and events 6 to 7 |
      | 1.5.0            | carries no snapshot and events 0 to 7                |

  @snapshot_selection @query
  @C-0555
  Scenario Outline: A query as of a point in history applies the same rule
    Given order "order-1" has a snapshot at sequence 5 of state type "/orders.v1.OrderState" recorded under rules version "<snapshot version>"
    And order "order-1" has events at sequences 0 to 9
    When a client queries order "order-1" as of sequence 7
    Then the result <carries>

    Examples:
      | snapshot version | carries                                             |
      | 1.4.9            | carries the snapshot at sequence 5 and events 6 to 7 |
      | 2.0.0            | carries no snapshot and events 0 to 7                |

  @snapshot_selection @query
  @C-0556
  Scenario: A query server holding no registration answers a query with no snapshot
    # A coordinator before its first successful describe, or a standalone
    # query server, which has no component behind it (query_server.feature).
    Given the answering query server holds no registration for the "order" aggregate
    And order "order-1" has a snapshot at sequence 5 of state type "/orders.v1.OrderState" recorded under rules version "1.4.2+build.7"
    And order "order-1" has events at sequences 0 to 7
    When a client queries the events of order "order-1"
    Then the result carries no snapshot and events 0 to 7

  @snapshot_selection @query
  @C-0560
  Scenario Outline: During a rolling deployment each coordinator judges a query by its own instance's version
    Given a second "order" instance at rules version "1.5.0+build.1" behind its own coordinator
    And order "order-1" has a snapshot at sequence 5 of state type "/orders.v1.OrderState" recorded under rules version "1.4.0"
    And order "order-1" has events at sequences 0 to 7
    When a client's query for the events of order "order-1" is answered by the coordinator of the instance at "<instance>"
    Then the result <carries>

    Examples:
      | instance      | carries                                              |
      | 1.4.2+build.7 | carries the snapshot at sequence 5 and events 6 to 7 |
      | 1.5.0+build.1 | carries no snapshot and events 0 to 7                |

  # ===========================================================================
  # Registering and reporting a version
  # ===========================================================================

  @rules_version
  @C-0559
  Scenario: A process manager answer reporting another version is refused
    Given a process manager "Fulfillment" registered with rules version "2.0.1"
    When the process manager answers an OrderPlaced event with a FulfillmentStarted event, reporting rules version "2.0.2"
    Then no FulfillmentStarted event is persisted
    And the OrderPlaced event is dead-lettered as rejected_events and an alert is raised

  # ===========================================================================
  # Where snapshots come from
  # ===========================================================================

  @snapshot_source
  @C-0569
  Scenario: By default only the newest snapshot is kept
    Given the "order" aggregate has the default snapshot storage policy
    When business code answers three AddItem commands for order "order-1"
    Then order "order-1" has exactly one stored snapshot
    And it is the state returned with the third answer

  @AGG-STATE-002
  Rule: A snapshot saves reading and changes no decision; it is recorded with its events or not at all, and one that cannot be made to fit the present business logic is not used

    It can always be made again from the events. Writing it later could put an
    old one over a newer one. A new release may work out the same kind of
    state differently, so one made under another major or minor version is not
    used.

  @snapshot_source
  @C-0519
  Scenario Outline: A snapshot that is due holds the state after the events recorded with it
    Given a snapshot of order "order-1" is due with its next events, and its last event is at sequence 2
    When <message> records two events on it
    Then order "order-1" has a snapshot at sequence 4, holding the state that all its events give
    And the snapshot names the state's type, OrderState, and rules version "1.4.2+build.7"

    Examples:
      | message                    |
      | an AddItem command         |
      | a RecordItemDelivery fact  |

  @snapshot_selection
  @C-0568
  Scenario Outline: A decision from a snapshot is the one the whole stream gives, and less is read
    Given the "order" aggregate is registered with rules version "<registered>"
    And order "order-1" holds events at sequences 0 to 7, and a snapshot of its state at sequence <at>, recorded under rules version "<recorded>"
    When a client sends an AddItem command to order "order-1"
    Then business logic is given the snapshot and <later>
    And it decides on the state that all 8 events give

    Examples:
      | registered         | recorded           | at | later                                 |
      | 1.4.2+build.7      | 1.4.2+build.7      | 5  | the events at sequences 6 and 7 alone |
      | 1.4.2+build.7      | 1.4.2+build.7      | 7  | no event                              |
      | 1.4.2+build.7      | 1.4.0              | 5  | the events at sequences 6 and 7 alone |
      | 1.4.2+build.7      | 1.4.9+build.12     | 5  | the events at sequences 6 and 7 alone |
      | 1.4.2+build.7      | 1.4.3-rc.1         | 5  | the events at sequences 6 and 7 alone |
      | 1.4.2+build.7      | v1.4.0             | 5  | the events at sequences 6 and 7 alone |
      | 1.4.2+build.7      | V1.4.9             | 5  | the events at sequences 6 and 7 alone |
      | v1.4.2             | 1.4.0              | 5  | the events at sequences 6 and 7 alone |
      | vv1.4.2            | vv1.4.2            | 5  | the events at sequences 6 and 7 alone |
      | build-2026-10-19.3 | build-2026-10-19.3 | 5  | the events at sequences 6 and 7 alone |

  @snapshot_selection
  @C-0524
  Scenario Outline: A snapshot that does not fit is not used, and the command is decided on the events
    Given the "order" aggregate is registered with rules version "<registered>", and no upcaster takes LegacyOrderState
    And order "order-1" holds events at sequences 0 to 7, and a snapshot at sequence 5 of type <type>, recorded under rules version "<recorded>"
    When a client sends an AddItem command to order "order-1"
    Then business logic is given no snapshot, and the events at sequences 0 to 7
    And the command is accepted

    Examples:
      | registered         | recorded           | type             |
      | 1.4.2+build.7      | 1.4.2+build.7      | LegacyOrderState |
      | 1.4.2+build.7      | 1.3.9              | OrderState       |
      | 1.4.2+build.7      | 1.5.0              | OrderState       |
      | 1.4.2+build.7      | 2.4.2              | OrderState       |
      | 1.4.2+build.7      | 0.4.2              | OrderState       |
      | v1.4.2             | v1.5.0             | OrderState       |
      | 1.4.2+build.7      | vv1.4.2            | OrderState       |
      | 1.4.2+build.7      | 1.4                | OrderState       |
      | 1.4.2+build.7      | release-1.4.2      | OrderState       |
      | 1.4.2+build.7      |                    | OrderState       |
      | build-2026-10-19.3 | build-2026-10-19.4 | OrderState       |
      | build-2026-10-19.3 | 1.4.2              | OrderState       |

  @upcasting
  @C-1251
  Scenario: An old snapshot is brought to its current form, and stays as it was stored
    Given the "order" upcaster turns OrderStateV1 into OrderState, carrying across a field that OrderState no longer has
    And order "order-1" has a usable snapshot at sequence 0 whose state is an OrderStateV1 that holds that field
    When a client sends an AddItem command to order "order-1"
    Then business logic is given the snapshot at sequence 0 as an OrderState, with what the upcaster made of that field
    And the stored snapshot is unchanged

  @snapshot_source
  @C-1435
  Scenario: A command whose snapshot cannot be stored records none of its events
    Given a snapshot of order "order-1" is due with its next answer
    And that snapshot cannot be stored
    When an AddItem command is handled for order "order-1"
    Then the command fails as one whose events cannot be stored does
    And order "order-1" holds no event of it, and its stored snapshot is as it was

  @snapshot_selection
  @C-1260
  Scenario: An aggregate declaring no state is never snapshotted
    Given the "order" aggregate declares no state
    And order "order-1" has a snapshot at sequence 5 of state type "/orders.v1.OrderState" recorded under rules version "1.4.2+build.7"
    And order "order-1" has events at sequences 0 to 7
    When the coordinator delivers an AddItem command for order "order-1"
    Then business code receives no snapshot
    And business code receives the events at sequences 0 to 7
    And no snapshot of order "order-1" is written
