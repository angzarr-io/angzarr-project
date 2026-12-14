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
  Scenario: DeleteDeadLetter is idempotent, the outcome's arm saying which
    When the operator deletes dead letter 7
    Then the answer's outcome is removed
    When the operator deletes dead letter 7 again
    Then the answer's outcome is no_entry
    And neither call fails, and neither is ever answered ANGZARR_REASON_DEAD_LETTER_NOT_FOUND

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
