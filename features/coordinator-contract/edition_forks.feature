Feature: Editions are explicit per-stream forks
  An edition is a set of per-stream forks and nothing else (decision
  14.32). Every fork is made explicitly, by EditionAdminService.ForkStream,
  at the fork_sequence the caller states: any at or below main's head for
  that stream (main's next sequence), never above it (decision 14.36).
  ForkStream appends one EditionCreated meta-event to (D, X, R) at that
  sequence: its own EventPage.sequence is the fork point, and its page's
  cover names the edition; EditionCreated itself holds nothing (decisions
  14.86 and 14.107). (D, X, R) reads main's events below the fork point,
  then X's own. There is no automatic propagation: a command or fact in X,
  from a client or an event handler, to a stream with no EditionCreated in
  X is answered FAILED_PRECONDITION ANGZARR_REASON_EDITION_NOT_FORKED
  before business code runs (decision 14.107), a status. A meta-event is
  its own arm of an EventPage's body, never an aggregate event (decision
  14.106). There is no edition registry: an edition is listed while any
  fork event of it exists. Editions END; they are never deleted (decision
  14.129): EndEdition enumerates the edition's forked streams by their
  EditionCreated events and appends one EditionEnded meta-event to each,
  which is how event handlers learn the edition is over. Nothing is
  removed and nothing is written to main. Main knows nothing of an edition
  (docs/design/edition-meta-events.md).

  Background:
    Given a "player" aggregate "p-1" with 5 events on the main timeline
    And a policy "PlayerToTable" translating from "player" to "table" that sends SeatPlayer to "table" "t-1" on PlayerReady
    And a "table" aggregate "t-1" with 3 events on the main timeline

  # ---------------------------------------------------------------
  # Forking is explicit (decision 14.107)
  # ---------------------------------------------------------------

  @editions
  @C-0628
  Scenario: Forking a stream at main's next sequence appends the fork event there
    When ForkStream forks "player" "p-1" into edition "what-if" at fork_sequence 5
    Then "player" "p-1" in edition "what-if" holds an EditionCreated event at sequence 5, in its page's meta_event arm
    And that page's cover names edition "what-if"
    And ForkStream answers the fork event's EventRef: "player" "p-1" in edition "what-if", sequence 5
    And the main timeline of "player" "p-1" is unchanged

  @editions
  @C-0629
  Scenario: A forked stream reads main below its fork sequence, then its own events
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And "player" "p-1" on the main timeline gains 2 more events
    And "player" "p-1" in edition "what-if" gains 1 event of its own
    When "player" "p-1" is loaded in edition "what-if"
    Then the loaded history is main's events 0 to 4, then the fork event at 5, then the edition's own event at 6
    And none of main's events at or after sequence 5 are in it

  @editions
  @C-1083
  Scenario: A stream forked from an edition reads that edition's timeline below its fork point, then its own events
    # Owner ruling R4 addendum, 2026-12-10 (decision 14.142): an edition's
    # parent may be another edition; EditionCreated names it.
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And "player" "p-1" in edition "what-if" gains 2 events of its own
    When ForkStream forks "player" "p-1" from edition "what-if" into edition "deeper" at fork_sequence 7
    And "player" "p-1" in edition "deeper" gains 1 event of its own
    And "player" "p-1" is loaded in edition "deeper"
    Then the loaded history is main's events 0 to 4, edition "what-if"'s fork event at 5 and its event at 6, then edition "deeper"'s fork event at 7 and its own event at 8
    And the fork event at 7 names its parent, edition "what-if"

  @editions
  @C-1084
  Scenario: Forking from an edition that does not hold the stream is refused
    Given "player" "p-1" is not forked into edition "what-if"
    When ForkStream forks "player" "p-1" from edition "what-if" into edition "deeper" at fork_sequence 0
    Then the request is refused FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, naming edition "what-if"
    And nothing is written

  @editions
  @C-0631
  Scenario: A stream is forked once: forking it again is refused
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    When ForkStream forks "player" "p-1" into edition "what-if" at fork_sequence 5
    Then the request is refused ALREADY_EXISTS
    And "player" "p-1" in edition "what-if" still holds exactly one EditionCreated event

  @editions
  @C-0812
  Scenario Outline: ForkStream refuses a request that names no edition or no stream
    When ForkStream is requested for <stream> at fork_sequence 0
    Then the request is refused INVALID_ARGUMENT
    And no EditionCreated event is written anywhere

    Examples:
      | stream                                         |
      | "player" "p-1" with no edition (main)          |
      | "player" "p-1" with an empty edition ""        |
      | a cover with no aggregate, in edition "what-if"   |
      | a cover with no root, in edition "what-if"     |

  # C-0632 (a propagation hop bound) is retired: there is no propagation
  # (decision 14.107).

  # ---------------------------------------------------------------
  # The not-forked rule (decision 14.107)
  # ---------------------------------------------------------------

  @editions
  @C-0633
  Scenario Outline: A client's input to a stream not forked in the edition is refused
    Given "player" "p-1" is forked into edition "what-if"
    And "table" "t-9" with 4 events on the main timeline has no fork in edition "what-if"
    When a client sends <input> to "table" "t-9" in edition "what-if"
    Then the client is answered FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "table" "t-9" and edition "what-if"
    And the router is never called
    And "table" "t-9" holds no event in edition "what-if"

    Examples:
      | input       |
      | a command   |
      | a fact      |

  @editions
  @C-0813
  Scenario: Once the client forks the stream, its resent input is handled
    Given "table" "t-9" with 4 events on the main timeline has no fork in edition "what-if"
    And a client's SeatPlayer command to "table" "t-9" in edition "what-if" was refused ANGZARR_REASON_EDITION_NOT_FORKED
    When ForkStream forks "table" "t-9" into edition "what-if" at fork_sequence 4
    And the client resends the SeatPlayer command with the same command_id
    Then the SeatPlayer command is handled in edition "what-if", its events at sequence 5 and after
    And the main timeline of "table" "t-9" is unchanged

  @editions
  @C-0630
  Scenario: A policy's command to a stream not forked in the edition is dead-lettered, never reacted to as a refusal
    # A status, not a refusal, so it never reaches ReactToRefusal (decisions
    # 14.107, 14.124).
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And "table" "t-1" has no fork in edition "what-if"
    When "player" "p-1" records PlayerReady in edition "what-if"
    Then the SeatPlayer command is refused at "table" "t-1" before business code, with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "table" "t-1" and edition "what-if"
    And it is dead-lettered as rejected_command with that reason, and an alert is raised
    And the policy's ReactToRefusal is never called
    And "table" "t-1" holds no event in edition "what-if"

  @editions
  @C-1051
  Scenario: A policy's fact to a stream not forked in the edition is retried and logged within the transient bound
    # A transient cause (the owner's ruling of 2026-12-10, fact stall, all
    # causes): the stream may yet be forked, so the fact is retried with
    # backoff, holding the policy's position, and dead-lettered only at the
    # longer bound (policy_facts.feature, C-1098).
    Given "player" "p-1" is forked into edition "what-if" at sequence 5
    And "table" "t-1" has no fork in edition "what-if"
    And "PlayerToTable" sends RecordPlayerArrival, a fact "table" declares, to "table" "t-1" on PlayerReady in place of SeatPlayer
    When "player" "p-1" records PlayerReady in edition "what-if"
    Then Record answers the RecordPlayerArrival fact FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "table" "t-1" and edition "what-if"
    And the policy's coordinator logs the failure and retries the fact
    And nothing is dead-lettered while the transient bound is not reached
    And "PlayerToTable"'s position on "player" "p-1" in edition "what-if" does not pass PlayerReady
    And "table" "t-1" holds no event in edition "what-if"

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
  Scenario: A process manager whose instance stream is not forked in the trigger's edition is held within the transient bound
    # The owner's ruling of 2026-12-10 (decision 14.152): the instance
    # stream may yet be forked, so the cause is transient, as for a fact
    # (decision 14.148): the step is retried with backoff, holding the
    # process manager's position, and only at the longer bound is the
    # trigger dead-lettered and the position moved on.
    Given a process manager "BuyIn" owning aggregate "buy-in", handling PlayerReady, with an instance for correlation "0192a6b0-0000-7000-8000-000000000031"
    And "player" "p-1" is forked into edition "what-if"
    And "buy-in" "0192a6b0-0000-7000-8000-000000000031" has no fork in edition "what-if"
    When "player" "p-1" records PlayerReady in edition "what-if" under correlation "0192a6b0-0000-7000-8000-000000000031"
    Then the process manager's step is refused FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "buy-in" "0192a6b0-0000-7000-8000-000000000031" and edition "what-if"
    And the process manager's coordinator logs the failure and retries the step
    And nothing is dead-lettered while the transient bound is not reached
    And "BuyIn"'s position on "player" "p-1" in edition "what-if" does not pass PlayerReady
    And once the transient bound is reached, the PlayerReady trigger is dead-lettered as rejected_events with that reason, and an alert is raised
    And "BuyIn"'s position then moves past PlayerReady
    And "buy-in" "0192a6b0-0000-7000-8000-000000000031" holds no event in edition "what-if"

  @editions
  @C-0654
  Scenario Outline: An input in an edition is refused not-forked before the router is called
    Given "player" "p-1" is forked into edition "what-if"
    When <input>
    Then it is refused FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, naming the stream and the edition
    And nothing is written
    And the router is never called

    Examples:
      | input                                                                                     |
      | a client sends a command to "table" "t-9" in edition "what-if", which has no fork there   |
      | a client sends a fact to "table" "t-9" in edition "what-if", which has no fork there      |

  @editions
  @C-0635
  Scenario Outline: An input naming an edition that does not exist is refused not-forked
    # The same rule as an unforked stream: no stream of the edition holds
    # an EditionCreated (decision 14.107). Queries stay NOT_FOUND (C-0817).
    Given <history>
    When a command is sent to "player" "p-1" in edition "what-if"
    Then the command is refused FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "player" "p-1" and edition "what-if"
    And nothing is written in edition "what-if"

    Examples:
      | history                                                                      |
      | no fork event of edition "what-if" exists anywhere                           |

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

  # ---------------------------------------------------------------
  # Ending by enumeration (decision 14.129)
  # ---------------------------------------------------------------

  @editions
  @C-1054
  Scenario: EndEdition appends an EditionEnded to every forked stream, and removes nothing
    Given "player" "p-1" is forked into edition "what-if"
    And "table" "t-9" was forked into edition "what-if" with ForkStream, and no policy flow leads to it from "player"
    When EndEdition ends "what-if"
    Then it finds "player" "p-1" and "table" "t-9" by their EditionCreated events in edition "what-if"
    And each stream in edition "what-if" gains one page whose meta_event arm holds an EditionEnded in its ended arm
    And no row of either stream is removed
    And no policy is called for the ending

  @editions
  @C-1055
  Scenario: Ending an edition that does not exist is refused NOT_FOUND
    Given no fork event of edition "what-if" exists anywhere
    When EndEdition ends "what-if"
    Then the request is refused NOT_FOUND
    And nothing is written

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
  @C-1063
  Scenario: EndEdition retries a stream that fails within the call, and answers once every stream has ended
    # Idempotent per stream, all or retry (the owner's ruling Q5,
    # 2026-12-09); only edition "what-if"'s streams are touched.
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if"
    And "player" "p-1" is also forked into edition "other"
    And the edition store fails the first append to "table" "t-1" in edition "what-if", then takes it
    When EndEdition ends "what-if"
    Then both streams in edition "what-if" hold one EditionEnded
    And EndEdition answers OK
    And "player" "p-1" in edition "other" gains nothing

  @editions
  @C-1064
  Scenario: EndEdition that cannot end every stream answers UNAVAILABLE, keeping what it ended
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if"
    And the edition store keeps failing every append to "table" "t-1" in edition "what-if"
    When EndEdition ends "what-if"
    Then EndEdition answers UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE
    And "player" "p-1" in edition "what-if" holds one EditionEnded
    And "table" "t-1" in edition "what-if" holds none

  @editions
  @C-1065
  Scenario Outline: A call again ends only the streams not yet ended
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if"
    And <ended> in edition "what-if" already hold their EditionEnded
    When EndEdition ends "what-if"
    Then EndEdition answers OK
    And each of the two streams in edition "what-if" holds exactly one EditionEnded

    Examples:
      | ended                          |
      | "player" "p-1"                 |
      | "player" "p-1" and "table" "t-1" |

  @editions
  @C-1066
  Scenario Outline: An input to a stream whose edition has ended is answered ANGZARR_REASON_EDITION_ENDED before business code
    # Checked per stream (the owner's ruling Q4, 2026-12-09).
    Given "table" "t-1" is forked into edition "what-if" and its EditionEnded is written
    When <input> arrives at "table" "t-1" in edition "what-if"
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_ENDED, stream "table" "t-1" and edition "what-if"
    And <after>
    And business code is not invoked and nothing is written

    Examples:
      | input                    | after                                                            |
      | a client's command       | the client is answered it                                       |
      | a client's fact          | the client is answered it                                       |
      | a policy's command       | the command is dead-lettered as rejected_command with that reason, and an alert is raised |

  @editions
  @C-1067
  Scenario: A policy's fact to a stream whose edition has ended is logged and skipped
    # The owner's ruling Q4: the edition is over, so there is nothing to
    # retry towards and nothing to park; every other fact that cannot be
    # recorded is retried, then dead-lettered at its bound
    # (policy_facts.feature).
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if"
    And "PlayerToTable" sends RecordPlayerArrival, a fact "table" declares, to "table" "t-1" on PlayerReady
    And "table" "t-1"'s EditionEnded is written
    When "player" "p-1" records PlayerReady in edition "what-if"
    Then Record answers the RecordPlayerArrival fact FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_ENDED
    And the policy's coordinator logs it and skips it: it is not retried and not dead-lettered
    And "PlayerToTable"'s position moves past PlayerReady

  # ---------------------------------------------------------------
  # Main knows nothing (decision 14.32)
  # ---------------------------------------------------------------

  @editions
  @C-1056
  Scenario Outline: Creating and ending an edition leaves main byte-for-byte unchanged
    Given a snapshot of main's <part> for "player" "p-1" and "table" "t-1"
    When ForkStream forks "player" "p-1" and "table" "t-1" into edition "what-if"
    And "player" "p-1" records PlayerReady in edition "what-if", and "table" "t-1" handles its SeatPlayer there
    And EndEdition ends "what-if"
    Then main's <part> are byte-for-byte unchanged

    Examples:
      | part                            |
      | streams                         |
      | policy outbox entries           |
      | policy and projector positions  |
      | projections                     |

  @editions
  @C-1057
  Scenario: Edition lifecycle is never written to, or read from, main
    When ForkStream forks "player" "p-1" into edition "what-if"
    And ListEditions is called
    And EndEdition ends "what-if"
    Then no EditionCreated or EditionEnded event exists on any main stream
    And no main stream gained any event
    And ListEditions and the existence check read only the edition store
    And main's coordinators, projectors and readers received nothing about edition "what-if"

  # C-0638 (a fork at one store-wide position) is retired: there is no
  # global position, and every fork is per stream (decision 14.35).

  # ---------------------------------------------------------------
  # The fork point is explicit, per stream (decision 14.36)
  # ---------------------------------------------------------------

  @editions @fork_point
  @C-0661
  Scenario: A fork stated below main's head lands at its stated sequence and reads main below it
    When ForkStream forks "player" "p-1" into edition "what-if" at fork_sequence 3
    Then "player" "p-1" in edition "what-if" holds an EditionCreated event at sequence 3
    And "player" "p-1" loaded in edition "what-if" is main's events 0 to 2, then the fork event at 3
    And none of main's events at or after sequence 3 are in it
    And the main timeline of "player" "p-1" is unchanged

  @editions @fork_point
  @C-0662
  Scenario: A fork stated above main's head is a conflict, and writes nothing
    When ForkStream forks "player" "p-1" into edition "what-if" at fork_sequence 6
    Then the request is refused ABORTED
    And "player" "p-1" holds no event in edition "what-if"
    And no EditionCreated event of edition "what-if" exists anywhere

  # C-0663 (an arrival's fork at the main head the system layer read) is
  # retired: nothing forks on arrival; every fork point is stated to
  # ForkStream (decision 14.107).

  # ---------------------------------------------------------------
  # Ending one stream; main is an edition (decision 14.177)
  # ---------------------------------------------------------------

  @editions
  @C-1333
  Scenario: An operator's end of one main stream refuses later inputs and tells its handlers
    # Decision 14.177: main is the unnamed edition; ending one stream keeps
    # its events and appends an EditionEnded, on the meta-event list.
    Given a projector "PlayerBoard" following "player" events
    When an operator ends "player" "p-1" on the main timeline
    Then "player" "p-1" still holds its 5 events, then an EditionEnded
    And "PlayerBoard" is handed the EditionEnded of "player" "p-1"
    And a client's command to "player" "p-1" is answered FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_ENDED, before business code

  @editions
  @C-1334
  Scenario: An aggregate that decides the terminal EditionEnded lands its events and the end in one write
    # Decision 14.177: business code ends its own stream by deciding the
    # terminal meta-event EditionEnded as its answer's last event; the
    # same event an operator's end writes.
    Given the "player" aggregate's business code answers "PlayerRetired" then an EditionEnded when a player retires
    When a client's command makes "player" "p-1" retire
    Then "PlayerRetired" and the EditionEnded are written to "player" "p-1" together, or neither is
    And the EditionEnded is the last event of "player" "p-1"
    And the next command to "player" "p-1" is answered FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_ENDED

  @editions
  @C-1335
  Scenario: Ending one stream of a named edition leaves the edition's other streams open
    # Decision 14.177: ending one stream is that stream's alone; EndEdition
    # ends them all.
    Given "player" "p-1" and "table" "t-1" are forked into edition "what-if"
    When an operator ends "player" "p-1" in edition "what-if"
    Then "player" "p-1" in edition "what-if" ends with an EditionEnded
    And a client's command to "table" "t-1" in edition "what-if" is handled as before
    And "player" "p-1" on the main timeline is untouched

  @editions
  @C-1336
  Scenario: A stream is ended in the build that has no purge
    # Decision 14.177: ending deletes nothing, so it needs no purge.
    Given the application is built without purge
    When an operator ends "player" "p-1" on the main timeline
    Then "player" "p-1" ends with an EditionEnded, its 5 events kept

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
  @C-1338
  Scenario: An answer with an event after its EditionEnded is refused as malformed, and the stream stays open
    # Decision 14.177: a terminal meta-event closes the write that appends
    # it, so it must be its answer's last; the order is the component's bug.
    Given the "player" aggregate's business code answers an EditionEnded then "PlayerRetired" when a player retires
    When a client's command makes "player" "p-1" retire
    Then the command is answered INTERNAL with reason ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST
    And nothing of the answer is written to "player" "p-1"
    And a later command to "player" "p-1" is handled as before

  @editions
  @C-1339
  Scenario: A process manager that ends its root has a late event of that correlation dead-lettered under its failure setting
    # Decision 14.177, an accepted consequence: a process manager is an
    # aggregate (14.168) and may end its own root; a later trigger of that
    # correlation is refused ANGZARR_REASON_EDITION_ENDED before business code, a
    # permanent cause, so it is a letter.
    Given a process manager "Seating" whose failure setting is SKIP
    And "Seating" ended its root for correlation "c-1" by deciding an EditionEnded last
    When a "player" event of correlation "c-1" reaches "Seating"
    Then "Seating"'s business code is not called
    And the event is dead-lettered as rejected_events with reason ANGZARR_REASON_EDITION_ENDED, and an alert is raised
    And "Seating"'s position moves past the event
    And nothing is appended to the root of "Seating" for correlation "c-1"
