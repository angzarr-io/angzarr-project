Feature: Processed state, and a purge that erases its stream and spends its root
  The driver of a projector, or of a policy, keeps the record of what its
  handler has processed: every stream it has seen, and where it is on each
  (decision 14.68). A projector's run is recorded only after the
  projector's affirmative answer (decision 14.97;
  projector_delivery.feature). A purge ends a stream's life and erases it
  in one write, unconditionally, waiting for nothing (decisions 14.174 and
  14.191; bus-interface.md section 7): its events, its snapshots and cached
  state, its command ids, every handler's record of it, the dead letters
  about its events and those addressed to it, and every message its events
  caused that is not yet sent. One StreamClosed is left, the stream's only
  record. It records the purge event: the place the purge had in the
  stream, which is what every event handler (a projector, a policy, a
  process manager on the roots its events reached, a reactor) is handed,
  whenever it next runs the stream, however far behind it was. The events
  it had not reached are gone. What a deleted stream means is the handler's
  business code; one that names no arm for it answers nothing. What the
  purge event itself causes is sent as any message.
  The root is the stream's incarnation, and a purged root is SPENT: from
  the purge's write on, every input to it is refused, and a new life is a
  new root. Other streams' data that the stream's events caused is not
  erased; it is the handlers' to clear. A stream an edition was forked from
  is not purged while that fork exists (decision 14.192). "Purge event" and
  "tombstone" below name the same event.

  @C-0771
  Scenario: A projector up to date with a stream is handed its purge event, and nothing else is kept of the stream
    Given a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 3
    When order "order-1" is purged
    Then "OrderSummary" is handed the purge event of order "order-1" at sequence 3
    And the record of "OrderSummary" holds order "order-1" past its purge event, and nothing else of it

  @C-0772
  Scenario Outline: A purge waits for no handler, and one that could not be handed its purge event is handed it when it next runs the stream
    # Decision 14.191: a purge is unconditional, in every runtime. What a
    # handler had not reached is gone, and the purge event is left for it.
    Given order "order-1" holds events at sequences 0 to 4
    And a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 2 and is <held>
    When order "order-1" is purged
    Then order "order-1" is erased at once, and holds only a StreamClosed
    And when <it runs again>, "OrderSummary" is handed the purge event of order "order-1" at sequence 5, and none of the events at sequences 2 to 4
    And nothing is reported missing and nothing is dead-lettered

    Examples:
      | held                                                        | it runs again                                        |
      | not running                                                 | "OrderSummary" starts again                          |
      | suspended on it                                             | the operator resumes "OrderSummary" on it            |
      | behind, no event of it arriving                             | the operator asks for "OrderSummary" to be caught up |
      | stuck on the event at sequence 2, its business process away | its business process is back                         |

  @C-0773
  Scenario: A policy is handed a purged source stream's tombstone
    # Decision 14.174: the tombstone is on the meta-event list, which every
    # event handler always receives beside the types it names.
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that has processed order "order-1" to sequence 2
    And order "order-1" is purged while "OrderFulfillment" is not running
    When the operator asks for "OrderFulfillment" to be caught up on order "order-1"
    Then "OrderFulfillment"'s React is handed the tombstone of order "order-1" at sequence 2
    And the position of "OrderFulfillment" on order "order-1" moves past the tombstone

  @C-0774
  Scenario: A stream the record holds and the store still lists is not gone
    Given a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 3
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then "OrderSummary" is handed nothing of order "order-1"
    And the record of "OrderSummary" still holds order "order-1" at sequence 3

  @C-0880
  Scenario: A purged stream keeps one tombstone, naming its purge event, handed to each handler once
    # Decisions 14.174 and 14.191: the tombstone stands for the purge
    # event, keeps its meta and records its place, the start of what the
    # purge reached.
    Given order "order-1" holds events at sequences 0 to 2
    And a projector "OrderSummary" of aggregate "order"
    When order "order-1" is purged
    Then order "order-1" holds only a StreamClosed, at sequence 0
    And that StreamClosed records the purge event's place, order "order-1" at sequence 3, and keeps the purge's meta
    And "OrderSummary" is handed the purge event once, at sequence 3, and never at sequence 0

  @C-0881
  Scenario: A purged root is purged once: a repeat purge writes nothing
    Given order "order-1" was purged
    When order "order-1" is purged
    Then order "order-1" still holds only a StreamClosed, at sequence 0
    And no handler of order "order-1" is handed anything

  @C-1087
  Scenario: An ended edition's stream may be purged
    # Owner ruling R6, 2026-12-10 (decision 14.144): purging an ended
    # edition's stream is allowed in the purge build variants; its
    # EditionEnded is no bar to it.
    Given order "order-1" holds events at sequences 0 to 1
    And order "order-1" is forked into edition "what-if" with one event of its own
    And edition "what-if" is ended
    When the edition "what-if" of order "order-1" is purged
    Then the purge succeeds, and the edition "what-if" of order "order-1" holds only a StreamClosed, at sequence 0
    And order "order-1" in main still holds events at sequences 0 to 1

  @C-0882
  Scenario: An edition's purge spends the edition's stream and leaves main's
    # Decision 14.174: the purge takes the edition's stream, its fork
    # included; the root is spent in that edition only.
    Given order "order-1" holds events at sequences 0 to 1
    And order "order-1" is forked into edition "what-if" with one event of its own
    When the edition "what-if" of order "order-1" is purged
    Then the edition "what-if" of order "order-1" holds only a StreamClosed, at sequence 0
    And a client's command to order "order-1" in edition "what-if" is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED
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
    And the position of "OrderWatcher" on order "order-1" moves past the tombstone

    Examples:
      | kind      |
      | policy    |
      | projector |
      | reactor   |

  @C-1316
  Scenario: A command resent after its stream's purge is refused, never applied again
    # Decision 14.174: the purge spends the root; its command ids are erased
    # with the rest, and a new life is a new root.
    Given order "order-1" applied a command "c-1" and was purged
    When the command "c-1" is sent to order "order-1" again, with no expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" holds no event of it

  @C-1331
  Scenario: A purged root is never purged again, so no root is told of it twice
    # Decision 14.174: a root is spent by its purge, so the process
    # manager's lookup needs no bound.
    Given a process manager "Fulfillment" whose root recorded an event caused by an event of order "order-1"
    And order "order-1" was purged, and that root was handed its tombstone
    When order "order-1" is purged again
    Then nothing is written to order "order-1"
    And that root is not handed the tombstone again

  @C-1332
  Scenario: A policy's output caused by a purge carries the purge's correlation
    # Decision 14.174 Q-H: the purge's correlation is the caller's when
    # supplied, so an erasure request's id reaches every recipient on the
    # chain (GDPR Art. 19).
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that answers an order's purge with "ReleaseReservation"
    When order "order-1" is purged under an erasure request's correlation
    Then the tombstone of order "order-1" carries that correlation
    And inventory records "ReleaseReservation" under that correlation

  # ---------------------------------------------------------------
  # A purged root is spent (decision 14.174)
  # ---------------------------------------------------------------

  @C-1340
  Scenario: An input carrying an expected sequence to a purged root is refused as purged, not as a sequence conflict
    # Decision 14.174: the spent-root check runs before the expected
    # sequence, which plays no part; the client learns the true reason and
    # is not invited to retry as a conflict would.
    Given order "order-1" was purged
    When a client's command to order "order-1" carries an expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1341
  Scenario: A sequence-finding input to a purged root is refused: its only event is terminal
    # Decision 14.174: a new life is a new root, never the spent one.
    Given order "order-1" was purged
    When a client's command to order "order-1" carries no expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1342
  Scenario: A sequence-finding input to a new root starts a new life
    # Decision 14.174: the root is the incarnation; a new root shares no
    # EventRef, and so no output id, with the purged one.
    Given order "order-1" was purged
    When a client's command to a new order root carries no expected sequence
    Then it is applied, its events starting at sequence 0 of the new root
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1344
  Scenario Outline: A late copy of a purged stream's event is never handed
    # Decision 14.191: the event is erased. A handler still owed the purge
    # event is handed that instead; one past it is handed nothing.
    Given a policy "OrderFulfillment" translating from "order" to "inventory"
    And order "order-1" was purged, and "OrderFulfillment" <standing>
    When "OrderFulfillment" is delivered a late copy of an event of order "order-1"
    Then that event is not handed to "OrderFulfillment"
    And <outcome>
    And nothing is dead-lettered

    Examples:
      | standing                              | outcome                                                              |
      | has handled its purge event           | "OrderFulfillment" is handed nothing                                 |
      | has not been handed its purge event   | "OrderFulfillment" is handed the purge event of order "order-1" once |

  @C-1347
  Scenario: A stream parked for a handler is purged all the same, and the park goes with its letter
    # Decision 14.191: a park holds events back, never an erasure; the
    # letter holds what the purge erases.
    Given a projector "OrderSummary" of aggregate "order" has parked order "order-1" on a dead letter
    When order "order-1" is purged
    Then order "order-1" holds only a StreamClosed
    And the dead letter is gone, and "OrderSummary" is not parked on order "order-1"
    And "OrderSummary" is handed the purge event of order "order-1"

  @C-1348
  Scenario: What a purge reached is read back from its tombstone along the causes
    # Decision 14.174: the reach is the by-cause query started from the
    # purge event the tombstone records, followed recursively; a downstream
    # purge's tombstone names the upstream purge as its cause. No
    # recipient list is kept.
    # A policy's purge meta-event, sent by the ordinary output path
    # (bus-interface.md section 7.1), names its triggering event as its
    # cause, as any output does.
    Given a process manager "Fulfillment" recorded an event on a root, caused by the purge event of order "order-1"
    And a policy "CustomerErasure" answered that purge event by sending customer "cust-1" the purge meta-event
    And customer "cust-1" was purged by it
    When the operator asks what the purge of order "order-1" reached
    Then the answer holds the event of "Fulfillment"'s root and the purge event of customer "cust-1", at the place it had in that stream
    And the tombstone of customer "cust-1" names the purge event of order "order-1" as its cause

  # ---------------------------------------------------------------
  # A purge an event handler requests (decision 14.174)
  # ---------------------------------------------------------------

  @C-1349
  Scenario: In the build without purge, a purge meta-event a handler sends removes nothing and is dead-lettered at the sender
    # Decision 14.174: purge is a meta-event whose processing is disabled
    # in the build without purge; the target refuses it as its sender's
    # error, never retried (decision 14.191), and the sender
    # keeps it as a letter to replay once the application is built with
    # purge.
    Given the application is built without purge
    And a policy "CustomerErasure", its outputs sent directly, that answers an order's "ErasureRequested" by sending customer "cust-1" the purge meta-event
    When order "order-1" records "ErasureRequested"
    Then customer "cust-1" refuses the purge meta-event with reason ANGZARR_REASON_PURGE_NOT_ENABLED, and keeps every event
    And "CustomerErasure" dead-letters it, an alert is raised, and its position does not pass the "ErasureRequested" event

  @C-1365
  Scenario: A process manager's purge request goes to the aggregate its Cover names
    # Decision 14.179: the purge meta-event's type belongs to no aggregate,
    # so its Cover's aggregate, the process manager's, is the one used; the
    # root is the Cover's, and the edition the trigger's, stamped.
    Given a process manager "Fulfillment" recorded an event on a root, caused by an event of order "order-1"
    And "Fulfillment" answers the purge event of order "order-1" by sending the purge meta-event under a Cover naming aggregate "customer" and root "cust-1"
    When order "order-1" is purged
    Then customer "cust-1" on the main timeline is purged, its purge event naming the purge event of order "order-1" as its cause
    And no other stream is purged

  @C-1437
  Scenario: A reactor purges the stream that triggered it once it has cleaned up outside
    # Decision 14.184: a reactor's outputs may name its trigger's own
    # stream, the purge meta-event included. The reactor is handed the
    # purge event as every event handler is, and the purge erases what it
    # kept of the stream (C-1415).
    Given a reactor "CustomerEraser" that answers "ErasureRequested" by deleting the customer's outside record and sending that same customer the purge meta-event
    And customer "cust-1" recorded "ErasureRequested"
    When customer "cust-1"'s "ErasureRequested" is delivered to "CustomerEraser"
    Then the outside record of customer "cust-1" is deleted
    And customer "cust-1" is purged, its purge event naming its "ErasureRequested" as its cause
    And "CustomerEraser" is handed the purge event of customer "cust-1"
    And nothing "CustomerEraser" kept of it remains

  @C-1442
  Scenario Outline: A purge erases what the stream's events caused and is not yet sent
    # Decision 14.191: a purge is unconditional, a suspended handler's
    # messages included; an unreachable destination would otherwise hold an
    # erasure.
    Given a policy "OrderFulfillment" that answered an event of order "order-1" with a "ReserveStock" command for inventory "sku-1", not yet sent because <cause>
    When order "order-1" is purged
    Then order "order-1" holds only a StreamClosed at once
    And inventory "sku-1" is never sent that "ReserveStock"
    And no dead letter is written for it

    Examples:
      | cause                                                   |
      | inventory "sku-1" is unreachable                        |
      | the operator suspended "OrderFulfillment" on the order  |

  @C-1443
  Scenario Outline: A dead letter addressed to another stream outlives the purge of the stream that caused it, and one addressed to the purged stream does not
    # The letter is about the stream it was sent to. For owner review
    # (decision 14.191, a default): letters addressed to a purged stream go
    # with it, since a replay of one could only be refused.
    Given a dead letter holds a fact an event of <source> caused, sent to <destination>
    When order "order-1" is purged
    Then the dead letter <outcome>

    Examples:
      | source              | destination               | outcome                                                       |
      | order "order-1"     | erasure register "reg-1"  | is kept, and its replay records the fact on register "reg-1"  |
      | customer "cust-1"   | order "order-1"           | is gone                                                       |

  @C-1444
  Scenario Outline: A command replayed after its source stream was purged, and refused, is the operator's to act on
    # Decision 14.191: the event that caused the command is erased, so its
    # sender is not asked to answer the refusal. The replay stays allowed:
    # the destination may still need the command.
    Given <sender> sent inventory "sku-1" the command "ReserveStock" because of an event of order "order-1"
    And "ReserveStock" met a bug of inventory's and was kept as a dead letter
    And order "order-1" was then purged
    When the operator replays the dead letter, and inventory "sku-1" refuses "ReserveStock" with OutOfStock
    Then the replay is recorded failed, its why the refusal OutOfStock
    And the refusal is not handed to <sender>
    And the dead letter is kept

    Examples:
      | sender                              |
      | the policy "OrderFulfillment"       |
      | the process manager "Fulfillment"   |
      | the reactor "StockBooker"           |

  @C-1445
  Scenario Outline: Asking before a purge shows what it would leave undelivered, and changes nothing
    # Decision 14.191: the purge waits for nothing, so the operator looks
    # first; an empty answer is no error (decision 14.182). Only a message
    # outbox holds messages not yet sent (decision 14.194).
    Given order "order-2" was never purged, and its events caused <undelivered>
    When the operator asks what the purge of order "order-2" reached
    Then the answer names no purge event, and <answer>
    And order "order-2" is unchanged, and nothing is sent or held for the asking

    Examples:
      | undelivered                                                            | answer                                                      |
      | nothing that is still undelivered                                      | nothing reached                                             |
      | a dead letter, its handler sending directly                            | the dead letter, with its cause                             |
      | a "ReserveStock" command waiting in a message outbox and a dead letter | the unsent command and the dead letter, each with its cause |

  @C-1464
  Scenario: A step running when its stream is purged leaves nothing, and its handler is handed the purge event
    # Decision 14.191: the answer was decided on events that are erased.
    Given a policy "OrderFulfillment" is reacting to an event of order "order-1" it was handed
    When order "order-1" is purged before "OrderFulfillment" answers, and it then answers with "ReserveStock"
    Then "ReserveStock" is never sent, and nothing of the answer is saved
    And "OrderFulfillment" is handed the purge event of order "order-1"

  @C-1465
  Scenario: What a handler sends because of the purge itself is sent and answered as any message
    # Decision 14.191: only what the erased events caused is erased.
    Given a policy "OrderFulfillment" translating from "order" to "inventory" that answers an order's purge with a "ReleaseReservation" command for inventory "sku-1"
    When order "order-1" is purged, and inventory "sku-1" refuses "ReleaseReservation"
    Then "OrderFulfillment"'s refusal callback is handed the refusal, its trigger the purge event of order "order-1" at the place it had

  @C-1466
  Scenario: A suspended handler with a store of its own erases its part when the purge event reaches it, before it is resumed
    # Decision 14.191: a suspension holds what is handed, never an erasure.
    Given a reactor "ShipmentBooker" run by another process, holding a kept state for order "order-1" and an unsent message an event of it caused
    And the operator suspended "ShipmentBooker" on order "order-1"
    When order "order-1" is purged and its purge event reaches that process
    Then "ShipmentBooker"'s process holds neither the kept state nor the unsent message
    And "ShipmentBooker" is handed the purge event only once it is resumed

  @C-1467
  Scenario: A process manager's workflow that has ended is not told of a purge, and holds no one back
    # Decision 14.191: the workflow closed itself, so there is no one left
    # to tell; it is logged, never dead-lettered.
    Given a process manager "Fulfillment" with two workflows that each recorded an event caused by an event of order "order-1"
    And the first of them has since ended itself
    When order "order-1" is purged
    Then the second is handed the tombstone of order "order-1"
    And the first records nothing, no dead letter is written and "Fulfillment" is not parked on order "order-1"

  @C-1468
  Scenario: A process manager purges the stream that triggered it
    # Decision 14.191, a default for owner review: a process manager may, as
    # a reactor may (C-1437); a policy may not (C-0784).
    Given a process manager "Erasure" that answers a customer's "ErasureApproved" by sending that same customer the purge meta-event
    When customer "cust-1" records "ErasureApproved"
    Then customer "cust-1" is purged, its purge event naming its "ErasureApproved" as its cause
    And nothing is dead-lettered

  # ---------------------------------------------------------------
  # A purge of a stream editions were forked from (decision 14.192)
  # ---------------------------------------------------------------

  @C-1469
  Scenario Outline: A stream editions were forked from is not purged while a fork of it exists
    # Decision 14.192: an edition reads its parent's events below its fork,
    # so the purge would erase history the edition still shows.
    Given order "order-1" holds events at sequences 0 to 5
    And order "order-1" is forked into edition "what-if" at sequence 2 and into edition "audit" at sequence 4
    And edition "audit" <state>
    When order "order-1" in main is purged
    Then the purge is refused FAILED_PRECONDITION with reason ANGZARR_REASON_PURGE_EDITIONS_EXIST, naming edition "what-if" at sequence 2 and edition "audit" at sequence 4
    And order "order-1" still holds its events at sequences 0 to 5
    And no handler is handed a purge event

    Examples:
      | state         |
      | is still open |
      | has ended     |

  @C-1470
  Scenario: Once every edition's stream forked from it is purged, the stream may be purged
    Given order "order-1" is forked into edition "what-if" only
    And the edition "what-if" of order "order-1" was purged
    When order "order-1" in main is purged
    Then order "order-1" in main holds only a StreamClosed

  @C-1471
  Scenario: An edition is not forked from a purged stream
    # Decision 14.192, a default for owner review: its history is erased,
    # and its root spent.
    Given order "order-1" was purged
    When ForkStream forks order "order-1" into edition "what-if" at sequence 0
    Then the request is refused FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED
    And no EditionCreated is written

  # C-1330 (a refusal recorded after a purge) is retired: a message the
  # purged stream's events caused is erased or already answered for, and a
  # late refusal of one is recorded nowhere (decision 14.191). C-1343 (an
  # input between a purge's write and its wipe) is retired: a purge is one
  # write (C-1341). C-1345 and C-1346 (when the distributed system wipes)
  # are retired: a purge waits for nothing, alike in every runtime (C-0772).
  # Their ids are never reused.

  # C-1363 (a purge for an aggregate the handler does not declare,
  # refused) is retired: no declaration gates a purge meta-event (decision
  # 14.174). Its id is never reused.
