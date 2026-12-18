# Proposed scenarios: decision 14.174 (draft)

Proposed for owner review, not yet in `features/`: the delete of a dead
letter recorded on the letter and completed by its component's
coordinator from the bus ([dead-letters.md](../dead-letters.md) §9). The
ids continue from C-1301; none of the existing scenarios is renumbered.
Once ruled, C-1302 to C-1309 go to a new
`features/coordinator-contract/dead_letter_delete.feature`, and C-0804
(`dlq_admin.feature`) is rewritten as below, its feature description's
"which of removed or no_entry happened" reading "which of requested,
removed or no_entry is so".

The other scenarios that delete a letter (C-1287, and the "the letter is
deleted" rows of `handler_failure.feature`, `handler_suspension.feature`,
`event_receiver.feature`, `readiness.feature` and
`readiness_admin.feature`) state the outcome once the delete is done and
read unchanged.

## C-0804, rewritten

```gherkin
  @C-0804
  Scenario: DeleteDeadLetter is idempotent, the outcome's arm saying what is so
    # Decision 14.174: the call records the delete and the bus completes
    # it, so the answer says what holds when the call answers.
    When the operator deletes dead letter 7
    Then the answer's outcome is requested, naming dead letter 7
    When the operator deletes dead letter 7 again before the delete completes
    Then the answer's outcome is the same request, and nothing new is recorded
    When the delete of dead letter 7 has completed and the operator deletes it again
    Then the answer's outcome is no_entry
    And no call fails, and none is ever answered ANGZARR_REASON_DEAD_LETTER_NOT_FOUND
```

## dead_letter_delete.feature (new)

```gherkin
Feature: Deleting a dead letter - recorded first, completed by its component from the bus
  A delete is the operator's act (decision 14.174): DeleteDeadLetter
  records DeadLetterDeleteRequested on the letter, and the bus delivers it
  to the letter's component's coordinator, which does what the
  component's kind needs and settles the delivery only once every step is
  done. Every step is idempotent, so a crash between two steps is
  completed when the delete is delivered again, and a letter whose delete
  is requested is never taken for a replay that applied. See
  docs/design/dead-letters.md §9.

  @C-1302
  Scenario: A delete is recorded before anything is done, and answered as requested
    # Decision 14.174: the store is the record under every transport; the
    # bus only wakes the coordinator.
    Given a projector "OrderSummary" parked order "0192a6b0-0000-7000-8000-000000000070" by a dead letter
    And "OrderSummary" is served by its own task
    When the operator deletes the letter
    Then the answer is that the delete is requested
    And the letter is listed with its delete requested until the delete completes
    And the letter counts against "OrderSummary"'s readiness until the delete completes

  @C-1303
  Scenario Outline: Each kind's delete releases what its letter holds, and only then removes the letter
    # Decision 14.174: one mechanism for every component that has letters;
    # the kind decides the steps.
    Given <component> has a dead letter <holding>
    When the operator deletes the letter and its delete is delivered to <component>'s coordinator
    Then <released>
    And the letter is gone from the listing
    And no event of the letter's stream is handed to <component> twice

    Examples:
      | component                                     | holding                                    | released                                                                       |
      | a projector that keeps its own position       | that parks its stream at the failed event  | the projector holds the stream past the failed event, its view unchanged, and the stream flows on |
      | a projector whose position angzarr keeps      | that parks its stream at the failed event  | the projector's position passes the failed event, and the stream flows on      |
      | a policy                                      | that parks its stream at the failed event  | the policy's position passes the failed event, and the stream flows on         |
      | a process manager                             | that parks its stream at the failed event  | the process manager's position passes the failed event, and the stream flows on |
      | a reactor                                     | that parks its stream at the failed event  | the reactor's position passes the failed event, and the stream flows on        |
      | an ingester                                   | that parks its feed at the failing record  | the ingester's feed passes the failing record, and the feed is read on         |
      | an aggregate                                  | for a command it could not decide          | the command's sender no longer reports it undelivered                          |

  @C-1304
  Scenario: A crash after the projector is advanced and before the letter is removed is completed when the delete is delivered again
    # Decision 14.174: the delivery is settled only once every step is
    # done, so the redelivery finishes what the crash interrupted.
    Given a projector "OrderSummary" that keeps its own position holds order "0192a6b0-0000-7000-8000-000000000070" at sequence 1
    And a letter of "OrderSummary" parks the stream at sequence 2
    And the operator deleted the letter
    And "OrderSummary" was advanced past sequence 2, and its coordinator crashed before the letter was removed
    When the delete is delivered to "OrderSummary"'s coordinator again
    Then "OrderSummary" holds the stream at sequence 2, its view unchanged
    And the letter is gone and the stream is released
    And sequence 2 is never handed to "OrderSummary"

  @C-1305
  Scenario: A letter whose delete is requested is deleted at the next ask, never recorded applied
    # Decision 14.174: the event was moved past, not applied; recording a
    # replay APPLIED would report what never happened.
    Given a projector "OrderSummary" that keeps its own position was advanced past the event of a letter whose delete is requested
    And the letter still parks its stream
    When the coordinator next asks "OrderSummary" for that stream's position
    Then the letter is deleted and the stream released
    And no replay of the letter is recorded

  @C-1306
  Scenario: A delete recorded before a crash and never delivered is completed at the next start
    # Decision 14.174: a publish that follows its write may be lost; the
    # store holds the request, and a start reads what is pending.
    Given the operator deleted a letter of a policy "OrderToInventory" that parks its stream
    And the runtime stopped before the delete was delivered
    When the runtime starts
    Then the delete is delivered to "OrderToInventory"'s coordinator before any event is handed to it
    And the letter is gone and the stream flows on

  @C-1307
  Scenario: A delete whose step cannot run yet is retried, never dead-lettered
    # Decision 14.174: a delete always completes; a letter of a delete
    # would itself need deleting.
    Given a projector "OrderSummary" that keeps its own position cannot open its own store
    And the operator deleted a letter of "OrderSummary" that parks its stream
    When the delete is delivered to "OrderSummary"'s coordinator
    Then the delete stays requested and is delivered again after the retry policy's delay
    And no dead letter is written for it
    And once "OrderSummary" answers, the delete completes

  @C-1308
  Scenario: A replay of a letter whose delete is requested is refused
    # Decision 14.174: the operator's delete stands, and a replay could hand
    # an event the delete has already moved a receiver past.
    Given the operator deleted a dead letter of a projector, and the delete has not completed
    When the operator replays the letter
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_DEAD_LETTER_DELETE_REQUESTED naming the letter
    And nothing is delivered, and no replay is recorded

  @C-1309
  Scenario: In sync inline the delete is completed before the call answers
    # Decisions 14.171 and 14.174: a driven hub runs on the call that
    # committed, so the call that recorded the delete completes it.
    Given a policy "OrderToInventory" run inline has a dead letter
    When the operator deletes the letter
    Then the answer is that the letter is removed
    And the letter is gone from the listing when the call answers
```
