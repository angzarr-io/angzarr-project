Feature: Event receiver - one coordinator for every event handler
  A projector, a policy and a process manager are handed events by one
  coordinator design, the same for every kind (decision 14.168,
  docs/design/event-receivers.md). For each stream it keeps the receiver's
  position and, when the stream is parked, the letters that parked it, in
  the receiver's position store. From them alone it decides, before
  anything is handed, whether an event is handed at all:

  - a letter whose replay has landed is never replayed again: a second
    replay is a no-op with a recorded outcome;
  - the position wins: an event below it is never handed again at its
    sequence. A letter whose event is below it is resequenced on replay,
    validated against the receiver's current state and reattempted on
    it, a policy's or a process manager's, and a projector's only if it
    declares it can take an event out of order. Every such replay warns
    its operator, who is responsible for its outcome, and one whose
    stream another letter parks waits until that stream is released;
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

  @event_receiver @already_handled @replay @resequence
  @C-1240
  Scenario: A replay of an event a process manager's position has passed is resequenced and decided on its current state
    # The position wins (the owner's ruling, 2026-12-16): an event below
    # it is never handed again at its sequence. Its letter's event is
    # validated against the instance as it is now and decided on that
    # state, after everything the instance recorded since, and the
    # position stays where it is.
    Given a dead letter of "Fulfillment" for the OrderPlaced event at sequence 0 of order "order-1" under correlation "0192a6b0-0000-7000-8000-000000000050", whose failure was found after its position had passed that event
    And "Fulfillment" has since handled an OrderConfirmed event of another order under that correlation, its instance now in state "confirmed"
    And "Fulfillment"'s handler was fixed
    When the operator replays the letter
    Then "Fulfillment" decides on the OrderPlaced event over its state "confirmed", and the replay is recorded applied
    And the events it decided are appended after its existing events on stream "fulfillment" root "0192a6b0-0000-7000-8000-000000000050", caused by the OrderPlaced event
    And "Fulfillment"'s position on order "order-1" is unchanged
    When the operator replays the letter again
    Then the second replay is recorded duplicate, and nothing more is appended

  @event_receiver @park
  @C-1241
  Scenario Outline: A refusal callback's failure under PARK parks the trigger's stream, and the stream's next event is dropped
    # The owner's ruling, 2026-12-16: PARK is state the coordinator
    # records in the position store when a step fails, never inferred from
    # a letter. A refusal letter is keyed by the refused command's id, yet
    # the trigger's stream is parked all the same.
    Given <receiver>'s failure setting is PARK, its outputs go through a message outbox, and its refusal callback fails INTERNAL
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
  @C-1242
  Scenario Outline: A released stream is caught up at once, its dropped events handed in order
    # A dropped event is not lost: the store holds it, and releasing the
    # stream reads it again from the position (decisions 14.166 and
    # 14.168), with no new event needed to wake it.
    Given "Fulfillment"'s failure setting is PARK, and its outputs go through a message outbox
    And "Fulfillment" parked the stream order "order-1" when its refusal callback failed on the refusal of the ReserveStock it sent for the OrderPlaced event at sequence 0
    And order "order-1" recorded OrderConfirmed at sequence 1 and OrderShipped at sequence 2 while it was parked, which were not handed to "Fulfillment"
    When <release>
    Then "Fulfillment" is handed OrderConfirmed and then OrderShipped of order "order-1", with no further event of order "order-1" arriving
    And "Fulfillment"'s position on order "order-1" passes the OrderShipped event, and the stream is not parked

    Examples:
      | release                                                                              |
      | the letter is replayed after the cause is mended, and the replay is recorded applied |
      | the letter is deleted                                                                |

  @event_receiver @park
  @C-1243
  Scenario: A parked stream stays parked across a restart, whatever its letter's key
    # The park is in the position store, so a restart reads it there; it
    # was never derived from the letters, whose refusal letter is keyed by
    # a command id and names no stream position.
    Given "OrderToInventory"'s failure setting is PARK, and its outputs go through a message outbox
    And "OrderToInventory" parked the stream order "order-1" when its refusal callback failed on the refusal of the ReserveStock it sent
    When the runtime restarts
    And order "order-1" records OrderConfirmed
    Then "OrderToInventory" is not handed the OrderConfirmed event
    And the stream order "order-1" is parked for "OrderToInventory" until its letter is cleared

  @event_receiver @replay @resequence
  @C-1244
  Scenario: A replay of an event a policy's position has passed is reacted to now, its outputs deduplicated by their ids
    # A policy is stateless: resequencing runs its reaction now. Its
    # outputs' ids are derived from the event as the first attempt's
    # were, so a destination that already holds one answers DUPLICATE.
    Given a dead letter of "OrderToInventory" for the OrderPlaced event at sequence 0 of order "order-1", its position on that order already at sequence 3
    And "OrderToInventory"'s business code was fixed
    When the operator replays the letter
    Then "OrderToInventory" reacts to the OrderPlaced event, and "inventory" handles its ReserveStock command, whose id is derived from that event
    And the replay is recorded applied, and "OrderToInventory"'s position on order "order-1" stays at sequence 3

  @event_receiver @replay @resequence
  @C-1245
  Scenario: A replay below the position of a projector that does not declare it can take events out of order is refused, and the letter stays
    # A projector owns its read model, which the coordinator cannot
    # validate, and one that has not declared it can apply an older event
    # would ignore it or overwrite newer state with it (decision 14.168).
    # Its letter is cleared by deleting it or rebuilding the projection.
    Given "OrderSummary" does not declare that it accepts resequenced events
    And a dead letter of "OrderSummary" for the OrderPlaced event at sequence 0 of order "order-1", its position on that order already past it
    When the operator replays the letter
    Then the replay is recorded failed, its why reason ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE with arg component "OrderSummary" and arg check "projector"
    And nothing is handed to "OrderSummary", and the letter is kept as it was

  @event_receiver @replay @resequence
  @C-1247
  Scenario: A replay below the position of a projector that declares it can take events out of order is handed to it, and its preview is kept
    # Opt-in (the owner's ruling, 2026-12-16): the projector, not the
    # coordinator, knows whether its read model can take an older event,
    # and says so in its declaration. What it reports of its change is its
    # own, shown to the operator as it gave it.
    Given "OrderSummary" declares that it accepts resequenced events
    And a dead letter of "OrderSummary" for the OrderPlaced event at sequence 0 of order "order-1", its position on that order already at sequence 3
    And "OrderSummary"'s business code was fixed, and it reports a preview of each change it makes
    When the operator replays the letter
    Then "OrderSummary" is handed the OrderPlaced event alone, marked as out of order
    And the replay is recorded applied, its record holding "OrderSummary"'s preview as "OrderSummary" gave it
    And "OrderSummary"'s position on order "order-1" stays at sequence 3

  @event_receiver @replay @resequence
  @C-1248
  Scenario Outline: Every resequenced replay warns its operator, whatever the receiver's kind
    # Handling an event out of order, on state that has moved since, is
    # the operator's decision and the operator's responsibility (the
    # owner's ruling, 2026-12-16): the warning is in the answer they are
    # given and stays in the letter's record.
    Given a dead letter of <receiver> for the OrderPlaced event at sequence 0 of order "order-1", its position on that order already past it
    When the operator replays the letter
    Then the replay's answer carries the warning that the replay is resequenced
    And the letter's record of the replay carries the same warning

    Examples:
      | receiver           |
      | "OrderToInventory" |
      | "Fulfillment"      |
      | "OrderSummary"     |

  @event_receiver @replay @resequence @park
  @C-1249
  Scenario: A resequenced replay of a stream another letter parks waits, and runs once that stream is released and caught up
    # A reattempt ahead of the event that parks the stream would run out
    # of order a second time (the owner's ruling, 2026-12-16): it is held,
    # as a suspension holds a replay, and runs by itself on release, after
    # the events dropped while the stream was parked.
    Given a first dead letter of "Fulfillment", for the OrderPlaced event at sequence 0 of order "order-1", its position already past that event
    And a second, for the OrderConfirmed event at sequence 1, whose failure parked the stream order "order-1"
    And order "order-1" recorded OrderConfirmed at sequence 2 while it was parked
    And "Fulfillment"'s handler was fixed
    When the operator replays the first letter
    Then that replay is recorded pending, held by the second letter, and nothing is handed to "Fulfillment"
    When the operator replays the second letter
    Then that replay is recorded applied, and "Fulfillment" is handed the OrderConfirmed event at sequence 2, and then decides on the first letter's OrderPlaced event over its state as it is then
    And the first letter's replay is recorded applied, held by no letter

  @event_receiver @replay @resequence @park
  @C-1250
  Scenario: Several resequenced replays held by one park run in the order they were asked for
    # The operator's order is the only order the held replays have: each
    # is a new input on the state the one before it left.
    Given a dead letter of "Fulfillment" for each of the OrderPlaced events at sequences 0 and 1 of order "order-1", its position already past both
    And the stream order "order-1" is parked for "Fulfillment" by another letter
    And the operator replayed the letter of sequence 1, and then the letter of sequence 0, both recorded pending
    When the parking letter is deleted
    Then "Fulfillment" decides on the OrderPlaced event of sequence 1, and then on the OrderPlaced event of sequence 0
    And both replays are recorded applied

  @event_receiver @replay @resequence
  @C-1246
  Scenario Outline: An event below the position that fails validation against the current state is not reattempted, and the letter stays
    # Validated before anything runs (decision 14.168): a reattempt that
    # could not be sound records why, and the operator keeps the letter.
    Given a dead letter of "Fulfillment" for the OrderPlaced event at sequence 0 of order "order-1", its position on that order already past it
    And <state>
    When the operator replays the letter
    Then the replay is recorded failed, its why reason <reason>
    And nothing is decided or sent, and the letter is kept as it was

    Examples:
      | state                                                                                   | reason                                                              |
      | the edition of order "order-1" has ended                                                | ANGZARR_REASON_EDITION_ENDED                                        |
      | "Fulfillment"'s starting types do not list OrderPlaced, and it has no instance for the event's correlation | ANGZARR_REASON_PM_NO_INSTANCE                    |

  @BUS-ORDER-002
  Rule: A handler is given an event again only if it failed on it, or if angzarr crashed before its handling was saved; a message that does not reach its target is sent again without asking the handler

    Business code need not ask "have I seen this?", except about an outside
    effect that a crash may repeat. A replay that a person asks for is not
    covered here. That a message is sent again is shown by C-1166.

  @event_receiver @already_handled
  @C-1238
  Scenario Outline: An event a receiver has already handled is never handed to it again, whatever its kind
    Given <receiver> has handled the OrderPlaced event at sequence 0 of order "order-1"
    When the bus delivers that OrderPlaced event to <receiver> again
    Then <receiver> is not handed it
    And nothing is written, sent or dead-lettered for it, and the position of <receiver> is unchanged

    Examples:
      | receiver           |
      | "OrderSummary"     |
      | "OrderToInventory" |
      | "Fulfillment"      |

  @event_receiver @already_handled
  @C-0838
  Scenario: Work done but not saved before a crash is given again
    Given order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4, and "OrderSummary" has processed it to next_sequence 2
    And "OrderSummary" wrote its read model for the event at sequence 2, and the coordinator crashed before recording that
    And the coordinator has restarted
    When the event at sequence 5 of it arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5, each carrying its stream and sequence
    And its record then holds the order at next_sequence 6
