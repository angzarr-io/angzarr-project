Feature: Reading a stream - its events, all of them or up to a sequence or a time
  A Query with a TemporalQuery selection returns the aggregate's history up
  to a point, from its first event on. Folding it gives the state at that point.

  Background:
    Given an "order" aggregate with events at sequences 0 through 9
    And each event at sequence N was recorded (EventMeta.recorded_at) N minutes after "2026-01-01T10:00:00Z"

  @PLATFORM-READ-001
  Rule: A reader names a stream, and is given its events in the form they have now: all, or from and up to the point it names; reading changes nothing

    A client, an operator's tool or a new read model needs the past, and nobody
    but the coordinator of an aggregate can put its old events into the form
    they have now. The sequences are consecutive, so the reader counts where the
    stream goes on.

  @C-2121
  Scenario Outline: A reader is given the stream it names, all of it or the part it asks for
    Given another "order" stream has events of its own
    When a client reads <stream>, <part>
    Then it is given <events>, of that stream only, in order, each as it was recorded
    And the stream, its snapshots and the positions of its handlers are as they were, and no handler is given anything

    Examples:
      | stream                     | part                              | events                         |
      | the aggregate's stream     | all of it                         | the events at sequences 0 to 9 |
      | the aggregate's stream     | from sequence 5                   | the events at sequences 5 to 9 |
      | the aggregate's stream     | from sequence 3 up to sequence 7  | the events at sequences 3 to 7 |
      | the aggregate's stream     | up to sequence 5                  | the events at sequences 0 to 5 |
      | the aggregate's stream     | up to time "2026-01-01T10:05:30Z" | the events at sequences 0 to 5 |
      | the aggregate's stream     | from time "2026-01-01T10:05:30Z"  | the events at sequences 6 to 9 |
      | the aggregate's stream     | from sequence 100                 | no event                       |
      | a stream that has no event | all of it                         | no event                       |

  @C-2254
  Scenario: A read ends with an error at an event that cannot be put in its present form
    Given the event at sequence 4 cannot be brought into the form that it has now
    When a client reads the aggregate's stream, all of it
    Then it is given the events at sequences 0 to 3 at most, and the read ends with an error that names the event at sequence 4
    And the stream is as it was

  @upcasting
  @C-0585
  Scenario: A reader is given an old event in the form it has now
    Given an "order" aggregate whose upcaster turns OrderPlacedV1 into OrderPlaced
    And order "order-1" has a stored OrderPlacedV1 event at sequence 0
    When a client queries the events of order "order-1" through the "order" coordinator
    Then the result carries an OrderPlaced event at sequence 0, and no OrderPlacedV1
    And the stored event is still an OrderPlacedV1

  @C-2273
  Scenario: The platform loads a stream as any reader does
    Given an "order" aggregate whose upcaster turns OrderPlacedV1 into OrderPlaced
    And order "order-1" has a stored OrderPlacedV1 event at sequence 0, and an OrderConfirmed event at sequence 1
    When the platform loads order "order-1" from the application that it runs
    Then it is given an OrderPlaced event at sequence 0 and the OrderConfirmed event at sequence 1
    And nothing is recorded, and no handler is called

  @C-0402
  Scenario Outline: A reader is given events, whatever snapshot the aggregate has
    # [proposed]: a snapshot is for the aggregate's own business logic.
    Given the aggregate has a snapshot at sequence 4
    When a client reads the aggregate's stream, <part>
    Then it is given the events at sequences 0 to <last>, and no snapshot

    Examples:
      | part                              | last |
      | up to sequence 6                  | 6    |
      | up to sequence 4                  | 4    |
      | up to time "2026-01-01T10:05:30Z" | 5    |

  # C-0403 to C-0406 and C-0408 (which snapshot a result may begin with) are
  # retired: a result begins with none [proposed]. C-0407 (a snapshot without
  # created_at ignored) is retired: a Snapshot has no time field.

  @C-2570
  Scenario Outline: A reader can tell a stream that was deleted from one that has nothing new
    # [proposed]: nothing states where a stream ends, so an empty part of it
    # says only that the part is empty.
    Given <stream>
    When a client reads that stream, <part>
    Then it is given <what>

    Examples:
      | stream                                                                | part                               | what                              |
      | the aggregate's stream                                                | from sequence 10                   | no event                          |
      | the aggregate's stream, since deleted, its delete kept at sequence 10 | from sequence 5                    | its delete, at sequence 10, alone |
      | the aggregate's stream, since deleted, its delete kept at sequence 10 | from sequence 5 up to sequence 7   | no event                          |
