Feature: The dead letter queue - what a handler failed on, until it is handled
  A dead letter is an event that a handler failed on, or whose messages could
  not all be taken, a delete among them. Mostly it holds up what follows it in its
  stream; one left by a message to a stream that is over does not
  (BUS-STUCK-008). The dead letter queue (DLQ) belongs to the
  bus: angzarr's own lists it, puts dead letters back and throws one out, and a
  broker's is managed by the broker's tools. A client's command or fact is never on it
  (AGG-FAIL-001). See docs/design/dead-letters.md.

  Background:
    Given a runtime whose DLQ holds these dead letters:
      | id | handler                       | holds                                    | latest reason                          |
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
  Rule: A dead letter alerts an operator, and holds through a restart the event or the delete that failed, its handler, how often it failed, and why, the first time and the latest; the same one failing again counts on the same dead letter, which leaves the DLQ by itself once it is handled

    The first cause is often the one to repair, and the latest shows whether
    a repair helped. Nothing groups or holds back an alert: monitoring does
    that. How often counts the crashes and the
    failures for good, not what failed in passing. angzarr itself takes one off when it is
    handled, by whatever way (C-1159, C-1726), or its stream is deleted
    (C-1347). An operator can throw one out: MANAGE-DISCARD-001.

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
  Scenario Outline: The same event failing again counts on the same dead letter, which says why it failed first and last
    Given dead letter 11 holds an event on which <handler> failed once, for good, with its own code LEDGER_MISMATCH
    And <handler> now fails on that event for good with its own code LEDGER_CLOSED
    When the operator puts back dead letter 11
    Then the operator is told that it failed again, with reason LEDGER_CLOSED, and an alert is raised
    And dead letter 11 says that it failed twice, first for LEDGER_MISMATCH and latest for LEDGER_CLOSED, and when each was
    And no other dead letter holds that event

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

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
  Rule: An operator can have one dead letter, or all those of one handler or of one stream, put back on the bus: the handler is given the event once more, and the operator is told what became of it

    Those of one stream are the dead letters of that stream's events, of
    whichever handler.
    What the stream recorded after it waits behind it, and follows once it is
    handled, with no further event of the stream (C-1159). The operator is
    answered before that: a long stream holds up neither the answer nor the
    next dead letter. What is told of one that fails again: C-1155; while
    its handler is suspended: C-1905.

  @C-1900
  Scenario Outline: Many dead letters are put back by one act, and the operator is told of each
    Given these further dead letters, each for an OrderPlaced event that was followed by OrderConfirmed:
      | id | handler                     | order     |
      | 21 | the projector "OrderBoard"  | "order-2" |
      | 22 | the projector "OrderBoard"  | "order-3" |
      | 23 | the projector "OrderTotals" | "order-2" |
    And every one of these events can be handled now, but that of order "order-3"
    When the operator puts back <which>
    Then the operator is told that <told>
    And each handler whose event was handled is then given OrderConfirmed of that order, once, though that order records nothing more
    And no other dead letter is put back, and of these only those handled have left the DLQ

    Examples:
      | which                               | told                                              |
      | all dead letters of "OrderBoard"    | 21 was handled, and that 22 failed again, and why |
      | all dead letters of order "order-2" | 21 was handled, and that 23 was handled           |

  @C-2310
  Scenario: A dead letter counts as handled though the handler fails on what waited behind it
    Given the projector "OrderBoard" failed on the OrderPlaced event of order "order-2", which left dead letter 21
    And that order recorded OrderConfirmed and then OrderShipped after it
    And "OrderBoard" can handle OrderPlaced now, but fails for good on OrderConfirmed
    When the operator puts back dead letter 21
    Then the operator is told that 21 was handled
    And one new dead letter of "OrderBoard" holds the OrderConfirmed event of that order, and OrderShipped is not given to it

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
    counted from when it was written, so failing again does not make it
    younger (proposed).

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
      | "OrderSummary" has since handled the event of dead letter 8, which so left the DLQ | puts back  | 8  |
      | there never was a dead letter 99                                                   | throws out | 99 |
      | dead letter 8 was thrown out before                                                | puts back  | 8  |

  @C-1153
  Scenario: A dead letter whose handler no longer runs is not tried, and the operator is told so
    Given dead letter 10 holds an event the projector "OrderArchive" failed on
    And no running component is the projector "OrderArchive"
    When the operator puts back dead letter 10
    Then the operator is told that it failed, with reason ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN with arg component "OrderArchive" and arg component_kind "COMPONENT_KIND_PROJECTOR"
    And nothing is delivered, and dead letter 10 is as it was

  @C-1903
  Scenario Outline: An act, done or not, is answered and leaves one line in the log
    Given "OrderSummary" can handle the event of dead letter 8 now
    And angzarr suspended the projector "OrderBoard", whose corrected release runs
    When the operator <act>
    Then the operator is told <answer>
    And the log holds one line for it, which names the act, what it was asked for, and that outcome

    Examples:
      | act                                                         | answer                     |
      | puts back dead letter 8                                     | that the event was handled |
      | throws out dead letter 8                                    | that it is gone            |
      | puts back all dead letters of "OrderTotals", which has none | that it has none           |
      | resumes "OrderBoard"                                        | that it goes on            |
      | resumes "OrderSummary"                                      | that it is not suspended   |
