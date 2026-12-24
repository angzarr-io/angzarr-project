Feature: Projectors - what they keep, what they publish, and how they are read
  A projector turns events into a read model, or publishes them outside as
  CloudEvents. It decides nothing and sends no messages. See
  docs/design/projectors.md and docs/design/cloudevents.md.

  Background:
    Given a projector "OrderSummary" of aggregate "order"
    And order "0192a6b0-0000-7000-8000-000000000070" holds events at sequences 0 to 4

  @HANDLER-READ-001
  Rule: An event given to a projector twice changes its read model once; a projector keeps a read model or publishes outside, never both

    After an interruption an event can come again. A read model that was
    lost is loaded from old events, and those outside must not hear them
    again. Publishing is output one way: after a crash the last event can be
    published twice, under the same id.

  @projector_delivery
  @C-1276
  Scenario Outline: A projector with a database of its own recognises an event it has already saved
    Given "OrderSummary" keeps its read model in a database of its own, and with it, in one commit, the sequence of each order's last event
    And <interruption>
    When the event at sequence 4 is handed to "OrderSummary" again
    Then "OrderSummary" answers it handled, and its position on the order passes sequence 4
    And its read model reflects each of sequences 0 to 4 once

    Examples:
      | interruption                                                                                             |
      | "OrderSummary" committed the event at sequence 4, and the coordinator crashed before it learned of that  |
      | "OrderSummary" handled those before it, and failed before committing the event at sequence 4             |

  @projector_delivery
  @cloudevents
  @C-0841
  Scenario Outline: CloudEvents are published only for a projection of exactly the framework's CloudEventsResponse type
    Given "OrderSummary" answers a projection whose type URL is "<type_url>" holding one CloudEvent
    When the coordinator delivers the event at sequence 4 to "OrderSummary"
    Then <published>

    Examples:
      | type_url                                                                    | published                                         |
      | type.googleapis.com/io.angzarr.transport.distributed.v1.CloudEventsResponse | the CloudEvent is published to the configured sinks |
      | /io.angzarr.transport.distributed.v1.CloudEventsResponse                    | the CloudEvent is published to the configured sinks |
      | type.googleapis.com/CloudEventsResponse                                     | nothing is published                              |
      | type.googleapis.com/orders.v1.CloudEventsResponse                           | nothing is published                              |

  @projector_delivery
  @cloudevents
  @C-1701
  Scenario: A projector that keeps an entry and answers CloudEvents publishes nothing
    # Made again from old events, its entry would publish them again.
    Given "OrderSummary" keeps an entry for each order, which it made of the events at sequences 0 to 3
    When "OrderSummary" answers the event at sequence 4 with a CloudEventsResponse holding one CloudEvent
    Then nothing is published, and its entry for the order is as it was
    And the event at sequence 4 is dead-lettered with INTERNAL ANGZARR_REASON_STATE_TYPE_MISMATCH, and an alert is raised

  @projector_delivery
  @cloudevents
  @C-0842
  Scenario: An edition's projected CloudEvents publish to the configured sinks like main's
    Given order "0192a6b0-0000-7000-8000-000000000070" is forked into edition "what-if" and records an event there
    And "OrderSummary" answers a CloudEventsResponse for it, leaving id and source empty
    When the coordinator delivers that edition's event to "OrderSummary"
    Then the CloudEvent is published to the configured sinks
    And its id and source carry the edition "what-if", so its id differs from any main-timeline event's

  @HANDLER-READ-002
  Rule: A reader who looks up one stream gets what the projector keeps for it, even if that is behind; only a stream not kept at all is loaded first, and "does not exist" is said only after the event store was asked

    Reading must stay cheap, and a read model kept in memory must not answer
    "no such order" because it was restarted. A reader that must see its own
    write uses a call that waits (BUS-CALL-001).

  @lookup
  @C-1702
  Scenario Outline: A lookup answers the entry as it stands, and loads the stream only when there is none
    Given "OrderSummary" keeps <entry>
    When a reader looks up that order with "OrderSummary"
    Then the reader is answered the entry made of the events at <answered>, and told that sequence
    And <work>

    Examples:
      | entry                                                                                           | answered         | work                                                                         |
      | an entry for the order made of its events at sequences 0 to 2, the later ones waiting for it    | sequences 0 to 2 | "OrderSummary" is handed nothing for the lookup                              |
      | its entries in memory only, had handled the order to sequence 4, and has since restarted        | sequences 0 to 4 | "OrderSummary" was handed the events at sequences 0 to 4, and a second lookup hands it nothing |

  @lookup
  @C-1703
  Scenario Outline: A lookup that finds no entry tells a stream that does not exist from one that cannot be loaded
    Given "OrderSummary" keeps no entry for order "<order>"
    And <circumstance>
    When a reader looks up order "<order>" with "OrderSummary"
    Then the reader is answered that <answer>

    Examples:
      | order                                | circumstance                                                                | answer                                                                                         |
      | 0192a6b0-0000-7000-8000-000000000079 | the event store holds no event of it                                        | it does not exist                                                                              |
      | 0192a6b0-0000-7000-8000-000000000070 | "OrderSummary" is suspended on it                                           | it cannot be loaded, "OrderSummary" being suspended on it, and not that it does not exist      |
      | 0192a6b0-0000-7000-8000-000000000070 | "OrderSummary" is stuck on its event at sequence 2                          | it cannot be loaded, "OrderSummary" being stuck on it, and not that it does not exist          |
      | 0192a6b0-0000-7000-8000-000000000079 | the event store cannot be reached                                           | it cannot be loaded, the event store being away, and not that it does not exist                |
      | 0192a6b0-0000-7000-8000-000000000070 | it was wiped, and "OrderSummary" was told                                   | it was wiped, and not that it does not exist                                                   |
      | 0192a6b0-0000-7000-8000-000000000070 | all its events are older than the start time the host gave "OrderSummary"   | "OrderSummary" follows nothing of it, its events being older than its start time               |

  @HANDLER-NAME-001
  Rule: A corrected projector is filled under a new name beside the old one; a person, told first whether it has caught up, moves the alias, and all readers move together while everything runs

    The old read model stays whole until the new one is, and a wrong one is
    never patched in place. An alias is a name that stands for a projector.
    Readers of a projector's own database are the application's to move.

  @alias
  @C-1704
  Scenario Outline: Every reader of an alias moves from the old projector to the new one at once
    Given "OrderSummary" keeps an entry for the order
    And the corrected "OrderSummary2", first started when the order already held those events, was then caught up on it by a person
    And the alias "orders" stands for "OrderSummary", and <reader> was answered what "OrderSummary" made of them
    When a person moves the alias "orders" to "OrderSummary2"
    Then <reader> is answered what "OrderSummary2" made of the order's events at sequences 0 to 4
    And no process was restarted, and "OrderSummary" still keeps its entry and is handed the order's next event

    Examples:
      | reader                                                                       |
      | each of two readers who look up the order with "orders"                      |
      | a caller whose synchronous command to the order names "orders" to wait for   |

  @alias
  @C-1705
  Scenario Outline: Before moving an alias, a person is told how far the new projector is behind, and decides
    Given the alias "orders" stands for "OrderSummary", and three orders hold events
    And "OrderSummary2" <progress>
    When a person asks how far "OrderSummary2" is behind
    Then the person is told that it is behind on <behind>
    And "orders" stands for "OrderSummary" until the person moves it, which is refused in neither case

    Examples:
      | progress                                                                            | behind       |
      | has handled every event of the three                                                | no stream    |
      | has handled every event of one, some events of the second and none of the third     | two streams  |
