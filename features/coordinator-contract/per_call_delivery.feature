Feature: What a call hands an event handler - one event or a book, as it declares
  Every event handler (a policy, a projector, a process manager, a
  reactor) is handed its events by one delivery mechanism, a book of
  consecutive events of one stream per call. It declares how many a book
  may hold: one event, the default, or one or more. Every coordinator
  honours the declaration the same way, and the book is the unit of a
  step: delivered, written, retried and lettered whole (decision 14.174).
  See docs/design/event-receivers.md §2.1.

  Background:
    Given order "0192a6b0-0000-7000-8000-000000000095" recorded "OrderPlaced" at sequence 3 and "OrderAmended" at sequences 4 and 5

  @per_call
  @C-1302
  Scenario Outline: A handler that declares nothing is handed one event per call
    # Decision 14.174 unset is one event, for every kind alike.
    Given a <kind> "OrderWatcher" of aggregate "order" that declares nothing of what a call hands it
    When the order's events at sequences 3 to 5 are delivered to "OrderWatcher"
    Then "OrderWatcher" is called three times, each call handed one event, in order

    Examples:
      | kind            |
      | policy          |
      | projector       |
      | process manager |
      | reactor         |

  @per_call
  @C-1303
  Scenario: A handler declaring a book is handed several events in one call, each output naming its own cause
    # Decision 14.174: a book's outputs keep the ids their causes give
    # them, so grouping changes nothing a destination sees.
    Given a policy "OrderForwarder" that declares a book per call and sends one "ReserveStock" for each order event
    When the order's events at sequences 3 to 5 are delivered to "OrderForwarder" together
    Then "OrderForwarder" is handed them in one call
    And each "ReserveStock" it sends names the event that caused it
    And each carries the reaction id it would carry had that event been handed alone

  @per_call
  @C-1304
  Scenario: A book handed again grouped otherwise sends nothing twice
    # Decision 14.174: business code relies on no grouping; a redelivery
    # may group the same events otherwise.
    Given a policy "OrderForwarder" that declares a book per call and sends one "ReserveStock" for each order event
    And "OrderForwarder" answered the book of sequences 3 and 4, and its position did not move past sequence 3
    When the order's events at sequences 3 to 5 are delivered to "OrderForwarder" again, as one book
    Then inventory holds one "ReserveStock" for each of sequences 3, 4 and 5

  @per_call
  @C-1305
  Scenario Outline: A failed book is lettered whole, and its failure setting applies to the book
    # Decision 14.174: the book is the unit of failure; it is not
    # split to find the event that failed.
    Given a projector "OrderTotals" of aggregate "order" that declares a book per call
    And "OrderTotals" fails INTERNAL on every call that holds sequence 4, its failure setting <setting>
    When the order's events at sequences 3 to 5 are handed to "OrderTotals" as one book
    Then the book of sequences 3 to 5 is dead-lettered as one letter
    And <outcome>

    Examples:
      | setting | outcome                                                          |
      | PARK    | the order's stream is parked for "OrderTotals" at sequence 3     |
      | HALT    | "OrderTotals" is halted                                          |

  @per_call
  @C-1306
  Scenario: A book never holds an event that does not decode
    # Decision 14.174: the events before it are handed as a book of their
    # own, so they are handled and only it waits (decision 14.197).
    Given a projector "OrderTotals" of aggregate "order" that declares a book per call
    And the order's event at sequence 4 does not decode
    When the order's events at sequences 3 to 5 are delivered to "OrderTotals"
    Then "OrderTotals" is handed the event at sequence 3
    And the event at sequence 4 is dead-lettered alone, and the order's stream is parked for "OrderTotals" at it
    And no call to "OrderTotals" holds sequence 4

  @per_call
  @C-1307
  Scenario: A process manager's book holds one instance's events
    # Decision 14.174: one write holds one instance's stream, so a change
    # of correlation ends a book.
    Given a process manager "Fulfillment" that declares a book per call and handles the order's events
    And the order's events at sequences 3 and 4 belong to one fulfillment and sequence 5 to another
    When the order's events at sequences 3 to 5 are delivered to "Fulfillment"
    Then no call to "Fulfillment" holds events of both fulfillments
    And each fulfillment records what its own events decided

  @per_call
  @C-1308
  Scenario: A process manager handed a book names each of its events' causes
    # Decision 14.174: the events of one write share a cause only for a
    # book of one; each is caused by an event it was handed, never by an input.
    Given a process manager "Fulfillment" that declares a book per call and records one step for each order event
    When the order's events at sequences 3 and 4, of one fulfillment, are handed to "Fulfillment" as one book
    Then the fulfillment records two steps
    And the first is caused by the order's event at sequence 3 and the second by the one at sequence 4

  @per_call
  @C-1309
  Scenario: A reactor whose book's effect was applied part-way resumes where the outside system stopped
    # Decision 14.174: one verdict per event of the book, the applied
    # events a leading run.
    Given a reactor "ShipmentBooker" that declares a book per call and books a carrier for each order event
    And a carrier booking already exists for the order's event at sequence 3, but none for sequences 4 and 5
    When the order's events at sequences 3 to 5 are handed to "ShipmentBooker" as one book
    Then "ShipmentBooker" answers SKIP for sequence 3 and DELIVER for sequences 4 and 5
    And carrier bookings are made for sequences 4 and 5 only
    And shipping holds one "ShipmentBooked" for each of sequences 3, 4 and 5

  @per_call
  @C-1310
  Scenario: A reactor's verdicts that skip an event after one it delivers are its bug
    # Decision 14.174: the applied events are a leading run; nothing
    # else is guessed.
    Given a reactor "ShipmentBooker" that declares a book per call and books a carrier for each order event
    And "ShipmentBooker" answers DELIVER for sequence 3 and SKIP for sequence 4
    When the order's events at sequences 3 and 4 are handed to "ShipmentBooker" as one book
    Then no carrier booking is made
    And the book is dead-lettered with INTERNAL ANGZARR_REASON_REACTOR_VERDICT_INVALID

  @per_call @meta_events
  @C-1317
  Scenario Outline: A policy, a projector and a reactor are each handed every meta-event on the list, whether or not its code names it
    # Decision 14.174: the meta-event list (StreamClosed, EditionEnded) is
    # part of every handler's subscription by default, through the one
    # delivery path; a handler naming no arm for one has the generator's,
    # which answers nothing.
    # A process manager is handed either on the roots its store lookup
    # finds: the tombstone, processed_state.feature C-1312; an
    # EditionEnded, edition_forks.feature C-1337 (decision 14.174 Q-I).
    Given a <kind> "OrderWatcher" following "order" events, whose code names no arm for <meta_event>
    When <meta_event> is appended to a stream "OrderWatcher" follows, by <cause>
    Then "OrderWatcher" is handed the <meta_event> at its sequence and answers nothing
    And "OrderWatcher" is past it

    Examples:
      | kind            | meta_event   | cause                        |
      | policy          | StreamClosed | a purge                      |
      | projector       | StreamClosed | a purge                      |
      | reactor         | StreamClosed | a purge                      |
      | policy          | EditionEnded | the end of its edition       |
      | projector       | EditionEnded | the end of its edition       |
      | reactor         | EditionEnded | the end of its edition       |
