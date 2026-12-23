Feature: Subscriptions - catch-up from a resume point, then live
  EventStreamService.Subscribe takes one target (SubscribeRequest.target):
  one stream (StreamFrom), every stream of one correlation
  (CorrelationFrom), or every stream of one aggregate (AggregateFrom; decision
  14.128): in every edition, including editions forked after the
  subscription opened, each book's cover naming its edition, or in one
  edition's timeline only (decision 14.142). The server first delivers every page the target holds
  from the subscriber's resume point (catch-up), then every page committed
  after, as it commits (live), with no gap and no duplicate between the two
  (decision 14.105). A resume point is inclusive, as SequenceRange.lower: 0
  is a stream's start, and a reconnect resumes at the last sequence received
  + 1 (decision 14.106). Order is per stream only: a stream's pages arrive in
  sequence order, and pages of different streams in no defined order; there
  is no cross-stream order and no store-wide position, so a correlation's
  resume point, and an aggregate's, is one cursor per stream
  (docs/design/queries-and-subscriptions.md §5 and §6).

  Subscribe is the broker-free path to live events and the browser's
  (decision 14.134): it has no presence and no credit protocol, only the
  transport's own flow control, and a subscriber that stops reading is
  dropped and resumes losslessly from its own cursors.

  EventQueryService.ListStreams lists every stream, or only one
  aggregate's (decision 14.128), each with its head (decision 14.166),
  without reading events.

  Background:
    Given order "order-1" has events at sequences 0 to 4 on the main timeline

  # ---------------------------------------------------------------
  # One stream (StreamFrom)
  # ---------------------------------------------------------------

  @subscribe
  @C-0822
  Scenario: A stream subscription from 0 catches up from the start, then goes live
    When a client subscribes to order "order-1" from_sequence 0
    And order "order-1" then commits events at sequences 5 and 6
    Then the client receives the pages at sequences 0 to 4, then 5 and 6, in sequence order
    And every book it receives has the cover of order "order-1"
    And no page is received twice

  @subscribe
  @C-0823
  Scenario: from_sequence is inclusive
    When a client subscribes to order "order-1" from_sequence 3
    Then the client receives the pages at sequences 3 and 4 first
    And it receives no page below sequence 3

  @subscribe
  @C-0824
  Scenario: A reconnect resumes at the last sequence received plus one, losing and repeating nothing
    Given a client subscribed to order "order-1" from_sequence 0 and received the pages at sequences 0 to 4
    And the subscription dropped
    And order "order-1" committed events at sequences 5 and 6 while it was down
    When the client subscribes to order "order-1" from_sequence 5
    And order "order-1" then commits the event at sequence 7
    Then the client receives the pages at sequences 5, 6 and 7, in sequence order
    And it receives no page at or below sequence 4

  @subscribe
  @C-0825
  Scenario: A page committed between a query and a subscription is caught up
    Given a client queried the events of order "order-1" and received sequences 0 to 4
    And order "order-1" committed the event at sequence 5 before the client subscribed
    When the client subscribes to order "order-1" from_sequence 5
    Then the client receives the page at sequence 5
    And it then receives live pages from sequence 6 on, with no gap

  @subscribe
  @C-1515
  Scenario Outline: A subscriber that was away when its stream was purged is told of the purge in its place
    # Decision 14.191: a purge is told at the sequence it took, one past
    # the stream's last event. What is left is stored at the stream's
    # start, so a subscriber resuming past the start would otherwise be
    # sent nothing, and keep what was to be forgotten.
    Given a client that holds the events of order "order-1" below sequence <resume>, and is not subscribed
    And order "order-1" was purged, its purge event at sequence 5
    When the client subscribes to order "order-1" from_sequence <resume>
    Then <outcome>

    Examples:
      | resume | outcome                                                                 |
      | 0      | it receives the purge event, at sequence 5, and no other page           |
      | 3      | it receives the purge event, at sequence 5, and no other page           |
      | 5      | it receives the purge event, at sequence 5, and no other page           |
      | 6      | it receives no page, having been told of the purge before               |

  @subscribe
  @C-0826
  Scenario: A stream subscription reads its edition as a query does
    Given order "order-1" is forked into edition "what-if" at sequence 3
    And order "order-1" in edition "what-if" has its own event at sequence 4
    When a client subscribes to order "order-1" in edition "what-if" from_sequence 0
    Then the client receives main's pages at sequences 0 to 2, the fork event at 3, then the edition's own event at 4

  # ---------------------------------------------------------------
  # One correlation (CorrelationFrom)
  # ---------------------------------------------------------------

  @subscribe @correlation
  @C-0827
  Scenario: A correlation subscription catches up every stream of the correlation, in every aggregate, then goes live
    Given correlation "0192a6b0-0000-7000-8000-0000000000c1" has pages on order "order-1" at sequences 0 to 2 and on payment "pay-1" at sequences 0 and 1
    When a client subscribes to correlation "0192a6b0-0000-7000-8000-0000000000c1" with no cursors
    And shipping "ship-1" then commits an event at sequence 0 with that correlation
    Then the client receives order "order-1"'s pages 0 to 2, payment "pay-1"'s pages 0 and 1, and shipping "ship-1"'s page 0
    And each stream's pages arrive in sequence order
    And no page of another correlation is received

  @subscribe @correlation
  @C-0828
  Scenario: A correlation subscription resumes from each listed stream's cursor, and from 0 for a stream not listed
    Given correlation "0192a6b0-0000-7000-8000-0000000000c1" has pages on order "order-1" at sequences 0 to 2 and on payment "pay-1" at sequences 0 to 3
    And shipping "ship-1" has a page at sequence 0 with that correlation, which the client never received
    When a client subscribes to correlation "0192a6b0-0000-7000-8000-0000000000c1" with seen cursors order "order-1" next_sequence 3 and payment "pay-1" next_sequence 2
    Then the client receives payment "pay-1"'s pages 2 and 3 and shipping "ship-1"'s page 0
    And it receives no page of order "order-1" below sequence 3 and none of payment "pay-1" below sequence 2

  @subscribe @correlation
  @C-0829
  Scenario: A correlation subscription promises no order across streams
    Given correlation "0192a6b0-0000-7000-8000-0000000000c1" has pages on order "order-1" and payment "pay-1"
    When a client subscribes to correlation "0192a6b0-0000-7000-8000-0000000000c1" with no cursors
    Then within each stream the pages arrive in sequence order
    And the books of order "order-1" and payment "pay-1" may interleave in any order
    And no page carries a store-wide position

  # ---------------------------------------------------------------
  # One aggregate (AggregateFrom; decision 14.128)
  # ---------------------------------------------------------------

  @subscribe @aggregate
  @C-0953
  Scenario: An aggregate subscription catches up every stream of the aggregate, then goes live
    Given order "order-2" has events at sequences 0 and 1 on the main timeline
    And payment "pay-1" has events on the main timeline
    When a client subscribes to aggregate "order" with no cursors
    And order "order-3" then commits an event at sequence 0
    Then the client receives order "order-1"'s pages 0 to 4, order "order-2"'s pages 0 and 1, and order "order-3"'s page 0
    And each stream's pages arrive in sequence order
    And no page of payment "pay-1" is received

  @subscribe @aggregate
  @C-0954
  Scenario: An aggregate subscription resumes from each listed stream's cursor, and from the start of a stream not listed
    Given order "order-2" has events at sequences 0 and 1 on the main timeline
    When a client subscribes to aggregate "order" with the seen cursor order "order-1" next_sequence 3
    Then the client receives order "order-1"'s pages 3 and 4 and order "order-2"'s pages 0 and 1
    And it receives no page of order "order-1" below sequence 3

  @subscribe @aggregate
  @C-0955
  Scenario: An aggregate subscription to one edition reads only the streams forked into it, as the edition reads them
    Given order "order-1" is forked into edition "what-if" at sequence 3
    And order "order-2" has events at sequences 0 and 1 on the main timeline
    When a client subscribes to aggregate "order" in edition "what-if" only, with no cursors
    Then the client receives order "order-1"'s pages as edition "what-if" reads them: main's pages 0 to 2, then the fork event at 3, then the edition's own
    And every book's cover names edition "what-if"
    And no page of order "order-2" is received

  @subscribe @aggregate
  @C-1081
  Scenario: An aggregate subscription with no edition covers every edition, including one forked after it opened
    # Owner ruling R4, 2026-12-10 (decision 14.142): each book's cover
    # names its edition; the coordinator starts delivering an edition's
    # stream when it records or sees that stream's EditionCreated.
    Given order "order-1" is forked into edition "what-if" at sequence 3, with one event of its own at 4
    When a client subscribes to aggregate "order" with no cursors and no edition
    And order "order-1" is then forked into edition "later" at sequence 5, and gains one event of its own in "later" at 6
    Then the client receives order "order-1"'s main pages 0 to 4, under covers naming the main timeline
    And it receives order "order-1"'s pages 3 and 4 of edition "what-if", under covers naming "what-if"
    And it receives order "order-1"'s pages 5 and 6 of edition "later", under covers naming "later", once each, after they commit
    And it receives no main page twice under an edition's cover

  @subscribe @aggregate
  @C-1082
  Scenario: A subscription to an edition forked from an edition walks back through its ancestors
    # Owner ruling R4 addendum, 2026-12-10 (decision 14.142): an edition's
    # timeline is its ancestors' history up to each fork point, then its
    # own events.
    Given order "order-1" is forked into edition "what-if" at sequence 3, with events of its own at 4 and 5
    And order "order-1" is forked from edition "what-if" into edition "deeper" at sequence 5, with one event of its own at 6
    When a client subscribes to aggregate "order" in edition "deeper" only, with no cursors
    Then the client receives order "order-1"'s main pages 0 to 2, edition "what-if"'s pages 3 and 4, then edition "deeper"'s fork event at 5 and its own page 6, in that order
    And every book's cover names edition "deeper"
    And it receives no page of edition "what-if" at or after sequence 5

  # ---------------------------------------------------------------
  # A subscriber that stops reading (decision 14.134)
  # ---------------------------------------------------------------

  @subscribe @slow
  @C-0956
  Scenario: A subscriber that stops reading is dropped, and resumes from its cursors losing nothing
    Given a client subscribed to aggregate "order" and received order "order-1"'s pages 0 to 4
    And the client stopped reading while order "order-1" committed more events than the server holds unsent for one subscriber
    When the server drops the subscription
    Then the subscription ends RESOURCE_EXHAUSTED with reason DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW
    And no committed event is lost: a new subscription from the client's cursors receives every page after sequence 4
    And no other subscriber and no writer waited for the slow one

  # ---------------------------------------------------------------
  # Refusals
  # ---------------------------------------------------------------

  @subscribe @refusal
  @C-0830
  Scenario Outline: A subscription request that is malformed is refused INVALID_ARGUMENT
    When a client subscribes with <request>
    Then the subscription is refused INVALID_ARGUMENT
    And nothing is delivered

    Examples:
      | request                                                                                        |
      | no target set                                                                                  |
      | a stream target whose cover names no aggregate                                                    |
      | a stream target whose root is not 16 bytes                                                     |
      | a correlation target with no correlation_id                                                    |
      | a correlation target whose correlation_id is not 16 bytes                                      |
      | a correlation target in edition "what-if" with a cursor of order "order-1" on the main timeline |
      | a correlation target with two cursors for order "order-1"                                      |
      | a correlation target with a set empty edition ""                                               |
      | an aggregate target naming no aggregate                                                               |
      | an aggregate target with two cursors for order "order-1"                                           |
      | an aggregate target with a cursor of payment "pay-1"                                               |

  @subscribe @refusal
  @C-0831
  Scenario Outline: A subscription naming an edition with no fork is refused NOT_FOUND
    Given no fork event of edition "what-if" exists anywhere
    When a client subscribes to <target> in edition "what-if"
    Then the subscription is refused NOT_FOUND

    Examples:
      | target                                                      |
      | order "order-1"                                             |
      | correlation "0192a6b0-0000-7000-8000-0000000000c1"          |
      | aggregate "order"                                              |

  # ---------------------------------------------------------------
  # Listing streams (EventQueryService.ListStreams; decision 14.105)
  # ---------------------------------------------------------------

  @list_streams
  @C-0832
  Scenario: ListStreams answers one entry per stream, of every kind and edition
    Given payment "pay-1" has events on the main timeline
    And a process manager "Fulfillment" has an instance stream at root "0192a6b0-0000-7000-8000-000000000031"
    And order "order-1" is forked into edition "what-if"
    When a client calls ListStreams
    Then it receives exactly one entry for each of: order "order-1" on the main timeline, order "order-1" in edition "what-if", payment "pay-1" on the main timeline and "fulfillment" "0192a6b0-0000-7000-8000-000000000031" on the main timeline
    And each entry's cover names its aggregate, its edition (unset for main) and its root

  @list_streams
  @C-1086
  Scenario: A caller not allowed to list streams is refused, never answered an empty list
    # Owner ruling R5, 2026-12-10 (decision 14.143): a denied call is
    # PERMISSION_DENIED, as every other denial.
    Given payment "pay-1" has events on the main timeline
    And the caller is not allowed to list streams
    When the caller calls ListStreams
    Then the call is refused PERMISSION_DENIED
    And no stream is answered

  @list_streams
  @C-0957
  Scenario: ListStreams with an aggregate filter answers only that aggregate's streams
    Given payment "pay-1" has events on the main timeline
    And order "order-1" is forked into edition "what-if"
    When a client calls ListStreams for aggregate "order"
    Then it receives exactly one entry for each of: order "order-1" on the main timeline and order "order-1" in edition "what-if"
    And it receives no stream of aggregate "payment"

  @list_streams
  @C-1220
  Scenario: ListStreams hands each stream's head, read without reading its events
    # Decision 14.166: what a coordinator compares with its receiver's
    # positions to say which streams are behind; its cost is per stream.
    Given payment "pay-1" has events at sequences 0 and 1 on the main timeline
    When a client calls ListStreams
    Then the entry for order "order-1" has next_sequence 5
    And the entry for payment "pay-1" has next_sequence 2
    And no event was read to answer it
