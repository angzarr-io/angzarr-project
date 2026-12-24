Feature: Editions - forks of streams, and streams that are ended
  An edition is a set of forks, one for each stream, and nothing else. It is
  listed while any fork event of it exists. A fork point is the sequence of
  the fork's own first event. See docs/design/edition-meta-events.md.

  Background:
    Given a "player" aggregate "p-1" with 5 events on the main timeline
    And a policy "PlayerToTable" translating from "player" to "table" that sends SeatPlayer to "table" "t-1" on PlayerReady
    And a "table" aggregate "t-1" with 3 events on the main timeline

  # ---------------------------------------------------------------
  # The not-forked rule (decision 14.107)
  # ---------------------------------------------------------------

  @editions
  @C-0630
  Scenario: A policy's command to a stream not forked in the edition waits for the fork, never reacted to as a refusal
    # A status, not a refusal, so it never reaches HandleRefusal (decisions
    # 14.107, 14.124). The stream may yet be forked (decision 14.195).
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And "table" "t-1" has no fork in edition "what-if"
    When "player" "p-1" records PlayerReady in edition "what-if"
    Then the SeatPlayer command is refused at "table" "t-1" before business code, with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "table" "t-1" and edition "what-if"
    And it is sent again, not dead-lettered, and an alert is raised
    And the policy's HandleRefusal is never called
    And "table" "t-1" holds no event in edition "what-if"
    And once "table" "t-1" is forked into edition "what-if", it handles SeatPlayer there once

  @editions
  @C-1051
  Scenario: A policy's fact to a stream not forked in the edition waits for the fork
    # The stream may yet be forked, so the fact is sent again until it is
    # (BUS-STUCK-002).
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And "table" "t-1" has no fork in edition "what-if"
    And "PlayerToTable" sends RecordPlayerArrival, a fact "table" declares, to "table" "t-1" on PlayerReady in place of SeatPlayer
    When "player" "p-1" records PlayerReady in edition "what-if"
    Then Record answers the RecordPlayerArrival fact FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "table" "t-1" and edition "what-if"
    And the fact is sent again, not dead-lettered, and an alert is raised
    And "table" "t-1" holds no event in edition "what-if"
    And once "table" "t-1" is forked into edition "what-if", it records the fact there once

  @editions
  @C-0639
  Scenario: A process manager's instance stream is forked like any aggregate's
    Given a process manager "BuyIn" owning aggregate "buy-in", handling PlayerReady, with an instance for correlation "0192a6b0-0000-7000-8000-000000000030"
    And "player" "p-1" is forked into edition "what-if"
    And ForkStream has forked "buy-in" "0192a6b0-0000-7000-8000-000000000030" into edition "what-if"
    When "player" "p-1" records PlayerReady in edition "what-if" under correlation "0192a6b0-0000-7000-8000-000000000030"
    Then the process manager handles it in edition "what-if"
    And "buy-in" "0192a6b0-0000-7000-8000-000000000030" in edition "what-if" holds exactly one EditionCreated event, the one ForkStream wrote

  @editions @fact_stall
  @C-1110
  Scenario: A process manager whose instance stream is not forked in the trigger's edition waits for the fork
    # Decisions 14.152 and 14.195: the instance stream may yet be forked,
    # so the event is held and tried again with backoff.
    Given a process manager "BuyIn" owning aggregate "buy-in", handling PlayerReady, with an instance for correlation "0192a6b0-0000-7000-8000-000000000031"
    And "player" "p-1" is forked into edition "what-if"
    And "buy-in" "0192a6b0-0000-7000-8000-000000000031" has no fork in edition "what-if"
    When "player" "p-1" records PlayerReady in edition "what-if" under correlation "0192a6b0-0000-7000-8000-000000000031"
    Then the process manager's step is refused FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "buy-in" "0192a6b0-0000-7000-8000-000000000031" and edition "what-if"
    And the step is tried again, not dead-lettered, and an alert is raised
    And "BuyIn"'s position on "player" "p-1" in edition "what-if" does not pass PlayerReady
    And once "buy-in" "0192a6b0-0000-7000-8000-000000000031" is forked into edition "what-if", "BuyIn" handles PlayerReady there once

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
  # Meta-events are their own arm (decision 14.106)
  # ---------------------------------------------------------------

  @editions @meta_events
  @C-0814
  Scenario: The fork event is the page's meta_event arm, never an aggregate event
    When ForkStream forks "player" "p-1" into edition "what-if" at fork_sequence 5
    And "player" "p-1" is queried in edition "what-if"
    Then the page at sequence 5 has its body in the meta_event arm, holding an EditionCreated in its created arm
    And that page has no event arm set
    And it carries an EventMeta like any persisted page

  @editions @meta_events
  @C-1052
  Scenario: No business code is handed an EditionCreated
    Given a policy "PlayerToTable" with a handler for every "player" event
    And a projector with a handler for every "player" event
    When ForkStream forks "player" "p-1" into edition "what-if"
    And "player" "p-1" is loaded in edition "what-if" for a command
    Then the EditionCreated is handed to no policy, process manager, aggregate or projector
    And the router is never given it

  @editions @meta_events
  @C-1053
  Scenario: An event handler is handed the EditionEnded of each forked stream it follows
    # It is how event handlers learn the edition is over (decision 14.129).
    Given a projector "PlayerBoard" following "player" events
    And "player" "p-1" is forked into edition "what-if"
    When EndEdition ends "what-if"
    Then "PlayerBoard" is handed the EditionEnded of "player" "p-1" in edition "what-if", in the page's meta_event arm
    And no aggregate is handed it

  @editions @meta_events
  @C-0815
  Scenario: A command whose payload is an EditionCreated is an ordinary command of an unknown type
    # A CommandPage has no meta arm, so no input carries a meta-event
    # (decision 14.106; docs/design/edition-meta-events.md §3).
    When a client sends a command whose payload is an io.angzarr.v1.EditionCreated to "player" "p-1"
    Then the client is refused INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, type_url "/io.angzarr.v1.EditionCreated"
    And no EditionCreated event is written anywhere
    And the main timeline of "player" "p-1" is unchanged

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

  @editions
  @C-1085
  Scenario: A caller not allowed to end editions is refused PERMISSION_DENIED
    # Owner ruling R5, 2026-12-10 (decision 14.143): a denied call is
    # PERMISSION_DENIED, as every other denial.
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And the caller is not allowed to end editions
    When the caller's EndEdition ends "what-if"
    Then the request is refused PERMISSION_DENIED
    And nothing is written

  @editions
  @C-1067
  Scenario: A policy's fact to a stream whose edition has ended is logged and skipped
    # The owner's ruling Q4: the edition is over, so there is nothing to
    # retry towards and nothing to park; a fact that may yet be recorded is
    # sent again (policy_facts.feature).
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if"
    And "PlayerToTable" sends RecordPlayerArrival, a fact "table" declares, to "table" "t-1" on PlayerReady
    And "table" "t-1"'s EditionEnded is written
    When "player" "p-1" records PlayerReady in edition "what-if"
    Then Record answers the RecordPlayerArrival fact FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_ENDED
    And the policy's coordinator logs it and skips it: it is not retried and not dead-lettered
    And "PlayerToTable"'s position moves past PlayerReady

  # ---------------------------------------------------------------
  # Ending, as event handlers meet it
  # ---------------------------------------------------------------

  @editions @meta_events
  @C-1337
  Scenario: A process manager's roots that a stream's events reached are handed its EditionEnded
    # Decision 14.174 Q-I: the same store lookup as the tombstone; one
    # handing per root, no root started.
    Given a process manager "Seating" that handles "player" events
    And two roots of "Seating" each recorded an event caused by an event of "player" "p-1"
    And a third root of "Seating" was handed an event of "player" "p-1" and decided nothing
    When an operator ends "player" "p-1" on the main timeline
    Then each of the two roots is handed the EditionEnded of "player" "p-1" once
    And the third root is not handed it
    And no root of "Seating" is started for it

  @editions
  @C-1339
  Scenario: A process manager that ends its root has a late event of that correlation dead-lettered
    # Decision 14.177, an accepted consequence: a process manager is an
    # aggregate (14.168) and may end its own root; a later trigger of that
    # correlation is refused ANGZARR_REASON_EDITION_ENDED before business code, a
    # permanent cause, so it is a letter.
    Given a process manager "Seating"
    And "Seating" ended its root for correlation "c-1" by deciding an EditionEnded last
    When a "player" event of correlation "c-1" reaches "Seating"
    Then "Seating"'s business code is not called
    And the event is dead-lettered as rejected_events with reason ANGZARR_REASON_EDITION_ENDED, and an alert is raised
    And the event's stream is parked for "Seating"
    And nothing is appended to the root of "Seating" for correlation "c-1"

  @AGG-FORK-001
  Rule: A stream is forked only when someone asks, reads its parent's events up to that point and then its own, and changes nothing in its parent

    "What if" must not touch what is. The parent is the main history or
    another fork. A fork that made itself would hide a mistake in an address,
    so a message to a stream not forked in that edition is an error; a
    handler's waits for the fork (BUS-STUCK-002). A fork holds the personal
    data it inherits, so a shred reaches it too.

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
      | "table" "t-1" from its parent edition "what-if", which does not hold it, into edition "other" | 0    | FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, naming "what-if" |

  @editions
  @C-0629
  Scenario Outline: A fork is decided on its parent's events before the fork, then its own
    Given "player" "p-1" is forked into edition "what-if" at sequence 5, and records two events there, at sequences 6 and 7
    And it is forked from edition "what-if" into edition "deeper" at sequence 7, and records one event there, at sequence 8
    And then its main timeline, and edition "what-if", each record 2 more events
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
    still records that a person's data in it was shredded. A message recorded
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
