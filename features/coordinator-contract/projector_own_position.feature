Feature: A projector that keeps its own position - its view and its position in one commit
  A projector MAY keep its own position (decision 14.172): declaring it,
  the projector stores each stream's last applied sequence in the same
  transaction as its view, and ignores anything at or below it, so its
  view changes once per event though a run is handed to it more than
  once, with no two-phase commit between its database and angzarr's
  store. angzarr then keeps no position for it, and wherever it needs one
  (its start, a catch-up, the restart read, readiness, a replay) it asks
  the projector. A projector that does not declare it is tracked by
  angzarr exactly as any other event receiver. Each delivery carries its
  stream and sequence either way. An event angzarr moves a receiver past
  without handing it is recorded by the projector, its view unchanged;
  and a projector switched to or from keeping its own position finds no
  position of it kept by angzarr from before. See
  docs/design/projectors.md §7.

  Background:
    Given a projector "OrderSummary" of aggregate "order" that keeps its own position
    And order "0192a6b0-0000-7000-8000-000000000070" holds events at sequences 0 to 4

  @projector_own_position
  @C-1274
  Scenario: A projector that keeps its own position has no position kept for it
    # Decision 14.172: a copy kept by angzarr would disagree with the
    # projector's after any crash between the two commits.
    When the coordinator delivers the run of sequences 0 to 4 to "OrderSummary" and it answers a projection
    Then "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 4, committed with its view
    And the coordinator's record holds no position of "OrderSummary"

  @projector_own_position
  @C-1275
  Scenario: A run whose view did not commit is handed again, and changes the view once
    # Decision 14.172: an error means the projector's position did not
    # move, so the run is still owed.
    Given "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 1
    And "OrderSummary" failed before committing the run of sequences 2 to 4 it was handed
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000070" arrives for "OrderSummary"
    Then the events at sequences 2 to 4 are handed to "OrderSummary" again, ahead of sequence 5
    And the view of "OrderSummary" reflects each of sequences 2 to 5 once

  @projector_own_position
  @C-1276
  Scenario: A run handed again after its view committed changes nothing
    # Decision 14.172: the restart cursor and every redelivery are hints;
    # the projector's own position deduplicates them.
    Given "OrderSummary" committed the run of sequences 2 to 4 with its position
    And the coordinator crashed before it learned of the answer
    When the coordinator hands the run of sequences 2 to 4 to "OrderSummary" again
    Then "OrderSummary" answers it handled
    And the view of "OrderSummary" reflects each of sequences 2 to 4 once

  @projector_own_position
  @C-1277
  Scenario: At its start the coordinator asks the projector before handing it anything, and hands each stream from its answer
    # Decision 14.172: the store's streams drive the catch-up, so a stream
    # the projector has never seen is caught up from its start.
    Given "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 2
    And order "0192a6b0-0000-7000-8000-000000000071", which "OrderSummary" has never seen, recorded events at sequences 0 to 1 while the coordinator was down
    When the coordinator starts
    Then "OrderSummary" is asked for both streams' positions in one request, before any delivery
    And order "0192a6b0-0000-7000-8000-000000000070" is handed to "OrderSummary" from sequence 3
    And order "0192a6b0-0000-7000-8000-000000000071" is handed to "OrderSummary" from sequence 0

  @projector_own_position
  @C-1278
  Scenario: A projector that cannot say where it is is handed nothing, and never starts from 0
    # Decision 14.172: reading an unanswered position as "never seen"
    # would fold the whole history over a view that already holds it.
    Given "OrderSummary" cannot open its own store
    When the coordinator starts
    Then nothing is handed to "OrderSummary"
    And "OrderSummary" reports degraded with UNAVAILABLE ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED
    And once it answers, it is handed each stream from its answered position

  @projector_own_position @owner_review
  @C-1279
  Scenario: A projector whose store was replaced under it starts every stream again
    # Decision 14.172: positions stamped against another store's history
    # name events this store does not hold.
    Given "OrderSummary" holds positions stamped with the identity of the store it was handed from
    And that store's history was imported into a new store
    When the coordinator asks "OrderSummary" for its positions
    Then the request carries the new store's identity
    And "OrderSummary" clears its view and answers no position for any stream
    And every stream is handed to "OrderSummary" from its start

  @projector_own_position
  @C-1280
  Scenario: The diagnostic compares the store's streams with the projector's answers
    # Decision 14.172: angzarr has no position of its own to compare, and
    # the projector cannot name a stream it has never seen.
    Given "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 1
    And order "0192a6b0-0000-7000-8000-000000000071", which "OrderSummary" has never seen, holds events at sequences 0 to 2
    When an operator lists the streams behind for "OrderSummary"
    Then order "0192a6b0-0000-7000-8000-000000000070" is answered behind by 3
    And order "0192a6b0-0000-7000-8000-000000000071" is answered behind by 3

  @projector_own_position
  @C-1281
  Scenario: A replay whose event the projector applied before a crash is recorded applied, and handed nothing
    # Decision 14.172: the projector's write and the replay's record are
    # two commits; its position says which one landed.
    Given "OrderSummary" parked order "0192a6b0-0000-7000-8000-000000000070" at sequence 2 by a dead letter
    And a replay of the letter was applied by "OrderSummary", and the coordinator crashed before recording it
    When the coordinator next asks "OrderSummary" for that stream's position
    Then the replay is recorded APPLIED and the stream released
    And the event at sequence 2 is not handed to "OrderSummary" again

  @projector_own_position
  @C-1282
  Scenario: A projector that does not keep its own position is tracked by the coordinator
    # Decision 14.172: the opt-in changes nothing for any other projector.
    Given a projector "OrderAudit" of aggregate "order" that does not declare it keeps its own position
    When the coordinator delivers the run of sequences 0 to 4 to "OrderAudit" and it answers a projection
    Then the record of "OrderAudit" holds order "0192a6b0-0000-7000-8000-000000000070" at next_sequence 5
    And "OrderAudit" is never asked for its position

  @projector_own_position @owner_review
  @C-1283
  Scenario: A purged stream's tombstone tells the projector to drop the stream's view
    # Decision 14.172, for owner review: the tombstone is the stream's own
    # reset, handed in order, so no second notice can disagree with it.
    Given "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 4
    And order "0192a6b0-0000-7000-8000-000000000070" was purged while the coordinator was down
    When the coordinator next asks "OrderSummary" for that stream's position
    Then "OrderSummary" is handed the stream's tombstone at sequence 5
    And "OrderSummary" holds nothing of the stream's view, at sequence 5

  @projector_own_position @owner_review
  @C-1284
  Scenario Outline: A catch-up from the start clears a projector that keeps its own position first, and is refused for any other
    # Decision 14.172, for owner review: a projector ignores what it holds,
    # so a rebuild that only redelivered would change nothing.
    Given <receiver> has handled order "0192a6b0-0000-7000-8000-000000000070" to sequence 4
    When an operator asks a catch-up of that stream from its start for <receiver>
    Then <outcome>

    Examples:
      | receiver                                       | outcome                                                                                                               |
      | "OrderSummary"                                 | "OrderSummary" is told to clear the stream, and only then handed sequences 0 to 4, its view reflecting each once      |
      | a projector that does not keep its own position | the request is refused INVALID_ARGUMENT ANGZARR_REASON_CATCH_UP_REQUEST_INVALID naming from_start, and nothing is handed |

  @projector_own_position
  @C-1285
  Scenario Outline: A sequencing fault the projector reports is handled as the coordinator's own of that kind
    # Decision 14.172 as amended: a fault the coordinator cannot tell from
    # a failure to answer would be retried for ever, its kind lost.
    Given "OrderSummary" found <fault> on order "0192a6b0-0000-7000-8000-000000000070"
    When the coordinator asks "OrderSummary" where it is on that stream
    Then the stream is left owed and reported failed with the coordinator's own <kind>
    And "OrderSummary" is not reported as failing to say where it is

    Examples:
      | fault                                                            | kind                |
      | FAILED_PRECONDITION ANGZARR_REASON_POSITION_MOVED                | moved position      |
      | FAILED_PRECONDITION ANGZARR_REASON_POSITION_DISCONTINUOUS        | discontinuity       |
      | FAILED_PRECONDITION ANGZARR_REASON_POSITION_CONFLICT             | conflict            |

  @projector_own_position
  @C-1286
  Scenario: An advance a projector is already past is covered
    # Decision 14.172 as amended: another instance moved it past the
    # event, so there is nothing left to do and nothing to report.
    Given "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 3
    When the coordinator advances "OrderSummary" past sequence 2 from the position it read, sequence 1
    Then "OrderSummary" refuses it FAILED_PRECONDITION ANGZARR_REASON_POSITION_MOVED, at sequence 4
    And the coordinator takes the advance as covered, and reports no failure

  @projector_own_position
  @C-1287
  Scenario: Deleting the letter that parks a projector's stream advances it past the letter's event
    # Decision 14.172 as amended: a delete moves the parked stream past the
    # letter without handing its events; the projector holds the position.
    Given "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 1
    And a letter of "OrderSummary" parks the stream at sequence 2
    When an operator deletes the letter
    Then "OrderSummary" holds the stream at sequence 2, its view unchanged
    And sequences 3 to 4 are handed to "OrderSummary", and sequence 2 never

  @projector_own_position
  @C-1288
  Scenario: SKIP moves a projector past the event it failed on
    # Decision 14.172 as amended: SKIP moves the position past the failed
    # event, and the projector holds the position.
    Given "OrderSummary" follows SKIP and holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 1
    When "OrderSummary" fails for good on sequence 2
    Then the failure is dead-lettered
    And "OrderSummary" holds the stream at sequence 2, its view unchanged
    And sequence 3 is handed to "OrderSummary" next

  @projector_own_position
  @C-1430
  Scenario Outline: An event that does not decode moves a projector past it, its view unchanged, whatever the setting
    # Decision 14.172, Q1: bad parsing is never held, and the projector
    # holds its own position, so the pass is its to record.
    Given "OrderSummary" follows <setting> and holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 1
    And the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000070" does not decode
    When the events of order "0192a6b0-0000-7000-8000-000000000070" arrive for "OrderSummary"
    Then exactly one dead letter holds the event at sequence 2, its reason ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event"
    And "OrderSummary" holds the stream at sequence 2, its view unchanged
    And sequence 3 is handed to "OrderSummary" next

    Examples:
      | setting |
      | SKIP    |
      | PARK    |
      | HALT    |

  @projector_own_position
  @C-1431
  Scenario: A projector's first start keeping its own position leaves no position of it in the coordinator's record
    # Decision 14.172, Q3: a position nothing reads goes stale, so it is
    # not kept to be read again; a park mark is not a position, and stays.
    Given a projector "OrderAudit" of aggregate "order" that did not declare it keeps its own position
    And the record of "OrderAudit" held order "0192a6b0-0000-7000-8000-000000000070" at next_sequence 3, and a park mark on order "0192a6b0-0000-7000-8000-000000000071"
    When "OrderAudit" starts declaring it keeps its own position
    Then the coordinator's record holds no position of "OrderAudit"
    And the park mark of "OrderAudit" on order "0192a6b0-0000-7000-8000-000000000071" is kept

  @projector_own_position
  @C-1432
  Scenario: A projector switched back from keeping its own position reads no stale position
    # Decision 14.172, Q3: what the coordinator held from before the
    # switch stopped there, so the projector starts over as a new one.
    Given a projector "OrderAudit" of aggregate "order" that the coordinator tracked to order "0192a6b0-0000-7000-8000-000000000070" at next_sequence 3
    And "OrderAudit" was then started declaring it keeps its own position, and order "0192a6b0-0000-7000-8000-000000000070" recorded events to sequence 4
    When "OrderAudit" starts again, no longer declaring it keeps its own position
    Then order "0192a6b0-0000-7000-8000-000000000070" is handed to "OrderAudit" from sequence 0
    And "OrderAudit" is never asked for its position
