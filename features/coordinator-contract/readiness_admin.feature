Feature: Readiness administration - list, get and watch each component's readiness
  ReadinessAdminService (docs/design/readiness-admin.md; decision 14.162)
  answers the second status of each component a runtime runs, core's
  ComponentReadiness: its conditions, its unreplayed letters, its
  undelivered outputs and its held streams (decision 14.159). Every runtime
  that reports readiness serves it, so an operator reads one status in
  every runtime. List answers every component, paged; Get one by its
  registered name; Watch, as grpc.health.v1.Health/Watch does, sends the
  current readiness first and then each change. A component the runtime
  does not run is NOT_FOUND ANGZARR_REASON_COMPONENT_NOT_FOUND (arg
  component).

  Background:
    Given a runtime running the aggregate "order" and the projector "OrderSummary" of aggregate "order"
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-000000000098", which was dead-lettered and its stream parked

  @readiness
  @C-1149
  Scenario: Listing answers the readiness of every component the runtime runs
    When the operator lists the components' readiness
    Then the answer holds exactly the readiness of "order" and of "OrderSummary", by component name
    And "OrderSummary" is answered degraded with 1 unreplayed letter, and "order" with no condition
    And the answer's next page token is empty

  @readiness
  @C-1150
  Scenario: Getting one component answers its readiness itself
    When the operator gets the readiness of "OrderSummary"
    Then the answer is the readiness of "OrderSummary": degraded and no other condition, with 1 unreplayed letter

  @readiness
  @C-1528
  Scenario: Listing a handler's held streams answers every one, by pages
    # Decision 14.209: its readiness names a sample alone.
    Given "OrderSummary" holds 250 orders at a failure
    When the operator lists the held streams of "OrderSummary", page after page until the next page token is empty
    Then every held order is answered once, each with the failure's code and whether it is parked

  @readiness
  @C-1529
  Scenario Outline: A listing of held streams that cannot be answered is refused by key
    When the operator lists the held streams of <component> with <page token>
    Then the call fails <status> with reason <reason>

    Examples:
      | component      | page token               | status              | reason                                      |
      | "Shipping"     | no page token            | NOT_FOUND           | ANGZARR_REASON_COMPONENT_NOT_FOUND          |
      | "order"        | no page token            | FAILED_PRECONDITION | ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER  |
      | "OrderSummary" | the page token "garbage" | INVALID_ARGUMENT    | ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID |

  @readiness
  @C-1151
  Scenario: Watching a component sends its current readiness, then its readiness once it changes
    Given the operator is watching the readiness of "OrderSummary"
    When the letter "OrderSummary" failed on is deleted
    Then the watch has sent "OrderSummary" degraded with 1 unreplayed letter, then "OrderSummary" with no condition and 0 unreplayed letters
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
