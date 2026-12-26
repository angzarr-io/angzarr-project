Feature: Event receiver - one coordinator for every event handler
  A projector, a policy and a reactor are handed events by one
  coordinator design, the same for every kind (decision 14.168,
  docs/design/event-receivers.md). For each stream it keeps the receiver's
  position in the receiver's position store. From it alone it decides, before
  anything is handed, whether an event is handed at all: one below the
  position is never handed again, by a replay either, except to make a
  projector's missing entry again.

  See also handler_failure.feature (what a failure leaves) and
  dead_letter_queue.feature (putting one back).

  Background:
    Given an "inventory" aggregate whose ReserveStock lists the refusal StockShort
    And a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock on OrderPlaced
    And a projector "OrderSummary" of aggregate "order"

  @BUS-ORDER-002
  Rule: A handler is given an event again only if its handling was not saved as finished, or to rebuild a projector's missing entry; a message that does not reach its target is sent again a few times without asking the handler, unless what it decided on has changed

    Business code need not ask "have I seen this?", except about an outside
    effect that a crash may repeat. A replay that an operator asks for is not
    covered here. That a message is sent again is shown by C-1166; that the
    handler is asked again, once its entry was replaced meanwhile, by
    C-1462. An entry is what is kept of a projector for one stream; its
    rebuilding belongs to the projectors' scenarios.

  @event_receiver @already_handled
  @C-1238
  Scenario Outline: An event a receiver has already handled is never handed to it again, whatever its kind
    Given <handler> has handled the OrderPlaced event at sequence 0 of order "order-1"
    When that OrderPlaced event is delivered to <handler> again, by <event bus>
    Then <handler> is not handed it
    And nothing is written, sent or dead-lettered for it, and the position of <handler> is unchanged

    Examples:
      | handler                       | event bus          |
      | the projector "OrderSummary"  | the in-process bus |
      | the policy "OrderToInventory" | the in-process bus |
      | the reactor "ShipmentBooker"  | the in-process bus |

    @parked
    Examples:
      | handler                       | event bus |
      | the projector "OrderSummary"  | NATS      |
      | the policy "OrderToInventory" | NATS      |
      | the reactor "ShipmentBooker"  | NATS      |

  @event_receiver @already_handled
  @C-0838
  Scenario: Work done but not saved before a crash is given again
    Given order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4, and "OrderSummary" has processed it to next_sequence 2
    And "OrderSummary" wrote its read model for the event at sequence 2, and the coordinator crashed before recording that
    When the coordinator starts again, and the order records the event at sequence 5
    Then "OrderSummary" is handed the events at sequences 2 to 5, each carrying its stream and sequence
    And its record then holds the order at next_sequence 6
