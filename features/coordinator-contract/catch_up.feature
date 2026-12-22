Feature: Catch-up - an event receiver catches a stream up when an event of it arrives
  An event receiver (a policy, a process manager, a projector) catches a
  stream up when an event of that stream arrives for it: it first reads
  the stream from its position, then handles the event (decision 14.166).
  A start, a serve or a reconnect lists no stream: it reads only what
  changed since the receiver's saved place in the change feed, whether
  the receiver is served or run inline (decision 14.171), so a start
  costs the commits since then, whatever the store holds. Business code cannot tell a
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
    Given order "0192a6b0-0000-7000-8000-000000000090"'s events were all committed before "OrderSummary" was first served
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And the coordinator has restarted, and no event of order "0192a6b0-0000-7000-8000-000000000090" has arrived since
    When the operator asks which streams "OrderSummary" is behind on
    Then the answer holds order "0192a6b0-0000-7000-8000-000000000090" at position 2, head 5, 3 events behind
    And "OrderSummary" has been handed nothing of it

  # ---------------------------------------------------------------
  # The start time (event-receivers.md §1.1)
  # ---------------------------------------------------------------

  @catch_up @start_time
  @C-1449
  Scenario: A handler given a start time is handed nothing recorded before it
    # Decision 14.186: one code feeds events into every handler, so where a
    # handler begins is its coordinator's to keep, never the handler's.
    Given order "0192a6b0-0000-7000-8000-000000000090"'s events at sequences 0 to 2 were recorded before "2026-12-01T00:00:00Z", and those at 3 and 4 after it
    And "OrderSummary" has processed nothing, and its start time is "2026-12-01T00:00:00Z"
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 3 to 5 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order
    And the record of "OrderSummary" holds order "0192a6b0-0000-7000-8000-000000000090" at next_sequence 6

  @catch_up @start_time
  @C-1450
  Scenario: A start time passes nothing of a stream the handler has already begun
    # A later start time must not lose events the handler still owes.
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And "OrderSummary"'s start time is later than the event at sequence 4 of it was recorded
    When the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" arrives for "OrderSummary"
    Then "OrderSummary" is handed the events at sequences 2 to 5 of order "0192a6b0-0000-7000-8000-000000000090", in sequence order

  # ---------------------------------------------------------------
  # A remote source (bus-interface.md §16.10)
  # ---------------------------------------------------------------

  @catch_up @remote_source
  @C-1451
  Scenario: A handler in another process is fed as a local one is, from its own position
    # Decision 14.186: one feed path, so a remote handler misses nothing
    # and repeats nothing for the same reasons a local one does.
    Given a projector "OrderArchive" of aggregate "order" run by another process, fed by the stream of the coordinator that holds "order"
    And "OrderArchive" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 3
    When its stream is lost and restored, and the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" is recorded
    Then "OrderArchive" is handed the events at sequences 3 to 5 of order "0192a6b0-0000-7000-8000-000000000090", each exactly once, in sequence order

  @catch_up @remote_source
  @C-1452
  Scenario: A process manager reading an aggregate a coordinator elsewhere holds is refused
    Given aggregate "order" is held by a coordinator elsewhere, whose stream the host gives
    When a process manager "Fulfillment" handling events of aggregate "order" is registered
    Then the registration is refused INTERNAL ANGZARR_REASON_REMOTE_SOURCE, naming "Fulfillment" and "order"
    And nothing is registered

  # ---------------------------------------------------------------
  # The restart cursor: a start reads what changed since its place
  # ---------------------------------------------------------------

  @catch_up @restart_cursor
  @C-1262
  Scenario: An event committed but never handed before a crash is handed at the next start, though its stream gets no other event
    # The owner, 2026-12-16 (amends 14.166): an alarm or an idle-close
    # timer serves exactly the streams nothing else writes to.
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 5
    And the coordinator crashed after the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090" was committed and before "OrderSummary" was handed it
    When the coordinator restarts
    Then "OrderSummary" is handed the event at sequence 5 of order "0192a6b0-0000-7000-8000-000000000090", with no later event of it committed

  @catch_up @restart_cursor
  @C-1263
  Scenario: A start reads only what changed since the receiver's place in the change feed
    # Decision 14.166: a start's cost must not grow with the store; an
    # application over ~740,000 events outlasted its supervisor's limit.
    Given order "0192a6b0-0000-7000-8000-000000000090"'s events were all committed before "OrderSummary" was first served
    And "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And order "0192a6b0-0000-7000-8000-0000000000b5" had events at sequences 0 and 1 committed while "OrderSummary" was served, and the coordinator crashed before it was handed them
    When the coordinator restarts
    Then "OrderSummary" is handed the events at sequences 0 and 1 of order "0192a6b0-0000-7000-8000-0000000000b5", in sequence order
    And it is handed nothing of order "0192a6b0-0000-7000-8000-000000000090"
    And its start lists no stream and reads only the changes committed since its place in the change feed

  @catch_up @restart_cursor
  @C-1264
  Scenario: A place in the change feed older than the feed keeps is reported, never answered by reading every stream
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000090" to next_sequence 2
    And "OrderSummary"'s place in the change feed is older than the store keeps
    When the coordinator restarts
    Then the start reports that it cannot tell what changed for "OrderSummary" while it was down
    And its start lists no stream and reads no event
    And "OrderSummary" is handed nothing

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
    # SKIP passes it, PARK holds the stream, HALT stops the handler.
    Given "OrderSummary" has processed nothing, and its failure setting is <setting>
    And "OrderSummary" fails on the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090"
    When the operator asks for "OrderSummary" to be caught up on order "0192a6b0-0000-7000-8000-000000000090"
    Then the event at sequence 2 of order "0192a6b0-0000-7000-8000-000000000090" is dead-lettered
    And the answer reports order "0192a6b0-0000-7000-8000-000000000090" <outcome>
    And "OrderSummary" reports <conditions>

    Examples:
      | setting | outcome                                        | conditions                                    |
      | SKIP    | caught up to position 5, with 1 letter written | degraded and no other condition               |
      | PARK    | held at position 2                             | degraded and not halted, the stream held      |
      | HALT    | halted at position 2                           | degraded and halted                           |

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
