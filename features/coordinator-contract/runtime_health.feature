Feature: Runtime health - restart for what a restart mends, drain for what it does not
  A runtime tells whoever probes it two things apart (decision 14.164):
  its liveness, whether a restart would mend it, and its readiness,
  whether it should be sent calls now. Its overall status is down when
  either is. A restart frees no disk and brings back no dependency, so a
  store that cannot be written, a damaged store, a missing descriptor or
  an unreachable sidecar drain the runtime and never restart it; only a
  store connection lost for good, or a writer of its own wedged, does. A
  component's own conditions never drain
  the runtime: one handler in trouble must not stop every command. The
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

  @C-1187
  Scenario: A store that refuses a write for its medium drains the runtime and never restarts it
    # A restart frees no disk: readiness, never liveness.
    Given a started runtime whose store's medium has become full
    When a command's write fails for the store's medium
    Then the caller is answered UNAVAILABLE ANGZARR_REASON_STORE_UNAVAILABLE
    And the runtime's readiness and overall status are not serving
    And its liveness is still serving
    And its runtime readiness reports unwritable, with the store's failure

  @C-1188
  Scenario: A store that can be written again is found out by the runtime itself, with no caller's write
    # Decision 14.200: a drained runtime is sent no calls, so none can
    # show it that the store has mended. The caller has its answer and
    # sends its command again; the runtime keeps no copy to retry.
    Given a runtime that reports unwritable after a command's write failed
    When the store's medium has room again, and nobody calls the runtime
    Then the runtime reports no condition and its readiness is serving
    And that command has written nothing until its caller sends it again

  
  @C-1502
  Scenario Outline: Finding out whether the store can be written leaves no trace in it
    # Decision 14.200: no heartbeat is kept, and a store that is gone is
    # not found writable by making a new one.
    Given a runtime that reports unwritable, and <medium>
    When it has tried several times whether its store can be written
    Then the runtime <reports>
    And the store holds what it held before, no row, table or file added

    Examples:
      | medium                                  | reports                                 |
      | its store's medium is still full        | still reports unwritable                |
      | its store's medium has room again       | reports no condition                    |
      | its store's file has been removed       | does not report its store writable      |

  
  @C-1503
  Scenario: A medium with room for the check but none for the work is not tried every second
    # Decision 14.200: the waits go on growing until a real write commits,
    # so a nearly full disk does not flap.
    Given a runtime whose store has had room for the check and for no command's write, several times over
    When unwritable is reported once more
    Then the wait before the next check is longer than the one before it, up to at most two minutes
    And once a command's write commits, the next unwritable is checked after the shortest wait again

  @C-1189
  Scenario: Lock contention never makes the runtime unwritable
    Given a started runtime whose store another writer keeps busy
    When a command's write fails because the store is busy
    Then the caller is answered UNAVAILABLE ANGZARR_REASON_STORE_UNAVAILABLE
    And the runtime reports no unwritable condition and its readiness is serving

  @C-1190
  Scenario: While the store cannot be written, the bus hands no handler a new event
    Given a projector "OrderSummary" of aggregate "order"
    And an event of order "0192a6b0-0000-7000-8000-0000000000b0" that the runtime committed and "OrderSummary" had not been handed when a write failed for the store's medium
    When the runtime reports unwritable
    Then "OrderSummary" is handed nothing until unwritable clears
    And it is handed that event once unwritable clears

  @C-1191
  Scenario Outline: A store failure drains or restarts as its class says
    Given a started runtime
    When the store fails a call in the <class> class
    Then the caller is answered <status> <key>
    And the runtime's liveness is <liveness> and its readiness is <readiness>
    And its runtime readiness reports <condition>

    Examples:
      | class     | status      | key                              | liveness    | readiness   | condition      |
      | transient | UNAVAILABLE | ANGZARR_REASON_STORE_UNAVAILABLE | serving     | serving     | no condition   |
      | lost      | UNAVAILABLE | ANGZARR_REASON_STORE_LOST        | not serving | not serving | store lost     |
      | damaged   | DATA_LOSS   | ANGZARR_REASON_STORE_DAMAGED     | serving     | not serving | store damaged  |

  @C-1192
  Scenario: Damage found while running is alerted
    Given a started runtime
    When the store reports damage on a read
    Then an alert is raised naming the store's failure
    And no dead letter is kept for it

  @C-1193
  Scenario: A store lost for good leaves a delivery unhandled, never dead-lettered
    # Nothing can be written, so nothing can say the stream waits: it is
    # as a crash leaves it (decision 14.199).
    Given a projector "OrderSummary" of aggregate "order"
    When the store's connection is lost for good while "OrderSummary" is handed an event
    Then no dead letter is kept for that event
    And once the runtime has restarted, the event is handed again before its stream's next event, or at a catch-up an operator asks for

  @C-1194
  Scenario Outline: A store that refuses its open fails the start
    Given a store that <refusal>
    When a runtime is started on it
    Then the start fails and the runtime never reports ready

    Examples:
      | refusal                                               |
      | has migrations pending that the open does not run     |
      | needs a backup before its open that cannot be created |
      | is damaged                                            |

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
  Rule: When its platform stops it, the bus works for the time given, cuts off what still runs, and saves and names every stream left, unless a broker brings its events again, for the next start to go on with

    A stop must end on time, however many streams are left, and must not
    leave work that nobody knows of. Work cut off is an interruption, not a
    failure: it leaves no letter and is done again at the next start. Only
    an orderly stop saves: nothing is written for this in ordinary work.

  @C-1504
  Scenario Outline: A stop ends on time, says what is left, and the next start goes on with it
    Given a runtime whose projector "OrderSummary", fed in process, is handling an event of order "order-1", the next event of that order waiting and each taking a second, and an event of order "order-2", which it never finishes, and has events of fifty thousand others waiting their turn
    When its platform asks it to stop <time>
    Then "OrderSummary" <finished>, and what still runs at the end of that time is cut off
    And the stop ends within that time or, asked at once, within seconds, what it saves included
    And the platform is told, for each order left, from which event, with a warning, and no letter is written and no alert is raised
    When the runtime starts again
    Then "OrderSummary" is handed the events that were left, those cut off among them, each order's in sequence, with no later event needed
    And it is not handed again an event it had handled

    Examples:
      | time               | finished                                   |
      | within ten seconds | has handled both events of order "order-1" |
      | at once            | has handled none of these events           |

  @BUS-RUN-004
  Rule: A handler that starts again without a record of an orderly stop warns that streams may have been left behind, and an operator can ask which

    Nothing is saved in ordinary work, so what a crash cuts off is lost to the
    next start. The warning says so, instead of silence. A handler fed by a
    broker loses nothing, and does not warn.

  @C-1539
  Scenario Outline: A start says whether the stop before it was orderly
    Given a runtime whose projector "OrderSummary" is fed in process, and <before>
    When the runtime starts
    Then <warning>

    Examples:
      | before                                                   | warning                                                                                                             |
      | crashed with an event of order "order-1" not yet handled | a warning names "OrderSummary", and the operator who asks which streams it is behind on is answered order "order-1" |
      | was stopped in order, started, and crashed at once       | a warning names "OrderSummary"                                                                                      |
      | was stopped in order while its store was away            | a warning names "OrderSummary"                                                                                      |
      | was stopped in order with nothing left                   | nothing is warned                                                                                                   |
      | never ran before                                         | nothing is warned                                                                                                   |

  @runtime_health
  @C-1546
  Scenario: Two copies of a handler that stop in order leave both their streams to the next start
    # Proposed. Of two copies, one that stops in order hides that the other crashed.
    Given two runtimes on one store that both run the projector "OrderSummary", fed in process, the one with an event of order "order-1" left to handle, the other with one of order "order-2"
    When both are stopped in order, one after the other, and one of them starts again
    Then "OrderSummary" is handed the event of order "order-1" and the event of order "order-2", and nothing is warned

  @BUS-RUN-005
  Rule: If its platform wants it, an event or a stream's deletion is recorded together with a note that each handler still has to look at the stream, so that a crash too leaves nothing behind

    It is off unless the platform turns it on, in process as over a connection or
    towards a broker, for it adds to every write. A handler that a broker
    feeds needs no such note: C-1532. A deleted stream has no next event that
    would bring its handlers back.

  @runtime_health
  @C-1541
  Scenario Outline: A crash leaves nothing behind when each event is noted as it is recorded
    Given <listener>, and the platform has unfinished streams noted at every write
    And order "order-1" recorded OrderPlaced, and the runtime crashed before passing it on
    When the runtime starts again
    Then <outcome>, once, with no later event needed
    And a warning says that the stop was not orderly, names order "order-1" as unfinished, and says that nothing else is left behind

    Examples:
      | listener                                                                                       | outcome                                    |
      | a projector "OrderSummary" of aggregate "order", in the runtime's own process                  | "OrderSummary" projects OrderPlaced        |
      | a projector "OrderArchive" of aggregate "order", in another process, fed by the runtime itself | "OrderArchive" projects OrderPlaced        |
      | a broker to which the runtime publishes its events                                             | the broker is sent OrderPlaced             |

  @runtime_health
  @C-1542
  Scenario: A handler in another process is given what it missed when each event is noted as it is recorded
    Given a projector "OrderArchive" of aggregate "order", in another process, fed by the runtime that holds "order", and the platform has unfinished streams noted at every write
    And order "order-1" recorded OrderPlaced and OrderConfirmed while "OrderArchive" was away
    When "OrderArchive" connects again
    Then it projects OrderPlaced and OrderConfirmed, in that order, with no later event needed

  @runtime_health
  @C-1543
  Scenario: An event that has its letter is not tried again because of a crash
    Given a projector "OrderSummary" of aggregate "order", and the platform has unfinished streams noted at every write
    And "OrderSummary" failed on the OrderPlaced event of order "order-1", its letter kept, and the runtime crashed
    When the runtime starts again
    Then "OrderSummary" is handed nothing of order "order-1", and the letter is as it was

  @runtime_health
  @C-1545
  Scenario Outline: An event recorded while the handler works is not left behind by a crash
    Given a projector "OrderSummary" of aggregate "order", <where>, and the platform has unfinished streams noted at every write
    And "OrderSummary" was handling the OrderPlaced event of order "order-1" when that order recorded OrderConfirmed
    When "OrderSummary" has handled OrderPlaced, and the runtime that holds "order" crashes before OrderConfirmed is handed on, and starts again
    Then "OrderSummary" projects OrderConfirmed, once, with no later event needed

    Examples:
      | where                                         |
      | in the runtime's own process                  |
      | in another process, fed by the runtime itself |

  @runtime_health
  @C-1548
  Scenario: A crash just after a stream was deleted leaves no handler untold when each event is noted as it is recorded
    # Proposed.
    Given a projector "OrderSummary" of aggregate "order", and the platform has unfinished streams noted at every write
    And order "order-1" was deleted, and the runtime crashed before telling "OrderSummary"
    When the runtime starts again
    Then "OrderSummary" is told, once, that order "order-1" was deleted
