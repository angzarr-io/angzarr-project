Feature: Catch-up then live - an event handler joins without gap or duplicate
  The coordinator is what catches an event handler (a policy, a process
  manager, a projector) up: it reads the handler's sources from the store,
  then hands over to the bus for live events (decision 14.128). Business
  code cannot tell catch-up from live: both deliver one stream's EventBook
  through the same call. A handler's position is kept per (handler, stream)
  and marked only after the handler answers success (decision 14.123), so
  the handover drops anything at or below a stream's position and nothing
  is handled twice or skipped. There is no store-wide position and no order
  across streams. See docs/design/cross-process-delivery.md.

  Background:
    Given a projector "OrderSummary" of aggregate "order"
    And order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4

  @catch_up
  @C-0958
  Scenario: A handler that starts behind is caught up from the store, then receives live events, missing none and repeating none
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    When the coordinator starts "OrderSummary" while order "0192a6b0-0000-7000-8000-000000000090" commits the events at sequences 5 and 6
    Then "OrderSummary" is handed the events at sequences 2 to 6 of order "0192a6b0-0000-7000-8000-000000000090", each exactly once, in sequence order
    And it is handed no event below sequence 2

  @catch_up
  @C-0959
  Scenario: A live event at or below a stream's position is dropped at the handover
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 5
    When the bus delivers the event at sequence 4 of order "0192a6b0-0000-7000-8000-000000000090" again
    Then "OrderSummary" is not handed it
    And the record of "OrderSummary" still holds order "0192a6b0-0000-7000-8000-000000000090" at next_sequence 5

  @catch_up
  @C-0960
  Scenario: Catch-up and live deliveries look the same to business code
    Given "OrderSummary" has processed nothing
    When the coordinator delivers the stored events at sequences 0 to 4 and then a live event at sequence 5
    Then every delivery "OrderSummary" receives is a book of one stream's events, with the same fields filled, whichever path it came by

  @catch_up
  @C-0961
  Scenario: A handler over several aggregates is caught up on each source stream independently
    Given a process manager "Fulfillment" handling events of aggregates "order" and "payment"
    And payment "0192a6b0-0000-7000-8000-000000000091" holds events at sequences 0 and 1
    When the coordinator starts "Fulfillment" with no position recorded
    Then "Fulfillment" is handed every event of order "0192a6b0-0000-7000-8000-000000000090" and of payment "0192a6b0-0000-7000-8000-000000000091", each stream in sequence order
    And no order across the two streams is promised
