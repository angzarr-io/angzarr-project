Feature: Event receiver - one coordinator for every event handler
  A projector, a policy and a process manager are handed events by one
  coordinator design, the same for every kind (decision 14.168,
  docs/design/event-receivers.md). For each stream it keeps the receiver's
  position and, when the stream is parked, the letters that parked it, in
  the receiver's position store. From them alone it decides, before
  anything is handed, whether an event is handed at all:

  - an event the receiver has already handled is never handed again, and
    a letter whose replay has landed is never replayed again: a second
    replay is a no-op with a recorded outcome;
  - PARK is state the coordinator writes when a step fails, whatever the
    failure, a refusal callback's included, and never something read from
    how a letter is keyed. An event of a parked stream is dropped, and it
    is not lost: when the stream is released its events are read again
    from the store, in order.

  See also handler_failure.feature (the failure setting) and
  dlq_admin.feature (replay).

  Background:
    Given an "inventory" aggregate whose ReserveStock lists the refusal StockShort
    And a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock on OrderPlaced
    And a process manager "Fulfillment" owning aggregate "fulfillment", handling OrderPlaced and OrderConfirmed of "order", that sends ReserveStock to "inventory" on OrderPlaced
    And a projector "OrderSummary" of aggregate "order"

  @event_receiver @already_handled
  @C-1236
  Scenario Outline: An event a receiver has already handled is never handed to it again, whatever its kind
    # The coordinator's rule, once, for every kind (decision 14.168): the
    # receiver's position says what it has handled, so no handler is ever
    # asked whether it has seen an event.
    Given <receiver> has handled the OrderPlaced event at sequence 0 of order "order-1"
    When the bus delivers that OrderPlaced event to <receiver> again
    Then <receiver> is not handed it
    And nothing is written, sent or dead-lettered for it

    Examples:
      | receiver           |
      | "OrderSummary"     |
      | "OrderToInventory" |
      | "Fulfillment"      |

  @event_receiver @already_handled @replay
  @C-1237
  Scenario Outline: A second replay of a letter whose replay landed delivers nothing and is recorded
    # A replayed letter is handled once its replay succeeds (decision
    # 14.168): the coordinator records it, and never forwards the letter
    # again. The operator's second request is kept as a record, not
    # refused.
    Given <receiver> failed on <failure>, which was dead-lettered as <payload>
    And the letter was replayed and the replay is recorded applied
    When the operator replays the letter again
    Then the second replay is recorded duplicate
    And nothing is handed to <receiver>, and nothing is written or sent

    Examples:
      | receiver           | failure                                                   | payload          |
      | "OrderSummary"     | the OrderPlaced event of order "order-1"                  | rejected_events  |
      | "Fulfillment"      | the OrderPlaced event of order "order-1"                  | rejected_events  |
      | "OrderToInventory" | the refusal of its ReserveStock command with StockShort   | rejected_refusal |
      | "Fulfillment"      | the refusal of its ReserveStock command with StockShort   | rejected_refusal |

  @event_receiver @already_handled @replay
  @C-1238
  Scenario: A replay of an event a receiver skipped is handed to it once, though its position is past it
    # Under SKIP the position moved past the failed event, which the
    # receiver never handled; the replay is the operator acting, so what
    # decides is the letter's replay record, not the position.
    Given "Fulfillment"'s failure setting is SKIP
    And "Fulfillment" failed on the OrderPlaced event of order "order-1" under correlation "0192a6b0-0000-7000-8000-000000000050", which was dead-lettered, and its position passed it
    And "Fulfillment"'s handler was fixed
    When the operator replays the letter
    Then "Fulfillment" decides on the OrderPlaced event, and the replay is recorded applied
    And "Fulfillment"'s position on order "order-1" is not moved back
    When the operator replays the letter again
    Then the second replay is recorded duplicate, and stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000050" holds what the first replay decided, once

  @event_receiver @park
  @C-1239
  Scenario Outline: A refusal callback's failure under PARK parks the trigger's stream, and the stream's next event is dropped
    # The owner's ruling, 2026-12-16: PARK is state the coordinator
    # records in the position store when a step fails, never inferred from
    # a letter. A refusal letter is keyed by the refused command's id, yet
    # the trigger's stream is parked all the same.
    Given <receiver>'s failure setting is PARK, and its refusal callback fails INTERNAL
    And the "inventory" aggregate refuses ReserveStock with StockShort
    When order "order-1" records OrderPlaced at sequence 0 under correlation "0192a6b0-0000-7000-8000-000000000051"
    Then the refusal is dead-lettered as rejected_refusal, its source_component <receiver>, and an alert is raised
    And the stream order "order-1" is parked for <receiver>, which reports degraded with order "order-1" among its held streams
    When order "order-1" records OrderConfirmed at sequence 1
    Then <receiver> is not handed the OrderConfirmed event

    Examples:
      | receiver           |
      | "OrderToInventory" |
      | "Fulfillment"      |

  @event_receiver @park
  @C-1240
  Scenario Outline: A released stream is caught up at once, its dropped events handed in order
    # A dropped event is not lost: the store holds it, and releasing the
    # stream reads it again from the position (decisions 14.166 and
    # 14.168), with no new event needed to wake it.
    Given "Fulfillment"'s failure setting is PARK
    And "Fulfillment" parked the stream order "order-1" when its refusal callback failed on the refusal of the ReserveStock it sent for the OrderPlaced event at sequence 0
    And order "order-1" recorded OrderConfirmed at sequence 1 and OrderShipped at sequence 2 while it was parked, which were not handed to "Fulfillment"
    When <release>
    Then "Fulfillment" is handed OrderConfirmed and then OrderShipped of order "order-1", with no further event of order "order-1" arriving
    And "Fulfillment"'s position on order "order-1" passes the OrderShipped event, and the stream is not parked

    Examples:
      | release                                                                  |
      | the letter is replayed after the cause is mended, and the replay is recorded applied |
      | the letter is deleted                                                    |

  @event_receiver @park
  @C-1241
  Scenario: A parked stream stays parked across a restart, whatever its letter's key
    # The park is in the position store, so a restart reads it there; it
    # was never derived from the letters, whose refusal letter is keyed by
    # a command id and names no stream position.
    Given "OrderToInventory"'s failure setting is PARK
    And "OrderToInventory" parked the stream order "order-1" when its refusal callback failed on the refusal of the ReserveStock it sent
    When the runtime restarts
    And order "order-1" records OrderConfirmed
    Then "OrderToInventory" is not handed the OrderConfirmed event
    And the stream order "order-1" is parked for "OrderToInventory" until its letter is cleared
