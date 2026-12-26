Feature: Rules version - recording who decided, and choosing snapshots
  A business binary's version is fixed when it is built, given when its
  coordinator asks it to describe its component, and reported with every
  answer. How versions are compared: docs/design/snapshots.md §4. A query is
  judged by the same rule against the answering coordinator's own
  registration, and uses no snapshot while that coordinator holds none.

  Background:
    Given an "order" aggregate registered with state type "orders.v1.OrderState" and rules version "1.4.2+build.7"

  # ===========================================================================
  # Queries
  # ===========================================================================

  # C-0554 and C-0555 (a query's result carrying a snapshot of an older version)
  # are retired: a snapshot of any other version is not used (AGG-STATE-002).

  @snapshot_selection @query
  @parked
  @C-0556
  Scenario: A query server holding no registration answers a query with no snapshot
    # A coordinator before its first successful describe, or a standalone
    # query server, which has no component behind it (query_server.feature).
    Given the answering query server holds no registration for the "order" aggregate
    And order "order-1" has a snapshot at sequence 5 of state type "/orders.v1.OrderState" recorded under rules version "1.4.2+build.7"
    And order "order-1" has events at sequences 0 to 7
    When a client queries the events of order "order-1"
    Then the result carries no snapshot and events 0 to 7

  @AGG-STATE-002
  Rule: A snapshot saves reading and changes no decision; it is recorded with its events or not at all, and one made under another version of the business logic is not used

    It can always be made again from the events. Writing it later could put an
    old one over a newer one. Any new release, a patch included, may work
    out the same kind of state differently, so one made under any other version
    is not used, and none is upcast. A failure of a snapshot's own costs only
    the reading it would have saved, so it is logged and fails no command. One
    that could not be saved stays due: the next command tries again.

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

  @snapshot_source
  @C-2258
  Scenario Outline: A snapshot is due after a hundred events, unless the platform names another number
    Given the platform <setting>
    And order "order-1" has gained <gained> events since its last snapshot
    When an AddItem command records one event on it
    Then order "order-1" <outcome>

    Examples:
      | setting                                           | gained | outcome                               |
      | names no number                                   | 98     | keeps the snapshot that it has        |
      | names no number                                   | 99     | has a new snapshot, at its last event |
      | has a snapshot taken after 10 events              | 9      | has a new snapshot, at its last event |
      | has one taken after 10 events for "order" alone   | 9      | has a new snapshot, at its last event |
      | has one taken after 10 events for "payment" alone | 9      | keeps the snapshot that it has        |

  @snapshot_selection
  @C-0568
  Scenario Outline: A decision from a snapshot is the one the whole stream gives, and less is read
    Given the "order" aggregate is registered with rules version "<version>"
    And order "order-1" holds events at sequences 0 to 7, and a snapshot of its state at sequence <at>, recorded under that version
    When a client sends an AddItem command to order "order-1"
    Then business logic is given the snapshot and <later>
    And it decides on the state that all 8 events give

    Examples:
      | version            | at | later                                 |
      | 1.4.2+build.7      | 5  | the events at sequences 6 and 7 alone |
      | 1.4.2+build.7      | 7  | no event                              |
      | build-2026-10-19.3 | 5  | the events at sequences 6 and 7 alone |

  @snapshot_selection
  @C-0524
  Scenario Outline: A snapshot that does not fit is not used, and the command is decided on the events
    Given the "order" aggregate is registered with rules version "1.4.2+build.7"
    And order "order-1" holds events at sequences 0 to 7, and a snapshot at sequence 5 of type <type>, recorded under rules version "<recorded>"
    When a client sends an AddItem command to order "order-1"
    Then business logic is given no snapshot, and the events at sequences 0 to 7
    And the command is accepted

    Examples:
      | recorded       | type             |
      | 1.4.2+build.7  | LegacyOrderState |
      | 1.4.1+build.7  | OrderState       |
      | 1.4.2+build.8  | OrderState       |
      | v1.4.2+build.7 | OrderState       |
      | 1.5.0          | OrderState       |
      |                | OrderState       |

  @snapshot_source
  @C-1435
  Scenario Outline: A snapshot that cannot be made or saved is left out and logged, and the command stands
    Given an application whose store is <store>
    And a snapshot of order "order-1" is due with its next events, and <fault>
    When a client sends an AddItem command to order "order-1"
    Then the command is accepted, and its event is recorded
    And the snapshot stored before is as it was, and the log names order "order-1" and why the new one failed
    And once that has passed, the next command to order "order-1" records its event and a snapshot with it

    Examples:
      | store  | fault                                 |
      | SQLite | its state cannot be turned into bytes |
      | SQLite | it is larger than the store takes     |

  @snapshot_selection
  @C-1603
  Scenario: A snapshot whose content does not decode is logged, and the command is decided on the events
    Given order "order-1" holds events at sequences 0 to 7, and a snapshot at sequence 5 whose content does not decode
    When a client sends an AddItem command to order "order-1"
    Then the command is accepted, decided on the state that all 8 events give
    And the log names order "order-1" and why its snapshot could not be read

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
