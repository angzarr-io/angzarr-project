Feature: Catch-up - an event receiver catches a stream up when an event of it arrives
  An event receiver (a policy, a process manager, a projector) catches a
  stream up when an event of that stream arrives for it: it first reads
  the stream from its position, then handles the event (decision 14.166).
  A start, a serve or a reconnect lists no stream: a receiver goes on with
  the streams it was stopped on, which it marked when it stopped, and looks
  for nothing else (decision 14.199), so a start costs the same whatever the
  store holds. Business code cannot tell a
  caught-up event from an arriving one: both are one stream's EventBook
  through the same call. A handler's position is kept per (handler,
  stream) and marked only after the handler answers success (decision
  14.123), so nothing is handled twice or skipped. There is no store-wide
  position and no order across streams.

  A stream no new event arrives on stays behind until one does. The
  coordinator that keeps the receiver's positions answers, when asked,
  which streams are behind and by how much, and catches them up on
  request; neither runs on its own. See docs/design/cross-process-delivery.md
  §4 and docs/design/readiness-admin.md §5 and §6.

  Background:
    Given a projector "OrderSummary" of aggregate "order"
    And order "0192a6b0-0000-7000-8000-000000000090" holds events at sequences 0 to 4

  # ---------------------------------------------------------------
  # The catch-up: an event arrives for a stream
  # ---------------------------------------------------------------

  @catch_up
  @C-0958
  Scenario: An event of a stream the handler is behind on is handled after the stream is caught up, missing none and repeating none
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5 of order "0192a6b0-0000-7000-8000-000000000090", each exactly once, in sequence order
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
  Scenario: A handler over several aggregates catches up only the stream an event arrives on
    Given a process manager "Fulfillment" handling events of aggregates "order" and "payment", with no position recorded
    And payment "0192a6b0-0000-7000-8000-000000000091" holds events at sequences 0 and 1
    When the event at sequence 2 of payment "0192a6b0-0000-7000-8000-000000000091" arrives for "Fulfillment"
    Then "Fulfillment" is handed the events at sequences 0 to 2 of payment "0192a6b0-0000-7000-8000-000000000091", in sequence order
    And "Fulfillment" is handed nothing of order "0192a6b0-0000-7000-8000-000000000090"

  @catch_up
  @C-1212
  Scenario: A handler added over existing history builds a stream the first time an event of it arrives
    Given "OrderSummary" has processed nothing
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 0 to 5 of order "0192a6b0-0000-7000-8000-000000000090", each exactly once, in sequence order

  @catch_up
  @C-1213
  Scenario: A stream no event arrives on stays behind, and the diagnostic shows it
    Given order "0192a6b0-0000-7000-8000-000000000090"'s events were all committed before "OrderSummary" was first started
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And the coordinator has restarted, and no event of order "0192a6b0-0000-7000-8000-000000000090" has arrived since
    When the operator asks which streams "OrderSummary" is behind on
    Then the answer holds order "0192a6b0-0000-7000-8000-000000000090" at position 2, head 5, 3 events behind
    And "OrderSummary" has been handed nothing of it

  # ---------------------------------------------------------------
  # A remote source (bus-interface.md §16.10)
  # ---------------------------------------------------------------

  @catch_up @remote_source
  @C-1451
  Scenario: A handler in another process is fed as a local one is, from its own position
    # Decision 14.186: one feed path, so an arriving event has a remote
    # handler catch its stream up, in order, as it has a local one.
    Given a projector "OrderArchive" of aggregate "order" run by another process, fed by the stream of the coordinator that holds "order"
    And "OrderArchive" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3
    When its stream is lost and restored, and the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" is recorded
    Then "OrderArchive" is handed the events at sequences 3 to 5 of order "0192a6b0-0000-7000-8000-000000000090", each exactly once, in sequence order

  @catch_up @remote_source
  @C-1518
  Scenario Outline: A handler in another process is told nothing, on connecting, of what was committed while it was away
    # Decision 14.202: a stream that is opened sends what commits from then
    # on. What stopped meanwhile waits for its next event, or an operator.
    Given a projector "OrderArchive" of aggregate "order" run by another process, fed by the stream of the coordinator that holds "order"
    And "OrderArchive" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 4, its event at sequence 4 committed while the stream was lost
    When the stream is restored
    Then no event of order "0192a6b0-0000-7000-8000-000000000090" is handed to "OrderArchive"
    When <later>
    Then "OrderArchive" is handed the events of order "0192a6b0-0000-7000-8000-000000000090" from sequence 4 on, in sequence order

    Examples:
      | later                                                                                    |
      | order "0192a6b0-0000-7000-8000-000000000090" records the event at sequence 5              |
      | an operator asks for "OrderArchive" to be caught up on that order                         |

  @catch_up @remote_source
  @C-1519
  Scenario: An event that cannot be upcast holds one stream of a handler in another process
    # Decision 14.202: the event fails, so its stream waits. The connection
    # and every other stream are not its failure's to stop.
    Given a projector "OrderArchive" of aggregate "order" run by another process, fed by the stream of the coordinator that holds "order"
    And an event of order "0192a6b0-0000-7000-8000-000000000090" cannot be upcast where it is held
    When that event is committed, and then an event of order "0192a6b0-0000-7000-8000-000000000091"
    Then "OrderArchive" is handed the event of order "0192a6b0-0000-7000-8000-000000000091"
    And it is held on order "0192a6b0-0000-7000-8000-000000000090", at that event
    And its connection to the coordinator was not dropped

  @catch_up @remote_source
  @C-1452
  Scenario: A process manager reading an aggregate a coordinator elsewhere holds is refused
    Given aggregate "order" is held by a coordinator elsewhere, whose stream the host gives
    When a process manager "Fulfillment" handling events of aggregate "order" is registered
    Then the registration is refused INTERNAL ANGZARR_REASON_REMOTE_SOURCE, naming "Fulfillment" and "order"
    And nothing is registered

  # ---------------------------------------------------------------
  # A handler's records are its own (event-receivers.md §1)
  # ---------------------------------------------------------------

  @catch_up
  @C-1520
  Scenario Outline: An import takes a handler's records as they are
    # Decision 14.202: a position names a stream that may be in another
    # store, or gone, so nothing holds it to the events or editions there.
    Given an export holding <record> of "OrderSummary" on order "0192a6b0-0000-7000-8000-000000000092"
    And the store it is imported into holds <held>
    When the export is imported
    Then the import succeeds
    And the record of "OrderSummary" on order "0192a6b0-0000-7000-8000-000000000092" is as it was exported

    Examples:
      | record                       | held                                      |
      | a position at sequence 7     | no event of that order                    |
      | a position at sequence 7     | that order's events at sequences 0 to 2   |
      | a waiting mark               | no event of that order                    |
      | a position in edition "gone" | no edition "gone"                         |

  # ---------------------------------------------------------------
  # The waiting mark: what a start goes on with
  # ---------------------------------------------------------------

  @catch_up @waiting_mark
  @C-1477
  Scenario: A start goes on with the streams a handler was stopped on, though they get no other event
    # Decision 14.199: an alarm or an idle-close timer serves exactly the
    # streams nothing else writes to, so what was failing when the process
    # stopped must not wait for an event that never comes.
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3
    And "OrderSummary"'s attempt at the event at sequence 3 failed for a cause that may pass, and the coordinator then crashed
    And the cause has passed
    When the coordinator restarts
    Then "OrderSummary" is handed the events at sequences 3 and 4 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order, with no later event of it committed
    And "OrderSummary" reports no held stream

  @catch_up @waiting_mark
  @C-1478
  Scenario: A start looks at no stream but those its handlers were stopped on
    # Decision 14.199: a start's cost must not grow with the store; an
    # application over some 740,000 events outlasted its supervisor's
    # limit.
    Given "OrderSummary" is behind on order "0192a6b0-0000-7000-8000-000000000090", on which it never failed
    And "OrderSummary" was stopped by a failure on order "0192a6b0-0000-7000-8000-0000000000b5"
    When the coordinator restarts
    Then "OrderSummary" is handed the events of order "0192a6b0-0000-7000-8000-0000000000b5" it had not handled
    And it is handed nothing of order "0192a6b0-0000-7000-8000-000000000090"
    And the start listed no stream

  @catch_up @waiting_mark
  @C-1479
  Scenario: An event committed just before a crash and never tried waits for its stream's next event or an operator
    # Decision 14.199, the cost accepted: nothing is written while a
    # handler keeps up, so nothing says this one was owed.
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 4
    And the coordinator crashed after the event at sequence 4 was committed and before "OrderSummary" was handed it
    When the coordinator restarts
    Then "OrderSummary" is handed nothing
    And the operator who asks which streams "OrderSummary" is behind on is answered order "0192a6b0-0000-7000-8000-000000000090", 1 event behind
    And a catch-up asked for it hands "OrderSummary" the event at sequence 4

  @catch_up
  @C-1525
  Scenario: An event another process committed over the same store waits for its stream's next event or an operator
    # Decision 14.206, the cost accepted: nothing polls the store. One
    # process owns a store's handlers; the others send it their commands.
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 4
    When another process over the same store commits the event at sequence 4
    Then "OrderSummary" is handed nothing
    And the operator who asks which streams "OrderSummary" is behind on is answered order "0192a6b0-0000-7000-8000-000000000090", 1 event behind
    When the event at sequence 5 is committed in the process that runs "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 4 and 5, in order, each once

  @catch_up @waiting_mark
  @C-1480
  Scenario: A crash part-way through what was waiting loses none of it
    # Decision 14.199: the record that a stream is waiting goes only when
    # its end is reached, never at the first event that succeeds.
    Given "OrderSummary" was stopped by a failure at sequence 1 of order "0192a6b0-0000-7000-8000-000000000090", and the cause has passed
    And the coordinator restarted, "OrderSummary" handled the events at sequences 1 and 2, and the coordinator crashed
    When the coordinator restarts again
    Then "OrderSummary" is handed the events at sequences 3 and 4 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

  @catch_up @waiting_mark
  @C-1481
  Scenario: A handler that keeps up leaves no record of waiting
    # Decision 14.199: normal running pays nothing for the restart.
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 5
    When the events at sequences 5 to 9 of it are recorded and "OrderSummary" handles each at its first attempt
    Then nothing was recorded for "OrderSummary" on it but its position

  @catch_up @waiting_mark
  @C-1512
  Scenario: A crash after a broker was told an event is done with loses nothing that was waiting
    # Decisions 14.198 and 14.199: the broker brings such an event no
    # more, so what says it is owed must be the handler's own record.
    Given events reach "OrderSummary" over a broker
    And "OrderSummary" failed on the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" for a cause that may pass, and the broker was told that the event is done with
    And the coordinator then crashed, and the cause has passed
    When the coordinator restarts
    Then "OrderSummary" is handed the event at sequence 5, though the broker delivers it no more and no later event of the order is committed

  @catch_up @in_memory_view
  @C-1482
  Scenario: A projection held in memory is built from the beginning when its host asks for it at a start
    # Decision 14.201: the one exception to a start that looks for
    # nothing, since an in-memory projection has nothing to go on with.
    Given a projector "OrderBoard" of aggregate "order" that keeps its projection in memory, and whose host has it catch up before it is read
    And the coordinator has restarted
    When the host first reads "OrderBoard"'s projection
    Then it shows every event of every order, each projected once

  # C-1262 C-1263 C-1264 (a start reading a saved place in a feed of changes)
  # are retired: there is no such feed; a start goes on with the streams its
  # handlers had marked (decision 14.199).

  # ---------------------------------------------------------------
  # The diagnostic and the triggered catch-up (ReadinessAdminService)
  # ---------------------------------------------------------------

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
  Scenario Outline: A catch-up that meets a failing event follows the handler's failure setting
    # The same rules as an arriving event's failure (bus-interface.md §6):
    # PARK holds the stream, HALT stops the handler, and nothing passes
    # the event.
    Given "OrderSummary" has processed nothing, and its failure setting is <setting>
    And "OrderSummary" fails on the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for "OrderSummary" to be caught up on order "0192a6b0-0000-7000-8000-000000000090"
    Then the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090" is dead-lettered
    And the answer reports order "0192a6b0-0000-7000-8000-000000000090" <outcome>
    And "OrderSummary" reports <conditions>

    Examples:
      | setting | outcome              | conditions                               |
      | PARK    | held at position 2   | degraded and not halted, the stream held |
      | HALT    | halted at position 2 | degraded and halted                      |

  @catch_up @catch_up_admin
  @C-1218
  Scenario: A catch-up racing an arriving event hands every event once, in order
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 1
    When the operator asks for "OrderSummary" to be caught up on order "0192a6b0-0000-7000-8000-000000000090" while the events at sequences 5 and 6 of it arrive for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 1 to 6 of order "0192a6b0-0000-7000-8000-000000000090", each exactly once, in sequence order

  @catch_up @catch_up_admin
  @C-1219
  Scenario Outline: A diagnostic or catch-up the coordinator cannot answer is refused under its key
    When the operator <asks>
    Then the call fails <status> with reason <reason>
    And "OrderSummary" is handed nothing

    Examples:
      | asks                                                                                          | status              | reason                                     |
      | asks which streams "Shipping" is behind on                                                    | NOT_FOUND           | ANGZARR_REASON_COMPONENT_NOT_FOUND         |
      | asks for the aggregate "order" to be caught up on every stream it is behind on                | FAILED_PRECONDITION | ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER |
      | asks which streams "OrderSummary" is behind on in aggregate "payment"                         | FAILED_PRECONDITION | ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD       |
      | asks for "OrderSummary" to be caught up on an order stream whose root is not 16 bytes         | INVALID_ARGUMENT    | ANGZARR_REASON_CATCH_UP_REQUEST_INVALID    |

  @BUS-FEED-001
  Rule: A handler is given the events of the aggregates it names and of no others; a stream new to it begins when that stream next has an event, or when a person asks for it, at its first event, or at the first one recorded after the start time its host sets

    A handler added late still gets the history, and one that must not see
    old events need not filter for itself. An aggregate named here is a kind,
    not one instance.

  @policy_addressing
  @C-0994
  Scenario: A policy is given the events of each aggregate it names, and of no other
    Given a policy "ToInventory" translating OrderPlaced from "order" and ReturnReceived from "returns" into ReserveStock for "inventory"
    When an OrderPlaced event is recorded for order "order-1", a ReturnReceived event for returns "ret-1" and a PaymentReceived event for payment "pay-1"
    Then "ToInventory" is given the OrderPlaced event and the ReturnReceived event, and nothing of payment "pay-1"
    And "inventory" handles two ReserveStock commands, each naming the event that caused it as its causation

  @catch_up @start_time
  @C-1449
  Scenario Outline: A handler given a start time is handed nothing recorded before it
    Given order "0192a6b0-0000-7000-8000-000000000090"'s events at sequences 0 to 2 were recorded before "2026-12-01T00:00:00Z", and those at 3 and 4 after it
    And "OrderSummary" has processed nothing, and its start time is "2026-12-01T00:00:00Z"
    When <asked>
    Then "OrderSummary" is handed the events at sequences 3 to <last> of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

    Examples:
      | asked                                                                                                    | last |
      | the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"      | 5    |
      | the operator asks for "OrderSummary" to be caught up on order "0192a6b0-0000-7000-8000-000000000090"    | 4    |

  @catch_up @start_time
  @C-1450
  Scenario: A start time passes nothing of a stream the handler has already begun
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And "OrderSummary"'s start time is later than the event at sequence 4 of it was recorded
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

  @BUS-FEED-003
  Rule: A broker is told an event is done only once the event is handled or its stream is saved as waiting; otherwise it is asked to bring the event again

    After "done" the broker forgets the event, so the bus must have it safe. A
    broker's own retries are not used for a stuck handler: brokers count
    attempts and give up.

  @delivery_configurations
  @C-1476
  Scenario: A transport is told that an event is taken once its handler's trouble is saved
    Given events reach "OrderSummary" over a broker
    And "OrderSummary" cannot yet project an order's OrderCreated event
    When the order's events are delivered
    Then the broker is told each of them is done, and delivers none of them again for the failure
    And once "OrderSummary" can project them, it is handed each of them from the store, in sequence order

  @catch_up @waiting_mark
  @C-1510
  Scenario: An event whose handler cannot even be recorded as waiting is brought again by whatever carried it
    Given events reach "OrderSummary" over a broker
    And "OrderSummary" fails on the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" for a cause that may pass, and the store that keeps what it has handled cannot be written
    When the broker delivers that event
    Then the broker is asked to deliver it again later, and is never told that it is done with
    And once the store can be written and the cause has passed, "OrderSummary" handles the event, with no later event of the order needed

  @catch_up @waiting_mark
  @C-1511
  Scenario: An event that arrives while its stream is being handled is not done with until that handling ends
    Given events reach "OrderSummary" over a broker
    And order "0192a6b0-0000-7000-8000-000000000090" was waiting at a failure whose cause has passed, and "OrderSummary" is handling the last event of it that waited
    When the broker delivers the event at sequence 5 of it
    Then the broker is not told that the event is done with while "OrderSummary" is still handling the one before
    And it is told so once "OrderSummary" has handled the event at sequence 5, or the order is recorded as waiting again
