Feature: Dead letter administration - plain results, failures as keyed statuses
  DlqAdminService (docs/design/dlq-admin.md) lists, fetches, replays and
  deletes the dead letters a deployment stores. Every method returns its plain result (decision
  14.106): ListDeadLetters a page of StoredDeadLetter entries and a
  next_page_token, GetDeadLetter the StoredDeadLetter itself (AIP-131),
  ReplayDeadLetter the original correlation_id and the replay as recorded,
  and DeleteDeadLetter which of removed or no_entry happened. A failure is
  a gRPC status with a google.rpc.ErrorInfo key, core's, since every
  runtime that keeps dead letters serves the admin (decision 14.132):

  - UNAVAILABLE ANGZARR_REASON_DEAD_LETTER_STORE_UNAVAILABLE (arg
    cause): the admin store unreachable or failing, on any method;
  - NOT_FOUND ANGZARR_REASON_DEAD_LETTER_NOT_FOUND (arg id): Get or
    Replay of an id with no entry;
  - INVALID_ARGUMENT ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID (arg
    field, "filter" or "page_token"): a List filter or page token that
    does not parse.

  None of these keys is ever a dead letter's reason
  (docs/design/dead-letters.md §5).

  Background:
    Given a runtime that keeps these dead letters, none of them processed:
      | id | handler                       | holds                                                   | why                                    |
      | 7  | the policy "OrderToInventory" | the ReserveStock command it sent to "inventory" "inv-7" | ANGZARR_REASON_RETRY_CAP_EXHAUSTED     |
      | 8  | the projector "OrderSummary"  | the OrderPlaced event of order "order-1"                | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @C-1030
  Scenario Outline: A filter or page token that does not parse is INVALID_ARGUMENT, naming the field
    When the operator lists dead letters with <request>
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID and arg field "<field>"

    Examples:
      | request                                      | field      |
      | the filter aggregate = "order" OR              | filter     |
      | the filter correlation_id = "not-a-uuid"   | filter     |
      | the page token "garbage"                   | page_token |

  @C-1031
  Scenario Outline: An admin store that cannot answer fails every method UNAVAILABLE with its own key
    # Decision 14.106: the event store's ANGZARR_REASON_STORE_UNAVAILABLE is
    # not reused; the admin store has its own key.
    Given the dead-letter admin store cannot be reached
    When the operator <action>
    Then the call fails UNAVAILABLE with reason ANGZARR_REASON_DEAD_LETTER_STORE_UNAVAILABLE and arg cause
    And nothing is changed

    Examples:
      | action                     |
      | lists dead letters         |
      | gets dead letter 7         |
      | replays dead letter 7      |
      | deletes dead letter 7      |

  @C-1154
  Scenario Outline: A caller not allowed an admin call is refused PERMISSION_DENIED
    # Decision 14.162 (A3): every denied call alike
    # (decision 14.143).
    Given the caller is not allowed to administer dead letters
    When the caller <action>
    Then the request is refused PERMISSION_DENIED
    And nothing is changed

    Examples:
      | action                     |
      | lists dead letters         |
      | gets dead letter 7         |
      | replays dead letter 7      |
      | deletes dead letter 7      |

  @C-1032
  Scenario Outline: Letters are listed by the key of their cause
    When the operator lists dead letters with the filter <filter>
    Then the page holds exactly the entries <ids>

    Examples:
      | filter                                                 | ids |
      | reason_code = "ANGZARR_REASON_RETRY_CAP_EXHAUSTED"     | 7   |
      | reason_code = "ANGZARR_REASON_UNHANDLED_HANDLER_ERROR" | 8   |

  @MANAGE-LETTER-001
  Rule: A letter names the event that failed, or holds the message, whole but for the sensitive values of a shredded subject; and it says how often that failed, and why, the first time and the latest

    The first cause is often the one to repair, and the latest shows whether
    a repair helped. That a cause is a key and its args, never text: C-0673.

  @C-0802
  Scenario Outline: A letter says exactly what failed
    Given the policy "OrderToInventory" has a dead letter because <failure>
    When the operator gets that letter
    Then it <tells>

    Examples:
      | failure                                                                         | tells                                                       |
      | it failed on the OrderPlaced event at sequence 4 of order "order-1"             | names order "order-1" and sequence 4                        |
      | its ReserveStock command for "inventory" "inv-7" was not taken                  | holds that command as it was sent, its command_id included  |
      | its RecordStockHoldRequest fact for "inventory" "inv-7" was not taken           | holds that fact as it was sent, its fact_id included        |
      | its delete of "inventory" "inv-7" was not done                                  | holds that delete, naming "inventory" "inv-7"               |

  @C-1155
  Scenario: A replay that fails again counts on the same letter, which says why it failed first and last
    Given the admin store also holds dead letter 11, events the projector "OrderSummary" failed on with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And "OrderSummary" now fails on those events with reason ANGZARR_REASON_HANDLER_UNAVAILABLE
    When the operator replays dead letter 11
    Then the operator is told that it failed again, with reason ANGZARR_REASON_HANDLER_UNAVAILABLE
    And dead letter 11 counts one failure more, its first cause still ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and its latest ANGZARR_REASON_HANDLER_UNAVAILABLE
    And no other dead letter is kept

  @MANAGE-REPLAY-001
  Rule: An operator can have one letter, or all letters of one handler or of one stream, or those with one error code, but for rejected facts, tried again: the handler is given the event once more, in order with all else that it missed on that stream, or the message is sent again; the operator is told what became of it, and the letter stays

    A stream that gets no further event stays behind until someone asks. That
    one event's letter brings back the event and what follows it: C-1159. What
    is told of one that fails again: C-1155.

  @policy_facts @fact_stall
  @C-1097
  Scenario: A fact that is sent again by a replay is recorded as the fact it was
    Given the RecordStockHoldRequest fact that "OrderToInventory" sent to "inventory" "inv-7" is dead-lettered as rejected_fact
    And "inventory"'s business process records RecordStockHoldRequest facts as its emits declares
    When the dead letter is replayed
    Then "inventory" "inv-7" records the RecordStockHoldRequest fact, delivery APPLIED
    And the events it records carry the fact cause with the fact_id and the produced provenance the fact was sent with
    And the operator is told that it was taken, and the letter stays, flagged as processed

  @C-1900
  Scenario Outline: Many letters are replayed by one act, and the operator is told of each
    Given these further dead letters, each for an OrderPlaced event that was followed by OrderConfirmed:
      | id | handler                      | order     | why                                    |
      | 21 | the projector "OrderBoard"   | "order-2" | ANGZARR_REASON_PAYLOAD_UNDECODABLE     |
      | 22 | the projector "OrderBoard"   | "order-3" | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | 23 | the projector "OrderTotals"  | "order-2" | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
    And every one of these events can be handled now, but that of order "order-3"
    When the operator has <letters> replayed
    Then the operator is told that <told>
    And each handler whose event was handled is given OrderConfirmed of that order after it
    And no other letter is replayed, and every letter stays

    Examples:
      | letters                                              | told                                                    |
      | all letters of "OrderBoard"                          | 21 was handled, and that 22 failed again, and why       |
      | all letters of order "order-2"                       | 21 was handled, and that 23 was handled                 |
      | the letters with ANGZARR_REASON_PAYLOAD_UNDECODABLE  | 21 was handled                                          |

  @MANAGE-DELETE-001
  Rule: A letter is flagged as processed once a replay would have nothing left to do: its handler has passed the event, or its message was taken, or refused for good; an operator can select and delete all flagged letters, and any other only if nothing else can settle it, a delete that the target's build cannot do included; nothing but that, the deletion of its stream, or forgetting its handler removes a letter

    An operator sees what failed even after it was put right, and clears it
    without effort. A failure must not vanish while its event is still to be
    handled: C-1160. A message is refused for good when its target stream is
    over. That a restart keeps a letter: C-1477; that a deleted stream takes
    its letters along: C-1443.

  @C-0804
  Scenario: DeleteDeadLetter is idempotent, the outcome's arm saying which
    Given dead letter 7 is flagged as processed
    When the operator deletes dead letter 7
    Then the answer's outcome is removed
    When the operator deletes dead letter 7 again
    Then the answer's outcome is no_entry
    And neither call fails, and neither is ever answered ANGZARR_REASON_DEAD_LETTER_NOT_FOUND

  @C-1901
  Scenario: All processed letters are deleted by one act, and no other
    Given these further dead letters:
      | id | holds                                                   | since then                                    |
      | 31 | the OrderPlaced event of order "order-2"                | its handler has handled that event            |
      | 32 | a ReserveStock command for "inventory" "inv-8"          | "inv-8" has recorded it                       |
      | 33 | a ReserveStock command for "inventory" "inv-9"          | nothing, "inv-9" having ended before it came  |
    When the operator deletes every letter that is flagged as processed
    Then dead letters 31, 32 and 33 are gone, and the operator is told that three were deleted
    And dead letters 7 and 8 stay

  @C-1902
  Scenario Outline: A letter that is not processed can be deleted only where nothing else can settle it
    Given the policy "OrderToInventory" has a dead letter that holds <message>
    When the operator asks to delete that letter
    Then <outcome>

    Examples:
      | message                                                                                                   | outcome                                                         |
      | a ReserveStock command for "inventory" "inv-8", which cannot be reached                                   | that is refused, since it can be replayed, and the letter stays |
      | its delete of "inventory" "inv-8", which cannot be reached, in a build that can delete                    | that is refused, since it can be replayed, and the letter stays |
      | its delete of "inventory" "inv-8", which the build that holds "inv-8" cannot do                           | the letter is gone, and that delete is never sent again         |

  @MANAGE-ANSWER-001
  Rule: Every act is answered with what it did, and logged; one that is mistaken, or finds nothing to act on, changes nothing and says why

    A mistyped name must not look like success, and an act done already is
    not done twice. More acts that change nothing: C-0804, C-1180, C-1183.

  @C-1029
  Scenario Outline: GetDeadLetter and ReplayDeadLetter of an id with no entry are NOT_FOUND
    When the operator <action> dead letter 99
    Then the call fails NOT_FOUND with reason ANGZARR_REASON_DEAD_LETTER_NOT_FOUND and arg id "99"
    And nothing is replayed

    Examples:
      | action  |
      | gets    |
      | replays |

  @C-1153
  Scenario: A letter whose handler no longer runs cannot be replayed, and says so
    Given the admin store also holds dead letter 10, events the projector "OrderArchive" failed on
    And no running component is the projector "OrderArchive"
    When the operator replays dead letter 10
    Then the operator is told that it failed, with reason ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN with arg component "OrderArchive" and arg component_kind "COMPONENT_KIND_PROJECTOR"
    And nothing is delivered, and dead letter 10 is as it was

  @event_receiver @already_handled @replay
  @C-1239
  Scenario Outline: A replay of a letter that is already processed gives nothing
    Given <receiver> failed on <failure>, which was dead-lettered as <payload>
    And the letter was replayed, and is flagged as processed
    When the operator replays the letter again
    Then the operator is told that it is already processed
    And nothing is handed to <receiver>, and nothing is written or sent

    Examples:
      | receiver                      | failure                                  | payload         |
      | the projector "OrderSummary"  | the OrderPlaced event of order "order-7" | rejected_events |
      | the policy "OrderToInventory" | the OrderPlaced event of order "order-7" | rejected_events |

  @C-1903
  Scenario Outline: An act, done or not, is answered and leaves one line in the log
    Given "OrderSummary" can handle the event of dead letter 8 now
    And angzarr suspended the projector "OrderBoard", whose corrected release runs
    When the operator <act>
    Then the operator is told <answer>
    And the log holds one line for it, which names the act, what it was asked for, and that outcome

    Examples:
      | act                                                   | answer                                             |
      | replays dead letter 8                                 | that the event was handled                         |
      | deletes every letter that is flagged as processed     | that none was deleted                              |
      | asks to delete dead letter 8                          | that it stays, since it can be replayed            |
      | resumes "OrderBoard"                                  | that it goes on                                    |
      | resumes "OrderSummary"                                | that it is not suspended                           |
