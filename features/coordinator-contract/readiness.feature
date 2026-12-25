Feature: Readiness - what an event handler reports: what is suspended, and whether it is disconnected
  An event handler (a projector, a policy, a reactor) that fails on an event
  leaves a dead letter, and is handed no later event of that stream until that
  one is handled (BUS-STUCK-001). A read model that lacks events must not look
  complete, so an operator can list the dead letters, and each handler reports
  what is suspended and whether the connection its events come over is down.
  None of these makes its process "not ready": one handler's trouble never
  stops the commands of the others. That a handler is behind is not reported:
  only a comparison with the store finds it, so an operator asks for it
  (catch_up.feature). See docs/design/bus-interface.md §2.3 and
  docs/design/readiness-admin.md.

  @MANAGE-SEE-001
  Rule: An operator can list the DLQ, and see for each handler what is suspended and whether it is disconnected

    "Nothing fails silently" holds only if someone can find what failed. A
    dead letter is its handler's, also where the target of a message it sent
    is at fault. What a dead letter holds: BUS-STUCK-003. Listing and watching
    how handlers stand: readiness_admin.feature.

  @readiness
  @C-1138
  Scenario Outline: Whatever failed, the handler has one dead letter that says why
    Given a <handler> that has handled everything else it was given
    And <failure>, for an event of order "0192a6b0-0000-7000-8000-000000000096"
    When an operator lists the DLQ, and asks how that handler stands
    Then there is one dead letter, which names the handler, holds the event, and gives the reason <reason>
    And the handler reports nothing suspended, and that it is connected
    And the process is still ready

    Examples:
      | handler                                               | failure                                                                      | reason                                 |
      | projector "OrderSummary" of aggregate "order"         | every one of the few tries failed UNAVAILABLE                                | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | projector "OrderSummary" of aggregate "order"         | the event could not be decoded                                               | ANGZARR_REASON_PAYLOAD_UNDECODABLE     |
      | policy "OrderToInventory" from "order" to "inventory" | it answered with a message it does not declare, which is a permanent failure | ANGZARR_REASON_UNDECLARED_OUTPUT       |
      | policy "OrderToInventory" from "order" to "inventory" | it failed on the refusal of a command it sent                                | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | policy "OrderToInventory" from "order" to "inventory" | the target of its command stayed away for the few tries                      | ANGZARR_REASON_HANDLER_UNAVAILABLE     |
      | policy "OrderToInventory" from "order" to "inventory" | the target of its command failed on it for good                              | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @readiness
  @parked
  @C-1184
  Scenario: A handler suspended on one stream reports that stream and no other
    Given a projector "OrderSummary" of aggregate "order"
    And "OrderSummary" has a dead letter for an event of order "0192a6b0-0000-7000-8000-0000000000a3"
    And an operator suspended "OrderSummary" at order "0192a6b0-0000-7000-8000-0000000000a4"
    When an operator asks how "OrderSummary" stands
    Then it reports that it is suspended at order "0192a6b0-0000-7000-8000-0000000000a4" and nowhere else

  @readiness
  @C-1032
  Scenario Outline: The DLQ is listed whole, or for one handler or one stream
    Given the projector "OrderSummary" has a dead letter for order "order-1" and one for order "order-2", and the policy "OrderToInventory" one for order "order-1"
    When the operator lists the DLQ <for>
    Then the answer holds exactly <which>

    Examples:
      | for                          | which                       |
      | for every handler and stream | all three                   |
      | for "OrderSummary"           | the two of "OrderSummary"   |
      | for order "order-1"          | the two for order "order-1" |

  @readiness
  @C-1904
  Scenario: An operator who goes through the DLQ to the end has seen every dead letter
    Given a projector "OrderSummary" with 250 dead letters, and a policy "OrderToInventory" with one
    When an operator lists the DLQ, page after page to the last
    Then each of the 251 dead letters is answered once, with its handler

  @MANAGE-SEE-002
  Rule: Asking how the application stands changes nothing and starts nothing, however often it is done

    A monitoring tool looks every few seconds. If a look finished some work,
    nobody would know who had done it.

  @readiness
  @C-1501
  Scenario Outline: However often an operator looks, everything stays as it was
    Given a projector "OrderSummary" of aggregate "order" that angzarr has suspended, with a dead letter for each order that it failed on, and that is behind on one more order without a dead letter
    When an operator asks many times <look>
    Then every answer is the same
    And "OrderSummary" is handed no event, its dead letters are unchanged, the suspension stands, and it is still behind on that one more order

    Examples:
      | look                                      |
      | for the dead letters of "OrderSummary"    |
      | how "OrderSummary" stands                 |
      | on which streams "OrderSummary" is behind |

  @BUS-RUN-003
  Rule: When a handler's connection to another process fails, angzarr makes it again until it succeeds, whatever the cause

    No platform has to write the loop. A refused credential is tried again too,
    for a login service can fail and mend like anything else (proposed).

  @readiness @remote_source
  @parked
  @C-1523
  Scenario Outline: A dropped connection is made again, and is reported until it is
    Given <handler>, connected
    When the connection drops, and <trouble>
    Then its runtime tries again with a growing delay, its platform doing nothing, an alert raised at every try that fails once the few quick ones are spent
    And it reports disconnected, and no dead letter is written
    When the cause is gone
    Then the handler is connected, reports no condition, and is handed the next event recorded for an order

    Examples:
      | handler                                                                                                        | trouble                       |
      | a projector "OrderArchive" of aggregate "order" run by another process than the coordinator that holds "order" | cannot be made for a while    |
      | a projector "OrderSummary" of aggregate "order" fed by a broker                                                | cannot be made for a while    |
      | a projector "OrderArchive" of aggregate "order" run by another process than the coordinator that holds "order" | is refused for its credential |

  @readiness
  @parked
  @C-1540
  Scenario Outline: While what every event needs is away, no event has failed
    Given a projector "OrderSummary" of aggregate "order", and <away>
    When three orders each record an event
    Then "OrderSummary" is handed none of them, no dead letter is written, and an alert is raised at each try to connect that fails, once the few quick ones are spent
    And once it is back, "OrderSummary" projects all three, with no later event needed

    Examples:
      | away                                                        |
      | its business process cannot be reached                      |
      | it runs in a process with a store of its own, which is away |

  @readiness
  @parked
  @C-1549
  Scenario: While the coordinator that recorded an event is away, a handler that has to read there waits
    # Proposed.
    Given a projector "OrderSummary" of aggregate "order" fed by a broker, which has yet to handle two events of order "order-1"
    And the coordinator that holds "order" is away
    When the broker brings the second of them
    Then "OrderSummary" is handed nothing of order "order-1", an alert is raised and no dead letter is written
    And once that coordinator is back, it projects both events, in that order
