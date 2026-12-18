Feature: Deleting a dead letter - recorded first, completed by its component from the bus
  A dead letter is operational and terminal state, never an event in any
  stream, and its delete is recorded on it (decision 14.175):
  DeleteDeadLetter records DeadLetterDeleteRequested on the letter and
  answers that it is requested, and the bus delivers it to the letter's
  component's coordinator in the lane of the letter's stream. The
  coordinator re-reads the letter before each step, does what the
  component's kind needs and settles the delivery only once every step is
  done. Every step is idempotent, so a crash between two steps is
  completed when the delete is delivered again, and a letter whose delete
  is requested is never taken for a replay that applied. A start recovers
  its pending items (the outbox, requested deletes, PENDING replays) from
  their own records alone, never by a scan. A replay cancels a delete not
  yet under way; once a self-positioned receiver's Advance is marked, it
  is refused. See docs/design/dead-letters.md §9.

  @C-1320
  Scenario: A delete is recorded before anything is done, and answered as requested
    # Decision 14.175: the store is the record under every transport; the
    # bus only wakes the coordinator.
    Given a projector "OrderSummary" served by its own task parked order "0192a6b0-0000-7000-8000-000000000070" by a dead letter
    When the operator deletes the letter
    Then the answer is that the delete is requested
    And the letter is listed with its delete requested until the delete completes
    And the letter counts against "OrderSummary"'s readiness until the delete completes

  @C-1321
  Scenario Outline: Each kind's delete releases what its letter holds, and only then removes the letter
    # Decision 14.175: one mechanism for every component that has letters;
    # the kind decides the steps.
    Given <component> has a dead letter <holding>
    When the operator deletes the letter and its delete is delivered to <component>'s coordinator
    Then <released>
    And the letter is gone from the listing
    And no event of the letter's stream is handed to <component> twice

    Examples:
      | component                                 | holding                                   | released                                                                                           |
      | a projector that keeps its own position   | that parks its stream at the failed event | the projector holds the stream past the failed event, its view unchanged, and the stream flows on |
      | a projector whose position angzarr keeps  | that parks its stream at the failed event | the projector's position passes the failed event, and the stream flows on                         |
      | a policy                                  | that parks its stream at the failed event | the policy's position passes the failed event, and the stream flows on                            |
      | a process manager                         | that parks its stream at the failed event | the process manager's position passes the failed event, and the stream flows on                   |
      | a reactor                                 | that parks its stream at the failed event | the reactor's position passes the failed event, and the stream flows on                           |
      | an ingester                               | that parks its feed at the failing record | the ingester's feed passes the failing record, and the feed is read on                            |
      | an aggregate                              | for a command it could not decide         | the command's sender no longer reports it undelivered                                             |

  @C-1322
  Scenario: A crash after the projector is advanced and before the letter is removed is completed when the delete is delivered again
    # Decision 14.175: the delivery is settled only once every step is
    # done, so the redelivery finishes what the crash interrupted.
    Given a projector "OrderSummary" that keeps its own position holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 1
    And a letter of "OrderSummary" parks the stream at sequence 2
    And the operator deleted the letter
    And "OrderSummary" was advanced past sequence 2, and its coordinator crashed before the letter was removed
    When the delete is delivered to "OrderSummary"'s coordinator again
    Then "OrderSummary" holds the stream at sequence 2, its view unchanged
    And the letter is gone and the stream is released
    And sequence 2 is never handed to "OrderSummary"

  @C-1323
  Scenario: A letter whose delete is requested is deleted at the next ask, never recorded applied
    # Decision 14.175: the event was moved past, not applied; recording a
    # replay APPLIED would report what never happened.
    Given a projector "OrderSummary" that keeps its own position was advanced past the event of a letter whose delete is requested
    And the letter still parks its stream
    When the coordinator next asks "OrderSummary" for that stream's position
    Then the letter is deleted and the stream released
    And no replay of the letter is recorded

  @C-1324
  Scenario: A delete recorded before a crash and never delivered is recovered at the next start from its record
    # Decision 14.175: a publish that follows its write may be lost; the
    # start reads the pending records, and only those.
    Given the operator deleted a letter of a policy "OrderToInventory" that parks its stream
    And the runtime stopped before the delete was delivered
    When the runtime starts
    Then the delete is delivered to "OrderToInventory"'s coordinator before any event is handed to it
    And the letter is gone and the stream flows on
    And no letter without a pending delete or replay is read at the start

  @C-1325
  Scenario: A delete whose step cannot run yet is retried, never dead-lettered
    # Decision 14.175: a delete always completes; a letter of a delete
    # would itself need deleting.
    Given a projector "OrderSummary" that keeps its own position cannot open its own store
    And the operator deleted a letter of "OrderSummary" that parks its stream
    When the delete is delivered to "OrderSummary"'s coordinator
    Then the delete stays requested and is delivered again after the retry policy's delay
    And no dead letter is written for it
    And once "OrderSummary" answers, the delete completes

  @C-1326
  Scenario: A replay cancels a delete that is not yet under way
    # Decision 14.175, the owner: "replay should cancel delete action if
    # we can". Before any irreversible step, it can.
    Given the operator deleted a dead letter of a policy "OrderToInventory", and the delete has not completed
    When the operator replays the letter
    Then the letter's delete is no longer requested and the replay is recorded pending
    And the coordinator driving the delete stops without removing the letter
    And the replay is delivered to "OrderToInventory" as any replay is

  @C-1327
  Scenario: A replay after a self-positioned projector's advance is marked is refused, and the delete completes
    # Decision 14.175: the advance cannot be undone, so the delete can no
    # longer be cancelled, and a replay would hand an event the projector
    # has passed.
    Given the operator deleted a letter of a projector "OrderSummary" that keeps its own position
    And its coordinator has marked the advance of "OrderSummary" past the letter's event
    When the operator replays the letter
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_DEAD_LETTER_DELETE_NOT_CANCELLABLE naming the letter
    And nothing is delivered, and no replay is recorded
    And the delete completes

  @C-1328
  Scenario: In sync inline the delete is completed before the call answers
    # Decisions 14.171 and 14.175: a driven hub runs on the call that
    # committed, so the call that recorded the delete completes it.
    Given a policy "OrderToInventory" run inline has a dead letter
    When the operator deletes the letter
    Then the answer is that the letter is removed
    And the letter is gone from the listing when the call answers

  @C-1329
  Scenario: A replay still pending at a crash is recovered at the next start from its record, and lands once
    # Decision 14.175, the owner: pending items are recovered at a reboot,
    # and only pending items.
    Given a replay of a letter of a policy "OrderToInventory" was recorded pending
    And the runtime stopped before the replay was delivered
    When the runtime starts
    Then the replay is delivered to "OrderToInventory" before any event is handed to it
    And its outcome is recorded once
    And no letter without a pending delete or replay is read at the start
