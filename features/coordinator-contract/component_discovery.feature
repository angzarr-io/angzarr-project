Feature: Component discovery - the coordinator asks the business process what it is
  One coordinator serves one business process, and a business process is
  one component: one aggregate, policy, reactor or projector. The
  coordinator learns which component by asking the business process, over
  the same connection it uses to deliver work. The answer describes the
  component (ComponentDescriptor): its name, its build version, and its
  kind as a oneof arm holding what that kind has: an
  aggregate's aggregate and state type (by fully-qualified name), the one input aggregate of a policy or a
  reactor, a projector's input aggregates (decisions 14.78 and 14.101). The
  coordinator owns every descriptor check (decisions 14.101, 14.102); each
  failed check is a readiness key. The component is registered while the coordinator
  holds its description from the latest answer.

  The coordinator asks when it first connects and again every time the
  connection comes back up. It delivers nothing while it holds no
  description, and it reports itself ready only once it holds one.

  Background:
    Given an "order" business binary built as version "1.4.2+build.7" hosting the "order" aggregate
    And a "shipment" business binary built as version "1.4.2+build.7" hosting the reactor "ShipmentBooker" of aggregate "order"

  @discovery
  @parked
  @C-0561
  Scenario Outline: The coordinator is ready only after the business process has described itself
    # The reactor's row is proposed.
    Given a coordinator that has not yet connected to the <binary> business binary
    Then the coordinator reports itself not ready
    When the coordinator connects to the <binary> business binary
    Then the coordinator asks it to describe its component
    And <component> is registered at program version "1.4.2+build.7"
    And the coordinator reports itself ready

    Examples:
      | binary     | component                    |
      | "order"    | the "order" aggregate        |
      | "shipment" | the reactor "ShipmentBooker" |

  @discovery
  @parked
  @C-0562
  Scenario Outline: Nothing reaches the component before the coordinator holds its description
    # Decision 14.51: the waiting caller's UNAVAILABLE carries its key. The
    # reactor's row is proposed.
    Given a coordinator whose request to describe the <binary> business binary has not yet been answered
    When <work> arrives for <component>
    Then business code is not invoked
    And <consequence>

    Examples:
      | binary     | component                    | work                              | consequence                                                                                                                |
      | "order"    | the "order" aggregate        | a command from a caller who waits | the caller is answered UNAVAILABLE with reason DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED and arg aggregate "order"       |
      | "order"    | the "order" aggregate        | a fact from a caller who waits    | the caller is answered UNAVAILABLE with reason DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED and arg aggregate "order"       |
      | "order"    | the "order" aggregate        | a policy's command                | the policy's event waits, with no dead letter, and the command is handled once the coordinator holds the description       |
      | "shipment" | the reactor "ShipmentBooker" | an event of order "order-1"       | the event waits at its broker, with no dead letter, and the reactor is given it once the coordinator holds the description |

  @discovery
  @parked
  @C-0563
  Scenario Outline: A reconnected business process is described again before it gets more work
    # The reactor's row is proposed.
    Given <component> is registered at program version "1.4.2+build.7"
    And the <binary> business binary restarts as version "1.5.0+build.9"
    When the coordinator's connection to the <binary> business binary comes back up
    Then the coordinator asks it to describe its component again
    And <component> is registered at program version "1.5.0+build.9"
    And the next <work> is delivered only after that answer

    Examples:
      | binary     | component                    | work              |
      | "order"    | the "order" aggregate        | AddItem command   |
      | "shipment" | the reactor "ShipmentBooker" | OrderPlaced event |

  @discovery
  @parked
  @C-1127
  Scenario Outline: A business process restarted on a build that routes otherwise is registered as it now describes itself
    # Decision 14.10: each answer to a describe request replaces the
    # description the coordinator held, so a new build's routing takes
    # effect once its business process is described again; the coordinator
    # checks the answer's own rules, never compares it with the one it
    # held. The embedded runtime takes a component's shape only when it
    # starts and refuses such a restart instead (C-1128): a divergence it
    # tags (decision 14.157). What a reactor says of its acts, that
    # each may be done again (idempotent), is what it is run by, and is taken
    # as its routing is: proposed, with its rows.
    Given <component>, registered <before>
    And its business binary restarts on a build <now>
    When the coordinator's connection to its business binary comes back up
    Then the coordinator asks it to describe its component again
    And <component> is registered <shape>, and <then>

    Examples:
      | component                                                | before                               | now                                     | shape                                | then                                     |
      | a "fulfillment" policy reacting to the "order" aggregate | sending to the "inventory" aggregate | sending to the "shipping" aggregate     | sending to the "shipping" aggregate  | may send to it                           |
      | the reactor "ShipmentBooker" of aggregate "order"        | as one whose acts are not idempotent | that declares them idempotent           | as one whose acts are idempotent     | is asked for no verdict before an act    |
      | the reactor "ShipmentBooker" of aggregate "order"        | as one whose acts are idempotent     | that declares them idempotent no longer | as one whose acts are not idempotent | is asked for its verdict before each act |

  @discovery
  @parked
  @C-0564
  Scenario: A business process that describes a component without a version is never delivered to
    Given an "order" business binary built without a version
    When the coordinator connects to the "order" business binary
    Then the "order" aggregate is not registered
    And the coordinator reports itself not ready
    And the coordinator logs an error naming the business process and the "order" aggregate
    And an alert is raised
    And no command for the "order" aggregate reaches business code

  @discovery
  @parked
  @C-0687
  Scenario Outline: The coordinator refuses a descriptor that fails its validation
    # The descriptor is generated by angzarr-cli and validated by the
    # coordinator, never by the router or the component host (decisions
    # 14.42, 14.101, 14.102). The kind is a oneof whose arms hold only what
    # each kind has (decision 14.78), so a state on
    # anything but an aggregate cannot be described. A program version need not be SemVer (decision
    # 14.104, C-0836). COMPONENT_KIND_UPCASTER is an upcaster sidecar's,
    # never a business process's (decision 14.155). An aggregate
    # with no state type is not refused: it declares no state, and
    # is never snapshotted (decision 14.170). A policy declares no output
    # aggregate (decision 14.180), so none is refused for lacking one.
    Given a business binary whose descriptor <fault>
    When the coordinator connects to it
    Then its component is not registered, for reason <reason>
    And the coordinator reports itself not ready
    And the coordinator logs an error naming the business process and the component
    And an alert is raised

    Examples:
      | fault                                                       | reason                                 |
      | has an empty program version                                | ANGZARR_REASON_MISSING_PROGRAM_VERSION |
      | sets no kind arm                                            | ANGZARR_REASON_DESCRIPTOR_NO_KIND      |
      | is an aggregate naming no aggregate                         | ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE |
      | is a policy with no input aggregate                         | ANGZARR_REASON_NO_INPUT_AGGREGATE      |
      | is a projector with no input aggregates                     | ANGZARR_REASON_NO_INPUT_AGGREGATE      |
      | is of COMPONENT_KIND_UPCASTER, which only a sidecar answers | ANGZARR_REASON_DESCRIPTOR_NO_KIND      |
      | is a reactor with no input aggregates                       | ANGZARR_REASON_NO_INPUT_AGGREGATE      |

  @discovery
  @parked
  @C-0836
  Scenario: A program version that is not SemVer is accepted at registration
    # Decision 14.104 reverses 14.88's SemVer refusal: any non-empty program
    # version registers; snapshots of a non-SemVer version are offered by
    # exact string equality (program_version.feature).
    Given an "order" business binary built as version "nightly-2026-11-02"
    When the coordinator connects to the "order" business binary
    Then the "order" aggregate is registered at program version "nightly-2026-11-02"
    And the coordinator reports itself ready

  @discovery
  @parked
  @C-0566
  Scenario: A coordinator that cannot learn its component says so at every try, until it can
    Given the "order" business binary does not answer requests to describe its component
    When the coordinator keeps trying
    Then every failed request is logged, and once the few quick tries are spent an alert is raised at each one that fails
    And the coordinator reports itself not ready until the "order" business binary answers
