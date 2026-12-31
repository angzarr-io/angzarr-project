Feature: Event receiver - one coordinator for every event handler
  A projector, a policy and a reactor are handed events by one
  coordinator design, the same for every kind (decision 14.168,
  docs/design/event-receivers.md). For each stream it keeps the receiver's
  position in the receiver's position store. From it alone it decides, before
  anything is handed, whether an event is handed at all: one below the
  position is never handed again, by a replay either.

  See also handler_failure.feature (what a failure leaves) and
  dead_letter_queue.feature (putting one back).

  Background:
    Given an "inventory" aggregate whose ReserveStock lists the refusal StockShort
    And a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock on OrderPlaced
    And a projector "OrderSummary" of aggregate "order"

  @BUS-ORDER-002
  Rule: A handler is given an event again only if its handling was not saved as finished; the messages of its answer are then sent again under the same ids

    Business code need not ask "have I seen this?", except about an outside
    effect that a crash, or a failure after it, may repeat. A replay that an
    operator asks for is not covered here. Who had a message already knows it by
    its id, so of an answer with several messages none is recorded twice, though
    one of them had to wait: C-1166, C-2457. A reactor declared idempotent
    repeats its act with each try.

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
      | the projector "OrderSummary"  | RabbitMQ  |
      | the policy "OrderToInventory" | RabbitMQ  |
      | the reactor "ShipmentBooker"  | RabbitMQ  |

  @event_receiver @already_handled
  @C-0838
  Scenario: Work done but not saved before a crash is given again
    Given order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4, and "OrderSummary" has processed it to next_sequence 2
    And "OrderSummary" wrote its read model for the event at sequence 2, and the coordinator crashed before recording that
    When the coordinator starts again
    Then "OrderSummary" is handed the events at sequences 2 to 4, each carrying its stream and sequence
    And its record then holds the order at next_sequence 5

  @BUS-ORDER-004
  Rule: Several copies of a handler share its events; if two work on the same one, only what the first to finish did is saved, and the other drops its work and goes on from there

    No stream belongs to a copy, and nothing is locked, so a copy that is slow
    or has ended holds up nobody. A copy that is given a later event finds the
    earlier one missing and handles that first, perhaps beside the copy that is
    still at it. The cost: outside angzarr's own records an event may be acted
    on twice, or late, so a projector writes on condition of the event's
    sequence. A reactor's copies do not work side by side, unless it is
    declared idempotent, and there a dead copy's event waits a while:
    HANDLER-ACT-002.

  @event_receiver
  @parked
  @C-2365
  Scenario Outline: A copy given a later event first handles the one that another copy is still at, and what is saved stays in order
    Given two copies of <handler>, competing for its events over <event bus>, and its position on order "order-1" is before the event at sequence 5
    And the first copy is handling the event at sequence 5
    When the second copy is given the event at sequence 6, and finishes before the first
    Then the second copy was handed the events at sequences 5 and 6, in that order
    And the position of <handler> passed 5 and then 6, each once
    And what the first copy then answers is not saved, and the broker is told that both events are done

    Examples:
      | handler                                          | event bus |
      | the projector "OrderSummary"                     | NATS      |
      | the policy "OrderToInventory"                    | NATS      |
      | the reactor "ReceiptMailer", declared idempotent | NATS      |
      | the projector "OrderSummary"                     | RabbitMQ  |
      | the policy "OrderToInventory"                    | RabbitMQ  |
      | the reactor "ReceiptMailer", declared idempotent | RabbitMQ  |

  @event_receiver
  @parked
  @C-2366
  Scenario Outline: What two copies did for one event has its effect once, where its receiver can tell a repeat
    Given two copies of <handler>, competing for its events over <event bus>
    When both handle the OrderPlaced event of order "order-1" at the same moment
    Then <effect>

    Examples:
      | handler                                          | event bus | effect                                                                       |
      | the projector "OrderSummary"                     | NATS      | its read model counts the order once                                         |
      | the policy "OrderToInventory"                    | NATS      | "inventory" records its ReserveStock command once                            |
      | the reactor "ReceiptMailer", declared idempotent | NATS      | each copy gives the mail service the same key, by which it sends one receipt |
      | the projector "OrderSummary"                     | RabbitMQ  | its read model counts the order once                                         |
      | the policy "OrderToInventory"                    | RabbitMQ  | "inventory" records its ReserveStock command once                            |
      | the reactor "ReceiptMailer", declared idempotent | RabbitMQ  | each copy gives the mail service the same key, by which it sends one receipt |

  @event_receiver
  @parked
  @C-2367
  Scenario Outline: A slow copy does not put an older state over a newer one
    Given two copies of the projector "OrderSummary", competing for its events over <event bus>
    And the second copy has written its read model for the events of order "order-1" at sequences 5 and 6
    When the first copy, slow, comes to write its read model for the event at sequence 5
    Then the read model still shows order "order-1" as it is after the event at sequence 6

    Examples:
      | event bus |
      | NATS      |
      | RabbitMQ  |

  @event_receiver
  @parked
  @C-2368
  Scenario Outline: An event that failed in one copy and was handled by another leaves no dead letter
    Given two copies of <handler>, competing for its events over <event bus>, both handling the event at sequence 5 of order "order-1"
    When <what happens>
    Then no dead letter is kept for the event, and the position of <handler> is past it

    Examples:
      | handler                                          | event bus | what happens                                                        |
      | the projector "OrderSummary"                     | NATS      | the second copy handles it, and the first then fails on it for good |
      | the projector "OrderSummary"                     | NATS      | the first copy fails on it for good, and the second then handles it |
      | the policy "OrderToInventory"                    | NATS      | the second copy handles it, and the first then fails on it for good |
      | the reactor "ReceiptMailer", declared idempotent | NATS      | the first copy fails on it for good, and the second then handles it |
      | the projector "OrderSummary"                     | RabbitMQ  | the first copy fails on it for good, and the second then handles it |

  @event_receiver
  @parked
  @C-2369
  Scenario Outline: What a copy had not finished when it ended is handled by another
    Given two copies of <handler>, competing for its events over <event bus>
    And the first copy is handling the event at sequence 5 of order "order-1"
    When the first copy's process ends
    Then the second copy is handed the event at sequence 5, with no later event of the order needed
    And nobody had to tell the second copy that the first was gone

    Examples:
      | handler                       | event bus |
      | the projector "OrderSummary"  | NATS      |
      | the policy "OrderToInventory" | NATS      |
      | the reactor "ShipmentBooker"  | NATS      |
      | the projector "OrderSummary"  | RabbitMQ  |
