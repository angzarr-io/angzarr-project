Feature: Subscriptions - what commits from the moment a subscription is open
  EventStreamService.Subscribe takes one target (SubscribeRequest.target):
  one stream (StreamFrom), every stream of one correlation
  (CorrelationFrom), or every stream of one aggregate (AggregateFrom; decision
  14.128): in every edition, including editions forked after the
  subscription opened, each book's cover naming its edition, or in one
  edition only (decision 14.142). In all three it is live only (decision
  14.202): the subscriber is sent what commits in the target and what it may
  see, from the moment the subscription is open. Nothing committed before is
  sent and no stream is listed, so a stream whose last event was committed
  while nobody was connected waits for its next event, or for an operator.
  History is EventQueryService's: a subscriber that needs it subscribes
  first and reads after, which leaves no gap. Order is per stream only: a
  stream's pages arrive in sequence order, and pages of different streams in
  no defined order (docs/design/queries-and-subscriptions.md §5 and §6).

  Subscribe is the broker-free path to live events and the browser's
  (decision 14.134): it has no presence and no credit protocol, only the
  transport's own flow control, and a subscriber that stops reading is
  dropped.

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
  Scenario: A stream subscription is sent what commits once it is open, and nothing from before
    # Decision 14.202: sending history to every caller that connects is
    # load at the moment everything reconnects.
    Given a client subscribed to order "order-1"
    When order "order-1" commits events at sequences 5 and 6
    Then the client receives the pages at sequences 5 and 6, in sequence order, each once
    And every book it receives has the cover of order "order-1"
    And it receives no page at or below sequence 4

  # C-0823 C-0828 C-0954 (a subscription started from a place the client
  # names) and C-1515 (a purge told to a subscriber that was away for it) are
  # retired: a subscription is live only (decision 14.202).

  @subscribe
  @C-0824
  Scenario: A reconnect is sent nothing of what it missed
    # The consequence, accepted: the subscriber is not told on connecting
    # that it missed anything; the stream's next event shows it the gap.
    Given a client subscribed to order "order-1" and received the page at sequence 5
    And the subscription dropped
    And order "order-1" committed the event at sequence 6 while it was down
    When the client subscribes to order "order-1" again
    And order "order-1" then commits the event at sequence 7
    Then the client receives the page at sequence 7 and no other

  @subscribe
  @C-0825
  Scenario: A client that subscribes first and reads after holds every event
    # Read first and subscribe after, and what commits between the two is
    # in neither.
    Given a client subscribed to order "order-1"
    And order "order-1" then committed the event at sequence 5
    When the client queries the events of order "order-1"
    And order "order-1" then commits the event at sequence 6
    Then between its query and its subscription the client holds every event at sequences 0 to 6
    And the event at sequence 5, held from both, has the same cover and sequence in each

  @subscribe
  @C-0826
  Scenario: A subscription to a stream in an edition is sent that edition's events, and none its parent commits after the fork
    Given order "order-1" is forked into edition "what-if" at sequence 3
    And a client subscribed to order "order-1" in edition "what-if"
    When order "order-1" commits an event in edition "what-if" at sequence 4
    And order "order-1" commits an event on the main timeline at sequence 5
    Then the client receives the edition's event at sequence 4 and no other page

  @subscribe
  @C-1516
  Scenario: An event that cannot be brought to its current shape costs its own stream, not the connection
    # Decision 14.202: a book with no pages says the stream has more than
    # can be shown. Ending the connection would stop every stream for one.
    Given a client subscribed to aggregate "order"
    And the event order "order-1" commits at sequence 5 cannot be upcast
    When order "order-1" commits the event at sequence 5
    And order "order-2" commits an event at sequence 0
    Then the client receives a book of order "order-1" with no pages, its next_sequence 6
    And it receives order "order-2"'s page 0 on the same subscription

  # ---------------------------------------------------------------
  # One correlation (CorrelationFrom)
  # ---------------------------------------------------------------

  @subscribe @correlation
  @C-0827
  Scenario: A correlation subscription is sent what commits with the correlation, in every aggregate
    Given correlation "0192a6b0-0000-7000-8000-0000000000c1" has pages on order "order-1" at sequences 0 to 2
    And a client subscribed to correlation "0192a6b0-0000-7000-8000-0000000000c1"
    When payment "pay-1" commits events at sequences 0 and 1 with that correlation
    And shipping "ship-1" commits an event at sequence 0 with that correlation
    And order "order-1" commits an event of another correlation
    Then the client receives payment "pay-1"'s pages 0 and 1 and shipping "ship-1"'s page 0, each stream's in sequence order
    And it receives no page of order "order-1"

  @subscribe @correlation
  @C-0829
  Scenario: A correlation subscription promises no order across streams
    Given a client subscribed to correlation "0192a6b0-0000-7000-8000-0000000000c1"
    When order "order-1" and payment "pay-1" each commit events with that correlation
    Then within each stream the pages arrive in sequence order
    And the books of order "order-1" and payment "pay-1" may interleave in any order
    And no page carries a store-wide position

  # ---------------------------------------------------------------
  # One aggregate (AggregateFrom; decision 14.128)
  # ---------------------------------------------------------------

  @subscribe @aggregate
  @C-0953
  Scenario: An aggregate subscription is sent what commits to every stream of the aggregate, and lists none
    # A stream nothing is committed to is not named: the subscriber waits
    # for its next event, or an operator has it caught up.
    Given order "order-2" has events at sequences 0 and 1 on the main timeline
    And a client subscribed to aggregate "order"
    When order "order-1" commits an event at sequence 5
    And order "order-3" commits an event at sequence 0
    And payment "pay-1" commits an event
    Then the client receives order "order-1"'s page 5 and order "order-3"'s page 0
    And it receives nothing of order "order-2" and nothing of payment "pay-1"

  @subscribe @aggregate
  @C-0955
  Scenario: An aggregate subscription to one edition is sent only what commits in that edition
    Given order "order-1" is forked into edition "what-if" at sequence 3
    And a client subscribed to aggregate "order" in edition "what-if" only
    When order "order-1" commits an event in edition "what-if" at sequence 4
    And order "order-2" commits an event on the main timeline
    Then the client receives order "order-1"'s page 4, under a cover naming edition "what-if"
    And no page of order "order-2" is received

  @subscribe @aggregate
  @C-1081
  Scenario: An aggregate subscription with no edition covers every edition, including one forked after it opened
    # Decision 14.142: each book's cover names its edition.
    Given order "order-1" is forked into edition "what-if" at sequence 3
    And a client subscribed to aggregate "order" with no edition
    When order "order-1" commits an event on the main timeline at sequence 5
    And order "order-1" commits an event in edition "what-if" at sequence 4
    And order "order-1" is then forked into edition "later" at sequence 6, and gains one event of its own in "later" at 7
    Then the client receives order "order-1"'s main page 5, under a cover naming the main timeline
    And it receives order "order-1"'s page 4 of edition "what-if", under a cover naming "what-if"
    And it receives order "order-1"'s pages 6 and 7 of edition "later", under covers naming "later", each once

  @subscribe @aggregate
  @C-1082
  Scenario: A subscription to an edition forked from an edition is sent nothing its ancestors commit
    # Decision 14.142: an edition's timeline is its ancestors' history up
    # to each fork point, then its own events; what an ancestor commits
    # later is not on it.
    Given order "order-1" is forked into edition "what-if" at sequence 3, with events of its own at 4 and 5
    And order "order-1" is forked from edition "what-if" into edition "deeper" at sequence 5
    And a client subscribed to aggregate "order" in edition "deeper" only
    When order "order-1" commits an event in edition "what-if" at sequence 6
    And order "order-1" commits an event in edition "deeper" at sequence 6
    Then the client receives order "order-1"'s page 6 of edition "deeper" and no other page

  # ---------------------------------------------------------------
  # A subscriber that stops reading (decision 14.134)
  # ---------------------------------------------------------------

  @subscribe @slow
  @C-0956
  Scenario: A subscriber that stops reading is dropped, and what it missed is read, not sent again
    Given a client subscribed to aggregate "order"
    And the client stopped reading while order "order-1" committed more events than the server holds unsent for one subscriber
    When the server drops the subscription
    Then the subscription ends RESOURCE_EXHAUSTED with reason DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW
    And a new subscription is sent only what commits once it is open
    And a query of order "order-1" answers every event it committed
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
      | a correlation target with a set empty edition ""                                               |
      | an aggregate target naming no aggregate                                                               |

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

  @subscribe @refusal
  @C-1517
  Scenario: A caller is sent only what it may see, and is refused a stream it may not
    # Decision 14.143: a denied call is PERMISSION_DENIED. An aggregate
    # names no stream, so what the caller may not see is left out.
    Given the caller may see order "order-1" and may not see order "order-2"
    When the caller subscribes to order "order-2"
    Then the subscription is refused PERMISSION_DENIED
    When the caller subscribes to aggregate "order"
    And order "order-1" and order "order-2" each commit an event
    Then the caller receives order "order-1"'s event and nothing of order "order-2"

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
