Feature: Runtime health - restart for what a restart mends, drain for what it does not
  A runtime tells whoever probes it two things apart (decision 14.164):
  its liveness, whether a restart would mend it, and its readiness,
  whether it should be sent calls now. Its overall status is down when
  either is. A restart brings back no dependency, so a missing descriptor
  drains the runtime and never restarts it; only a
  store connection lost for good, or a writer of its own wedged, asks for a
  restart. A store's failure never drains the runtime: store_failure.feature.
  Nor do a component's own conditions: one handler in trouble must not stop
  every command. The runtime's own conditions are reported beside its
  components'. See
  docs/design/health.md.

  @C-1185
  Scenario: A runtime not yet started is alive but not ready
    Given a runtime that has bound its listener and has not yet started
    When its health is asked
    Then its liveness is serving
    And its readiness and its overall status are not serving
    And its runtime readiness reports starting

  @parked
  @C-1186
  Scenario: A started runtime is ready
    Given a runtime that has started, with no condition of its own
    When its health is asked
    Then its liveness, its readiness and its overall status are serving
    And its runtime readiness reports no condition

  @C-2294
  Scenario Outline: A store in trouble never makes the runtime unready
    Given a started runtime whose store, <store>, <trouble>
    When its health is asked
    Then its readiness is serving, and its liveness is <liveness>

    Examples:
      | store  | trouble                 | liveness    |
      | SQLite | is full                 | serving     |
      | SQLite | is damaged              | serving     |
      | SQLite | is lost until a restart | not serving |

  @parked
  @C-1195
  Scenario: A stuck handler never drains the runtime
    # One handler in trouble must not stop every command (decision 14.164).
    Given a projector "OrderSummary" of aggregate "order"
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-0000000000b1", which was dead-lettered
    When a command for aggregate "order" is sent
    Then the command is answered
    And the runtime's readiness is serving

  @parked
  @C-1197
  Scenario: A missing descriptor drains the coordinator and never restarts it
    Given a coordinator whose business process has not answered Describe
    When its health is asked
    Then its readiness and its overall status are not serving
    And its liveness is serving
    And its runtime readiness reports unregistered

  @parked
  @C-1198
  Scenario: An unreachable upcaster sidecar makes nothing unready
    Given a coordinator whose configured upcaster sidecar cannot be reached
    When its health is asked
    Then its liveness, its readiness and its overall status are serving
    And its runtime readiness reports the upcaster unavailable

  @C-2560
  Scenario Outline: Business logic that hangs in a process of its own is given no work until it answers again
    # [proposed] Nothing else would say so: its connection stays open, and every
    # command would run out its time. The question, and how often it may go
    # unanswered, are those that a child is asked (docs/design/child-protocol.md,
    # section 8).
    Given a coordinator, ready, whose business logic runs in a process that something else started
    When that process <fails>, for as many health checks in a row as the failure threshold says
    Then the coordinator is not ready, and still alive, and an alert is raised
    And a command for its aggregate is answered "try again", without reaching the process
    When the process answers that it is well
    Then the coordinator is ready, and a command is handled by that same process

    Examples:
      | fails                                |
      | does not answer its health check     |
      | answers that only a restart helps it |

  @C-2561
  Scenario Outline: Whoever runs a process that hangs is told so, and restarts it
    # [proposed] angzarr stops no process that something else runs. Kubernetes asks
    # the coordinator, with the liveness probe of the process's own container.
    Given a coordinator beside <process>, which something else started
    When the coordinator is asked whether that process hangs, and the process <state>
    Then it says <answer>

    Examples:
      | process            | state                                                        | answer |
      | the business logic | answers its health checks                                    | no     |
      | the business logic | has not come up yet, or has ended                            | no     |
      | the business logic | failed as many health checks in a row as the threshold says  | yes    |
      | the business logic | takes connections from its start on, and has never answered  | yes    |
      | the upcaster       | answers its health checks                                    | no     |
      | the upcaster       | has not come up yet, or has ended                            | no     |
      | the upcaster       | failed as many health checks in a row as the threshold says  | yes    |

  @C-2562
  Scenario: Business logic that takes long over one command does not hang
    # [proposed] Only the health check says that it hangs. A restart would lose the
    # work, and the next try would be cut off again.
    Given a coordinator, ready, whose business logic runs in a process that something else started
    When one command keeps that logic busy for longer than as many health checks as the failure threshold says
    Then the process answers each of these checks
    And the coordinator is ready, and says that the process does not hang

  @C-2563
  Scenario: An upcaster that hangs is an upcaster that is away
    # [proposed]
    Given a coordinator, ready, whose upcaster runs in a process that something else started
    When that process does not answer as many health checks in a row as the failure threshold says
    Then the coordinator is ready, and says that its upcaster is away, and one alert is raised
    When the process answers that it is well
    Then the upcaster is asked again, with no restart

  # C-1200 (the runtime's own readiness, asked for and watched) is retired: no
  # call watches a readiness. It is asked for: C-1186.

  @BUS-RUN-002
  Rule: When its platform stops it, the bus works for the time given, and then cuts off what still runs

    A stop must end on time, however many streams are left. Work cut off is an
    interruption, not a failure: it leaves no dead letter, and is
    done again at the next start: BUS-RUN-005.

  @C-1504
  Scenario Outline: A stop ends on time, and what it cut off is done at the next start
    Given a runtime whose projector "OrderSummary", fed over <event bus>, is handling an event of order "order-1", the next event of that order waiting and each taking a second, and an event of order "order-2", which it does not finish though its deadline is an hour away, and has events of fifty thousand others still waiting
    When its platform asks it to stop <time>
    Then "OrderSummary" <finished>, and what still runs at the end of that time is cut off
    And the stop ends within that time or, asked at once, within seconds
    And no dead letter is written and no alert is raised
    When the runtime starts again, and none of the orders records anything more
    Then "OrderSummary" is handed what it had not handled of every order, each order's in sequence
    And it is not handed again an event it had handled

    Examples:
      | event bus          | time               | finished                                   |
      | the in-process bus | within ten seconds | has handled the event of order "order-1" in hand |
      | the in-process bus | at once            | has handled none of these events           |

  @BUS-RUN-005
  Rule: What a stop or a crash cuts off is given again by itself, at the program's next start or with its stream's next event, or sooner by another copy on a shared database

    With each event a note is saved for each handler of the program that follows
    the aggregate, and for the broker if its events go to one: this one has not
    had the event yet (STORE-KEEP-002). It goes once that one has handled the
    event, or has it as a dead letter, or the broker has taken it. A start gives
    each what it has notes for, and what was a dead letter and is being given again (C-2633),
    the earliest event first, and nobody waits for
    another. So a delete and an end are told too, though no event follows them.
    An event whose handler ends the whole program is given again as well, and the
    program goes down at every start until a corrected release runs: C-1715. Logic that may
    do this belongs in a process of its own, and keeps its notes there: C-2469.
    A copy that is gone for good starts no more. So on a shared database, a server's, which
    other copies of the program may use, a copy that stands looks for what waits, every ten
    seconds, and takes up what it finds unchanged at its second look, what was a dead letter
    and is being given again included: C-2596, C-2636. A dead
    letter that rests, and what waits behind one, is not tried by that. A program that is alone on its store looks for nothing.
    Not brought by a start:
    - to a handler that was added later, what was recorded before: BUS-RUN-001;
    - to a handler that is fed by another program, what it was never given: its broker keeps
    that and brings it, and without one it waits as BUS-RUN-001 says;
    - what a catch-up had still to give when it was cut off: the operator asks again;
    - what was cut off before the release that brought these notes: one catch-up
    after that update brings it.
    The notes of a handler that is taken out of the program stay until their stream is
    deleted, and nobody reads them unless it comes back under its name.
    A store belongs to one program and its copies, and a SQLite file to one copy at a time
    (proposed). Two different programs on one store are not supported: the one
    that records an event notes it for its own handlers alone, and no start tells a handler of the
    other. A store that is opened after the start is looked at as it opens (proposed).

  @runtime_health
  @C-1541
  Scenario Outline: After a crash between an event and its listener, the next start brings the event, with no further one
    Given a runtime whose event bus is <event bus>, and <listener>
    And the runtime crashed at the very moment that order "order-1" had recorded OrderPlaced, before it did anything more
    When the runtime starts again, and order "order-1" records nothing more
    Then <outcome> OrderPlaced, once

    Examples:
      | event bus          | listener                                                                                | outcome                                                    |
      | the in-process bus | a projector "OrderSummary" of aggregate "order", beside the store                       | "OrderSummary" is handed                                   |
      | the in-process bus | a policy "OrderToInventory" of aggregate "order", beside the store                      | "OrderToInventory" is handed                               |
      | the in-process bus | a reactor "ShipmentBooker" of aggregate "order", beside the store, which has not booked | "ShipmentBooker" is asked for its verdict, and then handed |

    Examples:
      | event bus | listener                                   | outcome             |
      | NATS      | that bus, a broker, is itself the listener | that broker is sent |
      | RabbitMQ  | that bus, a broker, is itself the listener | that broker is sent |

  @runtime_health
  @C-1548
  Scenario Outline: When a stream was <over> just before a crash, its handlers are told at the next start
    Given a projector "OrderSummary" of aggregate "order", which has handled every other event of order "order-1"
    And order "order-1" was <over>, and the runtime crashed before telling "OrderSummary"
    When the runtime starts again, and no operator asks for anything
    Then "OrderSummary" is told, once, that order "order-1" was <over>

    Examples:
      | over    |
      | deleted |
      | ended   |

  @runtime_health
  @C-2596
  Scenario Outline: What a copy that is gone for good left for a handler is handled by the copy that stands
    # A pod is moved to another machine, and a quiet stream has no next event.
    Given two copies of an application over one shared database, with <handler> of aggregate "order"
    And one of them had recorded OrderPlaced of order "order-1", and was gone for good before it did anything more
    When neither copy is started, and order "order-1" records nothing more
    Then <handler> handles OrderPlaced once, in the copy that stands

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @runtime_health @handler_failure
  @C-2636
  Scenario: An event put back by a copy that is gone for good is handled by the copy that stands
    Given two copies of an application over one shared database, and a dead letter of the projector "OrderSummary", which holds the last event of order "order-1"
    And "OrderSummary" can handle it now
    When the operator puts the dead letter back at one copy, which is gone for good before it tries the event
    And the other copy is not started again, and order "order-1" records nothing more
    Then "OrderSummary" handles the event once, in the copy that stands

  @runtime_health @handler_failure
  @C-2468
  Scenario Outline: What an earlier run left behind a failed event is given at the next start, the failed one first
    # A quiet order that a corrected release can handle goes on without an operator.
    Given an earlier run in which <handler> of aggregate "order" failed on the event at sequence 5 of order "order-1", which is a dead letter, and the events at sequences 6 and 7 wait behind it
    When the runtime starts again, <handler> <can or cannot>, and the order records nothing more
    Then <handler> is handed <events>, in that order, each once
    And the dead letter of the event at sequence 5 <dead letter>

    Examples:
      | handler                       | can or cannot                 | events                             | dead letter                                 |
      | the projector "OrderSummary"  | being able to handle it now   | the events at sequences 5, 6 and 7 | has left the DLQ                            |
      | the policy "OrderToInventory" | being able to handle it now   | the events at sequences 5, 6 and 7 | has left the DLQ                            |
      | the reactor "ShipmentBooker"  | being able to handle it now   | the events at sequences 5, 6 and 7 | has left the DLQ                            |
      | the projector "OrderSummary"  | failing on it again, for good | the event at sequence 5 alone      | is gone, a new one holds it, with an alert  |

  @runtime_health @handler_failure
  @C-2637
  Scenario Outline: A start tries nothing again that has failed since that start
    # [proposed] The look for what an earlier run left takes time, and events are handled
    # meanwhile. Without this, such a failure would be tried and alerted twice.
    Given <handler> of aggregate "order", whose program has started, and has yet to look for what an earlier run left
    And order "order-1" has recorded two events before <handler> is handed the first, on which it fails for good, which leaves a dead letter
    When the program looks for what an earlier run left
    Then <handler> has been handed the first event once, and the second not at all
    And the dead letter is as it was, and one alert has been raised

    Examples:
      | handler                       |
      | the projector "OrderSummary"  |
      | the policy "OrderToInventory" |
      | the reactor "ShipmentBooker"  |

  @runtime_health @handler_failure
  @parked
  @C-2469
  Scenario Outline: Logic that ends its process takes nothing else down, if that process is its own
    Given a projector "OrderSummary" of aggregate "order", set to three crashes, running <logic runs>, whose logic ends that process at the OrderPlaced event of order "order-1"
    When order "order-1" records OrderPlaced, while no other event is open there
    Then "OrderSummary" is handed it three times in all, and then one dead letter holds it, and an alert is raised
    And meanwhile the application answers commands, and its other handlers go on
    When order "order-2" records OrderPlaced
    Then "OrderSummary" projects it
    When the application is started again, and order "order-1" records nothing more
    Then "OrderSummary" is handed nothing of order "order-1"

    Examples:
      | logic runs                                        |
      | in a child process                                |
      | in a process of its own that the platform started |

  @BUS-RUN-006
  Rule: However many streams wait at a start, the program takes calls, and a new event waits behind no more than 256 of them

    Each handler takes up its own streams, 256 at a time. Once each of these has had
    a turn, however that ended (the handler was given what it takes at once, mostly
    one event), those with more to give have their next, and new streams take the
    places of the others [proposed]. So a handler that is slow, or whose target is away, holds up no
    other. A new event whose own stream has earlier ones waiting comes after these,
    and each of them has a turn of its own, behind at most 256 others [proposed].
    Between streams there is no order. The bound is for a start: after an
    outage in a running program all that waited is taken up again.

  @runtime_health
  @C-2470
  Scenario Outline: A start with <waiting> orders waiting takes a command at once, and hands on its event soon
    Given a runtime whose event bus is <event bus>, and a projector "OrderSummary" of aggregate "order" that handles one event at a time
    And a crash left an event for it in each of <waiting> orders
    When the runtime starts again, and a client places a further order while they wait
    Then the client is answered before "OrderSummary" has handled them all
    And "OrderSummary" is handed the event of the further order after at most 256 of those that waited
    And in the end it has handled the event of each of the <waiting> orders once

    Examples:
      | event bus          | waiting |
      | the in-process bus | 10,000  |

  @runtime_health
  @C-2471
  Scenario Outline: A handler that cannot go on at a start holds up no other
    Given a policy "OrderToInventory" and a projector "OrderSummary", both of aggregate "order", and a crash that left an event for both in each of 1,000 orders
    And "OrderToInventory" sends "inventory" a command for each, and <trouble>
    When the runtime starts again
    Then "OrderSummary" is handed the event of every one of these orders meanwhile
    And "OrderToInventory" goes on by itself with all of them once <over>

    Examples:
      | trouble                                            | over                       |
      | "inventory" cannot be reached                      | "inventory" can be reached |
      | "inventory" takes long to answer the first of them | it has answered            |

  @runtime_health
  @C-2476
  Scenario: A start gives a stream only to the handlers that have something to handle there
    Given projectors "OrderSummary", "OrderBoard" and "OrderArchive" of aggregate "order", and order "order-1" with events at sequences 0 to 5
    And "OrderSummary" has handled them all, "OrderBoard" has the last of them as a dead letter, and a crash cut off "OrderArchive" at that same event
    When the runtime starts again, and the order records nothing more
    Then "OrderArchive" is handed the event at sequence 5
    And "OrderSummary" and "OrderBoard" are handed nothing, and the dead letter is as it was
