Feature: Admin - the admin application forwards an operator's call; embedded's platform calls the admin in process
  An operator inspects and mends a running application through each
  component's admin surface: its dead letters, its readiness, the streams
  it is behind on and their catch-up, suspensions and republishing
  (decision 14.167). In a distributed deployment one admin application
  stands in front of every component: each component registers its admin
  address with it at its start and keeps the registration alive on a
  lease, the admin application learns what the component serves by gRPC
  server reflection, and it authenticates and authorizes each operator
  before it forwards the call, so a component's admin address need be
  reachable from the admin application alone. angzarr-embedded has no
  admin application: its platform calls the same operations in process, and
  they reach every handler the application runs. See docs/design/admin.md.

  @admin_app
  @C-1222
  Scenario: A component registers its admin address with the admin application at its start
    # Without a registration the admin application cannot reach the
    # component, and an operator cannot mend it.
    Given a distributed deployment with an admin application
    When the coordinator of the projector "OrderSummary" starts
    Then the admin application holds an admin registration of "OrderSummary" as a projector, naming its admin address and the instance that started
    And the registration is held on a lease that the instance renews with each heartbeat

  @admin_app
  @C-1223
  Scenario: The admin application learns what a component serves from the component itself
    # What a component serves is what it answers, never a list kept by
    # hand that can fall out of date.
    Given the coordinator of the projector "OrderSummary" serves the dead-letter, readiness and suspension admin services
    When "OrderSummary" registers with the admin application, naming no service
    Then the admin application records exactly the dead-letter, readiness and suspension admin services and health for "OrderSummary", as its reflection lists them

  @admin_app
  @C-1224
  Scenario: An operator's admin call is forwarded to the component it names and answered by it
    # One front authorizes every operator, and the answer is the
    # component's own, so it reads the same as in every runtime.
    Given "OrderSummary" is registered with the admin application
    And "OrderSummary" failed on an event, which was dead-lettered
    And an operator allowed to read readiness
    When the operator asks the admin application for the readiness of "OrderSummary"
    Then the call reaches the coordinator of "OrderSummary" under the admin application's identity, without the operator's credential
    And the operator is answered "OrderSummary" degraded with 1 unreplayed letter, as its coordinator answered

  @admin_app
  @C-1225
  Scenario Outline: An operator not allowed a call is refused at the admin application, and nothing reaches the component
    # Authorization happens once, before anything is forwarded; a denial
    # carries no key, as every denied call is answered.
    Given "OrderSummary" is registered with the admin application
    And "OrderSummary" failed on an event, which was dead-lettered
    And an operator <who>
    When the operator asks the admin application to replay the letter of "OrderSummary"
    Then the call fails <status> with no reason key
    And nothing is forwarded to "OrderSummary", and the letter has no replay

    Examples:
      | who                                        | status            |
      | with no valid credential                   | UNAUTHENTICATED   |
      | allowed to read dead letters, not replay   | PERMISSION_DENIED |

  @admin_app
  @C-1226
  Scenario: A component that went away is dropped once its lease ends
    # A component that died cannot say so; its lapsed lease does, so the
    # admin application stops offering a target that will never answer.
    Given "OrderSummary" is registered with the admin application by one instance
    When that instance stops renewing its admin registration and the lease ends
    Then the admin application no longer holds a registration of "OrderSummary"
    And an operator's admin call naming "OrderSummary" fails NOT_FOUND with reason DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED and arg component "OrderSummary"

  @admin_app
  @C-1227
  Scenario: A restarted admin application is filled again by the components' renewals
    # Components register at their start only; the lease's renewal is
    # what brings a restarted admin application back to every component.
    Given "OrderSummary" is registered with the admin application
    When the admin application restarts, holding no registration
    Then the next renewal by "OrderSummary" registers it anew, its services learned by reflection again
    And an operator's admin call naming "OrderSummary" is forwarded to it

  @admin_app
  @C-1228
  Scenario: A call to a service the component does not serve is refused at the admin application
    # An aggregate holds no positions to suspend; the operator learns so
    # from the admin application, and the aggregate is never called.
    Given the aggregate "order" is registered with the admin application, and its reflection lists no suspension admin service
    When an operator allowed to suspend streams asks the admin application to suspend a stream at "order"
    Then the call fails UNIMPLEMENTED with reason DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED and args component "order" and service "io.angzarr.transport.distributed.v1.SuspensionAdminService"
    And nothing is forwarded to "order"

  @admin_embedded
  @C-1229
  Scenario: The platform replays a handler's dead letter through the internal admin API
    # Its letters must be replayable in process, or the stream they park is
    # held for good.
    Given an embedded application with a projector "OrderSummary"
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-000000000099", which was dead-lettered and its stream parked
    When the platform replays the letter in process, after mending the cause
    Then the event is handed to "OrderSummary" as any event is, and the replay is recorded applied
    And "OrderSummary" reports no condition, with 0 unreplayed letters

  @admin_purge_reach
  @C-1473
  Scenario Outline: Asking what a purge reached with a request that names no stream is refused
    # Decision 14.200: a stream never purged answers nothing, which is an
    # answer; a request that names none is the caller's mistake.
    When an operator allowed to read a purge's reach asks it of <request>
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_PURGE_REACH_REQUEST_INVALID and arg field "<field>"

    Examples:
      | request                                        | field            |
      | a stream with no aggregate                     | stream.aggregate |
      | an "order" stream whose root is unset          | stream.root      |
      | an "order" stream whose root is not 16 bytes   | stream.root      |
