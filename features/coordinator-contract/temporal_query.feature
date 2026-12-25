Feature: Reading a stream - its events, all of them or up to a sequence or a time
  A Query with a TemporalQuery selection returns the aggregate's history up
  to a point. The coordinator may start the returned EventBook from a
  snapshot, but only from one that cannot contain state from after the
  point; otherwise it returns every page from sequence 0. Folding the
  returned book always yields the same state as a full replay to the point.

  Background:
    Given an "order" aggregate with events at sequences 0 through 9
    And each event at sequence N was recorded (EventMeta.recorded_at) N minutes after "2026-01-01T10:00:00Z"

  @PLATFORM-READ-001
  Rule: A reader names a stream, and is given its events in the form they have now: all, or from and up to the point it names; reading changes nothing

    A client, an operator's tool or a new read model needs the past, and nobody
    but the coordinator of an aggregate can put its old events into the form
    they have now. The result may begin with a snapshot in place of the events
    before it.

  @C-2121
  Scenario Outline: A reader is given the stream it names, all of it or the part it asks for
    Given another "order" stream has events of its own
    When a client reads <stream>, <part>
    Then it is given <events>, of that stream only, in order, each as it was recorded
    And the stream, its snapshots and the positions of its handlers are as they were, and no handler is given anything

    Examples:
      | stream                     | part                              | events                                                |
      | the aggregate's stream     | all of it                         | the events at sequences 0 to 9, with next sequence 10 |
      | the aggregate's stream     | from sequence 5                   | the events at sequences 5 to 9, with next sequence 10 |
      | the aggregate's stream     | from sequence 3 up to sequence 7  | the events at sequences 3 to 7, with next sequence 8  |
      | the aggregate's stream     | up to sequence 5                  | the events at sequences 0 to 5, with next sequence 6  |
      | the aggregate's stream     | up to time "2026-01-01T10:05:30Z" | the events at sequences 0 to 5, with next sequence 6  |
      | the aggregate's stream     | from time "2026-01-01T10:05:30Z"  | the events at sequences 6 to 9, with next sequence 10 |
      | the aggregate's stream     | from sequence 100                 | no event                                              |
      | a stream that has no event | all of it                         | no event, with next sequence 0                        |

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
  Scenario: as_of_sequence starts from a snapshot at or before the point
    Given the aggregate has a snapshot at sequence 4
    When I query the aggregate as of sequence 6
    Then the result carries the snapshot at sequence 4
    And the result contains pages at sequences 5 and 6 only

  @C-0403
  Scenario: as_of_sequence ignores a snapshot after the point
    Given the aggregate has a snapshot at sequence 8
    When I query the aggregate as of sequence 6
    Then the result carries no snapshot
    And the result contains pages at sequences 0 through 6

  @C-0404
  Scenario: as_of_sequence equal to the snapshot returns the snapshot alone
    Given the aggregate has a snapshot at sequence 6
    When I query the aggregate as of sequence 6
    Then the result carries the snapshot at sequence 6
    And the result contains no pages

  # A snapshot carries no time of its own: as_of_time T may start from a
  # snapshot iff the event at its sequence (the last event folded into its
  # state) was recorded at or before T (docs/design/snapshots.md §5).

  @C-0405
  Scenario: as_of_time starts from a snapshot whose last folded event was recorded by the time
    Given the aggregate has a snapshot at sequence 4
    When I query the aggregate as of time "2026-01-01T10:05:30Z"
    Then the result carries the snapshot at sequence 4
    And the result contains the page at sequence 5 only

  @C-0406
  Scenario: as_of_time ignores a snapshot whose last folded event was recorded after the time
    Given the aggregate has a snapshot at sequence 7
    When I query the aggregate as of time "2026-01-01T10:05:30Z"
    Then the result carries no snapshot
    And the result contains pages at sequences 0 through 5

  # C-0407 (a snapshot without created_at ignored) is retired: a Snapshot
  # has no time field; whether it lies in the prefix is read from the
  # recorded_at of the event at its sequence (docs/design/snapshots.md §5).

  @C-0408
  Scenario Outline: Snapshot and full replay fold to the same state
    Given the aggregate has a snapshot at sequence 4
    When I query the aggregate as of <point>
    Then folding the result yields the same state as replaying sequences 0 through <last> without a snapshot

    Examples:
      | point                       | last |
      | sequence 6                  | 6    |
      | time "2026-01-01T10:05:30Z" | 5    |
