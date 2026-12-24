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
