Feature: Processed state, and a purge that wipes its stream and spends its root
  The driver of a projector, or of a policy, keeps the record of what its
  handler has processed: every stream it has seen, and where it is on each
  (decision 14.68). A projector's run is recorded only after the
  projector's affirmative answer (decision 14.97;
  projector_delivery.feature). A purge ends a stream's life and erases it
  (decision 14.68 as amended by 14.174; bus-interface.md section 7). It
  appends ONE purge event, a StreamClosed, at the stream's next sequence,
  on the meta-event list and terminal, and propagates it: every event
  handler (a projector, a policy, a process manager on the roots its
  events reached, a reactor) is handed it like any other event, its
  position moving past it. What a deleted stream means is the handler's
  business code; one that names no tombstone arm answers nothing for it.
  Once the purge event is propagated, and every output its events caused
  is sent and settled or given up as a dead letter (decision 14.185), the
  stream is WIPED: its events, the purge event, its snapshots and cached
  state, its command ids, the dead letters about its events, and every
  handler's record of it. One StreamClosed is left at sequence 0,
  the stream's only record, never handed to a handler. The root is the
  stream's incarnation, and a purged root is SPENT: from the purge's
  write on, every input to it is refused, and a new life is a new root.
  Other streams' data that the stream's events caused is not wiped; it is
  the handlers' to clear. When the wipe runs differs by runtime (decision
  14.174; bus-interface.md section 12 item 9): the distributed system
  wipes once the next hop has durably accepted the purge event, what that
  leaves a handler not yet past it OPEN until the distributed runtime
  resumes; angzarr-embedded wipes only once every event handler has
  confirmed the purge event, a parked or halted one included. How the
  distributed wipe waits for unsent outputs is OPEN too. A scenario
  handing the purge event to a handler that was not running holds by the
  embedded wait.

  @C-0771
  Scenario: A projector's record of a stream is wiped with the stream once its purge is propagated
    Given a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 3
    When order "order-1" is purged
    Then "OrderSummary" is handed the purge event of order "order-1" at sequence 3
    And once the purge event is propagated, the record of "OrderSummary" holds nothing of order "order-1"

  @C-0772
  Scenario: In angzarr-embedded, a purge is not wiped before every handler has confirmed its purge event
    # Decision 14.174: angzarr-embedded's hub holds every subscription's
    # position in process, so it wipes only once every event handler has
    # handled the purge event with its position past it (a divergence,
    # bus-interface.md section 12 item 9; the distributed rule is C-1345).
    Given an angzarr-embedded application
    And a projector "OrderSummary" of aggregate "order" that has processed order "order-1" to sequence 3
    And the handler of "OrderSummary" is unavailable when order "order-1" is purged
    When the handler of "OrderSummary" becomes available again
    Then "OrderSummary" is handed the purge event of order "order-1" at sequence 3
    And order "order-1" was not wiped before "OrderSummary" confirmed it

  @C-0773
  Scenario: A policy is handed a purged source stream's tombstone
    # Decision 14.174: the tombstone is on the meta-event list, which every
    # event handler always receives beside the types it names. A policy
    # not running at the purge is handed it by angzarr-embedded's wait for
    # every handler; in the distributed system it is OPEN
    # (bus-interface.md section 7).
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
  Scenario: A wiped stream keeps one tombstone at sequence 0, naming its purge event, never handed again
    # Decision 14.174: the wipe removes the purge event with the rest; the
    # tombstone it leaves stands for it, keeps its meta and records its
    # EventRef, the start of what the purge reached, and derives no output.
    Given order "order-1" holds events at sequences 0 to 2
    And a projector "OrderSummary" of aggregate "order"
    When order "order-1" is purged and its stream is wiped
    Then order "order-1" holds only a StreamClosed, at sequence 0
    And that StreamClosed records the purge event's place, order "order-1" at sequence 3, and keeps the purge event's meta
    And "OrderSummary" was handed the purge event once and is handed nothing of order "order-1" after the wipe

  @C-0881
  Scenario: A purged root is purged once: a repeat purge writes nothing
    Given order "order-1" was purged and its purge event propagated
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
    When the edition "what-if" of order "order-1" is purged and its purge event is propagated
    Then the purge succeeds, and the edition "what-if" of order "order-1" holds only a StreamClosed, at sequence 0
    And order "order-1" in main still holds events at sequences 0 to 1

  @C-0882
  Scenario: An edition's purge spends the edition's stream and leaves main's
    # Decision 14.174: the wipe takes the edition's stream, its fork
    # included; the root is spent in that edition only.
    Given order "order-1" holds events at sequences 0 to 1
    And order "order-1" is forked into edition "what-if" with one event of its own
    When the edition "what-if" of order "order-1" is purged and its purge event is propagated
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
    # Decision 14.174: the purge spends the root; its command ids are wiped
    # with the rest, and a new life is a new root.
    Given order "order-1" applied a command "c-1" and was purged
    When the command "c-1" is sent to order "order-1" again, with no expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" holds no event of it

  @C-1330
  Scenario: A refusal recorded after a purge reached its root still hands it the tombstone, once
    # Decision 14.174: a process manager writing an event caused by an
    # event of a purged (spent) stream is handed the stream's StreamClosed
    # in the same step, answered DUPLICATE where it already holds one; the
    # check keys on the root being spent, never on a sequence. A refusal's
    # event is caused by the event that caused the refused command
    # (process-managers.md section 5), so it can arrive after the purge's
    # lookup; the wipe waits for the refused command (decision 14.185).
    Given a process manager "Fulfillment" whose root recorded an event and sent "ReserveStock" because of an event of order "order-1"
    And order "order-1" is purged, its tombstone handed to that root by the purge's lookup, and is not yet wiped
    When the "ReserveStock" is refused and the refusal is recorded on that root
    Then the root is handed the StreamClosed of order "order-1" in the same step, and answers it DUPLICATE
    And the root holds what it decided for the purge once

  @C-1331
  Scenario: A purged root is never purged again, so no root is told of it twice
    # Decision 14.174: a root is spent by its purge, so the process
    # manager's lookup needs no bound.
    Given a process manager "Fulfillment" whose root recorded an event caused by an event of order "order-1"
    And order "order-1" was purged, that root was handed its tombstone, and the stream wiped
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
    Given order "order-1" was purged and its purge event propagated
    When a client's command to order "order-1" carries an expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1341
  Scenario: A sequence-finding input to a purged root is refused: its only event is terminal
    # Decision 14.174: a new life is a new root, never the spent one.
    Given order "order-1" was purged and its purge event propagated
    When a client's command to order "order-1" carries no expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1342
  Scenario: A sequence-finding input to a new root starts a new life
    # Decision 14.174: the root is the incarnation; a new root shares no
    # EventRef, and so no output id, with the purged one.
    Given order "order-1" was purged and its purge event propagated
    When a client's command to a new order root carries no expected sequence
    Then it is applied, its events starting at sequence 0 of the new root
    And order "order-1" still holds only a StreamClosed, at sequence 0

  @C-1343
  Scenario: An input arriving between a purge's write and its wipe is refused
    # Decision 14.174: the purge event is terminal, so the root is spent
    # from the purge's write on.
    Given order "order-1" was purged, and is not yet wiped
    When a client's command to order "order-1" carries no expected sequence
    Then it is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED, before business code
    And nothing follows the purge event of order "order-1"

  @C-1344
  Scenario: A late copy of a purged stream's event, after the wipe, is dropped
    # Decision 14.174: the wipe deletes the handler's position, so a late
    # copy, by value or by reference, sits past a gap from sequence 0;
    # gap repair finds only the residual tombstone, and it is no miss.
    # A handler not past the purge event at the wipe is OPEN
    # (bus-interface.md section 7); its option (a) would change this.
    Given a policy "OrderFulfillment" translating from "order" to "inventory"
    And order "order-1" was purged and its purge event propagated
    When "OrderFulfillment" is delivered a late copy of an event of order "order-1"
    Then "OrderFulfillment"'s React is not called
    And nothing is dead-lettered and no record of order "order-1" is written for "OrderFulfillment"

  @C-1345
  Scenario: In the distributed system, a purge wipes once the next hop has durably accepted its purge event, not when every handler is past it
    # Decision 14.174, the owner's ruling: propagation is a hop-by-hop
    # handoff. angzarr-embedded waits for every handler instead (C-0772,
    # C-1347): a divergence it tags (bus-interface.md section 12 item 9).
    Given a distributed application whose event handlers are fed by a broker
    And a projector "OrderSummary" of aggregate "order" is not running
    When order "order-1" is purged
    Then order "order-1" is not wiped before the broker confirms the purge event's publish
    And once it is confirmed, order "order-1" is wiped, though "OrderSummary" has not been handed the purge event

  @C-1346
  Scenario: In the distributed system, a purge whose publish fails is not wiped
    # Decision 14.174: a publish retried and given up is no acceptance by
    # the next hop; what then is OPEN until the distributed runtime
    # resumes. angzarr-embedded hands an unpublished purge event at its
    # next start and waits for every handler (C-0772): a divergence it
    # tags (bus-interface.md section 12 item 9).
    Given a distributed application whose event handlers are fed by a broker
    And every publish of the purge event of order "order-1" fails
    When order "order-1" is purged
    Then order "order-1" is not wiped, and its purge event stays its last event
    And a client's command to order "order-1" is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED

  @C-1347
  Scenario: In angzarr-embedded, a parked projector delays the wipe until its letter is released and it handles the purge event
    # Decision 14.174: a parked subscription holds the wipe until it
    # confirms the purge event; the root is spent meanwhile.
    Given an angzarr-embedded application
    And a projector "OrderSummary" of aggregate "order" has parked order "order-1" on a dead letter
    When order "order-1" is purged
    Then order "order-1" is not wiped
    And a client's command to order "order-1" is answered FAILED_PRECONDITION with reason ANGZARR_REASON_STREAM_PURGED
    When the letter is replayed and "OrderSummary" handles the purge event of order "order-1"
    Then order "order-1" is wiped, and holds only a StreamClosed, at sequence 0

  @C-1348
  Scenario: After the wipe, what a purge reached is read back from its tombstone along the causes
    # Decision 14.174: the reach is the by-cause query started from the
    # purge event the tombstone records, followed recursively; a downstream
    # purge's tombstone names the upstream purge as its cause. No
    # recipient list is kept.
    # A policy's purge meta-event, sent by the ordinary output path
    # (bus-interface.md section 7.1), names its triggering event as its
    # cause, as any output does.
    Given a process manager "Fulfillment" recorded an event on a root, caused by the purge event of order "order-1"
    And a policy "CustomerErasure" answered that purge event by sending customer "cust-1" the purge meta-event
    And order "order-1" and customer "cust-1" are both wiped
    When the operator asks what the purge of order "order-1" reached
    Then the answer holds the event of "Fulfillment"'s root and the tombstone of customer "cust-1"
    And the tombstone of customer "cust-1" names the purge event of order "order-1" as its cause

  # ---------------------------------------------------------------
  # A purge an event handler requests (decision 14.174)
  # ---------------------------------------------------------------

  @C-1349
  Scenario: In the build without purge, a purge meta-event a handler sends removes nothing and is dead-lettered at the sender
    # Decision 14.174: purge is a meta-event whose processing is disabled
    # in the build without purge; the target refuses it, and the sender
    # keeps it as a letter to replay once the application is built with
    # purge.
    Given the application is built without purge
    And a policy "CustomerErasure" that answers an order's purge by sending customer "cust-1" the purge meta-event
    When order "order-1"'s purge event reaches "CustomerErasure"
    Then customer "cust-1" refuses the purge meta-event with reason ANGZARR_REASON_PURGE_NOT_ENABLED, and keeps every event
    And "CustomerErasure" dead-letters it, an alert is raised, and its failure setting applies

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
    # purge event as every event handler is, and the wipe takes what it
    # kept of the stream (C-1415).
    Given a reactor "CustomerEraser" that answers "ErasureRequested" by deleting the customer's outside record and sending that same customer the purge meta-event
    And customer "cust-1" recorded "ErasureRequested"
    When customer "cust-1"'s "ErasureRequested" is delivered to "CustomerEraser"
    Then the outside record of customer "cust-1" is deleted
    And customer "cust-1" is purged, its purge event naming its "ErasureRequested" as its cause
    And "CustomerEraser" is handed the purge event of customer "cust-1"
    And once customer "cust-1" is wiped, nothing "CustomerEraser" kept of it remains

  @C-1442
  Scenario: A purge is not wiped before what its stream's events caused is sent
    # Decision 14.185: nothing a handler decided to send vanishes with the
    # stream that caused it, a report that it cleaned up least of all.
    Given an angzarr-embedded application
    And a reactor "CustomerEraser" that answered customer "cust-1"'s "ErasureRequested" by deleting the customer's outside record and reporting the fact "OutsideRecordDeleted" to erasure register "reg-1"
    And erasure register "reg-1" is unreachable
    When customer "cust-1" is purged and every event handler has confirmed its purge event
    Then customer "cust-1" is not wiped
    When erasure register "reg-1" becomes reachable again
    Then erasure register "reg-1" records "OutsideRecordDeleted" once
    And customer "cust-1" is wiped, and holds only a StreamClosed, at sequence 0

  @C-1443
  Scenario: An output given up at its retry limit no longer delays the wipe, and its dead letter outlives it
    # Decision 14.185: the accepted cost is a delay up to the retry limit.
    # The letter is about the register it was sent to, so the wipe of the
    # customer leaves it to be replayed.
    Given an angzarr-embedded application
    And a reactor "CustomerEraser" that answered customer "cust-1"'s "ErasureRequested" by reporting the fact "OutsideRecordDeleted" to erasure register "reg-1"
    And customer "cust-1" is purged and every event handler has confirmed its purge event
    When erasure register "reg-1" stays unreachable past the fact's retry limit
    Then the fact "OutsideRecordDeleted" is dead-lettered and alerted
    And customer "cust-1" is wiped, and holds only a StreamClosed, at sequence 0
    And the dead letter is kept, and once erasure register "reg-1" is reachable its replay records "OutsideRecordDeleted"

  @C-1444
  Scenario Outline: A command replayed after its source stream was wiped, and refused, is the operator's to act on
    # Decision 14.185: the event that caused the command is erased, so its
    # sender is not asked to answer the refusal. The replay stays allowed:
    # the destination may still need the command.
    Given <sender> sent inventory "sku-1" the command "ReserveStock" because of an event of order "order-1"
    And "ReserveStock" was given up at its retry limit and kept as a dead letter
    And order "order-1" was then purged and wiped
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
  Scenario: Asking what the purge of a stream never purged reached is answered empty
    # Decision 14.182: an empty answer, not an error.
    Given order "order-2" has events and was never purged
    When the operator asks what the purge of order "order-2" reached
    Then the answer names no purge event and nothing reached
    And it is not an error

  # C-1363 (a purge for an aggregate the handler does not declare,
  # refused) is retired: no declaration gates a purge meta-event (decision
  # 14.174). Its id is never reused.
