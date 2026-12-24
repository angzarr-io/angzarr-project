Feature: Editions - forks of streams, and streams that are ended
  An edition is a set of forks, one for each stream, and nothing else. It is
  listed while any fork event of it exists. A fork point is the sequence of
  the fork's own first event. See docs/design/edition-meta-events.md.

  Background:
    Given a "player" aggregate "p-1" with 5 events on the main timeline
    And a policy "PlayerToTable" translating from "player" to "table" that sends SeatPlayer to "table" "t-1" on PlayerReady
    And a "table" aggregate "t-1" with 3 events on the main timeline

  @editions
  @C-0634
  Scenario: A query of a stream not yet forked reads main and forks nothing
    Given "player" "p-1" is forked into edition "what-if"
    And "table" "t-9" with 4 events on the main timeline is not forked in "what-if"
    When "table" "t-9" is queried in edition "what-if"
    Then the result is main's 4 events of "table" "t-9"
    And "table" "t-9" holds no event in edition "what-if"

  @editions
  @C-0817
  Scenario Outline: A query naming an edition with no fork is refused NOT_FOUND
    # Subscriptions likewise: subscriptions.feature, C-0831.
    Given no fork event of edition "what-if" exists anywhere
    When a client <reads> in edition "what-if"
    Then the request is refused NOT_FOUND
    And no EditionCreated event is written anywhere

    Examples:
      | reads                                                   |
      | queries the events of "player" "p-1"                    |
      | queries the correlated events of a correlation          |

  # ---------------------------------------------------------------
  # Listing, with no registry
  # ---------------------------------------------------------------

  @editions
  @C-0636
  Scenario: Editions are listed from the fork events, with no registry
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And "table" "t-1" is forked into edition "what-if" at sequence 3
    When ListEditions is called
    Then the answer lists edition "what-if" with forks the EventRefs of "player" "p-1" at sequence 5 and "table" "t-1" at sequence 3, both in edition "what-if"

  @AGG-FORK-001
  Rule: A stream is forked only when someone asks, reads its parent's events up to that point and then its own, and changes nothing in its parent

    "What if" must not touch what is. The parent is the main history or
    another fork. A fork that made itself would hide a mistake in an address,
    so a message to a stream not forked in that edition is an error; a
    handler's waits for the fork (BUS-STUCK-002). A fork holds the
    sensitive values it inherits, so a shred reaches it too.

  @editions
  @C-0628
  Scenario Outline: A fork begins at the point asked for, and takes commands from there
    Given "player" "p-1" on the main timeline <parent>
    When someone forks it into edition "what-if" at sequence <point>
    Then they are told the fork's first event: "player" "p-1" in edition "what-if", at sequence <point>
    And a command to "player" "p-1" in edition "what-if" is accepted, decided on main's events before <point>, its event recorded right after the fork's first

    Examples:
      | parent                                           | point |
      | takes commands                                   | 5     |
      | takes commands                                   | 3     |
      | was ended, its end recorded at sequence 5        | 5     |
      | was ended, its end recorded at sequence 5        | 6     |

  @editions
  @C-0812
  Scenario Outline: A fork that cannot be made is refused, and nothing is written
    Given "player" "p-1" is forked into edition "what-if" at sequence 5, and "player" "p-2" was wiped
    When someone forks <stream> at sequence <point>
    Then the request is refused <error>
    And nothing is written in any edition, main included

    Examples:
      | stream                                                                                       | point | error                                                                             |
      | "player" "p-1", which holds 5 events, into edition "other"                                   | 6     | ABORTED                                                                           |
      | "player" "p-1" into edition "what-if" again                                                  | 5     | ALREADY_EXISTS                                                                    |
      | "player" "p-1", naming no edition                                                            | 0     | INVALID_ARGUMENT                                                                  |
      | "player" "p-1" into the edition ""                                                           | 0     | INVALID_ARGUMENT                                                                  |
      | a stream with no aggregate, into edition "other"                                             | 0     | INVALID_ARGUMENT                                                                  |
      | a stream with no root, into edition "other"                                                  | 0     | INVALID_ARGUMENT                                                                  |
      | "player" "p-2" into edition "other"                                                          | 0     | FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED                      |
      | "player" "p-3", wiped after its events were read and before the fork is written, into edition "other" | 5 | FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED                 |
      | "table" "t-1" from its parent edition "what-if", which does not hold it, into edition "other" | 0    | FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, naming "what-if" |

  @editions
  @C-0629
  Scenario Outline: A fork is decided on its parent's events before the fork, then its own
    Given "player" "p-1" is forked into edition "what-if" at sequence 5, and records two events there, at sequences 6 and 7
    And it is forked from edition "what-if" into edition "deeper" at sequence 7, and records one event there, at sequence 8
    And then its main timeline records 2 more events, and has a snapshot after them, and edition "what-if" records 2 more
    When a command is sent to "player" "p-1" in edition <edition>
    Then business logic decides on <events>, in that order, and no others

    Examples:
      | edition   | events                                                                      |
      | "what-if" | main's 0 to 4, then the edition's own 6 to 9                                |
      | "deeper"  | main's 0 to 4, then edition "what-if"'s 6, then the edition's own 8         |

  @editions
  @C-0633
  Scenario Outline: A client's message to a stream not forked in its edition is an error, until it is forked
    Given "player" "p-1" is forked into edition "what-if", and nothing is forked into edition "angzarr"
    When a client sends <message> to "table" "t-1", which holds 3 events on the main timeline, in edition <edition>
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, naming the stream and the edition
    And business logic is not asked, and nothing is written in any edition
    And once "table" "t-1" is forked into edition <edition>, the same message, with the same id, is accepted there, and main gains nothing

    Examples:
      | message   | edition   |
      | a command | "what-if" |
      | a fact    | "what-if" |
      | a command | "angzarr" |

  @editions
  @C-1056
  Scenario Outline: Forking, writing an edition and ending it leave main unchanged
    Given a snapshot of main's <part> for "player" "p-1" and "table" "t-1"
    When ForkStream forks "player" "p-1" and "table" "t-1" into edition "what-if"
    And "player" "p-1" records PlayerReady in edition "what-if", and "table" "t-1" handles its SeatPlayer there
    And the editions are listed
    And EndEdition ends "what-if"
    Then main's <part> are byte-for-byte unchanged

    Examples:
      | part                               |
      | streams                            |
      | unsent outputs of a message outbox |
      | policy and projector positions     |
      | projections                        |

  @AGG-OVER-001
  Rule: A stream that was ended keeps its events and takes no new command or fact; a root that was wiped has lost its events and never starts again; the sender is told which it was

    What is over must not begin again by accident; a new life is a new root.
    Without ending, nothing could say that a fork is finished. An ended stream
    still records that sensitive values in it were shredded. A message recorded
    before the end is a repeat: AGG-REPEAT-001. A handler's message to a stream
    that is over: BUS-ORDER-003.

  @C-1316
  Scenario Outline: A wiped root refuses every message, and says that it was wiped
    Given "player" "p-1" applied a client's command "c-1", at sequence 4, and was then wiped
    When a client sends <message> to "player" "p-1"
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED
    And business logic is not asked
    And "player" "p-1" still holds only what the wipe left, at sequence 0

    Examples:
      | message                                                |
      | the command "c-1" again                                |
      | a new command that states sequence 5                   |
      | a new command that states no sequence                  |
      | a new command that states sequence 0, as to a new root |
      | a fact                                                 |

  @editions
  @C-1066
  Scenario Outline: An ended stream refuses every new message, and says that it was ended
    Given "table" "t-1" is forked into edition "what-if", and <end>
    When a client sends <message> to "table" "t-1" in <edition>
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_ENDED, naming the stream and its edition
    And business logic is not asked, and nothing is written

    Examples:
      | end                                                     | edition           | message                                 |
      | edition "what-if" was ended                             | edition "what-if" | a command                               |
      | edition "what-if" was ended                             | edition "what-if" | a fact                                  |
      | edition "what-if" was ended                             | edition "what-if" | a command that states an outdated sequence |
      | "table" "t-1" was ended on the main timeline            | the main timeline | a command                               |
      | "table" "t-1" was ended on the main timeline            | the main timeline | a fact                                  |
      | "table" "t-1" was ended on the main timeline, and then a sensitive value in it was shredded | the main timeline | a command |

  @editions
  @C-1333
  Scenario Outline: A person ends one stream, and others go on
    Given the application is built without purge
    And "player" "p-1" and "table" "t-1" are forked into edition "what-if"
    When a person ends "player" "p-1" in <where>
    Then "player" "p-1" in <where> holds every event it held, and then its end
    And a command to it there is refused with reason ANGZARR_REASON_EDITION_ENDED
    And a command to "table" "t-1" in <where> is accepted
    And a command to "player" "p-1" in <elsewhere> is accepted

    Examples:
      | where             | elsewhere         |
      | the main timeline | edition "what-if" |
      | edition "what-if" | the main timeline |

  @editions
  @C-1334
  Scenario Outline: An aggregate ends its own stream with the last event of an answer
    Given the "player" business logic answers a player's retiring with <answer>
    When a client's command makes "player" "p-1" retire
    Then <outcome>
    And the next command to "player" "p-1" <next>

    Examples:
      | answer                            | outcome                                                                                                             | next                                                     |
      | PlayerRetired and then the end    | the command is accepted, and "player" "p-1" holds PlayerRetired and then the end as its last events                 | is refused with reason ANGZARR_REASON_EDITION_ENDED      |
      | PlayerRetired and then the end, a snapshot being due with them | the command is accepted, and "player" "p-1" holds PlayerRetired and then the end as its last events | is refused with reason ANGZARR_REASON_EDITION_ENDED |
      | the end and then PlayerRetired    | the command fails INTERNAL with reason ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST, and "player" "p-1" holds neither      | is accepted                                              |

  @editions
  @C-1054
  Scenario Outline: Ending an edition ends every stream forked in it, and nothing else
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if", and <already>
    And "player" "p-1" is forked into edition "other" too, and from edition "what-if" into edition "deeper"
    And <store>
    When a person ends edition "what-if"
    Then the call succeeds, and each of the two streams in edition "what-if" holds every event it held, and then one end
    And a command to "player" "p-1" is accepted on the main timeline, in edition "other" and in edition "deeper"

    Examples:
      | already                           | store                                                          |
      | neither is ended                  | the store takes every write                                    |
      | neither is ended                  | the store fails the first write to "table" "t-1", then takes it |
      | "player" "p-1" is ended there     | the store takes every write                                    |
      | both are ended there              | the store takes every write                                    |

  @editions
  @C-1064
  Scenario Outline: A person is told when an edition is not ended, and what was ended stays so
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if", and the store fails every write to "table" "t-1"
    When a person ends <edition>
    Then the call fails <error>
    And <left>

    Examples:
      | edition                                                    | error                                                    | left                                                                                                                                     |
      | edition "what-if"                                          | UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE | "player" "p-1" is ended there and "table" "t-1" is not; asked again once the store takes writes, the call succeeds, and each holds one end |
      | edition "nowhere", into which nothing is forked            | NOT_FOUND                                                | no stream is ended                                                                                                                       |
      | the main timeline, by an empty name                        | INVALID_ARGUMENT                                         | no stream is ended                                                                                                                       |
