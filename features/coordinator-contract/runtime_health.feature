Feature: Runtime health - restart for what a restart mends, drain for what it does not
  A runtime tells whoever probes it two things apart (decision 14.164):
  its liveness, whether a restart would mend it, and its readiness,
  whether it should be sent calls now. Its overall status is down when
  either is. A restart brings back no dependency, so a missing descriptor or
  an unreachable sidecar drains the runtime and never restarts it; only a
  store connection lost for good, or a writer of its own wedged, asks for a
  restart. A store's failure never drains the runtime: store_failure.feature.
  Nor do a component's own conditions: one handler in trouble must not stop
  every command. The
  runtime's own conditions are reported beside its components'. See
  docs/design/health.md.

  @C-1185
  Scenario: A runtime not yet started is alive but not ready
    Given a runtime that has bound its listener and has not yet started
    When its health is asked
    Then its liveness is serving
    And its readiness and its overall status are not serving
    And its runtime readiness reports starting

  @C-1186
  Scenario: A started runtime is ready
    Given a runtime that has started, with no condition of its own
    When its health is asked
    Then its liveness, its readiness and its overall status are serving
    And its runtime readiness reports no condition

  @C-1195
  Scenario: A stuck handler never drains the runtime
    # One handler in trouble must not stop every command (decision 14.164).
    Given a projector "OrderSummary" of aggregate "order"
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-0000000000b1", which was dead-lettered and its stream parked
    When a command for aggregate "order" is sent
    Then the command is answered
    And the runtime's readiness is serving

  @C-1197
  Scenario: A missing descriptor drains the coordinator and never restarts it
    Given a coordinator whose business process has not answered Describe
    When its health is asked
    Then its readiness and its overall status are not serving
    And its liveness is serving
    And its runtime readiness reports unregistered

  @C-1198
  Scenario: An unreachable upcaster sidecar drains the coordinator and never restarts it
    Given a coordinator whose configured upcaster sidecar cannot be reached
    When its health is asked
    Then its readiness and its overall status are not serving
    And its liveness is serving
    And its runtime readiness reports the upcaster unavailable

  @C-1199
  Scenario: A runtime shutting down stops being ready before it refuses a call
    Given a started runtime with a command in flight
    When the runtime is asked to stop
    Then its readiness and its overall status are not serving at once
    And its liveness is serving while the command in flight finishes
    And the command in flight is answered

  @C-1200
  Scenario: The runtime's own readiness is read and watched through the readiness admin
    Given a started runtime that reports no condition
    And a watch of its runtime readiness
    When a command's write fails for the store's medium
    Then GetRuntimeReadiness answers unwritable
    And the watch has sent no condition first, then unwritable

  @BUS-RUN-002
  Rule: When its platform stops it, the bus works for the time given, cuts off what still runs, and names every stream left, for the next start to go on with

    A stop must end on time, however many streams are left, and must not
    leave work that nobody knows of. Work cut off is an interruption, not a
    failure: it leaves no letter and is done again at the next start. The
    streams left are saved already: BUS-RUN-005.

  @C-1504
  Scenario Outline: A stop ends on time, says what is left, and the next start goes on with it
    Given a runtime whose projector "OrderSummary", fed in process, is handling an event of order "order-1", the next event of that order waiting and each taking a second, and an event of order "order-2", which it does not finish though its deadline is an hour away, and has events of fifty thousand others still waiting
    When its platform asks it to stop <time>
    Then "OrderSummary" <finished>, and what still runs at the end of that time is cut off
    And the stop ends within that time or, asked at once, within seconds
    And the platform is told, for each order left, from which event, with a warning, and no letter is written and no alert is raised
    When the runtime starts again
    Then "OrderSummary" is handed the events that were left, those cut off among them, each order's in sequence, with no later event needed
    And it is not handed again an event it had handled

    Examples:
      | time               | finished                                   |
      | within ten seconds | has handled both events of order "order-1" |
      | at once            | has handled none of these events           |

  @BUS-RUN-004
  Rule: Where its platform has turned the saving of the unfinished list off, a start warns that streams may have been left behind, and an operator can ask which

    Such a platform has chosen fewer writes, and what a stop or a crash cuts
    off waits for its stream's next event. The warning says so, instead of
    silence. A handler fed by a broker loses nothing, and does not warn.

  @C-1539
  Scenario Outline: A start warns only where unfinished streams are not saved
    Given a runtime whose projector "OrderSummary" is fed in process, its platform <saving>, and which <before>
    When the runtime starts
    Then <outcome>

    Examples:
      | saving                                       | before                                                   | outcome                                                                                                                                                 |
      | having turned the saving of the list off     | crashed with an event of order "order-1" not yet handled | a warning says that streams may have been left behind, and the operator who asks which streams "OrderSummary" is behind on is answered order "order-1" |
      | having turned the saving of the list off     | was stopped in order with nothing left                   | a warning says that streams may have been left behind                                                                                                   |
      | leaving the saving of the list as it is      | crashed with an event of order "order-1" not yet handled | nothing is warned, and "OrderSummary" is handed that event                                                                                              |

  @BUS-RUN-005
  Rule: Unless its platform turns that off, an event or a stream's deletion is recorded together with a note that each handler still has to look at the stream, so that neither a stop nor a crash leaves anything behind

    Work then goes on after a crash by itself, in process as over a
    connection or towards a broker. The cost is one small row for each
    handler in every write. A handler that a broker feeds needs no such note:
    C-1532. A deleted stream has no next event that
    would bring its handlers back.

  @runtime_health
  @C-1541
  Scenario Outline: A crash leaves nothing behind
    Given <listener>
    And the runtime crashed at the very moment that order "order-1" had recorded OrderPlaced, before it did anything more
    When the runtime starts again
    Then <outcome>, once, with no later event needed

    Examples:
      | listener                                                                                       | outcome                                    |
      | a projector "OrderSummary" of aggregate "order", in the runtime's own process                  | "OrderSummary" projects OrderPlaced        |
      | a projector "OrderArchive" of aggregate "order", in another process, fed by the runtime itself | "OrderArchive" projects OrderPlaced        |
      | a broker to which the runtime publishes its events                                             | the broker is sent OrderPlaced             |

  @runtime_health
  @C-1542
  Scenario: A handler in another process is given what it missed
    Given a projector "OrderArchive" of aggregate "order", in another process, fed by the runtime that holds "order"
    And order "order-1" recorded OrderPlaced and OrderConfirmed while "OrderArchive" was away
    When "OrderArchive" connects again
    Then it projects OrderPlaced and OrderConfirmed, in that order, with no later event needed

  @runtime_health
  @C-1545
  Scenario Outline: An event recorded while the handler works is not left behind by a crash
    Given a projector "OrderSummary" of aggregate "order", <where>
    And "OrderSummary" was handling the OrderPlaced event of order "order-1" when that order recorded OrderConfirmed
    When "OrderSummary" has handled OrderPlaced, and the runtime that holds "order" crashes before OrderConfirmed is handed on, and starts again
    Then "OrderSummary" projects OrderConfirmed, once, with no later event needed

    Examples:
      | where                                         |
      | in the runtime's own process                  |
      | in another process, fed by the runtime itself |

  @runtime_health
  @C-1548
  Scenario: A crash just after a stream was deleted leaves no handler untold
    Given a projector "OrderSummary" of aggregate "order"
    And order "order-1" was deleted, and the runtime crashed before telling "OrderSummary"
    When the runtime starts again
    Then "OrderSummary" is told, once, that order "order-1" was deleted
