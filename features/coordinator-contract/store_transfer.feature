Feature: Moving a store by export and import
  The way from one store to another, of the same kind or a different one. That
  an application goes on where it was: STORE-CHOICE-001.

  @STORE-MOVE-001
  Rule: An export holds the whole store as it stood at one moment, but no keys; imported into an empty store it gives the same store again, handlers' records included, and otherwise it changes nothing

    Two histories cannot be merged, so a store that holds anything takes no
    import.

  @C-1210
  Scenario Outline: An imported store is the same store again
    Given a store that holds <held>
    When it is exported and imported into an empty one, and the application is started on that
    Then <after>

    Examples:
      | held                                                                                                          | after                                                                                                                             |
      | three events of order "order-1", the first in the format of an earlier release                                | order "order-1" holds the same three, each at its sequence, with its content, cause and time, and in the format it was written in |
      | a snapshot of order "order-1" at sequence 2, its last event                                                   | the next command to order "order-1" is decided on that snapshot, and no event is read                                             |
      | the position of the reactor "ShipmentBooker" past sequence 3 of order "order-1", and its entry for that order | "ShipmentBooker" is handed the event at sequence 4 as the next one, with that entry                                               |
      | a dead letter of the projector "OrderSummary"                                                                 | the dead letter is listed under the same id, with the same event, causes and number of failures                                   |
      | an event of order "order-1" that the projector "OrderSummary" had still to handle                             | at the order's next event, "OrderSummary" is handed both                                                                          |
      | angzarr's suspension of the projector "OrderSummary", and an event of order "order-1" recorded since          | "OrderSummary" is still suspended, and is not handed that event                                                                   |
      | the alias "orders", standing for the projector "OrderSummary2"                                                | whoever looks up "orders" is answered by "OrderSummary2"                                                                          |
      | the mark that order "order-2" was deleted                                                                     | a command to order "order-2" is refused with reason ANGZARR_REASON_STREAM_PURGED                                                  |

  @C-1814
  Scenario Outline: An export made while the application writes shows one moment
    Given an export of a store is under way
    When order "order-1" records OrderPlaced, and after that <later>
    Then the export does not hold <the later> without the event of order "order-1"

    Examples:
      | later                                                              | the later                              |
      | order "order-2" records OrderPlaced                                | the event of order "order-2"           |
      | the projector "OrderSummary" is saved as having handled that event | the position of "OrderSummary" past it |

  @C-2267
  Scenario: An export does not hold the tables that a projector keeps for itself, and says so
    Given a projector "OrderSummary" that keeps its rows in tables of its own, and has handled every event of order "order-1"
    When the application's store is exported
    Then the export holds the position of "OrderSummary" on order "order-1", and none of its rows
    And whoever asked for the export is told that it holds no projector's own tables

  # C-1815 (a store with an unsent delete is not exported) is retired: a store
  # holds no unsent delete.

  @C-1816
  Scenario Outline: An import that cannot give the whole store changes nothing
    Given <export>, and <store>
    When it is imported into that store
    Then the import is refused with reason ANGZARR_REASON_IMPORT_REFUSED, arg check "<check>"
    And the store holds what it held before, and nothing else

    Examples:
      | export                                       | store                             | check                 |
      | a whole export                               | a store that holds a single event | store-not-empty       |
      | an export that was cut short                 | an empty store                    | export-incomplete     |
      | an export from before the first release     | an empty store                    | export-format-unknown |
