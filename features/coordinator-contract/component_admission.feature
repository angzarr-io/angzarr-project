Feature: Component admission - a busy component sheds a call, a stopping one takes no new call, and a passed deadline is keyed
  A component's coordinator holds a bounded number of calls waiting to
  start, its inbox. A call that finds no room is answered at once, never
  queued and never blocked: UNAVAILABLE ANGZARR_REASON_COMPONENT_BUSY (arg
  component, the component's registered name). A component that has
  stopped, or whose stop has been requested, serves the calls it had
  already accepted and answers every later call UNAVAILABLE
  ANGZARR_REASON_COMPONENT_STOPPED (arg component). Neither runs anything
  or writes anything. Both are retryable bugs (decision 14.37): a command
  or fact an event handler sent is sent again with backoff and jitter
  until it is taken (decision 14.195), and a client's asynchronous command
  under the retry cap, at the cap dead-lettered under their own key, never
  ANGZARR_REASON_RETRY_CAP_EXHAUSTED (decision 14.51). Event delivery from the bus is never shed: a full subscription
  does not pull.

  A caller whose own deadline passes before its answer is answered
  DEADLINE_EXCEEDED ANGZARR_REASON_DEADLINE_PASSED (arg deadline), the
  same keyed answer whichever runtime serves it. A call cut short, its
  deadline passed or dropped by its caller, cancels its handler only
  before its store write begins; once the write has begun, the step
  completes and its answer is discarded (the owner's ruling Q11,
  2026-12-12). The embedded runtime and a distributed coordinator answer
  alike (decision 14.156).

  Background:
    Given an "order" aggregate "order-1" at next_sequence 3

  # ===========================================================================
  # A call the component cannot take
  # ===========================================================================

  @C-1119
  Scenario Outline: A call its component cannot take is answered at once with the component's key, and nothing runs
    # The owner's rulings of 2026-12-10 (shed, not block) and 2026-12-12:
    # the caller learns at once, and decides when to resend.
    Given <condition>
    When a caller sends an AddItem command for "order" "order-1" through Handle and waits for the answer
    Then the caller is answered at once, UNAVAILABLE with reason <reason> and arg component "order"
    And business code is not invoked for the AddItem command
    And no events are persisted

    Examples:
      | condition                                                                    | reason                           |
      | the "order" component's inbox holds as many calls waiting as it has room for | ANGZARR_REASON_COMPONENT_BUSY    |
      | the "order" component has stopped                                            | ANGZARR_REASON_COMPONENT_STOPPED |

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

  @C-1121
  Scenario Outline: A command a policy sent that its destination keeps turning away is sent again until it is taken
    # Decision 14.195: a busy or stopped destination may pass, so the
    # command is never given up unless the policy's host set a time limit.
    Given a policy "PaymentToOrder" translating from "payment" to "order" whose reaction to a PaymentReceived event is an AddItem command for "order" "order-1"
    And <condition>, answering <reason>
    When the policy's coordinator sends the command through Handle
    Then the command is sent again and again, backing off between attempts, and is not dead-lettered
    And an alert is raised once, and "PaymentToOrder" reports degraded, holding the payment's stream with code <reason>
    And once the "order" component takes the command, its event is persisted once and "PaymentToOrder" reports no condition

    Examples:
      | condition                                | reason                           |
      | the "order" component's inbox stays full | ANGZARR_REASON_COMPONENT_BUSY    |
      | the "order" component stays stopped      | ANGZARR_REASON_COMPONENT_STOPPED |

  @C-1122
  Scenario: An event handler whose inbox is full takes no event from the bus until it has room, and none is shed
    # The owner's ruling of 2026-12-10: shedding is for calls. A full
    # subscription does not pull, so its events wait on the bus, and none
    # is lost, answered busy or dead-lettered.
    Given a projector "OrderSummary" subscribed to "order" whose inbox is full
    And OrderCreated and ItemAdded events are recorded for order "order-2"
    When the projector's inbox has room again
    Then the projector is handed the OrderCreated event and then the ItemAdded event, each once
    And no delivery is answered ANGZARR_REASON_COMPONENT_BUSY
    And nothing is dead-lettered

  # ===========================================================================
  # A caller's deadline
  # ===========================================================================

  @C-1123
  Scenario: A caller whose deadline passes before its answer is answered with the deadline key
    # The owner's ruling, 2026-12-12: one keyed answer for a passed
    # deadline in every runtime, never a bare DEADLINE_EXCEEDED (decision
    # 14.51).
    Given the "order" component takes longer to decide an AddItem command than its caller's deadline allows
    When a caller sends the AddItem command for "order" "order-1" through Handle with that deadline
    Then the caller is answered DEADLINE_EXCEEDED with reason ANGZARR_REASON_DEADLINE_PASSED and arg deadline, the instant its deadline fell
    And the answer carries no text

  @C-1124
  Scenario Outline: A call cut short before its write begins writes nothing
    # The owner's ruling Q11, 2026-12-12: until its write begins, a call
    # nobody waits for any more is abandoned.
    Given a caller's AddItem command for "order" "order-1", with its own command_id, whose business code has not yet answered
    When <cut>
    Then the AddItem command persists nothing
    And a resend of it with the same command_id is decided afresh, its ItemAdded event persisted at sequence 3 with delivery APPLIED

    Examples:
      | cut                          |
      | the caller's deadline passes |
      | the caller drops the call    |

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
