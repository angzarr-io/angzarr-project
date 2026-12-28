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

  # C-1200 (the runtime's own readiness, asked for and watched) is retired: no
  # call watches a readiness. It is asked for: C-1186.

  @BUS-RUN-002
  Rule: When its platform stops it, the bus works for the time given, and then cuts off what still runs

    A stop must end on time, however many streams are left. Work cut off is an
    interruption, not a failure: it leaves no dead letter, and is done again
    when its stream next has an event, or an operator asks: BUS-RUN-005.

  @C-1504
  Scenario Outline: A stop ends on time, and what it cut off is done at the stream's next event
    Given a runtime whose projector "OrderSummary", fed over <event bus>, is handling an event of order "order-1", the next event of that order waiting and each taking a second, and an event of order "order-2", which it does not finish though its deadline is an hour away, and has events of fifty thousand others still waiting
    When its platform asks it to stop <time>
    Then "OrderSummary" <finished>, and what still runs at the end of that time is cut off
    And the stop ends within that time or, asked at once, within seconds
    And no dead letter is written and no alert is raised
    When the runtime starts again, and orders "order-1" and "order-2" each record one event more
    Then "OrderSummary" is handed what it had not handled of these two orders, the new events last, each order's in sequence
    And it is not handed again an event it had handled

    Examples:
      | event bus          | time               | finished                                   |
      | the in-process bus | within ten seconds | has handled the event of order "order-1" in hand |
      | the in-process bus | at once            | has handled none of these events           |

  @BUS-RUN-005
  Rule: What a stop or a crash cuts off is still in the store, and waits for its stream's next event, or for an operator

    A crash loses the passing on of an event, never the event: the handler's
    place in the stream says what it still has to handle. No list of waiting
    streams is kept. Where a broker is attached, whoever was not answered sends
    his message again, and that brings the event too: BUS-DONE-001. A deleted or an ended stream has no next event, so only an
    operator who asks has its handlers told.

  @runtime_health
  @C-1541
  Scenario Outline: After a crash between an event and its listener, the stream's next event brings both
    Given a runtime whose event bus is <event bus>, and <listener>
    And the runtime crashed at the very moment that order "order-1" had recorded OrderPlaced, before it did anything more
    When the runtime starts again, and order "order-1" records OrderConfirmed
    Then <outcome> OrderPlaced and then OrderConfirmed, each once

    Examples:
      | event bus          | listener                                                          | outcome                  |
      | the in-process bus | a projector "OrderSummary" of aggregate "order", beside the store | "OrderSummary" is handed |

    @parked
    Examples:
      | event bus          | listener                                                            | outcome                  |
      | the in-process bus | a projector "OrderArchive" of aggregate "order", in another process | "OrderArchive" is handed |
      | NATS               | that bus, a broker, is itself the listener                          | that broker is sent      |
      | RabbitMQ           | that bus, a broker, is itself the listener                          | that broker is sent      |

  @runtime_health
  @C-1548
  Scenario Outline: When a stream was <over> just before a crash, only an operator's asking tells its handlers
    Given a projector "OrderSummary" of aggregate "order", which has handled every other event of order "order-1"
    And order "order-1" was <over>, and the runtime crashed before telling "OrderSummary"
    When the runtime starts again
    Then "OrderSummary" is handed nothing
    When an operator asks for "OrderSummary" to be caught up on <what>
    Then "OrderSummary" is told, once, that order "order-1" was <over>

    Examples:
      | over    | what             |
      | deleted | order "order-1"  |
      | ended   | every stream     |
