Feature: What the store keeps, and what a reader sees of it
  The store holds the events, the only copy of what happened, and apart from
  them what each handler has done and kept. What fails when it cannot be used:
  store_failure.feature. What a delete removes: processed_state.feature.

  @STORE-KEEP-001
  Rule: Once a write is answered as saved, neither a crash nor a loss of power undoes it, and nothing changes its events, or removes them but a delete

    There is no other copy of the events, and a mistake is corrected by a
    later one. A platform whose database is set to answer sooner gives up the
    first half.

  @C-1800
  Scenario Outline: What was answered as saved is there after a crash and after a loss of power
    Given an application whose store is <store>
    And <answered>
    When <failure> right after that answer, and the application starts again
    Then <there>

    Examples:
      | store  | answered                                                                                            | failure                             | there                                          |
      | SQLite | a client was told that its AddItem command was accepted, its event at sequence 3 of order "order-1" | the application's process is killed | order "order-1" holds that event at sequence 3 |
      | SQLite | a client was told that its AddItem command was accepted, its event at sequence 3 of order "order-1" | the machine loses power             | order "order-1" holds that event at sequence 3 |
      | SQLite | an alert said that angzarr has suspended the projector "OrderSummary"                               | the machine loses power             | "OrderSummary" is still suspended              |

  @C-1801
  Scenario Outline: A recorded event stays as it was recorded
    Given an application whose store is <store>
    And order "order-1" recorded OrderPlaced at sequence 0
    When <later>
    Then order "order-1" still holds OrderPlaced at sequence 0, with the content, time, cause and version it was recorded with

    Examples:
      | store  | later                                                                      |
      | SQLite | order "order-1" records many further events, and a snapshot of it is saved |
      | SQLite | an operator ends order "order-1"                                           |
      | SQLite | an operator deletes order "order-2"                                        |

  @STORE-KEEP-002
  Rule: A step's events, position, entry and dead letters are saved in one write: all of them, or none; a due snapshot is saved with them, or left out and logged

    A half-saved step would lose a message or do something twice, and nobody
    could tell which. A step is the handling of one command or fact, or of
    one event by one handler. What a handler sent before the write is known
    by its id when it is sent again. That a snapshot which cannot be saved is
    left out and logged is shown by C-1435.

  @C-1802
  Scenario Outline: A step cut off while it is being saved leaves nothing, and done again it leaves everything
    Given an application whose store is <store>
    And <step>
    When the application crashes while that is being saved, and starts again
    Then <nothing>
    And <again>

    Examples:
      | store  | step                                                                                                                   | nothing                                                                      | again                                                                                                                                                                                        |
      | SQLite | business logic accepted a client's AddItem command for order "order-1" with two events, a snapshot being due with them | order "order-1" holds neither event, and its snapshot is the one from before | when the client sends the command again, order "order-1" holds both events and the new snapshot                                                                                              |
      | SQLite | the projector "OrderSummary" failed for good on the event at sequence 3 of order "order-1"                             | no dead letter of "OrderSummary" is listed                                   | when the order records its next event, "OrderSummary" is handed the event at sequence 3 again, and when it fails again there is one dead letter, and its position is still before that event |

    @parked
    Examples:
      | store  | step                                                                                                                         | nothing                          | again                                                                                                                                                                                           |
      | SQLite | the reactor "ShipmentBooker" answered the event at sequence 3 of order "order-1" with a new entry and a ReserveStock command | the entry is the one from before | when the order records its next event, "ShipmentBooker" is handed the event at sequence 3 again, and once that is saved the entry is the new one, and the command's target has recorded it once |

  @STORE-KEEP-003
  Rule: A write is refused, and saves nothing, if since they were read the stream it adds to has grown, the stream it answers was deleted, or the handler's position or entry has changed or gone, whichever process did it

    Nothing is locked while business logic decides, so whoever decided on an
    old view must not write over what it did not see. What is done next is
    AGG-SEQ-002's, HANDLER-ENTRY-001's and HANDLER-DELETE-001's.

  @C-1803
  Scenario Outline: An answer to what another process has changed meanwhile is not saved
    Given two processes of one application share a store, <store>, and in the first <handling>
    When the second <changes>, and the first then answers
    Then nothing of that answer is saved or sent
    And <next>

    Examples:
      | store  | handling                                                                                                            | changes                                               | next                                                                                                                     |
      | SQLite | business logic is deciding an AddItem command on the 3 events of order "order-1"                                    | records a fourth event on order "order-1"             | the command is decided again, on all 4 events                                                                            |
      | SQLite | the projector "OrderSummary" is handling the event at sequence 3 of order "order-1"                                 | saves that "OrderSummary" has handled that event      | the entry of "OrderSummary" for order "order-1" counts that event once                                                   |
      | SQLite | the policy "OrderToInventory" is handling the first event it was ever handed of order "order-1"                     | deletes order "order-1"                               | "OrderToInventory" is handed the delete of order "order-1"                                                               |
      | SQLite | the projector "OrderSummary" is handling the event at sequence 3 of order "order-1", given its entry for that order | removes that entry, and leaves the position as it was | "OrderSummary" is handed the events at sequences 0 to 2 again, the first with no entry, and then the event at sequence 3 |

    @parked
    Examples:
      | store  | handling                                                                                                            | changes                                                | next                                                                    |
      | SQLite | the reactor "ShipmentBooker" is handling the event at sequence 3 of order "order-1", given its entry for that order | replaces that entry, and leaves the position as it was | "ShipmentBooker" is handed the event again, with the entry as it now is |

  @STORE-KEEP-004
  Rule: A handler's records are kept as they are given, and never checked against the events it was given, which may be in another store

    A position says how far a handler got, not what a store holds. The cost:
    an older copy of the events that is put back without the positions goes
    unnoticed.

  @C-1520
  Scenario Outline: A position in a stream that its store does not hold is kept as it is
    Given the projector "OrderArchive" keeps its records in a store of its own, <store>, which holds no order
    And its position on order "order-1" is past sequence 7
    When <what happens> and "OrderArchive" is started on it
    Then nothing is refused or reported missing
    And the next event that "OrderArchive" is handed of order "order-1" is the one at sequence 8

    Examples:
      | store  | what happens                                           |
      | SQLite | that store is opened again                             |
      | SQLite | that store is exported and imported into an empty one, |

  @STORE-KEEP-005
  Rule: A stream keeps one snapshot, the newest; an older one never replaces it

    A snapshot only saves reading. A question about an earlier moment reads
    from the first event instead.

  @snapshot_source
  @C-0569
  Scenario Outline: Only the newest snapshot of a stream is kept
    Given an application whose store is <store>
    And order "order-1" holds events at sequences 0 to 9, and a snapshot at sequence <kept>
    When a snapshot of it at sequence <saved> is saved
    Then order "order-1" has exactly one snapshot, at sequence 8

    Examples:
      | store  | kept | saved |
      | SQLite | 5    | 8     |
      | SQLite | 8    | 5     |

  @STORE-READ-001
  Rule: A reader sees each write whole or not at all, and every write that was answered before it began to read

    A handler that is told of an event must find it, and no decision may rest
    on half a write. So a copy that lags behind, such as a read replica, cannot
    serve as the store.

  @C-1804
  Scenario Outline: What is written during a read is not in it, and is whole in the next
    Given an application whose store is <store>
    And order "order-1" holds events at sequences 0 to 4, and a client has begun to read them
    When <write> before that read is finished
    Then the read gives the events at sequences 0 to 4, and nothing else
    And a read that begins afterwards <gives>

    Examples:
      | store  | write                                                            | gives                                                     |
      | SQLite | a command records events at sequences 5 and 6 on order "order-1" | gives the events at sequences 0 to 6                      |
      | SQLite | order "order-1" is deleted                                       | gives no event, and says that order "order-1" was deleted |

  @C-1805
  Scenario Outline: What was answered as saved is found by whoever reads next, in another process too
    Given two processes of one application share a store, <store>
    When a client is told by the first that its command recorded an event on order "order-1", and then reads order "order-1" through the second
    Then it is given that event

    Examples:
      | store  |
      | SQLite |

  @STORE-CHOICE-001
  Rule: The platform chooses the store, and changing it changes no business logic; the data moves by export and import

  @C-1806
  Scenario Outline: An application moved to another store goes on where it was
    Given an application whose store is <store>, and whose order "order-1" holds events at sequences 0 to 3, all handled by the projector "OrderSummary"
    When its store is exported and imported into an empty store, <new store>, and its platform starts the same business logic on that
    Then the next command to order "order-1" is decided on those 4 events, and records its event at sequence 4
    And "OrderSummary" is handed that event, and none of the 4 before it

    Examples:
      | store  | new store |
      | SQLite | SQLite    |
