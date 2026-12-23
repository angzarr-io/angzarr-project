Feature: Concurrency - the per-stream append, race re-runs, the expected sequence and conflict modes
  The coordinator loads a stream (its snapshot, its pages, its head) and
  appends a decision's events AT THE HEAD IT LOADED, through the store's
  per-stream optimistic append; ordering is per stream
  (docs/design/pipeline.md §4 and §5).

  An input with no expected sequence is decided at the head, and a race
  lost at the write is re-run on the new head under the race re-run cap (a
  count of runs, the first included, default 10, at least 1). At the cap
  nothing is persisted and the outcome follows the delivery mode (decision
  14.120): a waiting caller is answered ABORTED
  ANGZARR_REASON_RETRY_CAP_EXHAUSTED and nothing is dead-lettered; a
  client's asynchronous command is dead-lettered; a command or a fact an
  event handler sent is sent again (decision 14.195).

  A command may carry an expected sequence E, whoever sent it: a client's
  in its Handling (decision 14.122), an event handler's as its output
  stated it (decision 14.196). The command's (command) option names
  how a stale one is judged, its conflict mode; unset is STRICT:

  - STRICT: E must be the head, or the command is answered ABORTED
    ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH { expected, actual } before
    business code; a race lost at the write goes back to the caller the
    same way, never re-run.
  - AGGREGATE_HANDLES: the handler decides on the head's state, handed the
    events after E, the window, which it must resolve.
  - COMMUTATIVE: the coordinator calls Handle once, at the head, and
    accepts only if every (window event, command event) pair of types is
    declared commuting on the events' options; otherwise ABORTED
    ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE.

  In every mode an E ahead of the head, or a window longer than the
  configured window cap (default 1000), is the mismatch. A mismatch or a
  conflict is a status, never a refusal: there is no business answer, and
  the caller re-reads and decides again. An event handler is told of it by
  its refusal callback (policy_refusal.feature).

  Background:
    Given an "order" aggregate
    And the aggregate has events:
      | sequence | type           |
      | 0        | OrderCreated   |
      | 1        | ItemAdded      |
      | 2        | OrderNoteAdded |
    # next_sequence is 3

  # ===========================================================================
  # No expected sequence: decided at the head
  # ===========================================================================

  @current_state
  @C-0155
  Scenario: A command with no expected sequence is decided on the current state
    Given an AddItem command with no expected sequence
    When the coordinator processes the command
    Then business code is invoked with the stream's history up to its head at sequence 3
    And business code receives the command with no expected sequence
    And an ItemAdded event is persisted at sequence 3

  @write_race
  @C-0719
  Scenario: A command without an expected sequence that loses a race at its write is re-run on the new head
    Given an AddItem command with no expected sequence
    And another write to the "order" stream lands at sequence 3 after the command is loaded and before it is written
    When the coordinator processes the command
    Then business code is invoked twice, the second time against the head at sequence 4
    And the command succeeds
    And an ItemAdded event is persisted at sequence 4

  @write_race
  @C-1011
  Scenario Outline: An input whose caller is waiting stops at the race re-run cap, answered ABORTED and not dead-lettered
    # Decision 14.120: at the cap the outcome follows the delivery mode; the
    # waiting caller holds its input.
    Given the race re-run cap is 3
    And the order aggregate declares <kind> <type>
    And a <type> <kind> for the "order" stream with no expected sequence, sent through <rpc> by a caller waiting for the answer
    And another write to the "order" stream lands after each run's load and before the input is written
    When the coordinator processes the input
    Then business code is invoked 3 times, each time against a newer head
    And the input persists nothing
    And the caller is answered ABORTED with reason ANGZARR_REASON_RETRY_CAP_EXHAUSTED, attempts "3" and cap "3"
    And nothing is dead-lettered

    Examples:
      | kind    | type                   | rpc        |
      | command | AddItem                | Handle     |
      | command | AddItem                | HandleSync |
      | fact    | RecordShipmentDispatch | Record     |
      | fact    | RecordShipmentDispatch | RecordSync |

  @write_race
  @C-1012
  Scenario: A command an event handler sent that loses a race at every write until the cap is sent again
    # No caller waits for it (decision 14.120). The lost race is the
    # destination's and may pass, so the command is sent again after a
    # delay, never given up unless the sender's host set a time limit
    # (decision 14.195; docs/design/command-handling.md §3 and §4).
    Given the race re-run cap is 3
    And a policy "PaymentToOrder" translating from "payment" to "order" whose reaction to a PaymentReceived event is an AddItem command for this "order" stream
    And another write to the "order" stream lands after each run's load and before the command is written
    When the policy's coordinator sends the command through Handle
    Then business code is invoked 3 times, each time against a newer head
    And the command persists nothing and is not dead-lettered
    And once a write of it is no longer raced, the command sent again under the same command_id persists its event once

  @write_race
  @C-0720
  Scenario: A write to another stream does not make a command stale
    Given an AddItem command with expected sequence 3
    And another write lands on a different "order" root's stream after the command is loaded and before it is written
    When the coordinator processes the command
    Then the command succeeds
    And an ItemAdded event is persisted at sequence 3

  # ===========================================================================
  # STRICT (the default)
  # ===========================================================================

  @expected_sequence @strict
  @C-0160
  Scenario: A command whose expected sequence is the head is decided
    Given an AddItem command with expected sequence 3
    When the coordinator processes the command
    Then business code is invoked
    And business code receives the command with expected sequence 3, equal to the history's next_sequence
    And an ItemAdded event is persisted at sequence 3

  @expected_sequence @strict
  @C-1008
  Scenario Outline: A STRICT command whose expected sequence is not the head is answered ABORTED before business code
    # One key for behind and ahead (the conflict-modes review, f1): the
    # caller's remedy is the same, re-read and decide again.
    Given AddItem's (command) declaration names no conflict mode
    And an AddItem command with expected sequence <expected>
    When the coordinator processes the command
    Then the command fails ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "<expected>" and actual "3"
    And the answer is a status, not a refused answer
    And business code is not invoked
    And nothing is persisted

    Examples:
      | expected |
      | 1        |
      | 2        |
      | 4        |
      | 7        |

  @expected_sequence @strict
  @C-0728
  Scenario: A retry of an applied command answers DUPLICATE whatever its expected sequence
    # Deduplication (pipeline step 3) runs before the check (step 4).
    Given an AddItem command with command_id "0192f3a4-5b6c-7d8e-9f01-23456789ac28" was applied, its ItemAdded event persisted at sequence 3
    And a retry of that AddItem command, with the same command_id and expected sequence 9
    When the coordinator processes the command
    Then the caller is answered with delivery DUPLICATE and the ItemAdded event at sequence 3
    And business code is not invoked
    And no events are persisted

  @expected_sequence @strict
  @C-1009
  Scenario: An asynchronous command whose expected sequence is not the head is dead-lettered with the mismatch
    When an AddItem command with expected sequence 1 is sent asynchronously
    Then HandleAsync answers OK
    And business code is not invoked
    And no events are persisted
    And the command is dead-lettered as rejected_command, its reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH with expected "1" and actual "3", and an alert is raised
    And the command is not retried

  @write_race @strict
  @C-1010
  Scenario: A STRICT command at the head that loses a race at its write goes back to its caller, not re-run
    # Decision 14.120: a race lost on an explicit expected sequence is the
    # caller's; re-running on the new head is only for an unset one.
    Given an AddItem command with expected sequence 3
    And another write to the "order" stream lands at sequence 3 after the command is loaded and before it is written
    When the coordinator processes the command
    Then business code is invoked once
    And the command fails ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "3" and actual "4"
    And the command persists nothing

  # ===========================================================================
  # AGGREGATE_HANDLES
  # ===========================================================================

  @expected_sequence @aggregate_handles
  @C-1013
  Scenario: An AGGREGATE_HANDLES command behind the head is handed the window to resolve
    # The handler decides on the head's state (the conflict-modes review,
    # a1 and d1): nothing is folded to the expected sequence.
    Given AddItem's (command) declaration names conflict mode AGGREGATE_HANDLES
    And an AddItem command with expected sequence 1
    And business code resolves the window by adding the item
    When the coordinator processes the command
    Then business code is invoked once, with the state at the head at sequence 3
    And it is handed the window of the ItemAdded event at sequence 1 and the OrderNoteAdded event at sequence 2
    And an ItemAdded event is persisted at sequence 3

  @expected_sequence @aggregate_handles
  @C-1014
  Scenario: An AGGREGATE_HANDLES command at the head is handed an empty window
    # No mode change at the head (the conflict-modes review, d2).
    Given AddItem's (command) declaration names conflict mode AGGREGATE_HANDLES
    And an AddItem command with expected sequence 3
    When the coordinator processes the command
    Then business code is invoked once, with an empty window
    And an ItemAdded event is persisted at sequence 3

  @write_race @aggregate_handles
  @C-1015
  Scenario: An AGGREGATE_HANDLES command that loses a race at its write is handed the widened window
    Given AddItem's (command) declaration names conflict mode AGGREGATE_HANDLES
    And an AddItem command with expected sequence 2
    And another write to the "order" stream lands at sequence 3 after the command is loaded and before it is written
    When the coordinator processes the command
    Then business code is invoked twice
    And the second time it is handed the window of the events at sequences 2 and 3, with the state at the head at sequence 4
    And its events are persisted from sequence 4

  # ===========================================================================
  # COMMUTATIVE
  # ===========================================================================

  @expected_sequence @commutative
  @C-1016
  Scenario: A stale COMMUTATIVE command whose events commute with every event of the window is accepted at the head
    # Declared event-type pairs (the conflict-modes review): Handle is called
    # once, at the head, and each (window event, command event) pair of types
    # must be declared commuting.
    Given AddItem's (command) declaration names conflict mode COMMUTATIVE
    And the ItemAdded event's options declare it commutes with OrderNoteAdded
    And an AddItem command with expected sequence 2
    When the coordinator processes the command
    Then business code is invoked once, with the state at the head at sequence 3
    And an ItemAdded event is persisted at sequence 3
    And the acceptance is recorded in the coordinator's traces and logs, naming the mode, the expected sequence, the head and the pairs matched
    And nothing of the acceptance is recorded on the event

  @expected_sequence @commutative
  @C-1017
  Scenario: A stale COMMUTATIVE command with an event pair not declared commuting is answered ABORTED
    # An undeclared pair is a conflict; it goes back to the caller.
    Given ChangeShippingAddress's (command) declaration names conflict mode COMMUTATIVE
    And the ShippingAddressChanged event's options declare it commutes with OrderNoteAdded only
    And a ChangeShippingAddress command with expected sequence 1
    When the coordinator processes the command
    Then business code is invoked once, at the head
    And the command fails ABORTED with reason ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE, window_event_types "ItemAdded, OrderNoteAdded" and command_event_types "ShippingAddressChanged"
    And nothing is persisted

  @expected_sequence @commutative
  @C-1018
  Scenario: A COMMUTATIVE command at the head has nothing to check
    Given ChangeShippingAddress's (command) declaration names conflict mode COMMUTATIVE
    And a ChangeShippingAddress command with expected sequence 3
    When the coordinator processes the command
    Then a ShippingAddressChanged event is persisted at sequence 3

  @write_race @commutative
  @C-1019
  Scenario: A COMMUTATIVE command that loses a race at its write is run again at the new head and its pairs checked again
    Given AddItem's (command) declaration names conflict mode COMMUTATIVE
    And the ItemAdded event's options declare it commutes with OrderNoteAdded
    And an AddItem command with expected sequence 2
    And another write to the "order" stream lands an OrderCancelled event at sequence 3 after the command is loaded and before it is written
    When the coordinator processes the command
    Then business code is invoked twice, the second time at the head at sequence 4
    And the command fails ABORTED with reason ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE, window_event_types "OrderNoteAdded, OrderCancelled" and command_event_types "ItemAdded"

  # ===========================================================================
  # Every mode
  # ===========================================================================

  @expected_sequence
  @C-1020
  Scenario Outline: In every mode an expected sequence ahead of the head is the mismatch
    Given AddItem's (command) declaration names conflict mode <mode>
    And an AddItem command with expected sequence 5
    When the coordinator processes the command
    Then the command fails ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "5" and actual "3"
    And business code is not invoked

    Examples:
      | mode              |
      | STRICT            |
      | AGGREGATE_HANDLES |
      | COMMUTATIVE       |

  @expected_sequence
  @C-1021
  Scenario Outline: In every mode a window longer than the configured cap is the mismatch
    # The window cap is configuration, not wire (the conflict-modes review,
    # d1), default 1000.
    Given the coordinator's window cap is 2
    And AddItem's (command) declaration names conflict mode <mode>
    And an AddItem command with expected sequence 0
    When the coordinator processes the command
    Then the command fails ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "0" and actual "3"
    And business code is not invoked

    Examples:
      | mode              |
      | AGGREGATE_HANDLES |
      | COMMUTATIVE       |

  # ===========================================================================
  # Commands an event handler sent
  # ===========================================================================

  @reaction
  @C-0458
  Scenario: A command an event handler sent with no expected sequence is decided against the head
    Given a policy's AddItem command, with produced provenance and no expected sequence
    When the coordinator processes the command
    Then the command succeeds
    And an ItemAdded event is persisted at sequence 3

  @reaction
  @C-1022
  Scenario: A command an event handler sent with no expected sequence is guarded only by the destination's own decision
    Given AddItem's (command) declaration names the refusal OrderClosed in its refuses
    And a policy's AddItem command, with produced provenance and no expected sequence
    And business code refuses it with an OrderClosed refusal
    When the coordinator processes the command
    Then the answer is OK and refused, carrying the OrderClosed refusal
    And no events are persisted

  @reaction
  @C-0460
  Scenario: A redelivered command an event handler sent is applied once
    Given a policy's AddItem command
    When the coordinator processes the command
    And the coordinator processes the same command again
    Then exactly one ItemAdded event is persisted
    And the second delivery answers delivery DUPLICATE with the events of the first

  # ===========================================================================
  # Edge cases
  # ===========================================================================

  @reaction @expected_sequence
  @C-1497
  Scenario Outline: An event handler's expected sequence is judged as a client's is, one answer for every mismatch
    # Decision 14.196: one check, whoever states the number; the handler is
    # told of a mismatch by its refusal callback (policy_refusal.feature),
    # so it is answered one reason in every mode, a client two.
    Given AddItem's (command) declaration names conflict mode <mode>, and ItemAdded is declared to commute with no event
    And a reactor's AddItem command, sent because of an event of the same order, with produced provenance and expected sequence <expected>
    When the coordinator processes the command
    Then <outcome>

    Examples:
      | mode        | expected | outcome                                                                                                                                       |
      | STRICT      | 3        | an ItemAdded event is persisted at sequence 3                                                                                                 |
      | STRICT      | 1        | it is answered ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "1" and actual "3", and business code is not invoked   |
      | COMMUTATIVE | 1        | it is answered ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "1" and actual "3", and nothing is persisted           |

  @edge_case
  @C-0174
  Scenario Outline: A new stream accepts its first command at sequence 0
    Given a new "order" aggregate with no events
    And a CreateOrder command <handling>
    When the coordinator processes the command
    Then the command succeeds
    And an OrderCreated event is persisted at sequence 0

    Examples:
      | handling                  |
      | with expected sequence 0  |
      | with no expected sequence |

  @edge_case
  @C-0175
  Scenario: A snapshot moves the head forward
    Given an "order" aggregate with a snapshot at sequence 50 and events at sequences 51 and 52
    And an AddItem command with expected sequence 53
    When the coordinator processes the command
    Then the command succeeds
    And an ItemAdded event is persisted at sequence 53
