Feature: Follow - a remote projector's push, its credit, and its opening
  RemoteProjectorService.Follow pushes the committed books of a follower's
  domains, and the notice books of presence, down one bidirectional call
  (docs/design/follow-credit.md, decision 14.116). The follower sends its
  opening first and once, then heartbeats if it holds presence. The writer
  holds at most the follower's credit in books unsent and never waits: a
  follower that keeps reading is never dropped, however many books it
  receives on one call; one that stops reading is dropped as too slow, and
  catches up from its own marks with no loss and no duplicate.

  Background:
    Given the domain "order"
    And a follower "projector-1" of the domain "order" with a credit of a few books

  # ---------------------------------------------------------------
  # Credit
  # ---------------------------------------------------------------

  @follow @credit
  @C-0935
  Scenario: A follower that keeps up receives more than its credit's worth of books on one call and is never dropped
    Given "projector-1" follows the domain "order" and reads every book as it arrives
    When far more books than its credit are committed in the domain "order"
    Then "projector-1" receives every one of them on that one call
    And its call is never ended by the writer

  @follow @credit
  @C-0936
  Scenario: A follower that stops reading is dropped as too slow, with its credit and name
    Given "projector-1" follows the domain "order" and stops reading
    When more books than its credit are committed in the domain "order"
    Then the call of "projector-1" ends RESOURCE_EXHAUSTED DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW
    And the answer names the credit of "projector-1" and its name

  @follow @credit
  @C-0937
  Scenario: A dropped follower catches up with no loss and no duplicate
    Given "projector-1" was dropped as too slow after it had handled some books of order "order-1"
    And more books of order "order-1" were committed while it was away
    When "projector-1" catches up from its own marks and follows the domain "order" again
    Then every book of order "order-1" has been handled by "projector-1" exactly once

  @follow @credit
  @C-0938
  Scenario: The writer never waits for a follower
    Given "projector-1" follows the domain "order" and stops reading
    When more books than its credit are committed in the domain "order"
    Then the committing of those books is not delayed by "projector-1"
    And the books are committed in order

  @follow @credit
  @C-0939
  Scenario: A follower never holds more than its credit in pushed books it has not handled
    Given "projector-1" follows the domain "order" and has handled none of the books it was pushed
    And "projector-1" holds as many unhandled pushed books as its credit
    When more books are committed in the domain "order"
    Then "projector-1" reads no further book from the call until it has handled one

  @follow @credit
  @C-0940
  Scenario: A credit of zero means the writer's default
    When a follower opens a call with a credit of zero
    Then the writer bounds that follower's unsent books by its default credit

  @follow @credit
  @C-0941
  Scenario: A credit above the writer's maximum is capped
    When a follower opens a call with a credit above the writer's maximum
    Then the writer bounds that follower's unsent books by its maximum

  @follow @credit
  @C-0942
  Scenario: A notice book takes one place of the follower's credit
    Given "projector-1" follows the domain "order" and stops reading
    When one more notice book than its credit is sent to "projector-1"
    Then "projector-1" is dropped as too slow

  @follow @credit
  @C-0943
  Scenario: A follower dropped as too slow loses the notices queued for it, and is told the present on rejoining
    Given holder "runner-1" holds order "order-1" present
    And "projector-1" was dropped as too slow while changes of that presence were queued for it
    When "projector-1" follows the domain "order" again
    Then it is sent a roster of the present state first
    And it is not sent the notices it lost

  # ---------------------------------------------------------------
  # What a follower is sent
  # ---------------------------------------------------------------

  @follow @books
  @C-0944
  Scenario: A committed book is one stream's pages in sequence order, and never a snapshot
    Given order "order-1" has a snapshot and events at sequences 0 to 4
    When "projector-1" follows the domain "order" and order "order-1" commits events at sequences 5 and 6
    Then it is sent the pages at sequences 5 and 6 in sequence order
    And no book it is sent carries a snapshot

  @follow @books
  @C-0945
  Scenario: A follower is sent only the books of streams it may read
    Given the identity of "projector-1" may read order "order-1" but not order "order-2"
    When "projector-1" follows the domain "order" and both streams commit events
    Then it is sent the books of order "order-1"
    And it is sent no book of order "order-2"

  # ---------------------------------------------------------------
  # The opening, and heartbeats
  # ---------------------------------------------------------------

  @follow @opening @refusal
  @C-0946
  Scenario: A call whose first message is not its opening is refused
    When a call is started whose first message is a heartbeat
    Then the call is refused INVALID_ARGUMENT
    And no book is sent on it

  @follow @opening @refusal
  @C-0947
  Scenario: A call that opens twice is refused
    Given a call was opened by "projector-1"
    When "projector-1" sends an opening again on the same call
    Then the call is ended INVALID_ARGUMENT

  @follow @opening @refusal
  @C-0948
  Scenario: A call that follows no domain is refused
    When a follower opens a call naming no domain
    Then the call is refused INVALID_ARGUMENT

  @follow @opening @refusal
  @C-0949
  Scenario: A call whose bearer is bad is refused UNAUTHENTICATED
    When a follower opens a call with a bearer the gate does not recognise
    Then the call is refused UNAUTHENTICATED

  @follow @opening @refusal
  @C-0950
  Scenario: A call whose identity may not follow is refused PERMISSION_DENIED
    When a follower whose identity has no right to follow opens a call
    Then the call is refused PERMISSION_DENIED

  @follow @heartbeat
  @C-0951
  Scenario: A follower that holds no presence may send no heartbeats and keeps receiving books
    Given "projector-1" follows the domain "order" holding nothing present and sends no heartbeat
    And far more time than the heartbeat interval and the timeout has passed
    When order "order-1" commits events
    Then "projector-1" is sent those events on the same call

  @follow @heartbeat
  @C-0952
  Scenario: A follower that closes its sending side keeps receiving books but loses its presence
    Given "projector-1" follows the domain "order" holding order "order-1" present
    When "projector-1" closes its sending side
    Then its presence of order "order-1" ends because its call ended
    And books keep flowing to "projector-1" until it or the writer ends the call
