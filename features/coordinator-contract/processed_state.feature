Feature: Deleting a stream - what goes, what stays, and which build can
  A delete takes a stream out of the store in one write, whether it has ended
  or not, and waits for no handler (decisions 14.174 and 14.191;
  bus-interface.md section 7). What is left is a mark that the stream was
  deleted, and at which sequence. A handler is told of the delete as an event
  at that sequence (HANDLER-DELETE-001). A deleted root is spent: every later
  message to it is refused, and a new life is a new root (AGG-OVER-001). What
  other streams recorded because of it stays. How a delete is asked for:
  AGG-DELETE-001.

  # C-1348 (what a delete reached, read back along the causes) is retired:
  # nothing follows what each event caused through every store.

  @parked
  @C-1445
  Scenario Outline: Asking before a delete shows what it would take, and changes nothing
    # The delete waits for nothing, so the operator looks first; an empty
    # answer is no error.
    Given order "order-2" was never deleted, and <what is there>
    When the operator asks what a delete of order "order-2" would take
    Then the answer holds <answer>
    And order "order-2" is unchanged, and nothing is sent or held for the asking

    Examples:
      | what is there                                                                                                | answer                                           |
      | every handler has handled its events                                                                         | nothing                                          |
      | the projector "OrderSummary" is behind on it                                                                 | "OrderSummary", and by how many events           |
      | the projector "OrderSummary" failed on an event of it                                                        | "OrderSummary", behind, and the dead letter      |
      | the policy "CustomerClosure" answered an event of it with a delete of customer "cust-1" that is not yet sent | the unsent delete, with the event that led to it |

  # C-1330 (a refusal recorded after a delete) is retired: a message the
  # deleted stream's events caused is erased or already answered for, and a
  # late refusal of one is recorded nowhere (decision 14.191). C-1343 (an
  # input between a delete's write and its erasing) is retired: a delete is one
  # write (C-1316). C-1345 and C-1346 (when the distributed system erases)
  # are retired: a delete waits for nothing, alike in every runtime (C-0772).
  # C-1363 (a delete for an aggregate the handler does not declare,
  # refused) is retired: no declaration gates a delete (decision
  # 14.174). Their ids are never reused.

  @STORE-DELETE-001
  Rule: Deleting removes a stream in one write that waits for nothing: events with their sensitive values, snapshots, dead letters and unsent deletes, those it caused for other streams and those sent to it, and what handlers kept for it in that store; only a mark that it was deleted, each handler's position and suspensions, and which handlers have still to be told, stay

    One handler that is away would otherwise hold the delete up for ever. A
    message that goes this way never arrives. What handlers kept, and that a
    suspension stays: C-1466. That a handler that was behind is found behind:
    C-0772.

  @C-0880
  Scenario: Of a deleted stream only a mark is left
    Given order "order-1" holds events at sequences 0 to 2 and a snapshot, and a projector "OrderSummary" of aggregate "order" has handled them
    When order "order-1" is deleted
    Then order "order-1" holds no event and no snapshot
    And whoever reads it is told that it was deleted, at sequence 3
    And "OrderSummary" is handed the delete once, at sequence 3

  @C-0881
  Scenario: A stream deleted again changes nothing, and no handler is told twice
    Given order "order-1" was deleted at sequence 3, and its handlers were told
    When order "order-1" is deleted
    Then order "order-1" is still marked as deleted at sequence 3
    And no handler of order "order-1" is handed anything

  @C-1811
  Scenario: A delete that a crash cut off has removed nothing
    Given order "order-1" holds events and a snapshot, and the store holds an entry and a dead letter for it
    When the application crashes while the delete of order "order-1" is being saved, and starts again
    Then the events, the snapshot, the entry and the dead letter are all there
    And no handler is told of a delete, and order "order-1" takes the next command

  @C-1347
  Scenario: A stream that a handler is stopped on is deleted all the same, and its dead letter with it
    Given a projector "OrderSummary" of aggregate "order" has a dead letter for the event at sequence 1 of order "order-1", and is stopped before that event
    When order "order-1" is deleted
    Then the dead letter is gone, and "OrderSummary" is handed the delete of order "order-1" and none of its events

  @C-1442
  Scenario Outline: A delete also takes away the deletes that the stream's events caused and that are not yet done
    Given a policy "CustomerClosure" answered an event of order "order-1" with a delete of customer "cust-1" in the same store, which <state>
    When order "order-1" is deleted
    Then customer "cust-1" is never sent that delete and keeps its events, and no dead letter of it is kept

    Examples:
      | state                                                           |
      | is saved but not yet sent                                       |
      | the process that holds the customer refused, with a dead letter |

  @C-1443
  Scenario Outline: The deletes that a deleted stream caused, and those addressed to it, go with it
    Given the store that holds order "order-1" keeps <kept> of a delete of <target> that an event of <source> led to
    When order "order-1" is deleted
    Then what was kept <outcome>

    Examples:
      | kept               | source            | target            | outcome      |
      | the dead letter    | order "order-1"   | customer "cust-2" | is gone      |
      | the dead letter    | customer "cust-1" | order "order-1"   | is gone      |
      | the unsent message | customer "cust-1" | order "order-1"   | is gone      |
      | the dead letter    | customer "cust-1" | customer "cust-2" | is as it was |

  @STORE-DELETE-002
  Rule: Once a delete is saved, no new reader can find what it removed; a store kept in a file also overwrites the bytes, at the latest when it is closed, and on a database server that is its operator's task; copies made before, such as backups, exports and what a broker keeps, still hold them

    A database only marks removed content as free, and the file would still
    show it.

  @C-1812
  Scenario Outline: What a delete removed cannot be found any more, but in a copy made before
    Given a store kept in a file, in which order "order-1" recorded an OrderPlaced event for "Ada Lovelace", an export of that store, and a backup copy of its file
    And <others>
    When order "order-1" is deleted
    Then whoever begins to read order "order-1" after that is given no event of it
    And "Ada Lovelace" is in none of the bytes that the store keeps on the disk, <when>
    And the export and the backup copy still hold the OrderPlaced event

    Examples:
      | others                                                 | when                                                          |
      | nobody else is reading the store                       | as soon as the delete is answered                             |
      | another reader is in the middle of a read of the store | at the latest once the last connection to the store is closed |

  @STORE-DELETE-003
  Rule: Only a delete build can remove events; any other answers that deleting is not enabled and removes nothing

    Code that is not there cannot destroy a record by mistake. A delete that a
    handler sends in such a build: C-1349.

  @C-1813
  Scenario Outline: A build that cannot delete removes nothing, and a stream that is gone is deleted in every build
    Given the application is not a delete build
    And order "order-1" <state>
    When a person asks for order "order-1" to be deleted
    Then <outcome>

    Examples:
      | state                                                | outcome                                                                                                               |
      | holds events                                         | the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_PURGE_NOT_ENABLED, and order "order-1" holds its events |
      | was deleted while the application was a delete build | the answer says that it is deleted, and nothing is changed                                                            |
