Feature: Projectors - what they keep, and what they publish
  A projector turns events into a read model, or publishes them outside as
  CloudEvents. It decides nothing and sends no messages. See
  docs/design/projectors.md and docs/design/cloudevents.md.

  Background:
    Given a projector "OrderSummary" of aggregate "order"
    And order "0192a6b0-0000-7000-8000-000000000070" holds events at sequences 0 to 4

  @HANDLER-READ-001
  Rule: An event given to a projector twice changes its read model once; what a projector publishes can go out twice after a crash, under the same id

    After an interruption an event can come again. The projector alone keeps
    its read model, and answers its own readers. One that is made anew is made
    of old events, and those outside must not hear them again. Publishing is
    output one way: after a crash the last event can be published twice, under
    the same id. It is planned; until it is built, a reactor tells the outside.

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
  @parked
  @C-0841
  Scenario Outline: What a projector publishes is read as a CloudEvent only if it is exactly of the CloudEvents project's own type
    Given "OrderSummary" answers with a message to publish whose type URL is "<type_url>"
    When the coordinator delivers the event at sequence 4 to "OrderSummary"
    Then the platform's publisher is given <published>

    Examples:
      | type_url                                         | published                                    |
      | type.googleapis.com/io.cloudevents.v1.CloudEvent | that CloudEvent, its empty attributes filled in |
      | /io.cloudevents.v1.CloudEvent                    | that CloudEvent, its empty attributes filled in |
      | type.googleapis.com/CloudEvent                   | that message as it is                        |
      | type.googleapis.com/orders.v1.CloudEvent         | that message as it is                        |

  @projector_delivery
  @cloudevents
  @parked
  @C-2261
  Scenario: After a crash the last event can be published twice, under the same id
    Given "OrderSummary" answered the event at sequence 4 with one CloudEvent to publish
    And the CloudEvent was published, and the coordinator crashed before that was saved
    When the coordinator starts again, and the order records the event at sequence 5
    Then "OrderSummary" is handed the event at sequence 4 again, and its CloudEvent is published again
    And both carry the same id
