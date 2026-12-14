Feature: Readiness - an event handler is caught up, degraded or behind
  An event handler (a projector, a policy, a process manager) that fails on
  an event dead-letters it and moves past, so being current is not being
  complete: a read model missing events must not look healthy (decision
  14.159). Beside the health status, which says only that a component is
  serving, each component has a second status: caught up (current, no
  unreplayed letter), degraded (current, with unreplayed letters it failed
  on as the receiver) or behind (still catching up, or a stream held), with
  its unreplayed letters, its undelivered outputs and its held streams.
  Behind wins over degraded. A letter stops counting once a replay of it
  lands or it is deleted. A command or fact a handler sent that its
  destination could not take is the sender's letter: undelivered, never
  degraded, and never the aggregate's. See docs/design/bus-interface.md
  §2.3.

  @readiness
  @C-1129
  Scenario: A projector that dead-lettered an event is degraded with one letter
    Given a projector "OrderSummary" of aggregate "order" that is caught up
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-000000000092", which was dead-lettered and passed
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" is degraded with 1 unreplayed letter
    And its health is still serving

  @readiness
  @C-1130
  Scenario: A replay of the letter that lands clears degraded
    Given a projector "OrderSummary" that is degraded with 1 unreplayed letter
    When the letter is replayed and the replay is recorded applied
    Then "OrderSummary" is caught up with 0 unreplayed letters

  @readiness
  @C-1131
  Scenario: Deleting the letter clears degraded
    Given a projector "OrderSummary" that is degraded with 1 unreplayed letter
    When the letter is deleted
    Then "OrderSummary" is caught up with 0 unreplayed letters

  @readiness
  @C-1132
  Scenario: A replay that fails again leaves the handler degraded
    Given a projector "OrderSummary" that is degraded with 1 unreplayed letter
    When the letter is replayed and the replay is recorded failed
    Then "OrderSummary" is degraded with 1 unreplayed letter

  @readiness
  @C-1133
  Scenario: A policy that dead-lettered its trigger is degraded
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is caught up
    And "OrderToInventory" failed on an event of order "0192a6b0-0000-7000-8000-000000000093", which was dead-lettered and passed
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" is degraded with 1 unreplayed letter

  @readiness
  @C-1134
  Scenario: A process manager whose refusal callback failed is degraded
    Given a process manager "Fulfillment" handling events of aggregates "order" and "payment" that is caught up
    And the refusal callback of "Fulfillment" failed on a refused command, which was dead-lettered
    When the readiness of "Fulfillment" is asked
    Then "Fulfillment" is degraded with 1 unreplayed letter

  @readiness
  @C-1135
  Scenario: A policy whose sent command its destination could not take is undelivered, not degraded
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is caught up
    And a command "OrderToInventory" sent to inventory "0192a6b0-0000-7000-8000-000000000094" was dead-lettered for the destination's bug
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" is caught up with 0 unreplayed letters and 1 undelivered output

  @readiness
  @C-1136
  Scenario: An aggregate is never degraded or undelivered
    Given a command "OrderToInventory" sent to inventory "0192a6b0-0000-7000-8000-000000000094" was dead-lettered for the destination's bug
    When the readiness of the "inventory" aggregate is asked
    Then it is caught up with 0 unreplayed letters and 0 undelivered outputs

  @readiness
  @C-1137
  Scenario: A handler still catching up is behind, and a letter written while it catches up counts
    Given a projector "OrderSummary" of aggregate "order" whose catch-up has not finished
    And "OrderSummary" failed during its catch-up on an event of order "0192a6b0-0000-7000-8000-000000000095", which was dead-lettered and passed
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" is behind with 1 unreplayed letter

  @readiness
  @C-1138
  Scenario: A handler holding a stream at a failure is behind, naming the stream
    Given a projector "OrderSummary" of aggregate "order" whose retry policy has no cap
    And "OrderSummary" keeps failing with a retryable status on an event of order "0192a6b0-0000-7000-8000-000000000096"
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" is behind with order "0192a6b0-0000-7000-8000-000000000096" among its held streams
    And its health is still serving

  @readiness
  @C-1139
  Scenario: A policy that keeps its position at a dead-lettered trigger is behind with its letter
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" whose bug setting stays at a failed trigger
    And "OrderToInventory" failed on an event of order "0192a6b0-0000-7000-8000-000000000097", which was dead-lettered
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" is behind with 1 unreplayed letter and order "0192a6b0-0000-7000-8000-000000000097" among its held streams
