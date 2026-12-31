Feature: Readiness - what an event handler reports: what is suspended, and whether it is disconnected
  An event handler (a projector, a policy, a reactor) that fails on an event
  leaves a dead letter, and is handed no later event of that stream until that
  one is handled (BUS-STUCK-001). A read model that lacks events must not look
  complete, so an operator can list the dead letters, and each handler reports
  what is suspended and whether the connection its events come over is down.
  None of these makes its process "not ready": one handler's trouble never
  stops the commands of the others. That a handler is behind is not reported:
  an operator has it caught up instead (catch_up.feature). See docs/design/bus-interface.md §2.3 and
  docs/design/readiness-admin.md.

  @MANAGE-SEE-001
  Rule: An operator can list the DLQ, and see for each handler what is suspended and whether it is disconnected

    "Nothing fails silently" holds only if someone can find what failed. A
    dead letter is its handler's, also where the target of a message it sent
    is at fault. What a dead letter holds: BUS-STUCK-003. Listing
    how handlers stand: readiness_admin.feature.

  @readiness
  @C-1138
  Scenario Outline: Whatever failed, the handler has one dead letter that says why
    Given <handler> of aggregate "order" that has handled everything else it was given
    And <failure>, for an event of order "0192a6b0-0000-7000-8000-000000000096"
    When an operator lists the DLQ, and asks how that handler stands
    Then there is one dead letter, which names the handler, holds the event, and gives the reason <reason>
    And the handler reports nothing suspended, and that it is connected
    And the process is still ready

    Examples:
      | handler                       | failure                                                                      | reason                                 |
      | the projector "OrderSummary"  | every one of the few tries failed UNAVAILABLE                                | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | the projector "OrderSummary"  | the event could not be decoded                                               | ANGZARR_REASON_PAYLOAD_UNDECODABLE     |
      | the policy "OrderToInventory" | it answered with a message it does not declare, which is a permanent failure | ANGZARR_REASON_UNDECLARED_OUTPUT       |
      | the policy "OrderToInventory" | it failed on the refusal of a command it sent                                | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | the policy "OrderToInventory" | the target of its command lost its race at every one of the few tries        | ANGZARR_REASON_RETRY_CAP_EXHAUSTED     |
      | the policy "OrderToInventory" | the target of its command failed on it for good                              | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | the reactor "ShipmentBooker"  | every one of the few tries failed UNAVAILABLE                                | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @readiness
  @C-2290
  Scenario: An operator sees since when a handler has been suspended
    Given a projector "OrderSummary" of aggregate "order", which angzarr suspended, all of it, at 10:00
    When an operator asks at 11:00 how "OrderSummary" stands
    Then it reports one suspension, of the whole handler, since 10:00

  @readiness
  @parked
  @C-1184
  Scenario: A handler suspended on one stream reports that stream and no other
    Given a projector "OrderSummary" of aggregate "order"
    And "OrderSummary" has a dead letter for an event of order "0192a6b0-0000-7000-8000-0000000000a3"
    And an operator suspended "OrderSummary" at order "0192a6b0-0000-7000-8000-0000000000a4"
    When an operator asks how "OrderSummary" stands
    Then it reports that it is suspended at order "0192a6b0-0000-7000-8000-0000000000a4" and nowhere else

  @readiness
  @C-1032
  Scenario Outline: The DLQ is listed whole, or for one handler or one stream
    Given the projector "OrderSummary" has a dead letter for order "order-1" and one for order "order-2", and the policy "OrderToInventory" one for order "order-1"
    When the operator lists the DLQ <for>
    Then the answer holds exactly <which>

    Examples:
      | for                          | which                       |
      | for every handler and stream | all three                   |
      | for "OrderSummary"           | the two of "OrderSummary"   |
      | for order "order-1"          | the two for order "order-1" |

  @readiness
  @C-1904
  Scenario: An operator who goes through the DLQ to the end has seen every dead letter
    Given a projector "OrderSummary" with 250 dead letters, and a policy "OrderToInventory" with one
    When an operator lists the DLQ, page after page to the last
    Then each of the 251 dead letters is answered once, with its handler

  @MANAGE-SEE-002
  Rule: Asking how the application stands changes nothing and starts nothing, however often it is done

    A monitoring tool looks every few seconds. If a look finished some work,
    nobody would know who had done it.

  @readiness
  @C-1501
  Scenario Outline: However often an operator looks, everything stays as it was
    Given a projector "OrderSummary" of aggregate "order" that angzarr has suspended, with a dead letter for each order that it failed on
    When an operator asks many times <look>
    Then every answer is the same
    And "OrderSummary" is handed no event, its dead letters are unchanged, and the suspension stands

    Examples:
      | look                                   |
      | for the dead letters of "OrderSummary" |
      | how "OrderSummary" stands              |

  @MANAGE-MEASURE-003
  Rule: For each handler, angzarr reports through OpenTelemetry how many events wait for it in the outbox, and how old the oldest of them is

    These events are still to be handled, and that happens by itself. Dead letters are
    counted apart (MANAGE-MEASURE-001): those have failed and need someone. An
    event is in one of the two, never in both. The age is counted from when the
    event was recorded. What a reading gives was looked up at the one before it, so the
    first after a start gives nothing, never a false 0; the scenarios mean a
    later one. Each copy of a program reports the whole, so the highest is
    right, not the sum. What was recorded before a handler was added does not
    wait in the outbox, and is not counted.

    Behind a broker nothing waits in the outbox. The age is then that of the
    oldest event that the copy was brought and has not handled, so that a stream
    that is held shows though all others get on. A copy knows only of what it
    was brought: after a restart the age is there again once the event is.

  @readiness
  @C-2483
  Scenario Outline: The measures say how many events wait for a handler, and how old the oldest is
    Given a policy "OrderToInventory" and a projector "OrderTotals", both of aggregate "order", and "OrderTotals" has handled everything
    And three events of order "order-1" wait for "OrderToInventory" <why>, the oldest recorded two hours ago and the next an hour ago
    When <what happens>, and the measures are read
    Then they report <count> for "OrderToInventory" in the outbox, the oldest <age> old, and none for "OrderTotals"
    And no root, id or word of a message is in them

    Examples:
      | why                        | what happens                                                      | count    | age         |
      | because its target is away | nothing changes                                                   | 3 events | two hours   |
      | because its target is away | the application crashes and is started again, with no event since | 3 events | two hours   |
      | because its target is away | the oldest is handled, and the next one's target is away          | 2 events | an hour     |
      | because it is suspended    | nothing changes                                                   | 3 events | two hours   |
      | because it is suspended    | the order was deleted ten minutes ago                             | 1 event  | ten minutes |

  @readiness
  @C-2484
  Scenario: What waits and what has failed for good are counted apart, and no event in both
    Given the projector "OrderSummary" of aggregate "order" has three events of order "order-1" to handle
    When it fails for good on the first of them, and the measures are read
    Then they report 2 events for "OrderSummary" in the outbox, and 1 dead letter
    When the dead letter is put back, and "OrderSummary" handles all three, and the measures are read
    Then they report no event for "OrderSummary" in the outbox, and no dead letter

  @readiness
  @C-2485
  Scenario: A store that does not answer holds up no other measure
    Given 3 events wait for the policy "OrderToInventory", as the measures have reported, the oldest two hours old
    When the store does not answer for an hour, and the measures are read
    Then all others are reported as always
    And 3 events are still reported for "OrderToInventory", the oldest three hours old

  @readiness
  @C-2486
  Scenario: If nobody collects the measures, nothing is looked up for them
    Given a platform that collects no measures
    When events wait for the projector "OrderSummary" for a day
    Then the store is not asked once how many they are

  @readiness
  @parked
  @C-2487
  Scenario Outline: Every copy of a program reports all that waits
    Given two copies of an application over one store, <store>, and 3 events that wait for the policy "OrderToInventory"
    When the measures of both are read
    Then each reports 3 events for "OrderToInventory", and the same age

    Examples:
      | store    |
      | Postgres |

  @readiness
  @C-2606
  Scenario: The measures say how old the oldest event is that waits behind a broker
    Given a policy "OrderToInventory" of aggregate "order" that is brought its events by a broker
    And the event of order "order-1" waits since its target is away, recorded an hour ago
    When "OrderToInventory" has handled the event of order "order-2", and the measures are read
    Then they report no event for "OrderToInventory" in the outbox, the oldest an hour old
    When the target is back and the event is handled, and the measures are read
    Then they report that none waits

  @MANAGE-MEASURE-004
  Rule: For each handler, angzarr reports through OpenTelemetry how many events came to it twice, and whether it skipped them or its work on them was thrown away

    Nothing is wrong with the odd one: a broker or a sender may repeat an
    event, and the handler knows it by its place in the stream. Many say that
    events are sent twice for nothing, or that copies of the handler get in each
    other's way. One that was skipped cost nearly nothing. If the work was
    thrown away, another copy was first and the handler's logic ran twice. An
    event that a broker brings only after the handler had read it from its source
    is skipped as well, and counts: the two cannot be told apart. What a broker drops itself
    is not seen here. An event that is given again because it failed, or
    since an operator asks, did not come twice.

  @readiness
  @parked
  @C-2488
  Scenario Outline: The measures say how many events came to a handler twice, and what became of them
    Given the projectors "OrderSummary" and "OrderTotals" of aggregate "order", fed over <event bus>, a broker, two copies of each
    When <what happens>, and the measures are read
    Then those of the copies together report 1 event for "OrderSummary" that came twice and was <outcome>, and none for "OrderTotals"
    And no root, id or word of a message is in them

    Examples:
      | event bus | what happens                                                          | outcome     |
      | NATS      | "OrderSummary" is brought an event that it has already handled        | skipped     |
      | NATS      | both copies of "OrderSummary" work on the same event, and both finish | thrown away |
      | RabbitMQ  | "OrderSummary" is brought an event that it has already handled        | skipped     |
      | RabbitMQ  | both copies of "OrderSummary" work on the same event, and both finish | thrown away |

  @readiness
  @C-2489
  Scenario Outline: An event that is given again for a reason did not come twice
    Given <handler> of aggregate "order"
    When <what happens>, and the measures are read
    Then they report no event that came twice for <handler>

    Examples:
      | handler                       | what happens                                                                        |
      | the projector "OrderSummary"  | it fails on an event in a way that can pass, and handles it at the second try       |
      | the projector "OrderSummary"  | a dead letter of it is put back, and it handles the event                           |
      | the projector "OrderSummary"  | an operator asks for it to be caught up while events of the same order are recorded |
      | the policy "OrderToInventory" | an event is recorded that is older than its start time                              |

  @BUS-RUN-003
  Rule: When a handler's connection to another process fails, angzarr makes it again until it succeeds, whatever the cause

    No platform has to write the loop. A refused credential is tried again too,
    for a login service can fail and mend like anything else (proposed).

  @readiness @remote_source
  @parked
  @C-1523
  Scenario Outline: A dropped connection is made again, and is reported until it is
    Given <handler> of aggregate "order", running <handler runs>, fed over <event bus>, and connected
    When the connection drops, and <trouble>
    Then its runtime tries again with a growing delay, its platform doing nothing, an alert raised at every try that fails once the few quick ones are spent
    And it reports disconnected, and no dead letter is written
    When the cause is gone
    Then the handler is connected, reports no condition, and is handed the next event recorded for an order

    Examples:
      | handler                      | handler runs       | event bus          | trouble                       |
      | the projector "OrderArchive" | in another process | the in-process bus | cannot be made for a while    |
      | the projector "OrderSummary" | beside the store   | NATS               | cannot be made for a while    |
      | the projector "OrderSummary" | beside the store   | RabbitMQ           | cannot be made for a while    |
      | the projector "OrderArchive" | in another process | the in-process bus | is refused for its credential |
