Feature: The meta-events every event handler is handed
  See docs/design/event-receivers.md §2.2.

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
