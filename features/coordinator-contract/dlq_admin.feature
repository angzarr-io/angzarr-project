Feature: Dead letter administration - plain results, failures as keyed statuses
  DlqAdminService (docs/design/dlq-admin.md) lists, fetches, replays and
  deletes the dead letters a deployment stores. Every method returns its plain result (decision
  14.106): ListDeadLetters a page of StoredDeadLetter entries and a
  next_page_token, GetDeadLetter the StoredDeadLetter itself (AIP-131),
  ReplayDeadLetter the original correlation_id and the replay as recorded,
  and DeleteDeadLetter which of requested, removed or no_entry is so
  (decision 14.175). A failure is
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
    Given a distributed deployment whose dead-letter admin store holds:
      | id | aggregate | why                                                                |
      | 7  | order  | reason ANGZARR_REASON_RETRY_CAP_EXHAUSTED                           |
      | 8  | wallet | refusal InsufficientFunds with available 200 and requested 500     |

  @C-0802
  Scenario: GetDeadLetter answers the stored entry itself, its why mirrored
    When the operator gets dead letter 8
    Then the answer is the StoredDeadLetter with id 8 and aggregate "wallet"
    And its why is the refusal arm, the InsufficientFunds refusal object packed
    And its payload is the DeadLetterEnvelope exactly as the publisher wrote it

  @C-1029
  Scenario Outline: GetDeadLetter and ReplayDeadLetter of an id with no entry are NOT_FOUND
    When the operator <action> dead letter 99
    Then the call fails NOT_FOUND with reason ANGZARR_REASON_DEAD_LETTER_NOT_FOUND and arg id "99"
    And nothing is replayed

    Examples:
      | action  |
      | gets    |
      | replays |

  @C-0804
  Scenario: DeleteDeadLetter is idempotent, the outcome's arm saying what is so
    # Decision 14.175: the call records the delete and the bus completes
    # it, so the answer says what holds when the call answers.
    When the operator deletes dead letter 7
    Then the answer's outcome is requested, naming dead letter 7
    When the operator deletes dead letter 7 again before the delete completes
    Then the answer's outcome is the same request, and nothing new is recorded
    When the delete of dead letter 7 has completed and the operator deletes it again
    Then the answer's outcome is no_entry
    And no call fails, and none is ever answered ANGZARR_REASON_DEAD_LETTER_NOT_FOUND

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

  @C-1032
  Scenario Outline: A refusal entry is listed by its refusal type, a reason entry by its key
    # A refusal is a business answer with no key (decision 14.124): its
    # entry is found by its type, never by a reason code.
    When the operator lists dead letters with the filter <filter>
    Then the page holds exactly the entries <ids>

    Examples:
      | filter                                                     | ids  |
      | refusal_type = "examples.v1.InsufficientFunds"             | 8    |
      | reason_code = "ANGZARR_REASON_RETRY_CAP_EXHAUSTED"         | 7    |

  @C-1142
  Scenario: An undecodable outbox entry cannot be replayed, only read and deleted
    # Decision 14.160: an entry whose bytes do not decode has no message to
    # send, so its replay is refused under the key that dead-lettered it.
    Given the admin store also holds dead letter 9, an undecodable outbox entry of a command of type "/inventory.v1.ReserveStock"
    When the operator replays dead letter 9
    Then the call fails DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE, arg kind "command" and arg type_url "/inventory.v1.ReserveStock"
    And nothing is replayed, and dead letter 9 records no replay
    And the operator can get dead letter 9 and delete it

  @C-1153
  Scenario: A letter whose component no longer runs is replayed to nowhere, the replay recorded failed
    # Decision 14.162: the call succeeds, answering the replay; the replay's
    # why names the component it could not reach.
    Given the admin store also holds dead letter 10, events the projector "OrderSummary" failed on
    And no running component is the projector "OrderSummary"
    When the operator replays dead letter 10
    Then the call succeeds, answering a replay recorded failed
    And the replay's why is reason ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN with arg component "OrderSummary" and arg component_kind "COMPONENT_KIND_PROJECTOR"
    And nothing is delivered, and dead letter 10 is kept as it was

  @C-1154
  Scenario Outline: A caller not allowed an admin call is refused PERMISSION_DENIED
    # Decision 14.162 (A3): denied as EndEdition is, every denied call
    # alike (decision 14.143).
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

  @C-1155
  Scenario: A replay that fails again keeps the first letter, its new failure the replay's why
    # Decision 14.162 (A4): keep-first; the letter's payload and why never
    # change, so the later failure is recorded only on the replay.
    Given the admin store also holds dead letter 11, events the projector "OrderSummary" failed on with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And "OrderSummary" now fails on those events with reason ANGZARR_REASON_HANDLER_UNAVAILABLE
    When the operator replays dead letter 11
    Then the replay is recorded failed, its why reason ANGZARR_REASON_HANDLER_UNAVAILABLE
    And dead letter 11 is unchanged: its why still reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, its retry count and time as first kept
    And no other dead letter is kept
