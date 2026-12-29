Feature: Upcasting - readers and handlers only ever see current shapes
  Stored events keep the shape they were written in. The coordinator that
  owns a stream brings them up to date on every way out of the store: when
  it loads the stream for its own component, when it answers a query, and
  wherever stored events reach a subscriber, whether published live or read
  from stored history (catching up, filling a gap, rebuilding). Live
  publishing carries only newly appended events, already in the current
  shape, so old shapes reach subscribers through stored history.
  Policies, reactors and projectors reading another component's stream never
  see an old shape.

  What an aggregate is given: AGG-STATE-001 and AGG-STATE-002.

  The coordinator does all of this by asking the component's upcaster, whose
  code knows the old shapes. An upcaster runs in the program, or as a process
  of its own beside the business process: a sidecar, as in most scenarios
  here. The business logic itself never upcasts. The upcaster
  describes which old types it takes and what it makes of each; the
  coordinator holds that description to the component's current types,
  and asks the upcaster only about the payloads it takes (decision 14.155).

  Background:
    Given an "order" aggregate whose upcaster sidecar upcasts OrderPlacedV1 to OrderPlaced
    And order "order-1" has a stored OrderPlacedV1 event at sequence 0

  @upcasting
  @C-0586
  Scenario Outline: A subscriber reading stored history receives current shapes
    Given a projector "OrderSummary" subscribed to "order", whose upcaster runs <upcaster runs>
    When the projector <reads> order "order-1"'s stored history from sequence 0
    Then the projector receives an OrderPlaced event at sequence 0
    And the projector is never given an OrderPlacedV1 event

    Examples:
      | upcaster runs                    | reads           |
      | in the application's own process | catches up on   |
      | in the application's own process | fills a gap in  |
      | in the application's own process | is rebuilt from |

    @parked
    Examples:
      | upcaster runs      | reads           |
      | in a child process | catches up on   |
      | in a child process | fills a gap in  |
      | in a child process | is rebuilt from |

  @upcasting @sidecar_down
  @C-0681
  Scenario: While the upcaster is away, only what is old waits
    Given the "order" upcaster cannot be reached, and order "order-2" holds only events of current types
    When a client sends an AddItem command to order "order-1", and another to order "order-2"
    Then the first is answered UNAVAILABLE with reason ANGZARR_REASON_UPCASTER_UNAVAILABLE, and the second is accepted
    And the "order" coordinator is ready, and an alert is raised
    And once the upcaster can be reached, the first command is accepted when it is sent again

  @upcasting @sidecar_down
  @C-2525
  Scenario: A coordinator starts without waiting for its upcaster
    # [proposed] In a pod each part starts by itself, and an upcaster may be the last.
    Given a coordinator whose upcaster has not come up yet, across a network
    When the coordinator starts, and its business logic says what it is
    Then the coordinator is ready, and says that its upcaster is away
    And a command to an order whose events are all current is accepted
    And once the upcaster is up, a command to an order with an old event is accepted too, with no restart

  @upcasting @upcaster_descriptor
  @C-2526
  Scenario Outline: A process in the other's place is refused
    # [proposed] Both sit beside the coordinator, each at an address of its own, so a
    # deployment can mix them up.
    Given a coordinator across a network from its business logic and its upcaster, and <process> at the address of <the other>
    When the coordinator starts
    Then what is there is refused, for reason ANGZARR_REASON_DESCRIPTOR_NO_KIND, and an alert is raised
    And the coordinator is <readiness>

    Examples:
      | process            | the other          | readiness |
      | the upcaster       | the business logic | not ready |
      | the business logic | the upcaster       | ready     |

  @upcasting
  @C-2522
  Scenario Outline: An event that waited in a broker over a release of its handler is not passed over
    # [proposed] It was current as it was published. A handler says of an event that it
    # does not know that it has nothing to do, so nobody would hear of the loss.
    Given <handler> across a network, following "order", whose next release knows OrderPlaced and no longer OrderPlacedV1
    And an OrderPlacedV1 event that waits for it in the broker as that release takes its place, with an upcaster of its own that upcasts OrderPlacedV1 to OrderPlaced
    When the release handles what waited
    Then it is given that event as an OrderPlaced, once, and never an OrderPlacedV1

    Examples:
      | handler                       |
      | the policy "OrderToInventory" |
      | the projector "OrderSummary"  |
      | the reactor "ShipmentBooker"  |

  @upcasting @sidecar_down
  @C-2523
  Scenario Outline: While a handler's own upcaster is away, an old event waits for it
    # [proposed] Until the upcaster has once said what it takes, nothing says which events
    # are old.
    Given a projector "OrderSummary" following "order", with an upcaster of its own that upcasts OrderPlacedV1 to OrderPlaced and that <upcaster is>
    When "OrderSummary" is due to be given an OrderPlacedV1 event of order "order-1" and an OrderPlaced event of order "order-2"
    Then the first waits, with no dead letter, and the second <second>
    And once the upcaster can be reached, "OrderSummary" is given an OrderPlaced event of each order, with no later event needed

    Examples:
      | upcaster is                            | second     |
      | has not been there yet                 | waits too  |
      | was there, and cannot be reached again | is handled |

  @upcasting @upcaster_descriptor
  @C-2524
  Scenario Outline: Of a handler's own upcaster only what needs no types of the handler is checked
    # [proposed] A handler does not say which types it handles.
    Given a projector "OrderSummary" following "order", with an upcaster of its own whose description <has>
    When the coordinator connects to the upcaster
    Then the description is <outcome>

    Examples:
      | has                                                 | outcome                                                       |
      | is an upcaster of another component                 | refused, for reason ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT |
      | has two rules taking one type                       | refused, for reason ANGZARR_REASON_UPCAST_RULE_DUPLICATE      |
      | has rules that upcast in a cycle                    | refused, for reason ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT   |
      | has a rule producing a type nothing else is said of | held                                                          |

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
  @C-0821
  Scenario: An answer for a sequence that was not asked for is the upcaster's error
    # docs/design/upcasting.md §5 and §6: a permanent failure with no key of its own. More
    # or fewer events than were asked for: C-1003.
    Given order "order-1" also has a stored OrderNotedV1 event at sequence 1
    And the "order" upcaster sidecar upcasts OrderNotedV1 to OrderNoted
    And the "order" upcaster sidecar answers the pages of order "order-1" with entries for sequences 0 and 7
    When a client sends AddItem "apple" to order "order-1" and waits for the answer
    Then the client is answered with an error status
    And business code is not invoked
    And nothing is recorded on order "order-1"

  # ===========================================================================
  # The sidecar describes its rules; the coordinator routes by them
  # (decision 14.155)
  # ===========================================================================

  @upcasting @upcaster_descriptor
  @parked
  @C-1112
  Scenario: What needs the sidecar waits until its description is held and checked
    # The owner, 2026-12-11: "upcaster should have a description rpc,
    # coordinator calls it on startup and then routes appropriately".
    Given the "order" aggregate is registered
    And a coordinator that has not yet connected to the "order" upcaster sidecar
    When the coordinator connects to the "order" upcaster sidecar
    Then the coordinator asks the sidecar to describe the rules it upcasts by, and to upcast nothing before
    And the coordinator holds the sidecar's rules for the "order" aggregate
    And a command to order "order-1" that was refused before is accepted

  @upcasting @upcaster_descriptor
  @parked
  @C-1113
  Scenario: A reconnected sidecar is described again before it is asked to upcast
    # A sidecar restarted on a new build may take other types.
    Given the coordinator holds the "order" upcaster sidecar's rules
    And the "order" upcaster sidecar restarts on a build that also upcasts OrderNotedV1 to OrderNoted
    When the coordinator's connection to the "order" upcaster sidecar comes back up
    Then the coordinator asks the sidecar to describe its rules again
    And the coordinator holds rules for OrderPlacedV1 and OrderNotedV1
    And the sidecar is asked to upcast nothing before that answer

  @PLATFORM-UPCAST-001
  Rule: An upcaster says which one type it makes of each old type it takes; it is refused unless each old type leads, by one path, to one type its component has now, and it is asked only about the old types it names

    A gap in the translation is found before an old event meets it, and current
    events cost nothing. That an old event becomes exactly one current one:
    AGG-STATE-001.

  @upcasting @upcaster_descriptor
  @C-1114
  Scenario Outline: The coordinator refuses a sidecar's description that fails its checks
    # The sidecar then counts as unreachable, so only old events wait.
    Given the "order" upcaster sidecar's description <fault>
    When the coordinator connects to the "order" upcaster sidecar
    Then the sidecar's description is refused, for reason <reason>
    And an alert is raised that names the sidecar and the "order" aggregate
    And a command to order "order-1" waits for a corrected one, answered UNAVAILABLE, and a command to an order with current events only is accepted

    Examples:
      | fault                                                         | reason                                     |
      | has an empty rules version                                    | ANGZARR_REASON_MISSING_RULES_VERSION       |
      | is of another kind than COMPONENT_KIND_UPCASTER               | ANGZARR_REASON_DESCRIPTOR_NO_KIND          |
      | is an upcaster naming no component                            | ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT  |
      | is an upcaster of another component                           | ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT  |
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
  Scenario Outline: A sidecar answer of a type its rules do not produce is a permanent failure
    # docs/design/upcasting.md §5 and §8: the upcaster's error, with no key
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
  @parked
  @C-1118
  Scenario: A business process described again is checked against the sidecar's rules
    # Each description is checked against the other whenever either is
    # described: a new build may drop a type the sidecar's chain ends in.
    Given the coordinator holds the "order" upcaster sidecar's rules
    And the "order" business binary restarts on a build whose aggregate no longer has OrderPlaced
    When the coordinator's connection to the "order" business binary comes back up
    Then the sidecar's description is refused, for reason ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT
    And an alert is raised
