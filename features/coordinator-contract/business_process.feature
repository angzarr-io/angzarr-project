Feature: Business logic in another process - given each thing in a call of its own
  Business logic may run in a child process or across a network. Its
  coordinator calls it once for each thing it is to handle: a command, a fact,
  an event, a refusal, a verdict, or the old events that one load met. A call
  can break off, and then nothing says what the logic did. See
  docs/design/handler-contract.md §9.

  That the same logic gives the same record wherever it runs: C-2103. What a
  failure is, there as here: C-2123. How long a call may take: C-2306 and
  C-2307.

  @PLATFORM-CALL-002
  Rule: Business logic in another process has handled what it was given only if it answers and ends its call properly; a call that breaks off counts as a crash, and what it had been given of a history is discarded whole

    Whether the process ended, the connection broke or the machine vanished,
    nobody can say how far the logic came. So the thing is given again: an
    event once the logic is back, a command when its sender sends it again.
    What was done twice is known by its id, and a reactor is asked first.
    What a crash is, and what follows it: PLATFORM-FAIL-001, BUS-STUCK-002
    and BUS-STUCK-006. Logic that could not be reached, so that nothing was
    sent, is away, and no try is counted: C-1540.

  @parked
  @C-2360
  Scenario Outline: A history of any length reaches the logic whole
    Given <component>, running <logic runs>
    And the events of order "order-1" are together larger than any single message may be
    When <needed>
    Then <component> is given every one of these events, each once, in sequence order
    And the command is accepted

    Examples:
      | component                                                 | logic runs         | needed                                                                         |
      | the aggregate "order"                                     | in a child process | order "order-1" is sent an AddItem command                                     |
      | the aggregate "order"                                     | across a network   | order "order-1" is sent an AddItem command                                     |
      | the upcaster of "order", all of these being of old forms, | in a child process | order "order-1" is sent an AddItem command, which needs them in their new form |
      | the upcaster of "order", all of these being of old forms, | across a network   | order "order-1" is sent an AddItem command, which needs them in their new form |

  @parked
  @C-2361
  Scenario Outline: A command or fact whose call breaks off is not decided, and can be sent again
    Given the business logic of "order", running <logic runs>
    And order "order-1" holds events at sequences 0 to 4
    When a client sends order "order-1" <message>, and the call to the logic breaks off <when>
    Then the client is answered UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE, which tells it that sending the same again may help
    And order "order-1" holds nothing new
    And if the logic had not been given the message itself, it decided nothing
    When the logic can be reached, and the client sends the same again
    Then it is accepted, and recorded once

    Examples:
      | logic runs         | message                       | when                                                        |
      | in a child process | an AddItem command            | after it was given the events at sequences 0 to 2           |
      | in a child process | an AddItem command            | after it was given everything, before it answered           |
      | in a child process | an AddItem command            | after its answer had begun to arrive, before the call ended |
      | in a child process | a RecordShipmentDispatch fact | after it was given the events at sequences 0 to 2           |
      | across a network   | an AddItem command            | after it was given the events at sequences 0 to 2           |
      | across a network   | a RecordShipmentDispatch fact | after it was given everything, before it answered           |

  @parked
  @C-2362
  Scenario Outline: An event whose call breaks off is given again, and that was one try
    Given <handler> of aggregate "order", its business logic running <logic runs>, set to three tries
    When order "order-1" records OrderPlaced, and the call that gives it to <handler> breaks off before it is answered
    Then that counts as one failed try, and the position of <handler> does not pass the event
    And however long the logic then stays away, no further try is counted and no dead letter is written
    When the logic can be reached
    Then <again>, with no later event of the order needed
    And the position of <handler> is past the event

    Examples:
      | handler                       | logic runs         | again                                                                   |
      | the projector "OrderSummary"  | in a child process | it is given the event again                                             |
      | the policy "OrderToInventory" | in a child process | it is given the event again                                             |
      | the reactor "ShipmentBooker"  | in a child process | it is asked for its verdict on the event, and acts only if that says so |
      | the projector "OrderSummary"  | across a network   | it is given the event again                                             |
      | the policy "OrderToInventory" | across a network   | it is given the event again                                             |
      | the reactor "ShipmentBooker"  | across a network   | it is asked for its verdict on the event, and acts only if that says so |

  @parked
  @C-2378
  Scenario Outline: An event that ends its logic's process each time goes on the DLQ after the few tries
    Given <handler> of aggregate "order", its business logic running <logic runs>, set to three tries, and started again whenever it ends
    And its process ends each time it is given the OrderPlaced event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then <handler> is given the event of order "order-1" three times, each once its logic is back, and then no more
    And one dead letter holds that event with the reason, counting three failures, and an alert is raised
    And <handler> handles the OrderPlaced event of order "order-2"

    Examples:
      | handler                       | logic runs         |
      | the projector "OrderSummary"  | in a child process |
      | the policy "OrderToInventory" | in a child process |
      | the reactor "ShipmentBooker"  | in a child process |
      | the projector "OrderSummary"  | across a network   |

  @parked
  @C-2363
  Scenario Outline: Old events whose translation breaks off are all translated again
    Given the "order" upcaster, running <upcaster runs>, and order "order-1" that holds events of old forms at sequences 0 to 4
    When a client sends order "order-1" an AddItem command, and the upcaster's call breaks off after it translated the first three
    Then business logic is given nothing, and the client is answered UNAVAILABLE with reason ANGZARR_REASON_UPCASTER_UNAVAILABLE
    When the upcaster can be reached, and the client sends the command again
    Then business logic is given all five in their new form, and the command is accepted

    Examples:
      | upcaster runs      |
      | in a child process |
      | across a network   |

  @parked
  @C-2382
  Scenario Outline: An old event that ends its upcaster's process each time goes on the DLQ after the few tries
    # Proposed.
    Given the projector "OrderSummary" of aggregate "order", set to three tries, whose upcaster, running <upcaster runs>, is started again whenever it ends
    And the upcaster's process ends each time it is given the old form of the OrderPlaced event of order "order-1"
    When order "order-1" has that event to be handled
    Then the upcaster is given it three times, each once it is back, and then no more
    And one dead letter holds the event with reason ANGZARR_REASON_UPCASTER_UNAVAILABLE, counting three failures, and an alert is raised

    Examples:
      | upcaster runs      |
      | in a child process |
      | across a network   |

  @parked
  @C-2364
  Scenario Outline: A machine that vanished without a word is noticed after about a minute, or after what the platform sets
    Given <component>, its business logic running <logic runs>, which the platform allows an hour for each call
    And the platform <sets> how soon a machine that vanished is noticed
    When the machine of the logic loses its power while the logic works on <thing>
    Then after about <time> the call counts as broken off
    And a call that the logic only takes long over, its machine being there, does not

    Examples:
      | component                    | logic runs       | sets                | thing                | time        |
      | the aggregate "order"        | across a network | says nothing of     | an AddItem command   | one minute  |
      | the projector "OrderSummary" | across a network | says nothing of     | an OrderPlaced event | one minute  |
      | the projector "OrderSummary" | across a network | sets at ten seconds | an OrderPlaced event | ten seconds |
