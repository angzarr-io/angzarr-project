Feature: Event receiver - one coordinator for every event handler
  A projector, a policy and a process manager are handed events by one
  coordinator design, the same for every kind (decision 14.168,
  docs/design/event-receivers.md). For each stream it keeps the receiver's
  position and, when the stream is parked, the letters that parked it, in
  the receiver's position store. From them alone it decides, before
  anything is handed, whether an event is handed at all:

  - a letter whose replay has landed is never replayed again: a second
    replay is a no-op with a recorded outcome;
  - an event below the position is never handed again.

  Sent directly, a stream waits for a refusal callback's failure as for any
  other.

  See also handler_failure.feature (what waits) and
  dlq_admin.feature (replay).

  Background:
    Given an "inventory" aggregate whose ReserveStock lists the refusal StockShort
    And a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock on OrderPlaced
    And a process manager "Fulfillment" owning aggregate "fulfillment", handling OrderPlaced and OrderConfirmed of "order", that sends ReserveStock to "inventory" on OrderPlaced
    And a projector "OrderSummary" of aggregate "order"

  @event_receiver @already_handled @replay
  @C-1239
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
      | receiver           | failure                                                                              | payload          |
      | "OrderSummary"     | the OrderPlaced event of order "order-1"                                             | rejected_events  |
      | "Fulfillment"      | the OrderPlaced event of order "order-1"                                             | rejected_events  |
      | "OrderToInventory" | the refusal with StockShort of its ReserveStock, sent through a message outbox       | rejected_refusal |
      | "Fulfillment"      | the refusal with StockShort of its ReserveStock, sent through a message outbox       | rejected_refusal |

  @BUS-ORDER-002
  Rule: A handler is given an event again only if its handling was not saved as finished, or to rebuild a projector's missing entry; a message that does not reach its target is sent again without asking the handler, unless what it decided on has changed

    Business code need not ask "have I seen this?", except about an outside
    effect that a crash may repeat. A replay that an operator asks for is not
    covered here. That a message is sent again is shown by C-1166; that the
    handler is asked again, once what it decided on has changed, by
    C-1489. An entry is what is kept of a projector for one stream; its
    rebuilding belongs to the projectors' scenarios.

  @event_receiver @already_handled
  @C-1238
  Scenario Outline: An event a receiver has already handled is never handed to it again, whatever its kind
    Given <receiver> has handled the OrderPlaced event at sequence 0 of order "order-1"
    When that OrderPlaced event is delivered to <receiver> again, <how>
    Then <receiver> is not handed it
    And nothing is written, sent or dead-lettered for it, and the position of <receiver> is unchanged

    Examples:
      | receiver                     | how           |
      | "OrderSummary"               | in process    |
      | "OrderSummary"               | over a broker |
      | "OrderToInventory"           | in process    |
      | "Fulfillment"                | in process    |
      | the reactor "ShipmentBooker" | in process    |

  @event_receiver @already_handled
  @C-0838
  Scenario: Work done but not saved before a crash is given again
    Given order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4, and "OrderSummary" has processed it to next_sequence 2
    And "OrderSummary" wrote its read model for the event at sequence 2, and the coordinator crashed before recording that
    And the coordinator has restarted
    When the event at sequence 5 of it arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5, each carrying its stream and sequence
    And its record then holds the order at next_sequence 6
