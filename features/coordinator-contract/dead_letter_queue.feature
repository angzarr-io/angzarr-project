Feature: The dead letter queue - what a handler failed on, until it is given again
  A dead letter is an event that a handler failed on, or whose messages could
  not all be taken, a delete among them. Mostly it holds up what follows it in its
  stream; one left by a message to a stream that is over does not
  (BUS-STUCK-008). The dead letter queue (DLQ) belongs to the
  bus: angzarr's own lists it, puts dead letters back and throws one out, and a
  broker's is managed by the broker's tools. A client's command or fact is never on it
  (AGG-FAIL-001). See docs/design/dead-letters.md.

  Background:
    Given a runtime whose DLQ holds these dead letters:
      | id | handler                       | holds                                    | reason                                 |
      | 7  | the policy "OrderToInventory" | the OrderPlaced event of order "order-3" | ANGZARR_REASON_HANDLER_UNAVAILABLE     |
      | 8  | the projector "OrderSummary"  | the OrderPlaced event of order "order-1" | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @C-1030
  Scenario Outline: A request that names nothing to put back, or a page that cannot be, is refused
    When the operator <asks>
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID and arg field "<field>"
    And nothing is put back

    Examples:
      | asks                                                       | field      |
      | lists the DLQ with the page token "garbage"                | page_token |
      | puts back, naming no dead letter, no handler and no stream | which      |

  @C-1031
  Scenario Outline: While the store of the handler's records is away, its dead letters are neither shown nor put back
    Given the store, <store>, that keeps the records of "OrderSummary" cannot be reached
    When the operator <asks>
    Then the call fails UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE

    Examples:
      | store  | asks                                     |
      | SQLite | lists the dead letters of "OrderSummary" |
      | SQLite | puts back dead letter 8                  |
      | SQLite | throws out dead letter 8                 |

  # C-1154 (a caller not allowed to manage the DLQ, refused) is retired:
  # angzarr does not check who asks. Whoever runs the application puts that
  # check in front.

  @BUS-STUCK-003
  Rule: A dead letter alerts an operator, and holds through a restart the event or the delete that failed, its handler, how often it crashed, when, and why; it leaves the DLQ as soon as its event is given again, and an event that then fails for good leaves a new one

    An event that is given again is like any other, whatever has it given again
    (BUS-STUCK-009): nothing is added up from one dead letter to the next. When
    and why are those of the failure that put it on the DLQ. How often says how
    many crashes were counted before that: as many as the platform sets where a
    crash put it there, and for a permanent failure mostly none (C-2622). It leaves
    the DLQ in one write with the note that it is still to be handled, so it
    is never on neither: C-2620. Nothing groups or holds back an alert:
    monitoring does that. The cost: while a bug lasts, each new event of such a
    stream makes a new dead letter and a new alert. A dead letter goes with its
    stream when that is deleted (C-1347), and an operator can throw one out:
    MANAGE-DISCARD-001.

  @C-0802
  Scenario Outline: A dead letter holds exactly what failed
    Given <handler> <failure>
    When the operator lists the DLQ
    Then one dead letter of <handler> holds <what>

    Examples:
      | handler                       | failure                                                                                                                           | what                                                                |
      | the policy "OrderToInventory" | failed on the OrderPlaced event at sequence 4 of order "order-1"                                                                  | that event as it was recorded, with order "order-1" and sequence 4  |
      | the policy "OrderToInventory" | failed on the delete of order "order-2", at sequence 3                                                                            | that delete as it was recorded, with order "order-2" and sequence 3 |
      | the policy "OrderToInventory" | sent, for the OrderCancelled event at sequence 5 of order "order-1", a delete of "inventory" "inv-8", whose process cannot delete | that OrderCancelled event, with order "order-1" and sequence 5      |
      | the projector "OrderSummary"  | failed on the OrderPlaced event at sequence 4 of order "order-1"                                                                  | that event as it was recorded, with order "order-1" and sequence 4  |
      | the reactor "ShipmentBooker"  | failed on the OrderPlaced event at sequence 4 of order "order-1"                                                                  | that event as it was recorded, with order "order-1" and sequence 4  |

  @C-0673
  Scenario: A dead letter gives the logic's own code and args as the reason, never rendered text
    # Decision 14.37: text is rendered only where it is displayed, from a
    # catalog keyed by the code.
    Given a policy "OrderFulfillment" that fails on every OrderCreated event with its own code INVENTORY_UNAVAILABLE and arg sku "sku-1", and logs "inventory service down" for itself
    When order "order-1" records an OrderCreated event
    Then the reason of the dead letter is INVENTORY_UNAVAILABLE with arg sku "sku-1"
    And no field of the dead letter carries the text "inventory service down"

  @C-1155
  Scenario Outline: An event that fails for good again leaves a new dead letter, and nothing of the old one
    Given dead letter 11 holds an event on which <handler> failed for good with its own code LEDGER_MISMATCH
    And <handler> now fails on that event for good with its own code LEDGER_CLOSED
    When the operator puts back dead letter 11
    Then dead letter 11 is gone, and one new dead letter holds that event, with reason LEDGER_CLOSED and when that was
    And an alert is raised, and no other dead letter holds that event

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @C-2621
  Scenario Outline: The crashes of an event count from nothing once it is given again
    Given the projector "OrderSummary", set to three crashes, and dead letter 11, which holds the OrderPlaced event of order "order-1" after three crashes
    And "OrderSummary" still crashes on it each time
    When <what has it given again>
    Then dead letter 11 is gone, and the event is tried again after a pause each time it crashes
    And after three crashes one new dead letter holds it, which says that it crashed three times, and an alert is raised

    Examples:
      | what has it given again                |
      | the operator puts dead letter 11 back  |
      | order "order-1" records OrderConfirmed |

  @C-2622
  Scenario Outline: A dead letter says how often its event had crashed before it was given up
    Given the projector "OrderSummary", set to three crashes, which <what happened> on the OrderPlaced event of order "order-1"
    When the operator lists the DLQ
    Then the dead letter of that event says that it crashed <how often>, and why it was given up: <why>

    Examples:
      | what happened                                                | how often   | why             |
      | crashed three times                                          | three times | the crash       |
      | crashed twice, and then failed for good with LEDGER_MISMATCH | twice       | LEDGER_MISMATCH |
      | failed for good with LEDGER_MISMATCH at the first try        | never       | LEDGER_MISMATCH |

  @catch_up @event_receiver
  @C-1477
  Scenario Outline: A restart keeps a dead letter, and tries nothing by itself
    Given <handler> of aggregate "order" has handled the events at sequences 0 to 2 of order "order-2"
    And it <failed> on the event at sequence 3, and a dead letter was saved
    When the coordinator crashes and restarts
    Then <handler> is handed nothing of that order, and the dead letter still holds the event and its reason <reason>
    When <handler> can handle it, and that order records an event at sequence 4
    Then <handler> is handed the events at sequences 3 and 4 of it, in that order, and the dead letter has left the DLQ

    Examples:
      | handler                       | failed                                       | reason                                 |
      | the projector "OrderSummary"  | crashed as often as its platform sets        | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | the projector "OrderSummary"  | failed for good with its own LEDGER_MISMATCH | LEDGER_MISMATCH                        |
      | the policy "OrderToInventory" | crashed as often as its platform sets        | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | the reactor "ShipmentBooker"  | crashed as often as its platform sets        | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @MANAGE-REPLAY-001
  Rule: An operator can have one dead letter, or all those of one handler or of one stream, put back on the bus: each leaves the DLQ at once, and its event is given and tried again as any other

    Those of one stream are the dead letters of that stream's events, of
    whichever handler. The operator is answered at once, for each: that it is put
    back, or that it is not, and why (C-1153). So the answer does not say whether a
    repair helped: whoever wants to know looks at the DLQ afterwards.
    What the stream recorded after the event waits behind it, and follows once it is
    handled, with no further event of the stream (C-1159). A failure that can pass
    is tried until it is handled (C-2618), and for a suspended handler the event
    waits as any other (C-1180, C-2623).
    An ingester's fact goes back to its place in the ingester's buffer, in the write
    that takes its dead letter away, since nothing else holds it (C-2624). An event
    that its handler went on past (BUS-STUCK-008) is given without those after it, and
    holds up nothing this time either (C-2504, C-2626).

  @C-1900
  Scenario Outline: Many dead letters are put back by one act, and the operator is told of each
    Given these further dead letters, each for an OrderPlaced event that was followed by OrderConfirmed:
      | id | handler                     | order     |
      | 21 | the projector "OrderBoard"  | "order-2" |
      | 22 | the projector "OrderBoard"  | "order-3" |
      | 23 | the projector "OrderTotals" | "order-2" |
    And every one of these events can be handled now, but that of order "order-3"
    When the operator puts back <which>
    Then the operator is told that <put back> are put back, and these are gone from the DLQ
    And each handler that can handle its event is then given OrderConfirmed of that order, once, though that order records nothing more
    And <left> of these events

    Examples:
      | which                               | put back  | left                         |
      | all dead letters of "OrderBoard"    | 21 and 22 | a new dead letter holds one  |
      | all dead letters of order "order-2" | 21 and 23 | no dead letter holds any     |

  @C-2310
  Scenario: What waited behind an event that was put back fails for itself
    Given the projector "OrderBoard" failed on the OrderPlaced event of order "order-2", which left dead letter 21
    And that order recorded OrderConfirmed and then OrderShipped after it
    And "OrderBoard" can handle OrderPlaced now, but fails for good on OrderConfirmed
    When the operator puts back dead letter 21
    Then "OrderBoard" handles OrderPlaced
    And one new dead letter of "OrderBoard" holds the OrderConfirmed event of that order, and OrderShipped is not given to it

  @C-2620
  Scenario Outline: An event that has left the DLQ to be given again is not lost in a crash
    Given <handler> of aggregate "order", and dead letter 21, which holds the last event of order "order-1"
    And <handler> can handle it now
    When the operator puts back dead letter 21, and the application crashes before <handler> is given the event
    And the application starts again, and order "order-1" records nothing more
    Then <handler> handles that event

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @delivery_configurations
  @parked
  @C-2625
  Scenario Outline: Nor is it lost where another program holds the event and the broker has it no more
    Given the projector "OrderArchive" of aggregate "order", in a program of its own with a store of its own, fed over <event bus>, a broker
    And dead letter 21 of "OrderArchive" holds the last event of order "order-1", which the broker holds no more
    And "OrderArchive" can handle it now
    When the operator puts back dead letter 21, and the program of "OrderArchive" crashes before it is given the event, and starts again
    Then "OrderArchive" handles that event

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @MANAGE-DISCARD-001
  Rule: An operator may throw out a dead letter

    The entry and its alert go, and nothing else changes. It is an explicit
    choice, one dead letter at a time. It clears the queue and mends nothing:
    the event stays in its stream, and whatever waited behind it goes on
    waiting until a release copes with the event. Nobody can have a
    handler pass over an event (BUS-STUCK-001). An ingester's fact is in no
    stream yet and is lost with it: C-2595. One that its feed waits for is lost
    only if the operator says so: C-2520 and C-2599. Where nothing
    waits behind it (BUS-STUCK-008), only the notice is gone. The measures
    then count it no longer (MANAGE-MEASURE-001).

  @C-2508
  Scenario Outline: A dead letter that is thrown out is gone, and what waited goes on waiting
    Given <the dead letter>
    When the operator throws out dead letter 31
    Then dead letter 31 and its alert are gone, order "order-1" is as it was, and nothing is handed to any handler
    And once order "order-1" records OrderShipped, <what follows>

    Examples:
      | the dead letter                                                                                                                                          | what follows                                                                                                 |
      | the policy "OrderToInventory" still fails on the OrderPlaced event of order "order-1", which left dead letter 31                                         | "OrderToInventory" is handed OrderPlaced again and not OrderShipped, and a new dead letter holds OrderPlaced |
      | the policy "OrderToInventory" had answered the OrderPlaced event of order "order-1" with a command to a stream that was ended, which left dead letter 31 | "OrderToInventory" is handed OrderShipped, and OrderPlaced is on no dead letter                              |

  @MANAGE-MEASURE-001
  Rule: For each handler, angzarr reports through OpenTelemetry how many dead letters it has, how old the oldest is, and whether it is suspended

    A missed alert then still shows. The measures go out on the meter that
    the platform hands in, and are looked up as those of the outbox are
    (MANAGE-MEASURE-003), under names of their own. A dead letter's age is
    counted from when it was written, so an event that is given again and fails
    for good again begins anew.

  @C-2250
  Scenario Outline: The measures say how many dead letters each handler has, and how old the oldest is
    Given the projector "OrderBoard" has one dead letter from <first> ago and one from <second> ago, and the projector "OrderTotals" none
    When <what happens>, and the measures are read
    Then they report <count> of "OrderBoard", the oldest <age> old, and 0 of "OrderTotals"

    Examples:
      | first     | second       | what happens                              | count          | age          |
      | two hours | half an hour | nothing changes                           | 2 dead letters | two hours    |
      | two hours | half an hour | the older of them is put back and handled | 1 dead letter  | half an hour |

  @parked
  @C-2411
  Scenario Outline: The measures say whether a handler is suspended
    Given angzarr suspended the projector "OrderBoard", and <since then>
    When the measures are read
    Then they say that "OrderBoard" is <standing>, and that "OrderTotals" is not suspended

    Examples:
      | since then                 | standing      |
      | nobody has resumed it      | suspended     |
      | an operator has resumed it | not suspended |

  @MANAGE-ANSWER-001
  Rule: Every act is answered with what it did, and logged; one that is mistaken, or finds nothing to act on, changes nothing and says why

    A mistyped name must not look like success, and an act done already is
    not done twice. More acts that change nothing: C-1030, C-1180, C-1183.

  @C-1029
  Scenario Outline: An act on what is not on the DLQ is NOT_FOUND
    Given <which>
    When the operator <act> dead letter <id>
    Then the call fails NOT_FOUND with reason ANGZARR_REASON_DEAD_LETTER_NOT_FOUND and arg id "<id>"
    And nothing is handed to any handler

    Examples:
      | which                                                                              | act        | id |
      | there never was a dead letter 99                                                   | puts back  | 99 |
      | "OrderSummary" has since been given the event of dead letter 8, which so left the DLQ | puts back  | 8  |
      | there never was a dead letter 99                                                   | throws out | 99 |
      | dead letter 8 was thrown out before                                                | puts back  | 8  |

  @C-1153
  Scenario: A dead letter whose handler no longer runs is not tried, and the operator is told so
    Given dead letter 10 holds an event the projector "OrderArchive" failed on
    And no running component is the projector "OrderArchive"
    When the operator puts back dead letter 10
    Then the operator is told that it is not put back, with reason ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN with arg component "OrderArchive" and arg component_kind "COMPONENT_KIND_PROJECTOR"
    And nothing is delivered, and dead letter 10 is as it was

  @C-1903
  Scenario Outline: An act, done or not, is answered and leaves one line in the log
    Given angzarr suspended the projector "OrderBoard", whose corrected release runs
    When the operator <act>
    Then the operator is told <answer>
    And the log holds one line for it, which names the act, what it was asked for, and that outcome

    Examples:
      | act                                                         | answer                     |
      | puts back dead letter 8                                     | that it is put back        |
      | throws out dead letter 8                                    | that it is gone            |
      | puts back all dead letters of "OrderTotals", which has none | that it has none           |
      | resumes "OrderBoard"                                        | that it goes on            |
      | resumes "OrderSummary"                                      | that it is not suspended   |
