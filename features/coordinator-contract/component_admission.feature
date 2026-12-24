Feature: Component admission - a stopping component serves the calls it accepted, and takes no new one
  What a client is told of a component that is busy or stopped, or of a
  deadline that passes: AGG-FAIL-001 and AGG-REPEAT-001.

  Background:
    Given an "order" aggregate "order-1" at next_sequence 3

  @C-1120
  Scenario: A component asked to stop serves the calls it had accepted and takes no later one
    # The owner's ruling Q16, 2026-12-12: a stop loses no call the
    # component accepted; it closes the door to new ones.
    Given the "order" component's inbox holds a first AddItem command for "order" "order-1", accepted from a caller who waits
    And the "order" component has been asked to stop
    When a second caller sends another AddItem command for "order" "order-1" through Handle and waits for the answer
    Then the first caller is answered accepted, its ItemAdded event persisted at sequence 3
    And the second caller is answered UNAVAILABLE with reason ANGZARR_REASON_COMPONENT_STOPPED and arg component "order"
    And business code is invoked for the first AddItem command only
    And the "order" component stops once its inbox is empty

  # ===========================================================================
  # A caller's deadline
  # ===========================================================================

  @C-1125
  Scenario Outline: A call cut short once its write has begun completes its step, and a resend finds it
    # The owner's ruling Q11, 2026-12-12: a begun write is never abandoned
    # half-way; its answer is discarded, and the resend under the same id
    # recovers it (decision 14.37: DEADLINE_EXCEEDED means resend only if
    # the call is idempotent, as an input is by its id).
    Given a caller's AddItem command for "order" "order-1", with its own command_id, whose write has begun
    When <cut>
    Then the AddItem command's ItemAdded event is persisted at sequence 3
    And the caller is not answered the decision
    And a resend of it with the same command_id is answered accepted, holding the same ItemAdded event with delivery DUPLICATE

    Examples:
      | cut                          |
      | the caller's deadline passes |
      | the caller drops the call    |
