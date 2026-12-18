Feature: Processed state - what a projector or a policy has processed outlives a purge
  The driver of a projector, or of a policy, keeps the record of what its
  handler has processed: every stream it has seen, and where it is on each
  (decision 14.68). A projector's run is recorded only after the
  projector's affirmative answer (decision 14.97;
  projector_delivery.feature). The record is the driver's own: a purge never
  touches it. A purge deletes a stream's events, its snapshot, its command
  ids and its dead letters, and KEEPS the stream: it appends ONE tombstone
  event at the stream's next sequence, so sequence numbers never restart, a
  later write continues after it, and the stream stays listed. A stream is
  dense from sequence 0 or from its latest tombstone; one whose last event
  is a tombstone is destroyed. Readers receive the tombstone as an ordinary
  event: every event handler (a projector, a policy, a process manager, a
  reactor) is handed it like any other, being on the meta-event list every
  handler always receives (no gone book; decision 14.174), and an aggregate's state is the default again after
  it. What a deleted stream means is the handler's business code; one
  that names no tombstone arm answers nothing for it, its position moving
  past. A purge's deleted command ids are gone with its events, so a
  command resent after it is applied after the tombstone. A repeat purge deletes the events written after
  the last tombstone and appends a new tombstone only if it deleted any;
  earlier tombstones stay. A purge made while no driver runs is found when
  an event of the stream next arrives, or at a catch-up asked for
  (decision 14.166), as the tombstone every driver reads next (decision 14.68's
  gone book and forgetting are superseded).

  @C-0771
  Scenario: A projector's record of a stream outlives the stream's purge
    Given a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 3
    When order "order-1" is purged
    Then the record of "OrderSummary" still holds order "order-1" at sequence 3

  @C-0772
  Scenario: A stream purged while its projector was not running is handed its tombstone when the stream's next event arrives
    Given a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 3
    And order "order-1" is purged while "OrderSummary" is not running
    When an event appended to order "order-1" after the purge arrives for "OrderSummary"
    Then "OrderSummary" is handed the tombstone of order "order-1" at sequence 3, then the event at sequence 4
    And the record of "OrderSummary" holds order "order-1" at sequence 5

  @C-0773
  Scenario: A policy is handed a purged source stream's tombstone
    # Decision 14.174: the tombstone is on the meta-event list, which every
    # event handler always receives beside the types it names.
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that has processed order "order-1" to sequence 2
    And order "order-1" is purged while "OrderFulfillment" is not running
    When the operator asks for "OrderFulfillment" to be caught up on order "order-1"
    Then "OrderFulfillment"'s React is handed the tombstone of order "order-1" at sequence 2
    And order "order-1" is destroyed: its last event is a tombstone at sequence 2
    And the record of "OrderFulfillment" holds order "order-1" at sequence 3

  @C-0774
  Scenario: A stream the record holds and the store still lists is not gone
    Given a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 3
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then "OrderSummary" is handed nothing of order "order-1"
    And the record of "OrderSummary" still holds order "order-1" at sequence 3

  @C-0880
  Scenario: A purge keeps its stream and a later write continues after the tombstone
    Given order "order-1" holds events at sequences 0 to 2
    When order "order-1" is purged
    Then order "order-1" is destroyed: its last event is a tombstone at sequence 3
    And order "order-1" is still listed
    When an event is appended to order "order-1"
    Then order "order-1" holds an event at sequence 4 after the tombstone

  @C-0881
  Scenario: A repeat purge keeps the first tombstone and adds one only after events it deleted
    Given order "order-1" holds events at sequences 0 to 2
    And order "order-1" is purged
    When order "order-1" is purged
    Then order "order-1" holds one tombstone, at sequence 3
    When an event is appended to order "order-1"
    And order "order-1" is purged
    Then order "order-1" holds tombstones at sequences 3 and 5

  @C-1087
  Scenario: An ended edition's stream may be purged
    # Owner ruling R6, 2026-12-10 (decision 14.144): purging an ended
    # edition's stream is allowed in the purge build variants; its
    # EditionEnded is no bar to it.
    Given order "order-1" holds events at sequences 0 to 1
    And order "order-1" is forked into edition "what-if" with one event of its own
    And edition "what-if" is ended
    When the edition "what-if" of order "order-1" is purged
    Then the purge succeeds, and the edition "what-if" of order "order-1" ends with a tombstone
    And order "order-1" in main still holds events at sequences 0 to 1

  @C-0882
  Scenario: An edition's purge tombstones the edition and keeps its fork
    # A reader of the edition then reads main's events below the fork (they
    # are main's), the fork, and the edition's tombstone: the edition's own
    # history is closed, a fold restarts from the default state there.
    Given order "order-1" holds events at sequences 0 to 1
    And order "order-1" is forked into edition "what-if" with one event of its own
    When the edition "what-if" of order "order-1" is purged
    Then the edition "what-if" of order "order-1" ends with a tombstone at sequence 4
    And order "order-1" in main still holds events at sequences 0 to 1

  @C-1312
  Scenario: A process manager is handed a purged stream's tombstone on each workflow its events caused
    # Decision 14.174 Q-G: the tombstone reaches the process manager's
    # roots that recorded an event the purged stream caused, each once; a
    # root that decided nothing on the stream holds nothing derived from
    # it, and is not told.
    Given a process manager "Fulfillment" that handles "order" events
    And two fulfillments' roots of "Fulfillment" each recorded an event caused by an event of order "order-1"
    And a third fulfillment's root was handed an event of order "order-1" and decided nothing
    When order "order-1" is purged
    Then each of the two roots is handed the tombstone of order "order-1" once, and records what it decided
    And the third root is not handed it
    And no root of "Fulfillment" is started for the purge

  @C-1313
  Scenario: A reactor is handed a purged source stream's tombstone, under its verdict
    # Decision 14.174: for a reactor the tombstone is an ordinary trigger,
    # verdicted before its effect as any.
    Given a reactor "OrderArchiver" that deletes an order's outside record when its stream is purged
    And "OrderArchiver" is not declared idempotent
    When order "order-1" is purged
    Then "OrderArchiver" is asked for its verdict on the tombstone of order "order-1", and answers DELIVER
    And the order's outside record is deleted

  @C-1314
  Scenario: A policy tells another aggregate of a purge with a command
    # Decision 14.174: routing a deletion to other aggregates is a policy's
    # or a process manager's answer to the tombstone, never the
    # coordinator's.
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that answers an order's purge with "ReleaseReservation"
    When order "order-1" is purged
    Then inventory records "ReleaseReservation" once, caused by the tombstone of order "order-1"

  @C-1315
  Scenario Outline: A handler whose code names no tombstone arm answers nothing for it and moves past
    # Decision 14.174: the tombstone is on the meta-event list; ignoring it
    # is the generator's default arm, not a coordinator filter, so the
    # handler is still handed it.
    # A process manager is handed it on the roots its lookup finds
    # (C-1312).
    Given a <kind> "OrderWatcher" of aggregate "order" whose code names no tombstone arm, that has processed order "order-1" to sequence 2
    When order "order-1" is purged
    Then "OrderWatcher" is handed the tombstone of order "order-1" at sequence 2 and answers nothing
    And the record of "OrderWatcher" holds order "order-1" at sequence 3

    Examples:
      | kind      |
      | policy    |
      | projector |
      | reactor   |

  @C-1316
  Scenario: A command resent after its stream's purge is applied after the tombstone
    # Decision 14.174: deduplication lasts as long as the stream's history;
    # a purge deletes the stream's command ids with its events.
    Given order "order-1" applied a command "c-1" at sequence 0 and holds events to sequence 2
    And order "order-1" is purged
    When the command "c-1" is sent to order "order-1" again
    Then it is applied, not answered DUPLICATE
    And its events follow the tombstone of order "order-1" at sequence 3

  @C-1330
  Scenario: A refusal recorded after a purge's lookup still hands its root the tombstone, once
    # Decision 14.174: a process manager writing an event caused by an
    # event of a purged stream is handed the tombstone in the same step,
    # answered DUPLICATE where it already holds it; a refusal's event is
    # caused by the event that caused the refused command
    # (process-managers.md §5), so it can arrive after the lookup.
    Given a process manager "Fulfillment" whose root recorded an event and sent "ReserveStock" because of an event of order "order-1"
    And order "order-1" is purged, and its tombstone is handed to that root by the purge's lookup
    When the "ReserveStock" is refused and the refusal is recorded on that root
    Then the root is handed the tombstone of order "order-1" again in the same step, and answers it DUPLICATE
    And the root holds what it decided for the tombstone once

  @C-1331
  Scenario: A second purge does not tell again the roots the first one told
    # Decision 14.174: the lookup is bounded to causes after the stream's
    # previous tombstone.
    Given a process manager "Fulfillment" whose root recorded an event caused by an event of order "order-1"
    And order "order-1" was purged, and that root was handed its tombstone
    And order "order-1" recorded new events after the tombstone, none of which reached that root
    When order "order-1" is purged again
    Then that root is not handed the second tombstone

  @C-1332
  Scenario: A policy's output caused by a purge carries the purge's correlation
    # Decision 14.174 Q-H: the purge's correlation is the caller's when
    # supplied, so an erasure request's id reaches every recipient on the
    # chain (GDPR Art. 19).
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that answers an order's purge with "ReleaseReservation"
    When order "order-1" is purged under an erasure request's correlation
    Then the tombstone of order "order-1" carries that correlation
    And inventory records "ReleaseReservation" under that correlation
