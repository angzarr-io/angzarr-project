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
  Scenario Outline: What a projector publishes is read as CloudEvents only if it is exactly the framework's CloudEventsResponse type
    Given "OrderSummary" keeps no entry, and answers with a message to publish whose type URL is "<type_url>"
    When the coordinator delivers the event at sequence 4 to "OrderSummary"
    Then the platform's publisher is given <published>

    Examples:
      | type_url                                                                    | published                                                       |
      | type.googleapis.com/io.angzarr.transport.distributed.v1.CloudEventsResponse | each of its CloudEvents, the attributes left empty filled in    |
      | /io.angzarr.transport.distributed.v1.CloudEventsResponse                    | each of its CloudEvents, the attributes left empty filled in    |
      | type.googleapis.com/CloudEventsResponse                                     | that message as it is                                           |
      | type.googleapis.com/orders.v1.CloudEventsResponse                           | that message as it is                                           |

  @projector_delivery
  @cloudevents
  @C-1701
  Scenario Outline: A projector that keeps an entry and also publishes has nothing published
    # Made again from old events, its entry would publish them again.
    Given "OrderSummary" keeps an entry for each order, which it made of the events at sequences 0 to 3
    When "OrderSummary" answers the event at sequence 4 with <answer>
    Then nothing is published, and its entry for the order is as it was
    And the event at sequence 4 is dead-lettered with INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT, and an alert is raised

    Examples:
      | answer                                |
      | a CloudEvent to publish               |
      | a new entry and a CloudEvent as well |

  @projector_delivery
  @cloudevents
  @C-2261
  Scenario: After a crash the last event can be published twice, under the same id
    Given "OrderSummary" keeps no entry, and answered the event at sequence 4 with one CloudEvent to publish
    And the CloudEvent was published, and the coordinator crashed before that was saved
    When the coordinator starts again
    Then "OrderSummary" is handed the event at sequence 4 again, and its CloudEvent is published again
    And both carry the same id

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
      | order                                | circumstance                                                                  | answer                                                                                    |
      | 0192a6b0-0000-7000-8000-000000000079 | the event store holds no event of it                                          | it does not exist                                                                         |
      | 0192a6b0-0000-7000-8000-000000000070 | angzarr has suspended "OrderSummary"                                          | it cannot be loaded, "OrderSummary" being suspended, and not that it does not exist       |
      | 0192a6b0-0000-7000-8000-000000000070 | "OrderSummary" fails on its event at sequence 2                               | it cannot be loaded, "OrderSummary" failing on that event, and not that it does not exist |
      | 0192a6b0-0000-7000-8000-000000000079 | the event store cannot be reached                                             | it cannot be loaded, the event store being away, and not that it does not exist           |
      | 0192a6b0-0000-7000-8000-000000000070 | it was deleted, and "OrderSummary" was told                                   | it was deleted, and not that it does not exist                                            |
      | 0192a6b0-0000-7000-8000-000000000070 | all its events are older than the start time the platform gave "OrderSummary" | "OrderSummary" follows nothing of it, its events being older than its start time          |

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
    Then <reader> is answered what "OrderSummary2" made of the order's events at sequences 0 to 4, and that it is "OrderSummary2" that answered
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

  @alias
  @C-2278
  Scenario Outline: Whoever moves an alias is told what it stood for before
    Given <before>
    When a person moves the alias "orders" to "OrderSummary2"
    Then the person is told <told>
    And a reader who looks up the order with "orders" is answered by "OrderSummary2"

    Examples:
      | before                                      | told                               |
      | the alias "orders" stands for "OrderSummary" | that it stood for "OrderSummary"   |
      | there is no alias "orders"                   | that the alias "orders" is new     |

  @alias
  @C-2279
  Scenario: An alias is not moved to a projector that nobody knows
    Given the alias "orders" stands for "OrderSummary"
    When a person moves the alias "orders" to "OrderSumary"
    Then the call fails NOT_FOUND with reason ANGZARR_REASON_COMPONENT_NOT_FOUND
    And "orders" still stands for "OrderSummary"
