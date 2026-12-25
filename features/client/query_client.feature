# docs:start:query_client_contract
Feature: Querying aggregate event histories
  Clients need read access to an aggregate's recorded history so they can
  reconstruct state, catch up read models, and investigate what happened.
  The query surface supports asking for everything, a range, or a point in
  time. What a reader is given of a stream: PLATFORM-READ-001.

  Without this access, clients cannot reconstruct aggregate state,
  catch up projectors, or debug what happened in the system.
# docs:end:query_client_contract

  Background:
    Given a query surface available

  # ==========================================================================
  # Basic Event Retrieval
  # ==========================================================================

  # C-0231, C-0232 and C-0234 to C-0238 (a whole stream, a range, a point in
  # history) are retired: they are the rows of C-2121. C-0241 and C-0242
  # (everything of one correlation) are retired: a correlation stays on each
  # event, and a projector can build that view.

  # docs:start:client_query
  @parked
  @C-0233
  Scenario: A query preserves event types and payloads exactly
    Given an aggregate "orders" with root "order-002" has event "OrderCreated" with data "test-payload"
    When I query events for "orders" root "order-002"
    Then the first event has type "OrderCreated"
    And the first event has payload "test-payload"
  # docs:end:client_query

  # ==========================================================================
  # Snapshot Integration
  # ==========================================================================

  @parked
  @C-0243
  Scenario: A query surfaces the latest snapshot alongside the history
    Given an aggregate "orders" with root "order-010" has a snapshot at sequence 5 and 10 events
    When I query events for "orders" root "order-010"
    Then the result carries a snapshot taken at sequence 5

  # ==========================================================================
  # Error Handling
  # ==========================================================================

  @parked
  @C-0244
  Scenario: A query with an empty aggregate is refused
    When I query events with empty aggregate
    Then the query is refused because an aggregate is required

  @parked
  @C-0245
  Scenario: A query fails clearly when the backend is unreachable
    Given the query service is unavailable
    When I attempt to query events
    Then the query fails because the backend is unreachable
