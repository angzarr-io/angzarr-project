Feature: Business logic in another process - given each thing in a call of its own
  Business logic may run in a child process or across a network. Its
  coordinator calls it once for each thing it is to handle: a command, a fact,
  a refusal, a verdict, the old events that one load met, or, for a policy or a
  projector, one event with those that it missed before it. A call
  can break off, and then nothing says what the logic did. See
  docs/design/handler-contract.md §9.

  That the same logic gives the same record wherever it runs: C-2103. What a
  failure is, there as here: C-2123. How long a call may take: C-2306 and
  C-2307.

  @PLATFORM-CALL-002
  Rule: Business logic in another process has handled what it was given only if it answers; a call that breaks off before that counts as a crash, and what it had been given of a history is discarded whole

    Whether the process ended, the connection broke or the machine vanished,
    nobody can say how far the logic came. So the thing is given again: an
    event once the logic is back, a command when its sender sends it again.
    What was done twice is known by its id, and a reactor is asked first.
    What a crash is, and what follows it: PLATFORM-FAIL-001, BUS-STUCK-002
    and BUS-STUCK-006. Logic that could not be reached, so that nothing was
    sent, is away, and no try is counted: C-1540. Several events open at once:
    BUS-STUCK-007. An answer that came whole counts, however the call then
    ends; in a call of several events, each one's own.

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
      | in a child process | an AddItem command            | after its answer had begun to arrive, before it was whole   |
      | in a child process | a RecordShipmentDispatch fact | after it was given the events at sequences 0 to 2           |
      | across a network   | an AddItem command            | after it was given the events at sequences 0 to 2           |
      | across a network   | a RecordShipmentDispatch fact | after it was given everything, before it answered           |

  @parked
  @C-2362
  Scenario Outline: An event whose call breaks off alone is given again, and that was one try
    Given <handler> of aggregate "order", its business logic running <logic runs>, set to three crashes
    When order "order-1" records OrderPlaced, and the call that gives it to <handler>, the only one open, breaks off before it is answered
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
  Scenario Outline: An event that ends its logic's process each time goes on the DLQ once it has done so as often as the platform sets
    Given <handler> of aggregate "order", its business logic running <logic runs>, set to three crashes, and started again whenever it ends
    And its process ends each time it is given the OrderPlaced event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then <handler> is given the event of order "order-1" alone three times, each once its logic is back, and then no more
    And one dead letter holds that event with the reason, counting three failures, and an alert is raised
    And <handler> handles the OrderPlaced event of order "order-2", with no failure counted for it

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
  Scenario Outline: An old event that ends its upcaster's process each time goes on the DLQ once it has done so as often as the platform sets
    # Proposed.
    Given the projector "OrderSummary" of aggregate "order", set to three crashes, whose upcaster, running <upcaster runs>, is started again whenever it ends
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

  @parked
  @C-2571
  Scenario Outline: What a handler missed and the event that came reach its logic in one call; a reactor has a call for each
    Given <handler> of aggregate "order", its business logic running <logic runs>, has handled order "order-1" up to sequence 4
    When the event at sequence 7 of order "order-1" comes
    Then its logic is given the events at sequences 5, 6 and 7 in <calls>, each only when the one before it is handled
    When the event at sequence 8 of order "order-1" comes next
    Then its logic is given that event alone in a call, and no event is read from the store

    Examples:
      | handler                       | logic runs         | calls           |
      | the projector "OrderSummary"  | in a child process | one call        |
      | the policy "OrderToInventory" | in a child process | one call        |
      | the projector "OrderSummary"  | across a network   | one call        |
      | the policy "OrderToInventory" | across a network   | one call        |
      | the reactor "ShipmentBooker"  | across a network   | a call for each |

  @parked
  @C-2572
  Scenario Outline: A call of several events that breaks off goes on after the last one handled
    Given <handler> of aggregate "order", its business logic running <logic runs>, is given the events of order "order-1" at sequences 5, 6 and 7 in one call, and nothing else is open there
    When the call breaks off <when>
    Then <tries>, and the event at sequence 5 is not given again
    And once the logic can be reached it is given the events at sequences <again>, in one call

    Examples:
      | handler                       | logic runs         | when                                       | tries                                             | again   |
      | the projector "OrderSummary"  | in a child process | after 5 was handled, before 6 was answered | that is one failed try of the event at sequence 6 | 6 and 7 |
      | the policy "OrderToInventory" | in a child process | after 5 was handled, before 6 was answered | that is one failed try of the event at sequence 6 | 6 and 7 |
      | the projector "OrderSummary"  | across a network   | after 5 was handled, before 6 was answered | that is one failed try of the event at sequence 6 | 6 and 7 |
      | the policy "OrderToInventory" | across a network   | after 5 was handled, before 6 was answered | that is one failed try of the event at sequence 6 | 6 and 7 |
      | the projector "OrderSummary"  | across a network   | after 5 was handled, before 6 was sent     | no event loses a try                              | 6 and 7 |

  @parked
  @C-2573
  Scenario Outline: A failure on one event of a call leaves those before it handled and holds back those after it
    Given <handler> of aggregate "order", its business logic running <logic runs>, is given the events of order "order-1" at sequences 5, 6 and 7 in one call
    When its logic handles the event at sequence 5, and fails permanently on the one at sequence 6
    Then one dead letter holds the event at sequence 6, and names no other
    And the position of <handler> is past sequence 5, and it is not given the event at sequence 7
    When order "order-1" records its next event
    Then <handler> is given the event at sequence 6 first

    Examples:
      | handler                       | logic runs         |
      | the projector "OrderSummary"  | in a child process |
      | the policy "OrderToInventory" | in a child process |
      | the projector "OrderSummary"  | across a network   |
      | the policy "OrderToInventory" | across a network   |

  @parked
  @C-2574
  Scenario Outline: An answer that came whole counts, though its call breaks off right after it
    Given <component>, its business logic running <logic runs>
    When <needed>, and the call breaks off once the whole answer is there
    Then <counts>
    And its logic is not given it again

    Examples:
      | component                     | logic runs         | needed                                     | counts                                                  |
      | the aggregate "order"         | in a child process | order "order-1" is sent an AddItem command | the command is accepted, and its events recorded once   |
      | the aggregate "order"         | across a network   | order "order-1" is sent an AddItem command | the command is accepted, and its events recorded once   |
      | the projector "OrderSummary"  | across a network   | order "order-1" records OrderPlaced        | the event is handled, and no try is counted as failed   |
      | the policy "OrderToInventory" | across a network   | order "order-1" records OrderPlaced        | the event is handled, and no try is counted as failed   |

  @BUS-STUCK-007
  Rule: When a program ends with several events open, none of them loses a try: they are given again one at a time, and only the event that was open alone counts as failed

    Nobody can see which of them ended the process, and an innocent one
    would otherwise reach the DLQ beside the culprit. The cost: until each was
    handled or is on the DLQ, that handler does one event at a time, and all its
    others wait. A process that is ended from outside, while one event alone is
    open, costs that event a try. What a try is: BUS-STUCK-002.
    Events whose commands were open at a target when its program ended each lose a try; this rule is not for them.

  @parked
  @C-2439
  Scenario Outline: The event that ends the process is found, and those beside it lose nothing
    Given <handler> of aggregate "order", its business logic running <logic runs>, set to three crashes, and started again whenever it ends
    And its process ends each time it is given the OrderPlaced event of order "order-1"
    When orders "order-1" to "order-5" each record OrderPlaced, and the process ends while all five events are open
    Then that counts as a try of none of them, and an alert names all five
    And each of the five is given again while nothing else is open
    And the events of orders "order-2" to "order-5" are handled, with no failure counted
    And the event of order "order-1" is on the DLQ after it ended the process three times alone, counting three failures

    Examples:
      | handler                       | logic runs         |
      | the projector "OrderSummary"  | in a child process |
      | the policy "OrderToInventory" | in a child process |
      | the reactor "ShipmentBooker"  | in a child process |
      | the projector "OrderSummary"  | across a network   |

  @parked
  @C-2440
  Scenario Outline: While events are given one by one all others wait, and then several are given at once again
    Given <handler> of aggregate "order", its business logic running <logic runs>, whose process ended while the events of five orders were open
    And these five are being given again one by one
    When order "order-9" records an event
    Then <handler> is not given it before each of the five was handled or is on the DLQ
    And after that it is given the events of several orders at once again, order "order-9" among them

    Examples:
      | handler                       | logic runs         |
      | the projector "OrderSummary"  | in a child process |
      | the policy "OrderToInventory" | in a child process |
      | the reactor "ShipmentBooker"  | in a child process |
      | the projector "OrderSummary"  | across a network   |

  @parked
  @C-2441
  Scenario Outline: Where no event alone ends the process, all are handled and none leaves a dead letter
    Given the projector "OrderSummary" of aggregate "order", its business logic running <logic runs>
    And its process ended while the events of five orders were open, <why>
    When the logic is back
    Then "OrderSummary" handles all five, no failure is counted for any of them, and no dead letter is written

    Examples:
      | logic runs         | why                                                                   |
      | in a child process | since it was stopped from outside                                     |
      | in a child process | since it can handle any of them, but not two of them at the same time |
      | across a network   | since it was stopped from outside                                     |
      | across a network   | since it can handle any of them, but not two of them at the same time |

  @parked
  @C-2442
  Scenario Outline: An event that was alone when its process was stopped from outside loses one try, and is then handled
    Given the projector "OrderSummary" of aggregate "order", its business logic running <logic runs>, set to three crashes
    When its process is stopped from outside while the OrderPlaced event of order "order-1" is the only thing open, and is started again
    Then that counted as one failed try, and "OrderSummary" handles the event, with no dead letter written

    Examples:
      | logic runs         |
      | in a child process |
      | across a network   |

  @parked
  @C-2443
  Scenario Outline: An event that is on the DLQ for ending the process is given alone when it comes back
    Given the projector "OrderSummary" of aggregate "order", its business logic running <logic runs>, and the OrderPlaced event of order "order-1" on the DLQ since it ended the process each time
    When <what brings it back>, while events of other orders are being handled
    Then "OrderSummary" is given that event while nothing else is open
    And if it ends the process again, no other event loses a try

    Examples:
      | logic runs         | what brings it back                    |
      | in a child process | order "order-1" records its next event |
      | in a child process | an operator puts the dead letter back  |
      | across a network   | order "order-1" records its next event |
      | across a network   | an operator puts the dead letter back  |

  @parked
  @C-2444
  Scenario Outline: A crash with several events open does not count towards the suspension of the handler
    Given the projector "OrderSummary" of aggregate "order", its business logic running <logic runs>, its platform setting three streams, and set to three crashes
    And its process ends each time it is given the OrderPlaced event of <culprits>
    When orders "order-1" to "order-5" each record OrderPlaced, and the process ends while all five events are open
    Then "OrderSummary" is not suspended by that crash
    And once each of the five was given alone, <outcome>

    Examples:
      | logic runs         | culprits        | outcome                                                |
      | in a child process | order "order-1" | it is not suspended, and handled the other four        |
      | in a child process | all five orders | it was suspended when the third of them was on the DLQ |
      | across a network   | order "order-1" | it is not suspended, and handled the other four        |
      | across a network   | all five orders | it was suspended when the third of them was on the DLQ |

  @parked
  @C-2445
  Scenario Outline: Of several copies, the one whose process ended finds the culprit, and the broker is not told that an innocent event failed
    Given two copies of <handler>, each with business logic of its own, competing for its events over <event bus>, a broker
    And the first copy's process ended while the events of orders "order-1" to "order-5" were open, that of order "order-1" being what ended it
    When the first copy's logic is back
    Then the first copy itself gives the five again one by one, and the broker was told of none of them that it failed or is done before it was
    And the second copy goes on with the events of other orders meanwhile, several at once

    Examples:
      | handler                       | event bus |
      | the projector "OrderSummary"  | NATS      |
      | the policy "OrderToInventory" | NATS      |
      | the reactor "ShipmentBooker"  | NATS      |
      | the projector "OrderSummary"  | RabbitMQ  |
      | the policy "OrderToInventory" | RabbitMQ  |
      | the reactor "ShipmentBooker"  | RabbitMQ  |

  @parked
  @C-2446
  Scenario Outline: Commands that were open when the process ended are not given again by angzarr, and nothing is counted for them
    Given the business logic of "order", running <logic runs>
    When five clients each send an AddItem command to an order of their own, and the process ends while all five are open
    Then each client is answered UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE, nothing is recorded, and an alert is raised
    When the logic is back, and each client sends the same again
    Then all five are decided, and none had to wait for another

    Examples:
      | logic runs         |
      | in a child process |
      | across a network   |

  @parked
  @C-2447
  Scenario Outline: Old events beside the one that ends the upcaster's process lose nothing
    Given the projector "OrderSummary" of aggregate "order", set to three crashes, whose upcaster, running <upcaster runs>, is started again whenever it ends
    And the upcaster's process ends each time it is given the old form of the OrderPlaced event of order "order-1"
    When it ends while old events of orders "order-1" to "order-5" are open there
    Then the events of orders "order-2" to "order-5" are handled, with no failure counted
    And the event of order "order-1" is on the DLQ after it ended the process three times alone

    Examples:
      | upcaster runs      |
      | in a child process |
      | across a network   |
