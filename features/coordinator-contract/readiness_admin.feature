Feature: Readiness administration - list, get and watch each component's readiness
  ReadinessAdminService (docs/design/readiness-admin.md; decision 14.162)
  answers the second status of each component a runtime runs, core's
  ComponentReadiness: whether it is suspended, and where, and whether it is
  disconnected (decision 14.159). Every runtime
  that reports readiness serves it, so an operator reads one status in
  every runtime. List answers every component, paged; Get one by its
  registered name; Watch, as grpc.health.v1.Health/Watch does, sends the
  current readiness first and then each change. A component the runtime
  does not run is NOT_FOUND ANGZARR_REASON_COMPONENT_NOT_FOUND (arg
  component).

  Background:
    Given a runtime running the aggregate "order" and the projector "OrderSummary" of aggregate "order"
    And an operator suspended "OrderSummary" at order "0192a6b0-0000-7000-8000-000000000098"

  @readiness
  @C-1149
  Scenario: Listing answers the readiness of every component the runtime runs
    When the operator lists the components' readiness
    Then the answer holds exactly the readiness of "order" and of "OrderSummary", by component name
    And "OrderSummary" is answered suspended at that order, and "order" with no condition
    And the answer's next page token is empty

  @readiness
  @C-1150
  Scenario: Getting one component answers its readiness itself
    When the operator gets the readiness of "OrderSummary"
    Then the answer is the readiness of "OrderSummary": suspended at that order, and no other condition

  @readiness
  @C-1529
  Scenario: A listing with a page token that does not parse is refused by key
    When the operator lists the components' readiness with the page token "garbage"
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID

  @readiness
  @C-1151
  Scenario: Watching a component sends its current readiness, then its readiness once it changes
    Given the operator is watching the readiness of "OrderSummary"
    When the operator resumes "OrderSummary" at that order
    Then the watch has sent "OrderSummary" suspended at that order, then "OrderSummary" with no condition
    And the watch is still open

  @readiness
  @C-1152
  Scenario Outline: A component the runtime does not run is NOT_FOUND, naming it
    When the operator <action> the readiness of "Shipping"
    Then the call fails NOT_FOUND with reason ANGZARR_REASON_COMPONENT_NOT_FOUND and arg component "Shipping"
    And nothing is sent

    Examples:
      | action   |
      | gets     |
      | watches  |
