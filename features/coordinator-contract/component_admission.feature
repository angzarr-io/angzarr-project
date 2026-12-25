Feature: Stopping - an application serves the calls it accepted, and takes no new one
  What a client is told of a component that is busy or stopped, or of a
  deadline that passes: AGG-FAIL-001 and AGG-REPEAT-001. What becomes of the
  events that a handler has not finished: BUS-RUN-002.

  Background:
    Given an "order" aggregate "order-1" at next_sequence 3

  @PLATFORM-STOP-001
  Rule: When its platform stops it, an application says that it is not ready, then takes no new call from outside, answers those it has or cuts them off when the platform's time ends, and ends the processes it launched

    Callers go elsewhere before they are refused, and a stop ends on time.
    What components send each other is no call from outside, and still goes
    through.

  @parked
  @C-1199
  Scenario: A runtime shutting down stops being ready before it refuses a call
    Given a started runtime with a command in flight
    When the runtime is asked to stop
    Then its readiness and its overall status are not serving at once
    And its liveness is serving while the command in flight finishes
    And the command in flight is answered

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

  @C-2272
  Scenario: A stop ends the subscriptions, and stops the scheduler's clock
    Given a client that is subscribed to aggregate "order"
    And the application contains the scheduler, and the alarm "pay" of order "order-1" is due in five seconds
    When the platform stops the application within ten seconds
    Then the client's subscription ends, and the client is told that the application is stopping
    And the alarm does not fire during the stop
    When the application is started again
    Then the alarm fires once

  @C-2112
  Scenario: A call that outlasts the time for a stop is cut off, and can be sent again
    Given a client's AddItem command for "order" "order-1", which business logic is still deciding
    When the platform stops the application within ten seconds, and business logic has not answered when they are over
    Then the application stops when the ten seconds are over, and not before
    And the client's call fails, and tells it that sending the same again may help
    When the application is started again, and the client sends the same command again, with the same id
    Then it is accepted, and order "order-1" holds its ItemAdded event once

  @C-2113
  Scenario: While an application stops, its components still reach each other
    Given a policy "OrderToInventory" is answering the OrderPlaced event of order "order-1" when the platform stops the application within ten seconds
    When it answers with a ReserveStock command for "inventory" "inv-7", and a client sends "inventory" "inv-7" another
    Then "inventory" "inv-7" records the policy's reservation, and the position of "OrderToInventory" passes the OrderPlaced event
    And the client is answered UNAVAILABLE with reason ANGZARR_REASON_COMPONENT_STOPPED, and its command records nothing

  @parked
  @C-2114
  Scenario Outline: A stop ends the processes that the application launched, and no others
    Given an application that launched a child process for "inventory", and reaches "payment" in a process that the platform started
    And <state>
    When the platform stops the application within ten seconds
    Then the child process of "inventory" has ended when the stop is over, and none is launched in its place
    And the process of "payment" still runs

    Examples:
      | state                                               |
      | the child process has nothing to do                 |
      | the child process hangs, and does not end when told |
