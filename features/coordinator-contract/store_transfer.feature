Feature: Moving a store by export and import
  The way from one store to another, of the same kind or a different one. That
  an application goes on where it was: STORE-CHOICE-001.

  @STORE-MOVE-001
  Rule: An export holds the whole store as it stood at one moment, but no keys; imported into an empty store it gives the same store again, handlers' records included, and otherwise it changes nothing

    Two histories cannot be merged, so a store that holds anything takes no
    import. The notes of what is still to be passed on (STORE-KEEP-002) go along,
    each with who it is for; the import makes none of its own [proposed], so
    nobody is given old history. A file that holds such a note twice, or one for an event
    that is not in it, is not one store's, and nothing of it is imported
    [proposed].

  @C-1210
  Scenario Outline: An imported store is the same store again
    Given a store, <store>, that holds <held>
    When it is exported and imported into an empty one, <new store>, and the application is started on that
    Then <after>

    Examples:
      | store  | new store | held                                                                                                 | after                                                                                                                             |
      | SQLite | SQLite    | three events of order "order-1", the first in the format of an earlier release                       | order "order-1" holds the same three, each at its sequence, with its content, cause and time, and in the format it was written in |
      | SQLite | SQLite    | a snapshot of order "order-1" at sequence 2, its last event                                          | the next command to order "order-1" is decided on that snapshot, and no event is read                                             |
      | SQLite | SQLite    | the position of the projector "OrderSummary" past sequence 3 of order "order-1"                      | "OrderSummary" is handed the event at sequence 4 as the next one                                                                  |
      | SQLite | SQLite    | a dead letter of the projector "OrderSummary"                                                        | the dead letter is listed under the same id, with the same event, reason and time of the failure                                  |
      | SQLite | SQLite    | an event of order "order-1" that the projector "OrderSummary" had still to handle                    | "OrderSummary" is handed it at this start, with no further event of the order                                                     |
      | SQLite | SQLite    | angzarr's suspension of the projector "OrderSummary", and an event of order "order-1" recorded since | "OrderSummary" is still suspended, and is not handed that event                                                                   |
      | SQLite | SQLite    | the mark that order "order-2" was deleted                                                            | a command to order "order-2" is refused with reason ANGZARR_REASON_STREAM_DELETED                                                  |
      | SQLite | SQLite    | an event of order "order-1" that every handler had handled                                           | a projector that is new in the application is not handed it at this start                                                         |

  @parked
  @C-2392
  Scenario Outline: An event is exported and imported in the format that it was kept in
    # Proposed.
    Given a store, <store>, that holds an event of order "order-1" kept in <format>
    When it is exported and imported into an empty one, <new store>
    Then the export names <format>, and shows the event's content as <shown>
    And in the new store the event has the same bytes, and names <format>

    Examples:
      | store  | new store | format                         | shown                             |
      | SQLite | SQLite    | protobuf                       | text, by the names of its fields  |
      | SQLite | SQLite    | json                           | the JSON that was kept, unchanged |
      | SQLite | SQLite    | a format of the platform's own | its raw bytes                     |

  @C-1814
  Scenario Outline: An export made while the application writes shows one moment
    Given an export of a store, <store>, is under way
    When order "order-1" records OrderPlaced, and after that <later>
    Then the export does not hold <the later> without the event of order "order-1"

    Examples:
      | store  | later                                                              | the later                              |
      | SQLite | order "order-2" records OrderPlaced                                | the event of order "order-2"           |
      | SQLite | the projector "OrderSummary" is saved as having handled that event | the position of "OrderSummary" past it |

  @C-2267
  Scenario Outline: An export does not hold the tables that a projector keeps for itself, and says so
    Given a projector "OrderSummary" that keeps its rows in tables of its own in the application's store, <store>, and has handled every event of order "order-1"
    When the application's store is exported
    Then the export holds the position of "OrderSummary" on order "order-1", and none of its rows
    And whoever asked for the export is told that it holds no projector's own tables

    Examples:
      | store  |
      | SQLite |

  @C-1816
  Scenario Outline: An import that cannot give the whole store changes nothing
    Given <export>, and <into>, <store>
    When it is imported into that store
    Then the import is refused with reason ANGZARR_REASON_IMPORT_REFUSED, arg check "<check>"
    And the store holds what it held before, and nothing else

    Examples:
      | store  | export                                  | into                              | check                 |
      | SQLite | a whole export                          | a store that holds a single event | store-not-empty       |
      | SQLite | an export that was cut short            | an empty store                    | export-incomplete     |
      | SQLite | an export from before the first release | an empty store                    | export-format-unknown |
