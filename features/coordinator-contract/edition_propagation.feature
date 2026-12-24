Feature: A fork's events and messages stay in the fork
  A fork is a stream's copy in an edition (edition_forks.feature). What a
  handler sends or records because of an event is stamped with that event's
  edition, and never forks a stream by itself. See
  docs/design/edition-meta-events.md.

  @C-0409
  Scenario Outline: The main timeline is spelled one way: unset
    # types.proto, Cover.edition: main is unset; an empty edition is
    # malformed, and "angzarr" names an edition like any other (decision
    # 14.66).
    Given an "order" aggregate "order-1" with 2 events on the main timeline
    When a client sends an AddItem command to "order-1" with edition <edition>
    Then <outcome>

    Examples:
      | edition   | outcome                                                                                                                       |
      | unset     | an ItemAdded event is persisted at sequence 2                                                                                 |
      | ""        | the command fails INVALID_ARGUMENT and nothing is persisted                                                                   |
      | "angzarr" | the client is answered FAILED_PRECONDITION with reason ANGZARR_REASON_EDITION_NOT_FORKED, stream "order-1", edition "angzarr" |

  @C-1058
  Scenario: The main timeline cannot be ended
    Given an "order" aggregate "order-1" with 2 events on the main timeline
    When EndEdition is requested with an empty name
    Then the request is refused INVALID_ARGUMENT because main is unnamed and cannot be ended
    And the aggregate still has 2 events

  @HANDLER-FORK-001
  Rule: Every handler is given a fork's events, marked as the fork's; the messages it sends and what is kept for them stay in that fork, and an outside effect is its author's to withhold

    "What if" must not touch what is. angzarr cannot see an outside effect,
    so it cannot hold one back.

  @editions
  @C-0138
  Scenario Outline: What comes of an event stays on the event's own timeline
    Given order "order-1" is forked into edition "speculative", and so is each stream its answer reaches unless a row says otherwise
    And <handler> answers an OrderCreated event with <answer>
    When order "order-1" records OrderCreated <timeline>
    Then the handler is handed it, its cover naming <edition>
    And <result> <timeline>
    And nothing is sent, recorded or kept because of it <elsewhere>

    Examples:
      | handler                                                                         | answer                                      | timeline                 | edition               | result                                                                                                            | elsewhere                |
      | the policy "OrderToInventory"                                                   | a ReserveStock command                      | in edition "speculative" | edition "speculative" | "inventory" "inv-7" handles ReserveStock                                                                          | on the main timeline     |
      | the policy "OrderToInventory"                                                   | a RecordOrderObservation fact               | in edition "speculative" | edition "speculative" | "inventory" "inv-7" records the fact                                                                              | on the main timeline     |
      | the policy "OrderToInventory"                                                   | a RecordOrderObservation fact               | in edition "speculative" | edition "speculative" | "inventory" "inv-8", not forked there, is sent the fact again, with an alert and no dead letter, until it is forked, and then records it once | on the main timeline     |
      | the policy "OrderToInventory", its ReserveStock command refused by "inventory", | a RecordStockDecline fact, to that refusal, | in edition "speculative" | edition "speculative" | order "order-1" records the fact                                                                                  | on the main timeline     |
      | the process manager "Fulfillment"                                               | an OrderTracked event of its own            | in edition "speculative" | edition "speculative" | its flow holds OrderTracked after the one EditionCreated that ForkStream wrote                                    | on the main timeline     |
      | the reactor "ShipmentBooker"                                                    | a BookShipment command and its entry        | in edition "speculative" | edition "speculative" | its effect is run, "shipping" "ship-1" handles BookShipment, and its entry for order "order-1" is replaced        | on the main timeline     |
      | the projector "OrderSummary"                                                    | its entry                                   | in edition "speculative" | edition "speculative" | its entry for order "order-1" is replaced                                                                         | on the main timeline     |
      | the policy "OrderToInventory"                                                   | a ReserveStock command                      | on the main timeline     | no edition            | "inventory" "inv-7" handles ReserveStock                                                                          | in edition "speculative" |

  @editions
  @C-1706
  Scenario Outline: A handler of a fork is given what the fork recorded, and not its parent's events again
    # Given again, a policy or a reactor would act on each of them twice.
    Given order "order-1" holds events at sequences 0 to 2, each of which <handler> has handled
    And order "order-1" is forked into edition "what-if" at sequence 3
    When order "order-1" records OrderAmended in edition "what-if"
    Then the handler is handed <events>

    Examples:
      | handler                                                | events                                                                                                                                        |
      | the policy "OrderToInventory"                          | that OrderAmended event alone                                                                                                                 |
      | the process manager "Fulfillment"                      | that OrderAmended event alone                                                                                                                 |
      | the reactor "ShipmentBooker"                           | that OrderAmended event alone, with no entry                                                                                                  |
      | the projector "OrderSummary", which keeps an entry,    | the events at sequences 0 to 2 to make its entry for the edition, and then that OrderAmended event, its main timeline's entry unchanged        |

  @editions @meta_events
  @C-1052
  Scenario: No business code is handed an EditionCreated
    Given a policy "PlayerToTable" with a handler for every "player" event
    And a projector with a handler for every "player" event
    When ForkStream forks "player" "p-1" into edition "what-if"
    And "player" "p-1" is loaded in edition "what-if" for a command
    Then the EditionCreated is handed to no policy, process manager, reactor, aggregate or projector
    And the router is never given it
