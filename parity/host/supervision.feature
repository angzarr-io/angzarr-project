Feature: Child supervision - how a host keeps its children healthy
  A host (angzarr-embedded) supervises every child it launches once the
  child's readiness reports SERVING on the socket path the host chose
  (docs/design/child-protocol.md, sections 2 and 8; decisions 14.63,
  14.80 and 14.164: there is no handshake line). It supervises the child's
  two named statuses, never its overall one: a child not ready is sent no
  new call and is never restarted for it; a child whose liveness fails
  (a check not answered SERVING within its deadline, or its watch
  reporting other than SERVING), past the failure threshold, is sent no
  new call, and one unhealthy for its whole grace is restarted, after a
  growing delay, up to the host's restart limit, past which it stays down.

  Every host runs these scenarios against its own supervisor, with the
  host's clock in the test's hands: "the check interval passes" and "the
  grace passes" advance it, never wait for it. A child that hangs is a test
  child that blocks on purpose.

  Fixtures use the generic client-tier vocabulary: an "order" aggregate
  component, its check interval 1000 ms, its deadline 100 ms, its grace
  1500 ms, its failure threshold 1, so a status is failed at its first
  failed observation. The threshold's default is 3 (decision 14.164); a
  scenario about the threshold names its own (C-1202).

  @C-0763
  Scenario: A host checks a healthy child's health every check interval
    Given a host supervising a child serving an aggregate component for aggregate "order"
    When the check interval passes
    Then the host has sent the child a gRPC health Check for its liveness
    And a command for aggregate "order" is answered by the same child

  @C-0764
  Scenario: A wedged child, its health watch still SERVING, is restarted once its grace has passed
    Given a host supervising a child serving an aggregate component for aggregate "order"
    And the child answers no liveness Check, its health watch still reporting SERVING
    When the check interval passes and its Check's deadline passes
    Then a command for aggregate "order" fails retryably without reaching the child
    When the grace passes, a check at a time
    Then the host has stopped the child and launched another
    And a command for aggregate "order" is answered by the new child

  @C-0765
  Scenario: A child whose liveness reports NOT_SERVING past its grace is restarted
    Given a host supervising a child serving an aggregate component for aggregate "order"
    And the child's liveness reports NOT_SERVING
    When the grace passes, a check at a time
    Then the host has stopped the child and launched another

  @C-0766
  Scenario: A child healthy again within its grace is not restarted
    Given a host supervising a child serving an aggregate component for aggregate "order"
    And the child answers no health Check, its health watch still reporting SERVING
    When the check interval passes and its Check's deadline passes
    And the child answers its health Check SERVING again
    And the grace passes, a check at a time
    Then a command for aggregate "order" is answered by the same child

  @C-0767
  Scenario: A child restarted as often as the restart limit stays down
    Given a host supervising a child serving an aggregate component for aggregate "order", its restart limit 1
    And every child of it answers no health Check
    When the grace passes, a check at a time
    Then the host has stopped the child and launched another
    When the grace passes, a check at a time
    Then the host has stopped the child and launched none
    And a command for aggregate "order" fails retryably

  @C-0769
  Scenario: A child healthy for the whole reset window clears its component's restart count
    Given a host supervising a child serving an aggregate component for aggregate "order", its restart limit 1
    And every child of it answers no health Check
    When the grace passes, a check at a time
    Then the host has stopped the child and launched another
    When the new child answers every health Check SERVING for the whole reset window, a check at a time
    And it answers no health Check again, and the grace passes, a check at a time
    Then the host has stopped the child and launched another

  @C-0770
  Scenario: A child unhealthy within the reset window keeps its component's restart count
    Given a host supervising a child serving an aggregate component for aggregate "order", its restart limit 1
    And every child of it answers no health Check
    When the grace passes, a check at a time
    Then the host has stopped the child and launched another
    When the new child answers SERVING for less than the reset window, then no health Check, and the grace passes, a check at a time
    Then the host has stopped the child and launched none

  @C-0768
  Scenario: A command in flight on a child the host restarts fails retryably and is not sent again
    Given a host supervising a child serving an aggregate component for aggregate "order"
    And a command for aggregate "order" in flight that the child never answers
    And the child answers no health Check, its health watch still reporting SERVING
    When the grace passes, a check at a time
    Then the host has stopped the child and launched another
    And the command in flight has failed retryably
    And no child has been sent the command a second time

  @C-0869
  Scenario Outline: A child not SERVING on the host's path within the start limit fails its start
    # Readiness is health SERVING on the path the host chose, within the
    # host's time limit for a start (decision 14.80); the fixture's start
    # limit is 5000 ms.
    Given a host starting a child serving an aggregate component for aggregate "order"
    And the child <behaviour>
    When the start limit passes, a check at a time
    Then the host fails the start with reason EMBEDDED_REASON_CHILD_NOT_SERVING
    And the failure's args are component "order", status "<status>" and timeout_ms "5000"
    And the host has stopped the child and removed the socket file at the path it chose

    Examples:
      | behaviour                                     | status      |
      | answers every health Check NOT_SERVING        | NOT_SERVING |
      | never listens on the path                     | none        |

  @C-1126
  Scenario: A child describing itself as another kind than its configuration names fails its start
    # Decision 14.157: a host registers a child as the component its
    # configuration names, so a child describing another kind is not that
    # component. It is refused under the spec's key, as every runtime
    # refuses a misconfiguration (decision 14.65), and nothing is
    # delivered to it.
    Given a host starting a child configured as an aggregate component for aggregate "order"
    And the child describes itself as a policy
    When the host starts the child
    Then the host fails the start with reason ANGZARR_REASON_DESCRIPTOR_NO_KIND
    And the failure's args are component "order"
    And the host has stopped the child and removed the socket file at the path it chose

  @C-1128
  Scenario: A restarted child describing another component than the first child is refused
    # Decision 14.157: a host takes its component's shape only when it
    # starts, since everything it routes is routed by that shape, so a
    # restarted child is held to the first child's description. One
    # describing another component of its kind is refused under the spec's
    # key and stopped, and the component stays registered as the first
    # child described it. A distributed coordinator takes the new
    # description instead (C-1127), a divergence the embedded runtime tags.
    Given a host supervising a child serving an aggregate component for aggregate "order"
    And the child's health reports NOT_SERVING
    And every child launched after it describes itself as aggregate "invoice"
    When the grace passes, a check at a time
    Then the host has stopped the child and launched another
    And the host refuses the new child with reason ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT
    And the failure's args are component "order" and component_kind "COMPONENT_KIND_AGGREGATE"
    And the host has stopped the new child
    And aggregate "order" stays registered as the first child described it

  @C-0870
  Scenario: A child that exits before it reports SERVING fails its start
    Given a host starting a child serving an aggregate component for aggregate "order"
    And the child exits with status 3 before any health Check is answered
    When the host starts the child
    Then the host fails the start with reason EMBEDDED_REASON_CHILD_NOT_SERVING
    And the failure's args are component "order", status "none" and timeout_ms "5000"

  @C-1201
  Scenario: A child not ready is sent no call and is never restarted for it
    # Decision 14.164: readiness withdraws, liveness restarts; a dependency
    # a child waits for is not mended by restarting it.
    Given a host supervising a child serving an aggregate component for aggregate "order"
    And the child's readiness reports NOT_SERVING, its liveness SERVING
    When the grace passes, a check at a time
    Then a command for aggregate "order" fails retryably without reaching the child
    And the host has not stopped the child
    When the child's readiness reports SERVING again
    Then a command for aggregate "order" is answered by the same child

  @C-1202
  Scenario: A failed liveness check below the failure threshold changes nothing
    Given a host supervising a child serving an aggregate component for aggregate "order", its failure threshold 3
    And the child answers one liveness Check past its deadline, then SERVING
    When the check interval passes
    Then a command for aggregate "order" is answered by the same child

  @C-1203
  Scenario: A child the host is stopping is not restarted for its liveness
    Given a host supervising a child serving an aggregate component for aggregate "order"
    When the host stops the child and the child's liveness reports NOT_SERVING as it stops
    Then the host has launched no other child

  @C-1204
  Scenario: A child whose health does not serve the named statuses is misconfigured, not restarted
    Given a host supervising a child serving an aggregate component for aggregate "order"
    When the child's health answers its liveness NOT_FOUND
    Then the host reports EMBEDDED_REASON_CHILD_NOT_SERVING for the child
    And the host has stopped the child and launched none

  @C-1205
  Scenario: Each restart for liveness waits longer than the one before
    Given a host supervising a child serving an aggregate component for aggregate "order", its restart limit 3
    And every child of it answers no health Check
    When the child has been restarted twice
    Then the delay before the second restart was longer than the delay before the first
