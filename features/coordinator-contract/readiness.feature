Feature: Readiness - the conditions an event handler reports: degraded, undelivered, halted, suspended
  An event handler (a projector, a policy, a process manager) that fails on
  an event dead-letters it, and then moves past it, parks its stream or
  halts, as its failure setting says (decision 14.163); a handler that
  moved past is current but not complete: a read model missing events must
  not look healthy (decision 14.159). Beside the health status, which says only that a component is
  serving, each component reports the set of conditions that hold for it:
  degraded (unreplayed letters it failed on as the receiver, or a stream
  held, a parked one among them), undelivered
  (unreplayed letters for commands or facts it sent) and halted (every
  stream stopped until its letters are cleared), with its unreplayed
  letters, its undelivered outputs and its held streams. None hides
  another. A letter stops counting once a replay of it lands or it is
  deleted. A sender's letter is never the aggregate's. A handler served by
  a subscription and one run inline (fed by a bus its caller's call
  drives, decision 14.171) report alike; one run inline ignores its
  failure setting while sync, so a permanent failure is dead-lettered
  with its work left owed, and it is never halted.
  No condition says a
  handler is caught up (decision 14.166): a probe never consults the read
  service, and whether a stream has events past a handler's position is
  answered by its coordinator's diagnostic, when asked
  (catch_up.feature). See docs/design/bus-interface.md §2.3 and §8.

  @readiness
  @C-1129
  Scenario: A projector that dead-lettered an event reports degraded with one letter
    Given a projector "OrderSummary" of aggregate "order" that is caught up
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-000000000092", which was dead-lettered and passed
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports degraded and no other condition, with 1 unreplayed letter
    And its health is still serving

  @readiness
  @C-1130
  Scenario: A replay of the letter that lands clears degraded
    Given a projector "OrderSummary" that reports degraded with 1 unreplayed letter
    When the letter is replayed and the replay is recorded applied
    Then "OrderSummary" reports no condition, with 0 unreplayed letters

  @readiness
  @C-1131
  Scenario: Deleting the letter clears degraded
    Given a projector "OrderSummary" that reports degraded with 1 unreplayed letter
    When the letter is deleted
    Then "OrderSummary" reports no condition, with 0 unreplayed letters

  @readiness
  @C-1132
  Scenario: A replay that fails again leaves the handler degraded
    Given a projector "OrderSummary" that reports degraded with 1 unreplayed letter
    When the letter is replayed and the replay is recorded failed
    Then "OrderSummary" reports degraded with 1 unreplayed letter

  @readiness
  @C-1133
  Scenario: A policy that dead-lettered its trigger reports degraded
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is caught up
    And "OrderToInventory" failed on an event of order "0192a6b0-0000-7000-8000-000000000093", which was dead-lettered and passed
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" reports degraded and no other condition, with 1 unreplayed letter

  @readiness
  @C-1134
  Scenario: A process manager whose refusal callback failed reports degraded
    Given a process manager "Fulfillment" handling events of aggregates "order" and "payment" that is caught up
    And the refusal callback of "Fulfillment" failed on a refused command, which was dead-lettered
    When the readiness of "Fulfillment" is asked
    Then "Fulfillment" reports degraded and no other condition, with 1 unreplayed letter

  @readiness
  @C-1135
  Scenario: A policy whose sent command its destination could not take reports undelivered, not degraded
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is caught up
    And a command "OrderToInventory" sent to inventory "0192a6b0-0000-7000-8000-000000000094" was dead-lettered for the destination's bug
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" reports undelivered and no other condition, with 0 unreplayed letters and 1 undelivered output

  @readiness
  @C-1136
  Scenario: An aggregate reports no condition for a letter that names it
    Given a command "OrderToInventory" sent to inventory "0192a6b0-0000-7000-8000-000000000094" was dead-lettered for the destination's bug
    When the readiness of the "inventory" aggregate is asked
    Then it reports no condition, with 0 unreplayed letters and 0 undelivered outputs

  @readiness
  @C-1138
  Scenario: A served handler holding a stream at a failure reports degraded, naming the stream
    Given a projector "OrderSummary" of aggregate "order" that is served, whose retry policy has no cap
    And "OrderSummary" keeps failing with a retryable status on an event of order "0192a6b0-0000-7000-8000-000000000096"
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports degraded and no other condition, with 0 unreplayed letters and order "0192a6b0-0000-7000-8000-000000000096" among its held streams
    And its health is still serving

  @readiness
  @C-1139
  Scenario: A served policy that parked the stream of a dead-lettered trigger reports degraded
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is served, whose failure setting is PARK
    And "OrderToInventory" failed on an event of order "0192a6b0-0000-7000-8000-000000000097", which was dead-lettered and its stream parked
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" reports degraded and no other condition, with 1 unreplayed letter and order "0192a6b0-0000-7000-8000-000000000097" among its held streams

  @readiness
  @C-1143
  Scenario: A policy whose outbox entry did not decode reports undelivered
    # Decision 14.160: the undecodable letter is its producer's, a sent
    # output its destination never received.
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is caught up
    And an outbox entry "OrderToInventory" produced did not decode, and was dead-lettered and cleared
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" reports undelivered and no other condition, with 0 unreplayed letters and 1 undelivered output

  @readiness
  @C-1144
  Scenario: Deleting an undecodable outbox letter clears undelivered
    # Decision 14.160: its replay is refused, so deleting it is the only
    # way the letter stops counting.
    Given a policy "OrderToInventory" that reports undelivered for 1 outbox entry that did not decode
    When the letter is deleted
    Then "OrderToInventory" reports no condition, with 0 undelivered outputs

  @readiness
  @C-1147
  Scenario: A projector run inline whose position stays at a failure reports degraded, naming the stream
    # The held stream is named but adds no letter to the count. A transient failure writes
    # no letter: the hold is the runtime's memory (decision 14.165). Run
    # inline, nothing is retried within the call (decision 14.171).
    Given a projector "OrderSummary" of aggregate "order" that is run inline
    And "OrderSummary" failed with a retryable status on an event of order "0192a6b0-0000-7000-8000-000000000099", and its position stayed
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports degraded and no other condition, with 0 unreplayed letters and order "0192a6b0-0000-7000-8000-000000000099" among its held streams

  @readiness
  @C-1208
  Scenario: A projector run inline held by a retryable failure is handed the event it owes at the next start, with no letter
    # Decision 14.165: a transient failure is never dead-lettered; the hold
    # was the runtime's memory, so after a restart the stream is work owed.
    # Decision 14.171: a handler run inline gets the restart cursor as a
    # served one does, so its stream needs no later event.
    Given a projector "OrderSummary" of aggregate "order" that is run inline
    And "OrderSummary" failed with a retryable status on an event of order "0192a6b0-0000-7000-8000-0000000000a4", and its position stayed
    And "OrderSummary"'s business code no longer fails
    And the runtime stopped, with no later event of order "0192a6b0-0000-7000-8000-0000000000a4" committed
    When the runtime starts
    Then "OrderSummary" projects the event it failed on
    And no dead letter was written for it, and "OrderSummary" reports no condition

  @readiness
  @C-1148
  Scenario: A policy run inline whose reaction failed as a bug keeps the trigger owed beside its letter and reports degraded, naming the stream
    # Decision 14.171: run inline, a handler's failure setting is ignored;
    # a permanent failure is dead-lettered AND its work stays owed, no park
    # mark written, so the stream is held and the handler never halted.
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is run inline
    And "OrderToInventory"'s reaction failed INTERNAL on an event of order "0192a6b0-0000-7000-8000-0000000000a0", which was dead-lettered, and its position stayed
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" reports degraded and not halted, with 1 unreplayed letter and order "0192a6b0-0000-7000-8000-0000000000a0" among its held streams

  @readiness
  @C-1171
  Scenario Outline: A halted handler reports halted beside degraded
    # Decision 14.163: HALTED tells a halted handler from one with a parked
    # stream. Only a served handler has a failure setting (decision 14.171):
    # one run inline is never halted (delivery_configurations.feature).
    Given a projector "OrderSummary" of aggregate "order" that is <mode>, whose failure setting is HALT
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-0000000000a1", which was dead-lettered and halted it
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports <conditions>, with 1 unreplayed letter and order "0192a6b0-0000-7000-8000-0000000000a1" among its held streams
    And its health is still serving

    Examples:
      | mode       | conditions                                |
      | served     | degraded and halted and no other condition |

  @readiness
  @C-1172
  Scenario: A handler with a parked stream is not halted
    # PARK holds one stream; only HALT, or a failure past the park bound,
    # stops the handler, and only then does it report halted.
    Given a projector "OrderSummary" of aggregate "order" that is served, whose failure setting is PARK
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-0000000000a2", which was dead-lettered and its stream parked
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports degraded and not halted, with order "0192a6b0-0000-7000-8000-0000000000a2" among its held streams

  @readiness
  @C-1184
  Scenario: A handler both suspended and halted reports suspended beside halted, naming the suspended stream
    # Decision 14.163: a suspension is commanded, a halt is a failure's;
    # each is its own condition, and both show when both hold.
    Given a projector "OrderSummary" of aggregate "order" that is served, whose failure setting is HALT
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-0000000000a3", which was dead-lettered and halted it
    And an operator suspended "OrderSummary" at order "0192a6b0-0000-7000-8000-0000000000a4"
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports degraded, halted and suspended
    And order "0192a6b0-0000-7000-8000-0000000000a4" is among its suspended streams and not among its held streams

  @readiness
  @C-1221
  Scenario: A handler behind on a stream reports no condition, and handles the stream's next event after catching it up
    # Decision 14.166: no condition says a handler is behind; a probe stays
    # constant-cost and never asks the store.
    Given a projector "OrderSummary" of aggregate "order" that is served, with no unreplayed letter
    And order "0192a6b0-0000-7000-8000-0000000000a5" holds events at sequences 0 to 4, and "OrderSummary" has processed it to next_sequence 2
    And "OrderSummary" reports no condition and its health is serving
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-0000000000a5" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5 of order "0192a6b0-0000-7000-8000-0000000000a5", each exactly once, in sequence order
    And "OrderSummary" still reports no condition
