Feature: Projector delivery - what a projector's answer publishes
  A projector publishes CloudEvents by answering a projection whose type is
  exactly io.angzarr.transport.distributed.v1.CloudEventsResponse, read as
  every type URL is, by the full name after the last "/" (decision 14.108;
  docs/design/cloudevents.md). An edition's CloudEvents publish to the
  configured sinks like main's (decision 14.107).

  Background:
    Given a projector "OrderSummary" of aggregate "order" that declares a book per call
    And order "0192a6b0-0000-7000-8000-000000000070" holds events at sequences 0 to 4

  @projector_delivery
  @C-0837
  Scenario Outline: A projector that does not answer affirmatively leaves its run unmarked, and the run is delivered again
    Given "OrderSummary" has processed order "0192a6b0-0000-7000-8000-000000000070" to next_sequence 2
    And "OrderSummary" <failure> for its next run
    When the coordinator delivers the run of sequences 2 to 4 to "OrderSummary"
    Then the record of "OrderSummary" still holds order "0192a6b0-0000-7000-8000-000000000070" at next_sequence 2
    And the run of sequences 2 to 4 is delivered to "OrderSummary" again

    Examples:
      | failure                         |
      | answers UNAVAILABLE             |
      | does not answer before its deadline |

  @projector_delivery
  @cloudevents
  @C-0841
  Scenario Outline: CloudEvents are published only for a projection of exactly the framework's CloudEventsResponse type
    Given "OrderSummary" answers a projection whose type URL is "<type_url>" holding one CloudEvent
    When the coordinator delivers the run of sequences 0 to 4 to "OrderSummary"
    Then <published>

    Examples:
      | type_url                                                                    | published                                         |
      | type.googleapis.com/io.angzarr.transport.distributed.v1.CloudEventsResponse | the CloudEvent is published to the configured sinks |
      | /io.angzarr.transport.distributed.v1.CloudEventsResponse                    | the CloudEvent is published to the configured sinks |
      | type.googleapis.com/CloudEventsResponse                                     | nothing is published                              |
      | type.googleapis.com/orders.v1.CloudEventsResponse                           | nothing is published                              |

  @projector_delivery
  @cloudevents
  @C-0842
  Scenario: An edition's projected CloudEvents publish to the configured sinks like main's
    Given order "0192a6b0-0000-7000-8000-000000000070" is forked into edition "what-if" and records an event there
    And "OrderSummary" answers a CloudEventsResponse for it, leaving id and source empty
    When the coordinator delivers that edition's run to "OrderSummary"
    Then the CloudEvent is published to the configured sinks
    And its id and source carry the edition "what-if", so its id differs from any main-timeline event's
