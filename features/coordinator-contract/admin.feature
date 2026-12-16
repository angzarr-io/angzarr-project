Feature: Admin - the admin application forwards an operator's call; embedded's host calls the admin in process
  An operator inspects and mends a running application through each
  component's admin surface: its dead letters, its readiness, the streams
  it is behind on and their catch-up, suspensions and republishing
  (decision 14.167). In a distributed deployment one admin application
  stands in front of every component: each component holds a
  registration stream open to it from its start, and the open stream is
  its registration; the admin application learns what the component
  serves by gRPC server reflection, records who connected and who went
  away in its admin registry, an aggregate kept pure, as facts from the
  edge that holds the streams, and it authenticates and authorizes each operator
  before it forwards the call, so a component's admin address need be
  reachable from the admin application alone. angzarr-embedded has no
  admin application: its host calls the same operations in process, and
  they reach every handler the application runs, inline or served by its
  bus. See docs/design/admin.md.

  @admin_app
  @C-1222
  Scenario: A component registers by holding a registration stream open from its start
    # Without a registration the admin application cannot reach the
    # component, and an operator cannot mend it; the open stream is the
    # registration, so nothing has to be renewed.
    Given a distributed deployment with an admin application
    When the coordinator of the projector "OrderSummary" starts
    Then it holds a registration stream open to the admin application
    And the admin registry records "OrderSummary" connected as a projector, naming its admin address, the instance that started and its connection
    And the admin application lists "OrderSummary" among its registrations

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
  Scenario: A component whose connection drops is recorded disconnected and dropped
    # A component that died cannot say so; its stream's keepalive going
    # unanswered does, so the admin application stops offering a target
    # that will never answer.
    Given "OrderSummary" is registered with the admin application by one instance
    When that instance's registration stream stops answering keepalive
    Then the admin registry records the instance disconnected, its connection lost
    And the admin application no longer lists "OrderSummary"
    And an operator's admin call naming "OrderSummary" fails NOT_FOUND with reason DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED and arg component "OrderSummary"

  @admin_app
  @C-1227
  Scenario: A restarted admin application settles a registration whose component died while it was down
    # The registry's events outlive the admin application, but no one saw
    # the stream of a component that died meanwhile end; one that has not
    # reconnected once every live one has had its chance is recorded gone.
    Given "OrderSummary" and "OrderToInventory" are registered with the admin application
    And the admin application stopped, and "OrderToInventory" died while it was down
    When the admin application starts again and its reconnect grace passes
    Then the admin registry records "OrderToInventory" disconnected, not reconnected
    And "OrderSummary", which reconnected within the grace, is still listed
    And the start read no event and listed no stream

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
  Scenario: The host replays a bus-served handler's dead letter through the internal admin API
    # A handler served by the application's bus is as much the
    # application's as one run inline; its letters must be replayable, or
    # the stream they park is held for good.
    Given an embedded application whose projector "OrderSummary" is served by its bus
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-000000000099", which was dead-lettered and its stream parked
    When the host replays the letter in process, after mending the cause
    Then the event is handed to "OrderSummary" through the subscription that serves it, and the replay is recorded applied
    And "OrderSummary" reports no condition, with 0 unreplayed letters

  @admin_app
  @C-1230
  Scenario: The registry is refilled as components reconnect after the admin application restarts
    # Components register at their start only; reopening a broken stream
    # is what brings a restarted admin application back to every live
    # component, each on a new connection.
    Given "OrderSummary" is registered with the admin application
    When the admin application restarts, breaking every registration stream
    Then "OrderSummary" opens its registration stream again on its backoff, with the same instance
    And the admin registry records "OrderSummary" connected on the new connection, its services learned by reflection again
    And an operator's admin call naming "OrderSummary" is forwarded to it

  @admin_app
  @C-1231
  Scenario: A component that stops closes its stream and is recorded disconnected at once
    # A stop is known, so the registration ends with it rather than when
    # keepalive would notice.
    Given "OrderSummary" is registered with the admin application by one instance
    When that instance stops
    Then it closes its registration stream once its readiness is not serving
    And the admin registry records the instance disconnected, its stream closed
    And the admin application no longer lists "OrderSummary"
