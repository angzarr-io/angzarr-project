Feature: What a client library tells its caller when a call gets no answer
  What a command or fact is answered: the @AGG rules of the
  coordinator-contract tier.

  Background:
    Given a client connected to the test backend

  @parked
  @C-0205
  Scenario: The client surfaces a connection failure
    Given the aggregate service is unavailable
    When I attempt to send a command
    Then the call fails because the service cannot be reached

  @parked
  @C-0206
  Scenario: The client surfaces a timeout when the service is slow
    # Decision 14.156: a client keys its own timeout as a server keys a
    # deadline it cuts, so the caller reads one answer whichever clock
    # ended the call, never a bare DEADLINE_EXCEEDED (decision 14.51).
    Given the aggregate service does not respond in time
    When I send a command with a short timeout
    Then the call fails because the deadline was exceeded
    And the failure is DEADLINE_EXCEEDED with reason ANGZARR_REASON_DEADLINE_PASSED and arg deadline
