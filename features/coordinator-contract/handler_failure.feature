Feature: Handler failure - what follows when an event handler fails
  Only the runtime answers INVALID_ARGUMENT and ABORTED: a component's own
  is its error. See docs/design/bus-interface.md §6, policies.md §4 and §5,
  and command-handling.md §3.

  @PLATFORM-FAIL-001
  Rule: A failure of business logic is a transient only if the logic says so, or if it crashed, hung or was not reached, in the same process or another; any other is permanent, an answer that is not fit to be recorded included

    To try again what will fail again only repeats the harm. A refusal is an
    answer, and no failure. What follows a failure: AGG-FAIL-001 for a client,
    BUS-STUCK-002 for a handler, where a crash is counted.

  @C-2123
  Scenario Outline: What a failure is does not depend on where the business logic runs
    Given the business logic of "order", running <logic runs>, <failure> on every AddItem command
    When a client sends an AddItem command
    Then the client is told that sending the same again <may help>
    And nothing is recorded

    Examples:
      | logic runs                       | failure                                       | may help      |
      | in the application's own process | fails, saying that this may pass,             | may help      |
      | in the application's own process | crashes, that process living on,              | may help      |
      | in the application's own process | hangs past the time that the platform allows  | may help      |
      | in the application's own process | fails, and does not say that this may pass,   | will not help |
      | in the application's own process | answers with an event that it did not declare | will not help |

    @parked
    Examples:
      | logic runs         | failure                                       | may help      |
      | in a child process | fails, saying that this may pass,             | may help      |
      | in a child process | crashes, and its process ends                 | may help      |
      | in a child process | hangs past the time that the platform allows  | may help      |
      | in a child process | cannot be reached                             | may help      |
      | in a child process | fails, and does not say that this may pass,   | will not help |
      | in a child process | answers with an event that it did not declare | will not help |
      | across a network   | fails, saying that this may pass,             | may help      |
      | across a network   | crashes, and its process ends                 | may help      |
      | across a network   | hangs past the time that the platform allows  | may help      |
      | across a network   | cannot be reached                             | may help      |
      | across a network   | fails, and does not say that this may pass,   | will not help |
      | across a network   | answers with an event that it did not declare | will not help |

  @handler_failure @runtime_statuses
  @C-1170
  Scenario Outline: An event handler's own INVALID_ARGUMENT or ABORTED is a permanent failure, never retried
    # Remapped to INTERNAL, it is a permanent failure: an ABORTED of a projector's
    # own is not a re-read the runtime would make again.
    Given <handler> of aggregate "order", whose business code answers <status> with its own key VIEW_REJECTED
    When an OrderCreated event for "order-1" is delivered to it
    Then the handler is attempted once
    And the reason of the dead letter is VIEW_REJECTED

    Examples:
      | handler                       | status           |
      | the projector "OrderSummary"  | INVALID_ARGUMENT |
      | the projector "OrderSummary"  | ABORTED          |
      | the policy "OrderToInventory" | INVALID_ARGUMENT |
      | the policy "OrderToInventory" | ABORTED          |
      | the reactor "ShipmentBooker"  | INVALID_ARGUMENT |
      | the reactor "ShipmentBooker"  | ABORTED          |

  @BUS-STUCK-001
  Rule: When a handler fails on an event, it is given no later event of that stream until that one is handled, or the stream is deleted; its other streams go on, unless permanent failures or crashes have stopped too many

    Order matters more than progress. Only what was sent to a stream that is
    over stops nothing: BUS-STUCK-008. How many streams are too many:
    BUS-STUCK-006. The handler's place stays before the failed event, so whatever
    makes the bus look at the stream again, a new event, a dead letter put
    back, a catch-up, brings that event first. Nobody can have the handler pass over
    it: logic that copes with the event, or an upcaster, does that for every
    stream at once. The event itself is never deleted, but with its whole
    stream: the handler is then given the
    delete, and nothing more of that stream (C-0772, C-1347).

  @handler_failure
  @C-1158
  Scenario Outline: The stream a handler failed on goes no further, and its other streams go on
    Given <handler> of aggregate "order" whose business code fails INTERNAL on the OrderPlaced event of order "order-1"
    When order "order-1" records OrderPlaced, order "order-2" records OrderPlaced, and order "order-1" then records OrderConfirmed
    Then <handler> is handed the OrderPlaced event of order "order-1" again for OrderConfirmed, and never OrderConfirmed
    And exactly one dead letter holds that event, the second, naming <handler>, and an alert was raised for each of the two
    And <handler> handles the OrderPlaced event of order "order-2"

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @handler_failure
  @C-1159
  Scenario Outline: Whatever has the failed event given again, it comes first, and what waited behind it follows
    Given <handler> of aggregate "order" that failed on the OrderPlaced event of order "order-1", its dead letter kept
    And order "order-1" recorded OrderConfirmed after it
    And <handler>'s business code was fixed
    When <cause>
    Then <handler> handles <events> of order "order-1", in that order, each once
    And the dead letter has left the DLQ, nobody having removed it

    Examples:
      | handler                       | cause                                                   | events                                       |
      | the projector "OrderSummary"  | the dead letter is put back                             | OrderPlaced and OrderConfirmed               |
      | the projector "OrderSummary"  | the operator asks for the handler to be caught up on it | OrderPlaced and OrderConfirmed               |
      | the projector "OrderSummary"  | order "order-1" records OrderShipped                    | OrderPlaced, OrderConfirmed and OrderShipped |
      | the policy "OrderToInventory" | order "order-1" records OrderShipped                    | OrderPlaced, OrderConfirmed and OrderShipped |
      | the reactor "ShipmentBooker"  | order "order-1" records OrderShipped                    | OrderPlaced, OrderConfirmed and OrderShipped |

  @handler_failure
  @C-1160
  Scenario Outline: A dead letter put back that fails again moves the handler past nothing
    Given <handler> of aggregate "order" that failed on the OrderPlaced event of order "order-1", its dead letter kept
    And order "order-1" recorded OrderConfirmed after it
    When the dead letter is put back, and <handler> fails for good again
    Then that dead letter is gone, a new one holds the event, and an alert is raised
    And OrderConfirmed is not handed to <handler>

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @catch_up @remote_source
  @parked
  @C-1519
  Scenario Outline: An event that cannot be upcast stops one stream of a handler in another process
    Given a projector "OrderArchive" of aggregate "order" running <handler runs>, fed over <event bus> by the coordinator that holds "order"
    And an event of order "order-1" cannot be upcast where it is held
    When that event is committed, and then an event of order "order-2"
    Then "OrderArchive" is handed the event of order "order-2"
    And its dead letter names that event of order "order-1", and no later event of that order is handed to it
    And its connection to the coordinator was not dropped

    Examples:
      | handler runs       | event bus          |
      | in another process | the in-process bus |

  @BUS-STUCK-002
  Rule: A permanent failure puts its event on the DLQ at once, a crash only once it has come as often as the platform sets; any other failure never does, and its event is tried until it is handled

    Repeating a permanent failure repeats its harm, for nothing. Whatever else
    fails is tried again: the logic or the target says "unavailable", gives no
    answer in time, loses its race, does not let angzarr in, or crashes. The
    same holds for the handler's own failure and for that of the target of a
    message it sent; a target whose logic was not given the message is away:
    BUS-AWAY-001. An exception that nobody caught is a crash, and so is a call
    that breaks off, since nobody can tell the two apart. A crash may pass, as
    when memory was short, but one that comes 16 times, which takes about 30
    minutes, will hardly: then the event is put on the DLQ. The number is the
    platform's to change, and with 0 the event stays with the bus, however
    often it crashes. The crashes of an event need not follow one another, and
    are counted in memory: a restart begins anew, and so does an event that is
    given again after its dead letter (BUS-STUCK-003). A failure that nothing explains
    is a permanent one, and so is code that is not written yet: GEN-ANSWER-003.
    The cost: a fault that calls itself passing shows only in the alerts and
    the measures. If the logic ends the whole program, no dead letter
    can be saved, and the next start brings the event again: C-1715.
    A message to a stream that is over leaves a dead letter at once too, but
    holds nothing up: BUS-STUCK-008. What a waiting stream costs the others,
    and how long it waits: BUS-STUCK-010.

  @handler_failure
  @C-2251
  Scenario Outline: A failure that passes leaves no trace
    Given <handler> of aggregate "order" that answers OrderPlaced with a RecordStockHoldRequest fact for "inventory" "inv-7"
    And <what fails> twice, and then not again
    When order "order-1" records OrderPlaced
    Then "inventory" "inv-7" records the fact once, and the position of <handler> is past the OrderPlaced event
    And no dead letter is written, and no alert is raised

    Examples:
      | handler                       | what fails                                   |
      | the policy "OrderToInventory" | the handler answers UNAVAILABLE to the event |
      | the policy "OrderToInventory" | "inventory" cannot be reached for the fact   |
      | the reactor "ShipmentBooker"  | the handler answers UNAVAILABLE to the event |
      | the reactor "ShipmentBooker"  | "inventory" cannot be reached for the fact   |

  @handler_failure
  @C-1485
  Scenario Outline: An event whose failure can pass is tried until it passes
    Given <handler> of aggregate "order", and <what fails> for the events of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced, and a day passes
    Then no dead letter is written, <handler> is not suspended, each failed try is logged, and an alert is raised
    And meanwhile <handler> handles the OrderPlaced event of order "order-2"
    When that fails no longer
    Then <handler> handles OrderPlaced of order "order-1", once, with no later event of the order needed

    Examples:
      | handler                       | what fails                                                          |
      | the projector "OrderSummary"  | its own logic answers UNAVAILABLE                                   |
      | the policy "OrderToInventory" | its own logic answers UNAVAILABLE                                   |
      | the reactor "ShipmentBooker"  | its own logic answers UNAVAILABLE                                   |
      | the policy "OrderToInventory" | "inventory", its target, answers UNAVAILABLE                        |
      | the policy "OrderToInventory" | "inventory", its target, does not let angzarr in (UNAUTHENTICATED), |

    @parked
    Examples:
      | handler                      | what fails                                                             |
      | the projector "OrderSummary" | its own logic, in a child process, does not answer before its deadline |
      | the projector "OrderSummary" | its own logic, across a network, does not answer before its deadline   |
      | the reactor "ShipmentBooker" | "inventory", its target, does not answer before its deadline           |

  @handler_failure
  @C-2610
  Scenario Outline: An event whose handling crashes as often as the platform sets goes on the DLQ
    Given an application set to three crashes
    And <who crashes> each time over the OrderPlaced event of order "order-1"
    When order "order-1" and order "order-2" each record OrderPlaced
    Then the event of order "order-1" is tried three times, with a pause before each further try, and then no more
    And one dead letter holds it, with the crash as its reason, and an alert is raised
    And the OrderPlaced event of order "order-2" is handled
    When it crashes no longer, and order "order-1" records OrderConfirmed
    Then OrderPlaced and then OrderConfirmed of order "order-1" are handled, and the dead letter has left the DLQ

    Examples:
      | who crashes                                                                                |
      | the projector "OrderSummary" crashes, its coordinator living on,                           |
      | the policy "OrderToInventory" crashes, its coordinator living on,                          |
      | the reactor "ShipmentBooker" crashes, its coordinator living on,                           |
      | "inventory", the target of the policy "OrderToInventory", crashes, that program living on, |

  @handler_failure
  @C-2611
  Scenario Outline: Only crashes count towards the dead letter
    Given the projector "OrderSummary", set to three crashes, which crashed twice on the OrderPlaced event of order "order-1"
    When it <does then> for an hour, and after that can handle the event
    Then it handles the event, and no dead letter is written

    Examples:
      | does then           |
      | answers UNAVAILABLE |

    @parked
    Examples:
      | does then         |
      | cannot be reached |

  @handler_failure
  @C-2635
  Scenario: An event given up after too many crashes rests like any other dead letter
    # A crash may pass, so nothing but the DLQ says that this one is given up.
    Given the projector "OrderSummary", set to three crashes, crashed three times on the last event of order "order-1"
    When a day passes, the application is started again, and the operator lists the DLQ
    Then one dead letter holds that event, and "OrderSummary" was not handed it again

  @handler_failure
  @C-2612
  Scenario: A restart forgets how often an event has crashed its handler
    # The count is in memory alone, so each copy of a handler has its own.
    Given the projector "OrderSummary", set to three crashes, which crashed twice on the OrderPlaced event of order "order-1"
    When its program is started again, and "OrderSummary" crashes on that event each time
    Then a dead letter holds the event after three more crashes, and no sooner

  @handler_failure
  @C-2256
  Scenario Outline: An event that crashes its handler is given up after 16 crashes, or after as many as the platform sets
    Given an application whose platform <setting>, with <handler> of aggregate "order" that crashes on every event
    When order "order-1" records OrderPlaced
    Then <handler> is handed the event <times>, and then one dead letter holds it

    Examples:
      | handler                       | setting                    | times      |
      | the projector "OrderSummary"  | names no number of crashes | 16 times   |
      | the projector "OrderSummary"  | sets the crashes to five   | five times |
      | the policy "OrderToInventory" | names no number of crashes | 16 times   |
      | the reactor "ShipmentBooker"  | names no number of crashes | 16 times   |

  @handler_failure
  @C-2616
  Scenario: With a number of 0, an event that crashes its handler is never given up
    Given an application whose platform sets the crashes to 0, with a projector "OrderSummary" of aggregate "order" that crashes on the OrderPlaced event of order "order-1"
    When order "order-1" records OrderPlaced, and a day passes
    Then "OrderSummary" is still handed the event again and again, no dead letter is written, and an alert is raised
    When "OrderSummary" crashes on it no longer
    Then it handles the event, with no later event of the order needed

  @handler_failure
  @C-2617
  Scenario Outline: A number of crashes that means nothing is refused
    Given the platform sets the crashes to <number>
    When it starts the application
    Then the start fails, and the platform is told which setting is wrong, and why

    Examples:
      | number |
      | -1     |
      | many   |

  @handler_failure
  @C-1715
  Scenario Outline: An event whose logic ends the whole program is given again at every start, until a corrected release
    Given a projector "OrderSummary" of aggregate "order", running <logic runs>, whose logic ends that process at the OrderPlaced event of order "order-1"
    When order "order-1" records OrderPlaced, and the application is started again twice, the order recording nothing more
    Then "OrderSummary" is handed OrderPlaced after the event and at each start, the application ends each time, and no dead letter is written
    When a corrected release is started
    Then "OrderSummary" projects OrderPlaced once, and the application goes on

    Examples:
      | logic runs                       |
      | in the application's own process |

  @handler_failure
  @C-1538
  Scenario Outline: Logic that hangs in the application's own process is not called again until its call has ended
    Given a projector "OrderSummary" of aggregate "order" that takes the events of several streams at once, running <logic runs>, whose call for the OrderPlaced event of order "order-1" runs on past its deadline
    Then no dead letter is written, an alert is raised, and "OrderSummary" is not called a second time
    When order "order-1" records OrderConfirmed while that call runs
    Then "OrderSummary" is handed nothing of order "order-1"
    And meanwhile it projects the events of other orders
    When that call has ended
    Then "OrderSummary" projects OrderPlaced and OrderConfirmed of it, in that order, with no later event of the order needed

    Examples:
      | logic runs                       |
      | in the application's own process |

  @handler_failure
  @C-1166
  Scenario Outline: An event whose message its target fails on, with a failure that can pass, waits until the target takes it
    Given <handler> of "order" answers OrderPlaced with a <message> for "inventory" "inv-7" and OrderShipped with a command for "shipping"
    And <target>
    When order "order-1" records OrderPlaced
    Then the <message> is sent again and again under the same id, and no dead letter is written
    And the position of <handler> does not pass the OrderPlaced event, and when order "order-2" records OrderShipped, "shipping" handles the command that answers it
    And once <mended>, "inventory" "inv-7" records it once, and the position of <handler> is past the OrderPlaced event

    Examples:
      | handler                       | message                     | target                                                                           | mended                    |
      | the policy "OrderToInventory" | ReserveStock command        | every write of the ReserveStock command loses its race until the race re-run cap | a write lands             |
      | the policy "OrderToInventory" | ReserveStock command        | "inventory"'s business logic answers it UNAVAILABLE                              | it can decide the message |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | "inventory"'s business logic answers it UNAVAILABLE                              | it can decide the message |
      | the reactor "ShipmentBooker"  | ReserveStock command        | "inventory"'s business logic answers it UNAVAILABLE                              | it can decide the message |

    @parked
    Examples:
      | handler                       | message              | target                                                                  | mended             |
      | the policy "OrderToInventory" | ReserveStock command | "inventory"'s business process is given it, and does not answer in time | it answers in time |

  @handler_failure
  @parked
  @C-2455
  Scenario Outline: A command that brings its target down each time is given up after as many crashes as the platform sets, though the target is away in between
    # A target that is away is no crash, but nor does it wipe out those counted: else the
    # event would go round for ever, and take the target down each time.
    Given a policy "OrderToInventory" of "order", set to three crashes, that answers OrderPlaced with a ReserveStock command for "inventory" "inv-7"
    And <what ends> ends each time it is given that command, is away for a minute, and is then started again
    When order "order-1" records OrderPlaced
    Then "inventory" is given the command three times in all, and no more
    And one dead letter holds the OrderPlaced event, and an alert is raised
    And "inventory" goes on with what others send it

    Examples:
      | what ends                           |
      | the program that has "inventory"    |
      | the business process of "inventory" |

  @handler_failure
  @C-2456
  Scenario: A message that fails for good puts the event on the DLQ at once, though the target of another message of the same answer is away
    # What cannot mend by itself is not left waiting unseen.
    Given a policy "OrderRouting" of "order" that answers OrderPlaced with a ReserveStock command for "inventory" and a BookShipment command for "shipping"
    And "inventory" fails INTERNAL on the command, and "shipping" has too much to do and turns its command away
    When order "order-1" records OrderPlaced
    Then one dead letter holds the OrderPlaced event at once, with the reason that "inventory" gave, and an alert is raised

  @handler_failure
  @C-1165
  Scenario Outline: A failure that does not say it can pass is not tried again
    Given <handler> of aggregate "order"
    And <failure> on the OrderPlaced event of order "order-1"
    When <handler> is handed that event
    Then exactly one dead letter holds the OrderPlaced event, its reason <reason>, saying that it never crashed, and an alert is raised once
    And <handler>'s business code is asked for the event <times>

    Examples:
      | handler                       | failure                                                            | reason                                                   | times    |
      | the policy "OrderToInventory" | the payload does not decode, in the store's own copy either,       | ANGZARR_REASON_PAYLOAD_UNDECODABLE with arg kind "event" | not once |
      | the policy "OrderToInventory" | its business code fails INTERNAL with its own code LEDGER_MISMATCH | LEDGER_MISMATCH                                          | once     |
      | the policy "OrderToInventory" | its business code fails UNKNOWN, giving no cause,                  | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR                   | once     |
      | the projector "OrderSummary"  | its business code fails INTERNAL with its own code LEDGER_MISMATCH | LEDGER_MISMATCH                                          | once     |
      | the reactor "ShipmentBooker"  | its business code fails INTERNAL with its own code LEDGER_MISMATCH | LEDGER_MISMATCH                                          | once     |

  @handler_failure
  @C-1526
  Scenario Outline: A message whose target fails permanently leaves a dead letter at once
    Given <handler> of aggregate "order" that answers OrderPlaced with a <message>
    And "inventory" <error>
    When order "order-1" records OrderPlaced
    Then the <message> is not sent again, one dead letter of <handler> holds the OrderPlaced event with the target's own reason, and an alert is raised once
    And the position of <handler> does not pass the event
    When "inventory"'s business code is fixed, the dead letter is put back, and order "order-1" records OrderConfirmed
    Then the <message> is applied once, and <handler> is handed OrderConfirmed

    Examples:
      | handler                       | message                     | error                                                                                               |
      | the policy "OrderToInventory" | ReserveStock command        | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | fails every RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | the policy "OrderToInventory" | ReserveStock command        | answers every ReserveStock command with an event its emits does not list                            |
      | the policy "OrderToInventory" | ReserveStock command        | answers every ReserveStock command with more than its store takes                                   |
      | the reactor "ShipmentBooker"  | ReserveStock command        | fails every ReserveStock command INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR        |
      | the reactor "ShipmentBooker"  | RecordStockHoldRequest fact | fails every RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @BUS-STUCK-009
  Rule: After a dead letter the failed event is given again, before any later one, at its stream's next event, at a start if later events wait, or when an operator puts it back

    So a repair mends every stream that goes on, and no event is passed over. A
    quiet stream waits for an operator: nothing else tries again what no
    repeat could mend. That is so behind a broker too: what it brings again of
    itself causes no try, and it is asked to bring that later (C-2631). So each copy looks for a
    dead letter before every try, and leaves its event alone. An event that is given again is no dead letter any more,
    whatever brought it (BUS-STUCK-003): if it then meets a failure that can
    pass, it is tried again by itself (C-2618). Whoever wants the crashed ones tried again by the
    clock has them put back by a job of his own. The next event: C-1158. A
    start: C-2468. An operator: MANAGE-REPLAY-001. A message to a stream that is over holds nothing up,
    and only an operator has its event given again: BUS-STUCK-008.

  @BUS-STUCK-010
  Rule: A stream that waits is tried again after 1 second, then ever more slowly, up to every 10 minutes, and holds up no other stream

    A short failure passes soon, and a long one is not worth a call every
    second. The pauses are the platform's to change. A handler works on few
    streams at once (BUS-FEED-008), so one that waits does not keep a place.
    A pause begins when the call has ended. After a reactor's act that gave no
    answer it may begin up to 70 seconds after the act did (HANDLER-ACT-002).
    Logic in a process of its own that ends at a crash is away for every stream
    until it is up again, and not only for the one that ended it.
    A new event of the stream does not wait for the pause to end, whatever the bus, but
    for two cases: a reactor's act may still be going on (HANDLER-ACT-002), or the last try
    crashed (C-2634). Else the 16 crashes of a busy stream would be used up within seconds. At each try
    the handler is asked again, and what its messages did before is known by
    their ids: BUS-ORDER-002.

  @handler_failure
  @C-2613
  Scenario: The pauses of a stream that waits grow to ten minutes, and do not end
    Given the projector "OrderSummary", which answers UNAVAILABLE for the OrderPlaced event of order "order-1", a platform that sets no pauses, and chance left out
    When an hour passes
    Then "OrderSummary" is handed the event after 1 second, then after 1.6 times as long each time, and after 10 minutes from then on
    When it handles the event, and answers UNAVAILABLE for the order's next one
    Then it is handed that one again after 1 second

  @handler_failure
  @C-2634
  Scenario Outline: A new event has the failed one tried at once, but not after a crash
    Given <handler> of aggregate "order", fed over <event bus>, which <failed> on the OrderPlaced event of order "order-1", and whose next try is due in a minute
    When order "order-1" records OrderConfirmed, and <handler> can handle both by now
    Then <handler> is handed OrderPlaced <when>, and OrderConfirmed right after it

    Examples:
      | handler                       | event bus          | failed               | when        |
      | the projector "OrderSummary"  | the in-process bus | answered UNAVAILABLE | at once     |
      | the projector "OrderSummary"  | the in-process bus | crashed              | in a minute |
      | the policy "OrderToInventory" | the in-process bus | crashed              | in a minute |

    @parked
    Examples:
      | handler                      | event bus | failed  | when        |
      | the projector "OrderSummary" | NATS      | crashed | in a minute |
      | the projector "OrderSummary" | RabbitMQ  | crashed | in a minute |

  @handler_failure
  @C-2618
  Scenario Outline: An event that is given again after its dead letter, and meets a failure that can pass, is tried until it is handled
    Given <handler> of aggregate "order" that failed for good on the OrderPlaced event of order "order-1", which left a dead letter
    And a release that now answers UNAVAILABLE to that event
    When <what has it given again>, and an hour passes
    Then the event is on no dead letter, and <handler> is handed it again and again, with the pauses of any other event
    When <handler> can handle it, and the order records nothing more
    Then <handler> handles it, once

    Examples:
      | handler                       | what has it given again                |
      | the projector "OrderSummary"  | an operator puts the dead letter back  |
      | the policy "OrderToInventory" | an operator puts the dead letter back  |
      | the reactor "ShipmentBooker"  | an operator puts the dead letter back  |
      | the projector "OrderSummary"  | order "order-1" records OrderConfirmed |

  @handler_failure
  @C-2614
  Scenario: More streams that wait than a handler works on at once hold up no other
    Given the policy "OrderToInventory", which works on eight streams at once, and whose target "inventory" answers UNAVAILABLE for a hundred orders
    When each of these records OrderPlaced and then OrderConfirmed, and after them order "order-900" too
    Then "OrderToInventory" handles both events of order "order-900" while the hundred still wait
    And of each of the hundred it is given OrderConfirmed only once it has handled OrderPlaced

  @BUS-AWAY-001
  Rule: While something that an event needs is away, such as the store, the handler's business logic or the target of its message, the event has not failed: its stream waits, nothing goes on the DLQ, an operator is alerted, and the work goes on by itself once it is back

    What sends events to a broker needs the broker. What only some events need,
    such as the coordinator that recorded them or the target of a message, holds
    up only those, and what follows them in their streams. A target is away if its
    logic was not given the message: it cannot be reached, is stopping, has too
    much to do, or its business logic cannot be reached. There is no limit of
    time: if a target is gone for good, the streams wait until a release sends
    elsewhere, or until they are deleted. A target whose logic was given the
    message, and what follows its failure: BUS-STUCK-002. A store that
    cannot be written: STORE-FAIL-001.

  @readiness
  @C-2288
  Scenario Outline: While the store is away, no event has failed
    Given a projector "OrderSummary" of aggregate "order", which has yet to handle an event of each of three orders
    And the store, <store>, which was there when the application started, does not answer
    When "OrderSummary" is due to be given these events
    Then it is handed none of them, no dead letter is written, and an alert is raised at each try that fails, once the few quick ones are spent
    And once the store is back, "OrderSummary" projects all three, with no later event needed

    Examples:
      | store  |
      | SQLite |

  @readiness
  @parked
  @C-1540
  Scenario Outline: While what every event needs is away, no event has failed
    Given a projector "OrderSummary" of aggregate "order", and <away>
    When three orders each record an event
    Then "OrderSummary" is handed none of them, no dead letter is written, and an alert is raised at each try to connect that fails, once the few quick ones are spent
    And once it is back, "OrderSummary" projects all three, with no later event needed

    Examples:
      | away                                                        |
      | its business process cannot be reached                      |
      | it runs in a process with a store of its own, which is away |

  @readiness
  @parked
  @C-1549
  Scenario Outline: While the coordinator that recorded an event is away, a handler that has to read there waits
    # Proposed.
    Given a projector "OrderSummary" of aggregate "order" fed over <event bus>, a broker, which has yet to handle two events of order "order-1"
    And the coordinator that holds "order" is away
    When the broker brings the second of them
    Then "OrderSummary" is handed nothing of order "order-1", an alert is raised and no dead letter is written
    And once that coordinator is back, it projects both events, in that order

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @parked
  @C-1506
  Scenario Outline: Events that a broker cannot be sent leave no dead letter, and are sent when it is back
    Given a runtime that publishes its events to <event bus>, a broker, which is away, and a projector "OrderSummary" in another program
    When an order records three events
    Then an alert is raised at every try to connect that fails, once the few quick ones are spent, and no dead letter is written
    When the broker comes back
    Then the broker is sent the order's three events
    And "OrderSummary" handles each of them once, in sequence order

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @readiness
  @C-2500
  Scenario Outline: A broker that stays away is alerted though nothing is recorded
    # Else nobody hears of it before the first event has to wait.
    Given an application whose events go to <event bus>, a broker, and in which nothing is recorded
    When the connection to the broker drops, and cannot be made again for ten minutes
    Then an alert is raised at every try that fails once the few quick ones are spent, and none after the connection stands again

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @readiness
  @C-2501
  Scenario Outline: Business logic that angzarr no longer starts is alerted
    # It does not come back by itself, so what waits for it needs a person.
    Given an aggregate "order" whose business logic runs in a child process
    When <what happens>
    Then an alert is raised once that names "order" and why its business logic is not started again
    And each end and each new start of the child process is in the log

    Examples:
      | what happens                                                                                   |
      | its child process has been unhealthy again after each of the restarts that its platform allows |
      | its child process is set up so that it cannot say how it is                                    |

  @readiness
  @C-2305
  Scenario Outline: While its upcaster is away, a handler waits only where an event is in an old form
    Given a projector "OrderSummary" of aggregate "order", whose upcaster runs <upcaster runs> and cannot be reached
    And "OrderSummary" has yet to handle an event of order "order-1" in an old form, and after it one in the current form
    When order "order-2", all of whose events are in the current form, records an event
    Then "OrderSummary" projects the event of order "order-2", and is handed nothing of order "order-1"
    And an alert is raised, and no dead letter is written
    And once the upcaster is back, "OrderSummary" projects both events of order "order-1", in that order, with no later event needed

    Examples:
      | upcaster runs      |
      | in a child process |

    @parked
    Examples:
      | upcaster runs    |
      | across a network |

  @handler_failure
  @C-2457
  Scenario Outline: While the target of a message is away, the event waits, and nothing has failed
    Given <handler> of aggregate "order", which answers OrderPlaced with a <message> for "inventory" "inv-7"
    And "inventory" <away>
    When order "order-1" records OrderPlaced and then OrderConfirmed, and six hours pass
    Then no dead letter is written, <handler> is not suspended, and an alert is raised at each try that fails, once the few quick ones are spent
    And the position of <handler> does not pass the OrderPlaced event
    When "inventory" <is back>
    Then "inventory" "inv-7" records the <message> once, and <handler> is then given OrderConfirmed, with no later event of the order needed

    Examples:
      | handler                       | message                     | away                                 | is back          |
      | the policy "OrderToInventory" | ReserveStock command        | has too much to do and turns it away | has less to do   |
      | the policy "OrderToInventory" | ReserveStock command        | is stopping                          | is started again |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | is stopping                          | is started again |
      | the reactor "ShipmentBooker"  | ReserveStock command        | is stopping                          | is started again |

    @parked
    Examples:
      | handler                       | message                     | away                            | is back        |
      | the policy "OrderToInventory" | ReserveStock command        | cannot be reached               | can be reached |
      | the policy "OrderToInventory" | RecordStockHoldRequest fact | cannot be reached               | can be reached |
      | the reactor "ShipmentBooker"  | ReserveStock command        | cannot be reached               | can be reached |
      | the policy "OrderToInventory" | ReserveStock command        | cannot reach its business logic | can reach it   |
      | the reactor "ShipmentBooker"  | ReserveStock command        | cannot reach its business logic | can reach it   |

  @handler_failure
  @C-2458
  Scenario: A target that is away holds up only the streams that need it
    Given a policy "OrderRouting" of "order" that answers OrderPlaced with a command for "inventory", which is stopping, and OrderShipped with one for "shipping"
    When order "order-1" records OrderPlaced, and order "order-2" records OrderShipped
    Then "shipping" records its command, and nothing of order "order-2" waits
    And no dead letter is written

  @handler_failure
  @parked
  @C-2459
  Scenario Outline: Behind a broker, an event whose target is away goes back to the broker, and is brought again as often as it takes
    # The coordinator waits only a short time itself. What it kept for longer
    # would take the place of events that can be handled (BUS-FEED-005).
    Given a policy "OrderToInventory" of "order", fed over <event bus>, a broker, that answers OrderPlaced with a ReserveStock command for "inventory" "inv-7", which cannot be reached
    When order "order-1" records OrderPlaced, and "inventory" stays away for longer than the coordinator waits itself
    Then the broker is asked to bring the OrderPlaced event again each time that it was brought, and is not told that it is done
    And no dead letter is written, neither on angzarr's own DLQ nor by the broker
    When "inventory" can be reached
    Then the broker brings the event, "inventory" "inv-7" records the command once, and the broker is told that the event is done

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @handler_failure
  @C-2466
  Scenario Outline: What was recorded while the broker was away goes out by itself when it is back, if the program runs on
    Given an application whose events go to <event bus>, a broker, which is away, and a projector "OrderSummary" in another program
    And orders "order-1" and "order-2" recorded OrderPlaced, and order "order-1" then OrderConfirmed
    When the broker is back, and no order records anything more
    Then the broker is sent the three events
    And "OrderSummary" handles each of them once, each order's in sequence

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @handler_failure
  @C-2474
  Scenario Outline: A client is answered though the broker is away
    # What he sent is recorded, and the event goes out later.
    Given an application whose events go to <event bus>, a broker, which is away
    When a client sends a command that order "order-1" accepts, naming no handler to wait for
    Then the client is told at once that it is accepted, with the event that it recorded
    And that event is sent to the broker once that is back, also if the application was started again meanwhile

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @BUS-AWAY-002
  Rule: When an event whose waiting raised an alert, because something was away, waits no more, the application is told so once, unless its dead letter says it

    Whoever shows what waits needs to know when to stop showing it. The
    application is told inside the program, with the handler, the stream and the
    event's sequence, and the log has a line; it is no event, and no other
    program is told. An event that never raised an alert was never shown, so nothing
    is told of it. It waits no more once the handler is past it: it was
    handled, or its stream was deleted and the handler has handled that. If it
    becomes a dead letter, the alert of that is the end. While the handler is
    suspended the event still waits. One event waits in a stream for a
    handler at a time, so handler and stream are enough to find what was shown.
    A start knows nothing of the alerts before it: what was shown is void, and
    an event that is still held up raises its alert anew.

  @handler_failure
  @C-2480
  Scenario Outline: The end of a waiting that raised an alert is told once
    Given a policy "OrderToInventory" of aggregate "order", which answers OrderPlaced with a command for "inventory", which is stopping
    And the OrderPlaced event of order "order-1" waits for that, and has raised more than one alert
    When <what happens>
    Then the application is told once that "OrderToInventory" no longer waits at that event of order "order-1"
    And no alert is raised by that

    Examples:
      | what happens                                                              |
      | "inventory" is started again                                              |
      | order "order-1" is deleted, and "OrderToInventory" has handled that it is |

  @handler_failure
  @C-2481
  Scenario Outline: Of a waiting that raised no alert, or that ended as a dead letter, no end is told
    Given a policy "OrderToInventory" of aggregate "order", which answers OrderPlaced with a command for "inventory", which is stopping
    And the OrderPlaced event of order "order-1" waits for that, and has raised <alerts>
    When "inventory" is started again, and <what follows>
    Then the application is not told that the waiting of order "order-1" has ended
    And <outcome>

    Examples:
      | alerts   | what follows                              | outcome                                                 |
      | no alert | takes the command                         | "OrderToInventory" has handled the event                |
      | an alert | fails on the command, a permanent failure | one dead letter holds the event, and an alert is raised |

  # BUS-STUCK-005 (a dead letter put back by its age, C-1547 and C-1725) is retired:
  # what can pass leaves none.

  @BUS-STUCK-006
  Rule: While permanent failures or crashes have a handler stopped on 128 streams at once, or on the number its platform sets, the whole handler is suspended and an operator is alerted; a failure that the logic itself calls passing, an outage, and a call that ran out of time do not count, other handlers go on, and only an operator resumes it

    One bad release would otherwise leave a dead letter for every stream, or
    repeat a wrong act without end. After an outage nobody is needed. The
    suspension is like an operator's (BUS-STUCK-004). It does not matter
    whether the handler or the target of its message failed. A stream counts as long as
    its failed event is on the DLQ, so one on which it crashes counts only once its
    crashes were too many (BUS-STUCK-002), and one whose event is given again does not
    count until that has failed for good again. A dead letter that a target's stream being over
    left stops no stream, and does not count (BUS-STUCK-008). A stream that was
    deleted does not count, not even
    if the handler fails on the delete. After a resume only streams that stop
    the handler since then count.

  @handler_failure
  @C-1716
  Scenario Outline: A handler stopped on too many streams at once is suspended everywhere, and others go on
    Given a projector "OrderSummary" of aggregates "order" and "payment", <number>, and a policy "OrderToInventory" from "order" to "inventory"
    And "OrderSummary" <failure> on the OrderPlaced event of each order from "order-1" to "order-<last>", but handles every other event
    When order "order-<last>" records OrderPlaced, the others having done so before
    Then "OrderSummary", not suspended until then, is suspended on "order" and on "payment", and an alert of its own says so
    And when order "order-900" and payment "pay-1" record an event, "OrderSummary" is handed neither, and "OrderToInventory" is handed the order's
    And after a restart "OrderSummary" is still suspended

    Examples:
      | number                                                 | failure        | last |
      | its platform setting none                              | fails INTERNAL | 128  |
      | its platform setting none, but one crash as the number | crashes        | 128  |
      | its platform setting three                             | fails INTERNAL | 3    |

  @handler_failure
  @C-1723
  Scenario: A target that fails for good on what a handler sends counts like the handler's own failure
    Given a policy "OrderToInventory" from "order" to "inventory" and "shipping", its platform setting three
    And "inventory" fails INTERNAL on every ReserveStock command
    When three orders each record OrderPlaced, which "OrderToInventory" answers with a ReserveStock command
    Then "OrderToInventory" is suspended on "order", and an alert of its own says so
    And when a further order records OrderShipped, which it would answer with a command for "shipping", it is handed nothing

  @handler_failure
  @C-1717
  Scenario Outline: What does not stop a handler for good does not count
    Given a projector "OrderSummary" of aggregate "order", its business logic running <logic runs>, its platform setting three
    And two orders on whose events "OrderSummary" failed INTERNAL
    When <what happens> of a third order
    Then "OrderSummary" is not suspended, and is handed the events of further orders as soon as it can be reached

    Examples:
      | logic runs                       | what happens                                                                                            |
      | in the application's own process | "OrderSummary" answers UNAVAILABLE for an event                                                         |
      | in the application's own process | one of the two dead letters is put back and handled, and "OrderSummary" then fails INTERNAL on an event |
      | in the application's own process | one of the two orders is deleted, and "OrderSummary" then fails INTERNAL on an event                    |
      | in the application's own process | "OrderSummary" fails INTERNAL on the delete                                                             |

    @parked
    Examples:
      | logic runs         | what happens                                                    |
      | in a child process | "OrderSummary" cannot be reached for an event                   |
      | in a child process | "OrderSummary" does not answer before its deadline for an event |
      | across a network   | "OrderSummary" cannot be reached for an event                   |
      | across a network   | "OrderSummary" does not answer before its deadline for an event |

  @handler_failure
  @C-1718
  Scenario Outline: Only a resume ends it, and streams that were stopped before it no longer count
    Given a projector "OrderSummary" of aggregate "order", suspended because it failed INTERNAL on the OrderPlaced events of 128 orders, "order-1" among them
    And <release>
    When an operator resumes "OrderSummary", and order "order-1" records OrderConfirmed
    Then it is handed the OrderPlaced event of "order-1" first, and <outcome>
    And it is handed nothing of the other 127

    Examples:
      | release                                   | outcome                                                                                    |
      | a corrected release runs                  | projects it and then OrderConfirmed, and that dead letter has left the DLQ                  |
      | the release that fails on them still runs | fails, with an alert, a new dead letter holding the event, and is not suspended            |
