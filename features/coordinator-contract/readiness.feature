Feature: Readiness - the conditions an event handler reports: degraded, undelivered, halted, suspended, disconnected
  An event handler (a projector, a policy, a process manager) that fails on
  an event for good dead-letters it, and then parks its stream or halts,
  as its failure setting says (decision 14.163); one that fails for what
  may pass waits, its stream held (decision 14.195). A read model missing
  events must not look healthy (decision 14.159). Beside the health status, which says only that a component is
  serving, each component reports the set of conditions that hold for it:
  degraded (unreplayed letters it failed on as the receiver, or a stream
  held, a parked one among them), undelivered
  (unreplayed letters for commands or facts it sent) and halted (every
  stream stopped until its letters are cleared), or disconnected (it runs in
  another process and its connection is down; decision 14.203), with its
  unreplayed letters, its undelivered outputs and its held streams. None
  hides another. A letter stops counting once a replay of it lands or it is
  deleted. A sender's letter is never the aggregate's. A held stream names
  why it is held, by the code of the failure, the aggregate it waits for
  where it sent one a message, and whether it is parked, so
  waiting for a person. A stream with work owed and nothing wrong is not
  held (decision 14.199). Reading the readiness changes nothing (decision
  14.201). No condition says a
  handler is caught up (decision 14.166): a probe never consults the read
  service, and whether a stream has events past a handler's position is
  answered by its coordinator's diagnostic, when asked
  (catch_up.feature). See docs/design/bus-interface.md §2.3 and §8.

  @readiness
  @C-1129
  Scenario: A projector that dead-lettered an event reports degraded with one letter
    Given a projector "OrderSummary" of aggregate "order" that is caught up
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-000000000092", which was dead-lettered and its stream parked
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
    And "OrderToInventory" failed on an event of order "0192a6b0-0000-7000-8000-000000000093", which was dead-lettered and its stream parked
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
  Scenario: A policy whose sent command was given up reports undelivered, not degraded
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is caught up, its host having set a time limit
    And a command "OrderToInventory" sent to inventory "0192a6b0-0000-7000-8000-000000000094" was dead-lettered at the limit for the destination's bug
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
  Scenario Outline: A handler holding a stream at a failure reports degraded, naming the stream and why
    # Decisions 14.199 and 14.208: one list, whatever stopped the stream, so
    # an operator sees which streams wait, for what, and whether for a person.
    Given <handler>
    And <stopped> on order "0192a6b0-0000-7000-8000-000000000096"
    When its readiness is asked
    Then it reports degraded and no other condition, with order "0192a6b0-0000-7000-8000-000000000096" among its held streams, its code <code>, <parked>, <waits for>
    And its health is still serving

    Examples:
      | handler                                                                       | stopped                                                                         | code                                   | parked     | waits for                         |
      | a projector "OrderSummary" of aggregate "order"                               | it keeps failing UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR | not parked | naming no aggregate it waits for  |
      | a policy "OrderToInventory" from "order" to "inventory", outputs sent directly | the command it sent for an event is not answered, its destination away          | ANGZARR_REASON_HANDLER_UNAVAILABLE     | not parked | waiting for aggregate "inventory" |
      | a projector "OrderSummary" of aggregate "order"                               | it failed on an event that does not decode                                      | ANGZARR_REASON_PAYLOAD_UNDECODABLE     | parked     | naming no aggregate it waits for  |

  @readiness
  @C-1527
  Scenario: A handler holding very many streams answers how many, and a sample with the parked ones first
    # Decision 14.209: one destination that is away can hold every stream
    # that sends to it, and an answer that listed them all would be largest
    # during the outage it reports.
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that holds 5000 orders, "inventory" being away, and 2 more that are parked
    When the readiness of "OrderToInventory" is asked
    Then it reports degraded, with 5002 held streams
    And it names at most 100 of them, the 2 parked ones first

  @readiness
  @C-1500
  Scenario: A held stream is one until its handler has moved past what held it
    # Decision 14.199: once the failure is past, nothing of the stream is
    # wrong; what is still owed on it is work, not a failure.
    Given a projector "OrderSummary" that reports degraded, holding order "0192a6b0-0000-7000-8000-000000000096" at a failure whose cause has passed, more events of the order waiting behind it
    When "OrderSummary" has handled the event it was held at
    Then "OrderSummary" reports no condition, and no held stream
    And it is handed the events that waited, in the order's sequence

  @readiness
  @C-1501
  Scenario: Reading a handler's readiness changes nothing
    # Decision 14.201: a health check does no person's work. A replay a
    # crash cut short is finished by the next management operation.
    Given a projector "OrderSummary" that keeps its own position and reports degraded, its stream order "0192a6b0-0000-7000-8000-000000000098" parked by a letter whose replay it applied before a crash, not yet recorded
    When the readiness of "OrderSummary" is asked, however often
    Then "OrderSummary" still reports degraded, the letter's replay is still pending and the stream still parked

  @readiness
  @C-1139
  Scenario: A policy that parked the stream of a dead-lettered trigger reports degraded
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory", whose failure setting is PARK
    And "OrderToInventory" failed on an event of order "0192a6b0-0000-7000-8000-000000000097", which was dead-lettered and its stream parked
    When the readiness of "OrderToInventory" is asked
    Then "OrderToInventory" reports degraded and no other condition, with 1 unreplayed letter and order "0192a6b0-0000-7000-8000-000000000097" among its held streams, parked

  @readiness
  @C-1143
  Scenario: A policy whose entry in a message outbox did not decode reports undelivered
    # Decision 14.160: the undecodable letter is its producer's, a sent
    # output its destination never received.
    Given a policy "OrderToInventory" from aggregate "order" to aggregate "inventory" that is caught up, its outputs going through a message outbox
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

  # C-1147 C-1208 C-1148 (a handler run inside its caller's call) are retired:
  # there is one way of running (decision 14.198). What a failure that may
  # pass leaves for the next start is C-1477 (catch_up.feature).

  @readiness
  @C-1171
  Scenario: A halted handler reports halted beside degraded
    # Decision 14.163: HALTED tells a halted handler from one with a parked
    # stream.
    Given a projector "OrderSummary" of aggregate "order", whose failure setting is HALT
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-0000000000a1", which was dead-lettered and halted it
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports degraded and halted and no other condition, with 1 unreplayed letter and order "0192a6b0-0000-7000-8000-0000000000a1" among its held streams
    And its health is still serving

  @readiness
  @C-1172
  Scenario: A handler with a parked stream is not halted
    # PARK holds one stream; only HALT, or a failure past the park bound,
    # stops the handler, and only then does it report halted.
    Given a projector "OrderSummary" of aggregate "order", whose failure setting is PARK
    And "OrderSummary" failed on an event of order "0192a6b0-0000-7000-8000-0000000000a2", which was dead-lettered and its stream parked
    When the readiness of "OrderSummary" is asked
    Then "OrderSummary" reports degraded and not halted, with order "0192a6b0-0000-7000-8000-0000000000a2" among its held streams, parked

  @readiness
  @C-1184
  Scenario: A handler both suspended and halted reports suspended beside halted, naming the suspended stream
    # Decision 14.163: a suspension is commanded, a halt is a failure's;
    # each is its own condition, and both show when both hold.
    Given a projector "OrderSummary" of aggregate "order", whose failure setting is HALT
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
    Given a projector "OrderSummary" of aggregate "order", with no unreplayed letter
    And order "0192a6b0-0000-7000-8000-0000000000a5" holds events at sequences 0 to 4, and "OrderSummary" has processed it to next_sequence 2
    And "OrderSummary" reports no condition and its health is serving
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-0000000000a5" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5 of order "0192a6b0-0000-7000-8000-0000000000a5", each exactly once, in sequence order
    And "OrderSummary" still reports no condition

  @readiness @remote_source
  @C-1523
  Scenario: A handler in another process whose connection drops is connected again, and says so until it is
    # Decision 14.203: the runtime reconnects, so no host writes the loop,
    # and a handler that hears nothing does not look like one that is idle.
    Given a projector "OrderArchive" of aggregate "order" run by another process than the coordinator that holds "order", and connected to it
    When the connection drops, and cannot be made for a while
    Then "OrderArchive" reports disconnected and not degraded, and holds no stream
    And its runtime tries again with a growing delay, its host doing nothing
    When the coordinator can be reached again
    Then "OrderArchive" is connected, and reports no condition
    And it is handed the next event recorded for an order

  @readiness @remote_source
  @C-1524
  Scenario: A handler whose credential is refused stops asking
    # Decision 14.203: the same credential would be refused again.
    Given a projector "OrderArchive" of aggregate "order" run by another process than the coordinator that holds "order"
    When its connection is refused for its credential
    Then an alert is raised, and its runtime does not try again
    And "OrderArchive" reports disconnected until it is started with a credential that is accepted
