Feature: Ended and deleted streams
  A stream that is over takes nothing new, and its sender is told why. How a
  stream is ended: docs/design/identity-and-streams.md section 9. How a stream
  is deleted: processed_state.feature.

  Background:
    Given a "player" aggregate "p-1" with 5 events
    And a "table" aggregate "t-1" with 3 events

  @AGG-OVER-001
  Rule: A stream that was ended keeps its events and takes no new command or fact; a root whose stream was deleted has lost its events and never starts again; the sender is told which it was

    What is over must not begin again by accident; a new life is a new root.
    Without ending, angzarr and the handlers could not tell that a stream is
    finished. A message recorded before the end is a repeat: AGG-REPEAT-001. A
    handler's message to a stream that is over: BUS-STUCK-008.

  @C-1316
  Scenario Outline: A deleted root refuses every message, and says that it was deleted
    Given "player" "p-1" applied a client's command "c-1", at sequence 4, and was then deleted
    When a client sends <message> to "player" "p-1"
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_DELETED
    And business logic is not asked
    And "player" "p-1" still holds no event, only the mark that it was deleted

    Examples:
      | message                                                |
      | the command "c-1" again                                |
      | a new command that states sequence 5                   |
      | a new command that states no sequence                  |
      | a new command that states sequence 0, as to a new root |
      | a fact                                                 |

  @C-1066
  Scenario Outline: An ended stream refuses every new message, and says that it was ended
    Given "table" "t-1" was ended
    When a client sends <message> to "table" "t-1"
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_ENDED, naming the stream
    And business logic is not asked, and nothing is written

    Examples:
      | message                                    |
      | a command                                  |
      | a fact                                     |
      | a command that states an outdated sequence |

  @C-1333
  Scenario: A person ends one stream, and others go on
    Given the application is not a delete build
    When a person ends "player" "p-1"
    Then "player" "p-1" holds every event it held, and then its end
    And a command to it is refused with reason ANGZARR_REASON_STREAM_ENDED
    And a command to "table" "t-1" is accepted

  @C-1334
  Scenario Outline: An aggregate ends its own stream with the last event of an answer
    Given the "player" business logic answers a player's retiring with <answer>
    When a client's command makes "player" "p-1" retire
    Then <outcome>
    And the next command to "player" "p-1" <next>

    Examples:
      | answer                                                         | outcome                                                                                                         | next                                               |
      | PlayerRetired and then the end                                 | the command is accepted, and "player" "p-1" holds PlayerRetired and then the end as its last events             | is refused with reason ANGZARR_REASON_STREAM_ENDED |
      | PlayerRetired and then the end, a snapshot being due with them | the command is accepted, and "player" "p-1" holds PlayerRetired and then the end as its last events             | is refused with reason ANGZARR_REASON_STREAM_ENDED |
      | the end and then PlayerRetired                                 | the command fails INTERNAL with reason ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST, and "player" "p-1" holds neither | is accepted                                        |

  @C-1064
  Scenario Outline: A person who ends a stream is told whether it is ended, and it holds one end at most
    Given <state>
    When a person ends <stream>
    Then the call <answer>
    And <left>

    Examples:
      | state                                             | stream                      | answer                                                             | left                                                                          |
      | the store fails the first write to "player" "p-1" | "player" "p-1"              | fails UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE     | it is not ended; asked again, the call succeeds, and the stream holds one end |
      | "player" "p-1" is ended already                   | "player" "p-1"              | succeeds, naming the end it has                                    | the stream holds one end                                                      |
      | "player" "p-1" was deleted                        | "player" "p-1"              | fails FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_DELETED | nothing is written                                                            |
      | "player" "p-9" never existed                      | "player" "p-9"              | says that there is no such stream                                  | nothing is written, and "player" "p-9" takes its first command                |
      | "player" "p-1" takes commands                     | a stream that names no root | fails INVALID_ARGUMENT                                             | no stream is ended                                                            |

  @AGG-DELETE-001
  Rule: Whoever may, deletes one stream by one call to its owner, and the answer says that it is done; if the stream is not at the sequence the caller expected, or there is none, nothing is changed; deleted again, it is still done

    A program that prunes chose the stream by what it saw, and may have it
    left alone if that has changed. An answer that was lost is asked for
    again without harm. Business logic is not asked. A stream whose aggregate
    the application has given up has no owner left, and whoever runs the
    application may still have to delete it: the application takes the same call,
    if its store has the stream (C-2575).

  @C-1722
  Scenario Outline: One call deletes one stream, unless it is not as the caller expects
    Given the application is a delete build
    And "player" "p-1" <state>, and "player" "p-2" holds events
    When a person asks for "player" "p-1" to be deleted, <stating>
    Then the answer says <answer>
    And <left>, and "player" "p-2" is as it was, and business logic is not asked

    Examples:
      | state                                       | stating                              | answer                               | left                                          |
      | holds events to sequence 4                  | stating no sequence                  | that it is deleted                   | "player" "p-1" holds no event                 |
      | holds events to sequence 4                  | expecting the next one at sequence 5 | that it is deleted                   | "player" "p-1" holds no event                 |
      | holds events to sequence 4                  | expecting the next one at sequence 4 | that it has moved on                 | "player" "p-1" holds its events               |
      | was ended                                   | stating no sequence                  | that it is deleted                   | "player" "p-1" holds no event                 |
      | was deleted before                          | stating no sequence                  | that it is deleted                   | "player" "p-1" holds no event                 |
      | was deleted when its next event was to be 5 | expecting the next one at sequence 5 | that it is deleted                   | "player" "p-1" holds no event                 |
      | never existed                               | stating no sequence                  | that there is no such stream         | nothing is kept for "player" "p-1"            |

  @C-2575
  Scenario Outline: A stream of an aggregate that the application has given up is deleted as any other, and a name that nobody has is refused
    # Nobody owns the aggregate any more, so only a stream that is there tells it from a
    # name that was mistyped.
    Given the application is a delete build, and has given up its aggregate "table", which a projector "TableList" still follows
    And "table" "t-1" <state>
    When a person asks for <stream> to be deleted
    Then the call <answer>
    And <left>

    Examples:
      | state                                 | stream        | answer                                                          | left                                                                               |
      | holds events                          | "table" "t-1" | answers that it is deleted                                      | "table" "t-1" holds no event, and "TableList" is handed the delete, and that alone |
      | was deleted, and "TableList" was told | "table" "t-1" | answers that it is deleted                                      | nothing is written, and "TableList" is handed nothing                              |
      | holds events                          | "tabel" "t-1" | fails INVALID_ARGUMENT, naming the aggregate "tabel" as unknown | nothing is written, and "TableList" is handed nothing                              |
      | holds events                          | "table" "t-9" | fails INVALID_ARGUMENT, naming the aggregate "table" as unknown | nothing is written, and "TableList" is handed nothing                              |

  @C-2576
  Scenario: A stream of an aggregate that another process has is not deleted here
    # The aggregate is not given up: its owner is there to be asked.
    Given the application is a delete build, and its aggregate "table" has moved to another process, which leaves "table" "t-1" in the store here
    When a person asks for "table" "t-1" to be deleted
    Then the call fails INVALID_ARGUMENT, naming the aggregate "table" as unknown
    And "table" "t-1" holds its events
