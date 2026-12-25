Feature: Catch-up - an event receiver catches a stream up when an event of it arrives
  The coordinator that keeps the receiver's positions answers, when asked,
  which streams are behind and by how much, and catches them up on
  request; neither runs on its own. See docs/design/cross-process-delivery.md
  §4 and docs/design/readiness-admin.md §5 and §6.

  Background:
    Given a projector "OrderSummary" of aggregate "order"
    And order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4

  # ---------------------------------------------------------------
  # A remote source (bus-interface.md §16.10)
  # ---------------------------------------------------------------

  # C-1262 C-1263 C-1264 (a start reading a saved place in a feed of changes)
  # are retired: there is no such feed; a start goes on with the streams its
  # coordinator has saved as unfinished.

  @MANAGE-SEE-003
  Rule: An operator can ask which handlers are behind, on which streams and by how many of the stream's events, and how many streams they never began; angzarr looks for what a handler missed only then, or when an event of that stream reaches it

    The look compares every stream of an aggregate with the handler's
    positions, so it runs only when asked. It reads no event. That a start
    does not look: C-1478.

  @catch_up @catch_up_admin
  @C-1214
  Scenario: The diagnostic answers the streams behind and omits those the handler is level with
    Given order "0192a6b0-0000-7000-8000-0000000000b1" holds events at sequences 0 to 2
    And order "0192a6b0-0000-7000-8000-0000000000b2" holds events at sequences 0 to 6
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 5, order "0192a6b0-0000-7000-8000-0000000000b1" to next_sequence 1, and nothing of order "0192a6b0-0000-7000-8000-0000000000b2"
    When the operator asks which streams "OrderSummary" is behind on
    Then the answer holds order "0192a6b0-0000-7000-8000-0000000000b1" at position 1, head 3, 2 events behind
    And the answer holds order "0192a6b0-0000-7000-8000-0000000000b2" with no position, head 7, 7 events behind
    And the answer holds nothing of order "0192a6b0-0000-7000-8000-000000000090"
    And no event was read to answer it

  @catch_up @catch_up_admin
  @C-2275
  Scenario: A stream that a handler never began is told apart, whatever it holds for that handler
    # Its events are not read, so none of them is held against the start time.
    Given "OrderSummary" has a start time, and has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 5
    And order "0192a6b0-0000-7000-8000-0000000000b1" recorded its last event before that time, and order "0192a6b0-0000-7000-8000-0000000000b2" after it, and "OrderSummary" began neither
    When the operator asks which streams "OrderSummary" is behind on
    Then the answer holds these two orders, each with no position, so the operator can count the streams never begun
    And no event was read to answer it

  @catch_up @catch_up_admin
  @C-2283
  Scenario: A stream that was deleted while the handler was away is found
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 5
    And the saving of unfinished streams was turned off, and the coordinator crashed after that order was deleted and before telling "OrderSummary"
    When the coordinator has started again, and the operator asks which streams "OrderSummary" is behind on
    Then the answer holds order "0192a6b0-0000-7000-8000-000000000090" at position 5, head 6, 1 event behind
    And a listing of the streams of "order" does not hold it

  @catch_up @catch_up_admin
  @C-1219
  Scenario Outline: An operator who asks what is behind of something unknown is told so
    When the operator <asks>
    Then the call fails <status> with reason <reason>
    And "OrderSummary" is handed nothing

    Examples:
      | asks                                                                  | status              | reason                               |
      | asks which streams "Shipping" is behind on                            | NOT_FOUND           | ANGZARR_REASON_COMPONENT_NOT_FOUND   |
      | asks which streams "OrderSummary" is behind on in aggregate "payment" | FAILED_PRECONDITION | ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD |

  @MANAGE-BACKFILL-001
  Rule: An operator can have a handler given everything it is behind on, for one stream or for all; a failure on one stream does not stop the others, and the operator is told how each one ended

    A stream that gets no further event stays behind until someone asks. A
    handler that sends or acts does so for every old event since its start
    time, so an operator first asks what is behind: MANAGE-SEE-003.

  @catch_up @catch_up_admin
  @C-1215
  Scenario: A catch-up asked for one stream hands that stream up to its head, and nothing else
    Given order "0192a6b0-0000-7000-8000-0000000000b3" holds events at sequences 0 to 3
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2 and nothing of order "0192a6b0-0000-7000-8000-0000000000b3"
    When the operator asks for "OrderSummary" to be caught up on order "0192a6b0-0000-7000-8000-000000000090"
    Then "OrderSummary" is handed the events at sequences 2 to 4 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order
    And it is handed nothing of order "0192a6b0-0000-7000-8000-0000000000b3"
    And the answer reports order "0192a6b0-0000-7000-8000-000000000090" caught up from position 2 to 5, 1 of 1

  @catch_up @catch_up_admin
  @C-1216
  Scenario: A catch-up asked for everything behind hands each stream behind and reports its progress
    Given order "0192a6b0-0000-7000-8000-0000000000b4" holds events at sequences 0 and 1
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3 and nothing of order "0192a6b0-0000-7000-8000-0000000000b4"
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then "OrderSummary" is handed the events at sequences 3 and 4 of order "0192a6b0-0000-7000-8000-000000000090" and 0 and 1 of order "0192a6b0-0000-7000-8000-0000000000b4", each stream in sequence order
    And the answer reports each of the two streams caught up, numbered 1 of 2 and 2 of 2 in the order they ended
    And the diagnostic then answers no stream behind for "OrderSummary"

  @catch_up @catch_up_admin
  @C-1217
  Scenario: A catch-up that meets a failing event stops there
    Given "OrderSummary" has processed nothing
    And "OrderSummary" fails on the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for "OrderSummary" to be caught up on order "0192a6b0-0000-7000-8000-000000000090"
    Then the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090" is dead-lettered
    And the answer reports order "0192a6b0-0000-7000-8000-000000000090" failed at position 2

  @catch_up @catch_up_admin
  @C-2276
  Scenario: A stream that fails does not stop the others
    Given order "0192a6b0-0000-7000-8000-0000000000b4" holds events at sequences 0 and 1
    And "OrderSummary" has processed nothing, and fails on the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then the answer reports order "0192a6b0-0000-7000-8000-000000000090" failed at position 2, and order "0192a6b0-0000-7000-8000-0000000000b4" caught up from no position to 2
    And one dead letter holds the event that failed

  @catch_up @catch_up_admin
  @C-2277
  Scenario: A handler that is suspended is left as it is
    Given angzarr has suspended "OrderSummary", which is behind on order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for "OrderSummary" to be caught up on every stream it is behind on
    Then the answer reports that order suspended
    And "OrderSummary" is handed nothing, and is still suspended

  @catch_up @catch_up_admin
  @C-2274
  Scenario Outline: A catch-up that cannot be done is refused, and says why
    When the operator <asks>
    Then the call fails <status> with reason <reason>
    And "OrderSummary" is handed nothing

    Examples:
      | asks                                                                                  | status              | reason                                     |
      | asks for the aggregate "order" to be caught up on every stream it is behind on        | FAILED_PRECONDITION | ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER |
      | asks for "OrderSummary" to be caught up on an order stream whose root is not 16 bytes | INVALID_ARGUMENT    | ANGZARR_REASON_CATCH_UP_REQUEST_INVALID    |

  @BUS-FEED-001
  Rule: A handler is given the events it lists, of the aggregates it names, and passes over all others; a stream new to it begins when that stream next has an event, or when an operator asks for it, at its first event, or at the first one recorded at or after the start time its platform sets

    A handler added late still gets the history, and one that must not see old
    events need not filter for itself. The start time is a fixed date, the
    same at every start. An aggregate named here is a kind, not one instance.
    How many a handler may follow is the handlers' rule. An event of a type
    that the handler does not list is passed over, and holds nothing up.

  @catch_up
  @C-0994
  Scenario Outline: A handler is given the events it lists of each aggregate it names, and of no other
    Given <handler>
    When an OrderNoted event, which it does not list, and then an OrderPlaced event are recorded for order "order-1", a ReturnReceived event for returns "ret-1" and a PaymentReceived event for payment "pay-1"
    Then it is given <events>, and nothing else
    And it is behind on none of the aggregates it names

    Examples:
      | handler                                                                             | events                                             |
      | a policy "OrderToInventory" translating from "order" to "inventory"                 | the OrderPlaced event                              |
      | a reactor "ShipmentBooker" of aggregate "order"                                     | the OrderPlaced event                              |
      | a projector "OrderSummary" of aggregates "order" and "returns"                      | the OrderPlaced event and the ReturnReceived event |

  @catch_up @start_time
  @C-1449
  Scenario Outline: A handler given a start time is handed nothing recorded before it
    Given order "0192a6b0-0000-7000-8000-000000000090"'s events at sequences 0 to 2 were recorded before "2026-12-01T00:00:00Z", that at 3 at that very instant, and that at 4 after it
    And "OrderSummary" has processed nothing, and its start time is "2026-12-01T00:00:00Z"
    When <asked>
    Then "OrderSummary" is handed the events at sequences 3 to <last> of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

    Examples:
      | asked                                                                                                | last |
      | the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"   | 5    |
      | the operator asks for "OrderSummary" to be caught up on order "0192a6b0-0000-7000-8000-000000000090" | 4    |

  @catch_up @start_time
  @C-1450
  Scenario: A start time passes nothing of a stream the handler has already begun
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And "OrderSummary"'s start time is later than the event at sequence 4 of it was recorded
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

  @BUS-FEED-003
  Rule: A broker is told an event is done only once the event is handled, a dead letter is saved for its stream, or the handler is suspended there; otherwise it is asked to bring the event again

    After "done" the broker forgets the event, so the bus must have it safe:
    what is behind is found again by the handler's place. A failed event is
    not left with the broker, which would bring it again and again, past the
    few tries. One exception: a copy too damaged to say which stream it is
    of is done, with an alert. Bringing it again would not mend it.

  @delivery_configurations
  @parked
  @C-1476
  Scenario Outline: A broker is told that events are done though their handler is not given them now
    Given events reach "OrderSummary" over a broker
    And "OrderSummary" <state>
    When the order's OrderCreated and OrderConfirmed events are delivered
    Then the broker is told each of them is done, and delivers neither again
    And once <mended>, "OrderSummary" is handed both from the store, in sequence order

    Examples:
      | state                                                                                | mended                                              |
      | answers UNAVAILABLE on an order's OrderCreated event, until its dead letter is saved | it can project them and the dead letter is put back |
      | is suspended on the order                                                            | the operator resumes it                             |

  @catch_up @waiting_mark
  @parked
  @C-1510
  Scenario Outline: An event whose outcome cannot be saved is brought again by whatever carried it
    Given events reach "OrderSummary" over a broker
    And "OrderSummary" <outcome> the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090", and the store that keeps what it has handled cannot be written
    When the broker delivers that event
    Then the broker is asked to deliver it again later, and is never told that it is done with
    And once the store can be written, the event counts as handled, with no later event of the order needed

    Examples:
      | outcome                                 |
      | handles                                 |
      | fails, for a cause that then passes, on |

  @catch_up @waiting_mark
  @parked
  @C-1511
  Scenario: An event that arrives while its stream is being handled is not done with until that handling ends
    Given events reach "OrderSummary" over a broker
    And "OrderSummary" is handling the event at sequence 4 of order "0192a6b0-0000-7000-8000-000000000090", on which it never failed
    When the broker delivers the event at sequence 5 of it
    Then the broker is not told that the event is done with while "OrderSummary" is still handling the one before
    And it is told so once "OrderSummary" has handled the event at sequence 5, or a dead letter is saved for the order

  @BUS-ORDER-001
  Rule: A handler is given a stream's events in order, beginning with any it missed, and each one only when it has handled the one before

    A handler that saw events out of order would reach a wrong state. Two
    streams have no order between them. Each call carries one
    event. A call to another process that was given up at its deadline may
    still run beside the next: its logic must stop when it is told so.

  @catch_up
  @C-0958
  Scenario Outline: A handler behind on a stream is given what it missed and then the event that arrived, one in each call
    Given a <kind> "OrderWatcher" of aggregate "order" has processed <processed> of <stream>
    When the event at sequence 5 of that stream arrives for "OrderWatcher"
    Then "OrderWatcher" is handed that stream's events at sequences <first> to 5, each exactly once and in a call of its own, in sequence order, and nothing of any other stream
    And nothing in a call tells an event that was stored from the one that arrived
    And "OrderWatcher" reports no condition

    Examples:
      | kind            | stream                                       | processed                       | first |
      | projector       | order "0192a6b0-0000-7000-8000-000000000090" | nothing                         | 0     |
      | policy          | order "0192a6b0-0000-7000-8000-000000000090" | the events at sequences 0 and 1 | 2     |
      | reactor         | order "0192a6b0-0000-7000-8000-000000000090" | nothing                         | 0     |

  @catch_up
  @C-0961
  Scenario: A projector over several aggregates catches up only the stream an event arrives on
    Given a projector "OrderBoard" of aggregates "order" and "payment", with no position recorded
    And payment "0192a6b0-0000-7000-8000-000000000091" holds events at sequences 0 and 1
    When the event at sequence 2 of payment "0192a6b0-0000-7000-8000-000000000091" arrives for "OrderBoard"
    Then "OrderBoard" is handed the events at sequences 0 to 2 of payment "0192a6b0-0000-7000-8000-000000000091", in sequence order
    And "OrderBoard" is handed nothing of order "0192a6b0-0000-7000-8000-000000000090"

  @projector_delivery
  @C-0840
  Scenario: A projector over two aggregates is given each stream on its own
    Given a projector "AuditLog" of aggregates "order" and "payment"
    And order "0192a6b0-0000-7000-8000-000000000070" and payment "0192a6b0-0000-7000-8000-000000000071" each record events
    When the coordinator delivers to "AuditLog"
    Then "AuditLog" is handed every event of both, one in each call, each stream's in sequence order

  @catch_up
  @C-1218
  Scenario Outline: Two causes to look at one stream at once hand each event once, in order
    Given <handler> has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 1
    When the event at sequence 5 of it arrives for <handler> while <other cause>
    Then <handler> is handed the events at sequences 1 to 5 of it, each exactly once, in sequence order

    Examples:
      | handler                                                              | other cause                                                |
      | "OrderSummary"                                                       | the operator asks for "OrderSummary" to be caught up on it |
      | a policy "OrderToInventory" translating from "order" to "inventory"  | the bus delivers the same event a second time              |

  @BUS-RUN-001
  Rule: When a handler starts or connects, nothing searches for events that it missed or failed on: it goes on with the streams saved as unfinished, and any other waits for its next event or an operator

    A search would load everything at the moment everything restarts. What a
    broker still holds is already on its way, and is delivered. A delete that
    a handler sent and that is still saved goes out (C-1437). That a start goes on with what was saved is
    shown by C-1504 and C-1541.

  @catch_up
  @C-1478
  Scenario: A start looks at no stream but those saved as unfinished
    Given "OrderSummary" is behind on order "0192a6b0-0000-7000-8000-000000000090", all of whose events were recorded before "OrderSummary" was added
    And it failed on order "0192a6b0-0000-7000-8000-0000000000b6" and left a dead letter, and its cause has passed
    And a crash cut off its work on order "0192a6b0-0000-7000-8000-0000000000b5"
    When the coordinator starts again
    Then "OrderSummary" is handed the events of order "0192a6b0-0000-7000-8000-0000000000b5" it had not handled, and nothing of the other two
    And the start listed no stream

  @catch_up @waiting_mark
  @C-1479
  Scenario Outline: A stream that is not saved as unfinished waits for its next event or an operator
    Given "OrderSummary" has processed <processed> of order "0192a6b0-0000-7000-8000-000000000090"
    And <missed>
    When the coordinator restarts
    Then "OrderSummary" is handed nothing
    And the operator who asks which streams "OrderSummary" is behind on is answered that order, <behind>
    When <later>
    Then "OrderSummary" is handed every event of it that it had not handled, in order

    Examples:
      | processed                      | missed                                                                                                                                            | behind          | later                                                      |
      | the events at sequences 0 to 3 | the saving of unfinished streams was turned off, and the coordinator crashed after the event at sequence 4 was committed and before handing it on | 1 event behind  | the operator asks for "OrderSummary" to be caught up on it |
      | nothing                        | it was added after all of the events were committed                                                                                               | 5 events behind | the event at sequence 5 of it is committed here            |

  @catch_up @remote_source
  @parked
  @C-1518
  Scenario Outline: Where unfinished streams are not saved, a handler in another process is told nothing, on connecting, of what was committed while it was away
    Given a projector "OrderArchive" of aggregate "order" run by another process, fed by the stream of the coordinator that holds "order", whose platform has turned the saving of unfinished streams off
    And "OrderArchive" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3, its events at sequences 3 and 4 committed while the stream was lost
    When the stream is restored
    Then no event of order "0192a6b0-0000-7000-8000-000000000090" is handed to "OrderArchive", and the connection listed no stream
    When <later>
    Then "OrderArchive" is handed the events of order "0192a6b0-0000-7000-8000-000000000090" from sequence 3 on, each once, in sequence order

    Examples:
      | later                                                                        |
      | order "0192a6b0-0000-7000-8000-000000000090" records the event at sequence 5 |
      | an operator asks for "OrderArchive" to be caught up on that order            |

  @catch_up
  @parked
  @C-1532
  Scenario: A handler that comes back is given the events its broker still holds
    Given events reach "OrderSummary" over a broker
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3, its events at sequences 3 and 4 committed while "OrderSummary" was away and held by the broker
    When "OrderSummary" connects again
    Then it is handed the events at sequences 3 and 4 of it, each once, in sequence order, with no later event committed
