Feature: Upcasting - readers and handlers only ever see current shapes
  Stored events keep the shape they were written in. The coordinator that
  owns a stream brings them up to date on every way out of the store: when
  it loads the stream for its own component, when it answers a query, and
  wherever stored events reach a subscriber, whether published live or read
  from stored history (catching up, filling a gap, rebuilding). Live
  publishing carries only newly appended events, already in the current
  shape, so old shapes reach subscribers through stored history.
  Policies, process managers and projectors reading another component's
  stream never see an old shape and have no upcasters of their own.

  The same coordinator brings an incoming command's or fact's payload up to
  date before it judges the input by its type and before it delivers it,
  so the business process never sees an old shape (decision 14.39).

  It does all of this by asking the component's upcaster sidecar: a
  process of its own, beside the business process, whose upcasters know
  the old shapes. The business process never upcasts. The sidecar
  describes which old types it takes and what it makes of each; the
  coordinator holds that description to the component's current types,
  and asks the sidecar only about the payloads it takes (decision 14.155).

  Background:
    Given an "order" aggregate whose upcaster sidecar upcasts OrderPlacedV1 to OrderPlaced
    And order "order-1" has a stored OrderPlacedV1 event at sequence 0

  @upcasting
  @C-0584
  Scenario: Loading a stream for a command delivers current shapes
    When the coordinator delivers an AddItem command for order "order-1"
    Then business code receives an OrderPlaced event at sequence 0

  @upcasting
  @C-0585
  Scenario: A query returns current shapes
    When a client queries the events of order "order-1" through the "order" coordinator
    Then the result carries an OrderPlaced event at sequence 0

  @upcasting
  @C-0586
  Scenario Outline: A subscriber reading stored history receives current shapes
    Given a projector "OrderSummary" subscribed to "order"
    When the projector <reads> order "order-1"'s stored history from sequence 0
    Then the projector receives an OrderPlaced event at sequence 0
    And the projector is never given an OrderPlacedV1 event

    Examples:
      | reads                     |
      | catches up on             |
      | fills a gap in            |
      | is rebuilt from           |

  @upcasting
  @C-0587
  Scenario: Upcasting never rewrites the store
    When the coordinator delivers an AddItem command for order "order-1"
    Then order "order-1"'s stored event at sequence 0 is still an OrderPlacedV1

  # ===========================================================================
  # Commands and facts (decision 14.39; 12.11's discouragement stands)
  # ===========================================================================

  @upcasting @input_upcasting
  @C-0537
  Scenario: An old command type is upcast and decided as the current type
    Given the "order" upcaster sidecar upcasts AddItemV1 to AddItem
    When a client sends AddItemV1 "apple" to order "order-1"
    Then business code is handed an AddItem for "apple"
    And business code is never handed an AddItemV1
    And the command is accepted

  @upcasting @input_upcasting
  @C-0538
  Scenario: An old fact type is upcast and ingested as the current type
    Given the "order" upcaster sidecar upcasts RecordItemDeliveryV1 to RecordItemDelivery
    When a client sends the fact RecordItemDeliveryV1 "apple" to order "order-1"
    Then business code is handed an RecordItemDelivery fact for "apple"
    And the fact is accepted

  @upcasting @input_upcasting
  @C-0539
  Scenario: A type that upcasts to something no handler claims is refused naming both types
    Given the "order" upcaster sidecar upcasts AddLine to AddLineItem, a command of "order" that business code does not handle
    When a client sends AddLine "apple" to order "order-1"
    Then the client is refused INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, which is also its status message
    And the refusal's error info carries type_url "/orders.v1.AddLine"
    And the refusal's error info carries upcast_type_url "/orders.v1.AddLineItem"
    And nothing is recorded on order "order-1"

  @upcasting @input_upcasting
  @C-0540
  Scenario: A type with no handler and no upcaster is refused naming the type as sent
    When a client sends RemoveEverything "apple" to order "order-1"
    Then the client is refused INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, which is also its status message
    And the refusal's error info carries type_url "/orders.v1.RemoveEverything"
    And the refusal's error info carries upcast_type_url "/orders.v1.RemoveEverything"
    And nothing is recorded on order "order-1"

  @upcasting @input_upcasting @process_manager
  @C-0680
  Scenario: A process manager's start rule judges the upcast type
    Given a "Fulfillment" process manager whose starting event is OrderPlaced of "order"
    And the "order" upcaster sidecar upcasts OrderPlacedV1 to OrderPlaced
    When order "order-1" holds an OrderPlacedV1 for a correlation with no instance
    Then the coordinator starts an instance
    And business code is handed an OrderPlaced

  # Decision 14.39; the key: decision 14.51, a retryable failure carries
  # one.
  @upcasting @sidecar_down
  @C-0681
  Scenario: A sidecar that is down stalls what needs it
    Given the "order" upcaster sidecar is configured but unreachable
    When a client sends AddItem "apple" to order "order-1" and waits for the answer
    Then the client is answered UNAVAILABLE with reason ANGZARR_REASON_UPCASTER_UNAVAILABLE, arg aggregate "order" and arg cause
    And the "order" coordinator reports NOT_SERVING
    And nothing is recorded on order "order-1"
    And business code is not invoked

  # ===========================================================================
  # The sidecar's answer is keyed (decisions 14.96 and 14.97)
  # ===========================================================================

  @upcasting @upcast_keying
  @C-0819
  Scenario: A stream's pages are answered keyed by sequence, never by position
    Given order "order-1" also has stored OrderNotedV1 events at sequences 1 and 2
    And the "order" upcaster sidecar upcasts OrderNotedV1 to OrderNoted
    And the sidecar answers the pages of order "order-1" keyed by sequence, in the order 2, 0, 1
    When the coordinator delivers an AddItem command for order "order-1"
    Then business code receives an OrderPlaced event at sequence 0, then OrderNoted events at sequences 1 and 2
    And each event keeps the sequence and EventMeta it was stored with

  @upcasting @upcast_keying
  @C-0820
  Scenario: A command's payload is sent alone and answered keyed no_sequence
    Given the "order" upcaster sidecar upcasts AddItemV1 to AddItem
    When a client sends AddItemV1 "apple" to order "order-1"
    Then the sidecar is asked to upcast the command's payload as a lone payload, with no page and no sequence
    And it answers one payload keyed no_sequence
    And business code is handed an AddItem for "apple"

  @upcasting @upcast_keying
  @C-0821
  Scenario Outline: An answer whose keys are not exactly the requested pages' is a rule bug
    # docs/design/upcasting.md §5 and §6: a handler bug, with no key of
    # its own (guide §6: none was added).
    Given order "order-1" also has a stored OrderNotedV1 event at sequence 1
    And the "order" upcaster sidecar upcasts OrderNotedV1 to OrderNoted
    And the "order" upcaster sidecar answers the pages of order "order-1" <answer>
    When a client sends AddItem "apple" to order "order-1" and waits for the answer
    Then the client is answered with an error status
    And business code is not invoked
    And nothing is recorded on order "order-1"

    Examples:
      | answer                                  |
      | with no entry for sequence 1            |
      | with an entry for sequence 7            |
      | split into parts 0 and 2 of sequence 1  |
      | with two entries for sequence 0         |

  # ===========================================================================
  # Splitting one stored event into several (decision 14.123)
  # ===========================================================================

  @upcasting @upcast_split
  @C-1003
  Scenario: An upcaster may split one stored event into several parts, each with its own identity
    Given the "order" upcaster sidecar splits OrderPlacedV1 into OrderPlaced and PaymentRequested
    When the coordinator delivers the stream of order "order-1" to a projector
    Then the projector receives OrderPlaced as part 0 of sequence 0, carrying a part count of 2, then PaymentRequested as part 1 of sequence 0
    And both parts are in the same book, consecutive and in part order
    And each part keeps the EventMeta of the stored event

  @upcasting @upcast_split
  @C-1004
  Scenario: An event that is not split carries no part and no part count
    Given order "order-1" also has a stored OrderNoted event at sequence 1, which no rule upcasts
    When a client queries the events of order "order-1"
    Then the OrderNoted event at sequence 1 is part 0 and carries no part count

  @upcasting @upcast_split
  @C-1005
  Scenario: The outputs of two parts of one split event are not mistaken for each other
    # The part is in EventRef and in every derived id (decision 14.123);
    # else one part's output would be deduplicated away as the other's.
    Given the "order" upcaster sidecar splits OrderPlacedV1 into OrderPlaced and PaymentRequested
    And a policy "OrderToBilling" that sends one RequestInvoice to "billing" "bill-1" for each of OrderPlaced and PaymentRequested
    When the policy reacts to the stream of order "order-1"
    Then "billing" "bill-1" handles two RequestInvoice commands with different command ids
    And one names part 0 of sequence 0 of order "order-1" as its causation and the other part 1

  @upcasting @upcast_split
  @C-1006
  Scenario: A handler's position passes a split event only when every part is handled
    # Positions stay at the plain sequence (decision 14.123).
    Given the "order" upcaster sidecar splits OrderPlacedV1 into OrderPlaced and PaymentRequested
    And a projector "OrderSummary" that answers success for OrderPlaced and fails for PaymentRequested
    When the coordinator delivers the stream of order "order-1" to "OrderSummary"
    Then the record of "OrderSummary" holds order "order-1" at next_sequence 0
    And both parts are delivered again

  @upcasting @upcast_split
  @C-1007
  Scenario: A book holding a split event's first part but not all its parts is refused as malformed
    Given a book of order "order-1" holding part 0 of sequence 0, which carries a part count of 2, and no part 1
    When the book is handed to a coordinator
    Then it is refused INVALID_ARGUMENT with reason ANGZARR_REASON_SPLIT_INCOMPLETE, naming the stream, sequence 0 and the part count 2
    And no handler is called with it

  # ===========================================================================
  # The sidecar describes its rules; the coordinator routes by them
  # (decision 14.155)
  # ===========================================================================

  @upcasting @upcaster_descriptor
  @C-1112
  Scenario: The coordinator is ready only once it holds the sidecar's checked description
    # The owner, 2026-12-11: "upcaster should have a description rpc,
    # coordinator calls it on startup and then routes appropriately".
    Given the "order" aggregate is registered
    And a coordinator that has not yet connected to the "order" upcaster sidecar
    Then the "order" coordinator reports itself not ready
    When the coordinator connects to the "order" upcaster sidecar
    Then the coordinator asks the sidecar to describe the rules it upcasts by
    And the coordinator holds the sidecar's rules for the "order" aggregate
    And the "order" coordinator reports itself ready

  @upcasting @upcaster_descriptor
  @C-1113
  Scenario: A reconnected sidecar is described again before it is asked to upcast
    # A sidecar restarted on a new build may take other types.
    Given the coordinator holds the "order" upcaster sidecar's rules
    And the "order" upcaster sidecar restarts on a build that also upcasts OrderNotedV1 to OrderNoted
    When the coordinator's connection to the "order" upcaster sidecar comes back up
    Then the coordinator asks the sidecar to describe its rules again
    And the coordinator holds rules for OrderPlacedV1 and OrderNotedV1
    And the sidecar is asked to upcast nothing before that answer

  @upcasting @upcaster_descriptor
  @C-1114
  Scenario Outline: The coordinator refuses a sidecar's description that fails its checks
    # A refused description is a readiness refusal, as a business
    # process's is (component_discovery.feature, C-0687): the sidecar counts
    # as unreachable, so what may need upcasting waits.
    Given the "order" upcaster sidecar's description <fault>
    When the coordinator connects to the "order" upcaster sidecar
    Then the sidecar's description is refused, for reason <reason>
    And the "order" coordinator reports itself not ready
    And the coordinator logs an error naming the sidecar and the "order" aggregate
    And an alert is raised
    And no command for the "order" aggregate reaches business code

    Examples:
      | fault                                                         | reason                                     |
      | has an empty rules version                                    | ANGZARR_REASON_MISSING_RULES_VERSION       |
      | is of another kind than COMPONENT_KIND_UPCASTER               | ANGZARR_REASON_DESCRIPTOR_NO_KIND          |
      | is an upcaster naming no aggregate                            | ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE     |
      | is an upcaster of another component                           | ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT  |
      | is an upcaster of another aggregate                           | ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT  |
      | has a rule taking one of "order"'s current types              | ANGZARR_REASON_UPCAST_FROM_CURRENT_TYPE    |
      | has two rules taking one type                                 | ANGZARR_REASON_UPCAST_RULE_DUPLICATE       |
      | has a rule producing nothing                                  | ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT    |
      | has a rule producing a type "order" neither has nor upcasts   | ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT    |
      | has rules that upcast in a cycle                              | ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT    |

  @upcasting @upcaster_descriptor
  @C-1115
  Scenario: A page of a type no rule casts from is never sent to the upcaster
    # The owner, 2026-12-11: "so coordinator only uses it when it's
    # valuable".
    Given order "order-1" also has a stored OrderNoted event at sequence 1, which no rule takes
    When the coordinator delivers an AddItem command for order "order-1"
    Then the sidecar is asked to upcast the page at sequence 0 only
    And business code receives an OrderPlaced event at sequence 0, then the OrderNoted event at sequence 1

  @upcasting @upcaster_descriptor
  @C-1116
  Scenario Outline: Work whose types no rule takes is done without the sidecar
    Given order "order-2" holds only events of types no rule takes
    When <work>
    Then <outcome>
    And the "order" upcaster sidecar is not called

    Examples:
      | work                                                                      | outcome                                    |
      | a client sends AddItem "apple" to order "order-2"                         | the command is accepted                    |
      | a client queries the events of order "order-2" through the "order" coordinator | the result carries order "order-2"'s events as stored |

  @upcasting @upcaster_descriptor
  @C-1117
  Scenario Outline: A sidecar answer of a type its rules do not produce is a rule bug
    # docs/design/upcasting.md §5 and §8: the upcaster's bug, with no key
    # of its own, as a mis-keyed answer is (C-0821).
    Given the "order" upcaster sidecar answers the OrderPlacedV1 of order "order-1" with <answer>
    When a client sends AddItem "apple" to order "order-1" and waits for the answer
    Then the client is answered with an error status
    And business code is not invoked
    And nothing is recorded on order "order-1"

    Examples:
      | answer                                              |
      | an OrderNoted, which its rules do not produce from it |
      | the OrderPlacedV1 unchanged                         |

  @upcasting @upcaster_descriptor
  @C-1118
  Scenario: A business process described again is checked against the sidecar's rules
    # Each description is checked against the other whenever either is
    # described: a new build may drop a type the sidecar's chain ends in.
    Given the coordinator holds the "order" upcaster sidecar's rules
    And the "order" business binary restarts on a build whose aggregate no longer has OrderPlaced
    When the coordinator's connection to the "order" business binary comes back up
    Then the sidecar's description is refused, for reason ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT
    And the "order" coordinator reports itself not ready
    And an alert is raised

  @upcasting @upcast_keying
  @C-1251
  Scenario: A stored snapshot's state is upcast as stored, through the same rules as an event
    # One registry for every stored shape (the owner's ruling,
    # 2026-12-16): a snapshot's state reaches the sidecar as stored, never
    # decoded and re-encoded first, so data its current type no longer
    # holds still reaches the rule that carries it across.
    Given the "order" upcaster sidecar upcasts OrderStateV1 to OrderState
    And order "order-1" has a usable snapshot at sequence 0 whose state is an OrderStateV1 holding a field OrderState no longer has
    When the coordinator delivers an AddItem command for order "order-1"
    Then the sidecar is asked to upcast the snapshot's state as a lone payload, holding the stored bytes unchanged
    And business code receives the snapshot at sequence 0 with an OrderState, as the sidecar answered it
    And the stored snapshot is unchanged
