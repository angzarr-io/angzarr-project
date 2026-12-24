Feature: Readiness - what an event handler reports: its letters, what is suspended, and whether it is disconnected
  An event handler (a projector, a policy, a process manager, a reactor) that
  fails on an event leaves a letter, and is handed no later event of that
  stream until that one is handled or skipped (BUS-STUCK-001). A read model
  that lacks events must not look complete, so each handler reports how many
  of its letters are not processed, what an operator has suspended, and
  whether the connection its events come over is down. None of these makes
  its process "not ready": one handler's trouble never stops the commands of
  the others. That a handler is behind is not reported: only a comparison
  with the store finds it, so an operator asks for it (catch_up.feature). See
  docs/design/bus-interface.md §2.3 and docs/design/readiness-admin.md.

  @MANAGE-SEE-001
  Rule: An operator can see every letter, with its handler, its event or message, its target, its cause, and whether it is processed; and for each handler how many are not, what is suspended, and whether it is disconnected

    "Nothing fails silently" holds only if someone can find what failed. A
    letter is its handler's, also where the target of a message it sent is at
    fault: an aggregate reports none of it. The letters by pages, and the
    watch, are in readiness_admin.feature and dlq_admin.feature.

  @readiness
  @C-1138
  Scenario Outline: Whatever failed, the handler has one letter that says what, and why
    Given a <handler> that has handled everything else it was given
    And <failure>, for an event of order "0192a6b0-0000-7000-8000-000000000096"
    When an operator asks for the letters of that handler, and how it stands
    Then there is one letter, not processed, that names the handler, <names> and the cause <cause>
    And the handler reports 1 letter not processed, nothing suspended, and that it is connected
    And aggregate "inventory" reports no letter, and the process is still ready

    Examples: The handler's own failure
      | handler                                                       | failure                                                        | names     | cause                                  |
      | projector "OrderSummary" of aggregate "order"                 | every one of the few tries failed UNAVAILABLE                  | the event | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | projector "OrderSummary" of aggregate "order"                 | the event could not be decoded                                 | the event | ANGZARR_REASON_PAYLOAD_UNDECODABLE     |
      | policy "OrderToInventory" from "order" to "inventory"         | it answered with a message it does not declare, which is a permanent failure | the event | ANGZARR_REASON_UNDECLARED_OUTPUT       |
      | process manager "Fulfillment" following "order" and "payment" | it failed on the refusal of a command it sent directly         | the event | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

    Examples: A message it sent was not taken
      | handler                                                                      | failure                                                 | names                                        | cause                                  |
      | policy "OrderToInventory" from "order" to "inventory", sending directly      | the target of its command stayed away for the few tries | the command and its target "inventory"       | ANGZARR_REASON_HANDLER_UNAVAILABLE     |
      | policy "OrderToInventory" from "order" to "inventory", sending directly      | the target of its command failed on it for good       | the command and its target "inventory"       | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | policy "OrderToInventory" from "order" to "inventory", with a message outbox | the target of its fact stayed away for the few tries    | the fact and its target "inventory"          | ANGZARR_REASON_HANDLER_UNAVAILABLE     |
      | policy "OrderToInventory" from "order" to "inventory", with a message outbox | it failed on the refusal of its command                 | the refused command                          | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | policy "OrderToInventory" from "order" to "inventory", with a message outbox | its saved command could not be decoded                  | the saved command and its target "inventory" | ANGZARR_REASON_PAYLOAD_UNDECODABLE     |

  @readiness
  @C-1184
  Scenario: A handler suspended on one stream, with a letter on another, reports both
    Given a projector "OrderSummary" of aggregate "order"
    And "OrderSummary" has a letter for an event of order "0192a6b0-0000-7000-8000-0000000000a3"
    And an operator suspended "OrderSummary" at order "0192a6b0-0000-7000-8000-0000000000a4"
    When an operator asks how "OrderSummary" stands
    Then it reports 1 letter not processed
    And it reports that it is suspended at order "0192a6b0-0000-7000-8000-0000000000a4" and nowhere else

  @readiness
  @C-1500
  Scenario Outline: A letter counts until its event is dealt with, and cannot be deleted before
    Given a projector "OrderSummary" that reports 1 letter not processed, for an event of order "0192a6b0-0000-7000-8000-000000000096"
    When <act>
    Then "OrderSummary" reports <count> not processed
    And the letter <letter>

    Examples:
      | act                                                                 | count     | letter                                |
      | that order's next event brings the failed one back, and it succeeds | 0 letters | is still listed, flagged as processed |
      | an operator replays the letter, and the event is handled            | 0 letters | is still listed, flagged as processed |
      | an operator has "OrderSummary" skip the event                       | 0 letters | is still listed, flagged as processed |
      | an operator replays the letter, and the event fails again           | 1 letter  | is still listed, not processed        |
      | an operator asks to delete the letter                               | 1 letter  | is still listed, not processed        |

  @MANAGE-SEE-002
  Rule: Asking how the application stands changes nothing and starts nothing, however often it is done

    A monitoring tool looks every few seconds. If a look finished some work,
    nobody would know who had done it.

  @readiness
  @C-1501
  Scenario Outline: However often an operator looks, everything stays as it was
    Given a projector "OrderSummary" of aggregate "order" that has a letter for an event of one order, is suspended at a second, and is behind on a third without a letter
    When an operator asks many times <look>
    Then every answer is the same
    And "OrderSummary" is handed no event, its letter is unchanged, the suspension stands, and it is still behind on the third order

    Examples:
      | look                                      |
      | for the letters of "OrderSummary"         |
      | how "OrderSummary" stands                 |
      | on which streams "OrderSummary" is behind |

  @BUS-RUN-003
  Rule: When a handler's connection to another process fails, angzarr makes it again until it succeeds, whatever the cause

    No platform has to write the loop. A refused credential is tried again too,
    for a login service can fail and mend like anything else (proposed).

  @readiness @remote_source
  @C-1523
  Scenario Outline: A dropped connection is made again, and is reported until it is
    Given <handler>, connected
    When the connection drops, and <trouble>
    Then its runtime tries again with a growing delay, its platform doing nothing, an alert raised at every try that fails once the few quick ones are spent
    And it reports disconnected, and no letter is written
    When the cause is gone
    Then the handler is connected, reports no condition, and is handed the next event recorded for an order

    Examples:
      | handler                                                                                                        | trouble                       |
      | a projector "OrderArchive" of aggregate "order" run by another process than the coordinator that holds "order" | cannot be made for a while    |
      | a projector "OrderSummary" of aggregate "order" fed by a broker                                                | cannot be made for a while    |
      | a projector "OrderArchive" of aggregate "order" run by another process than the coordinator that holds "order" | is refused for its credential |

  @readiness
  @C-1540
  Scenario Outline: While what every event needs is away, no event has failed
    Given a projector "OrderSummary" of aggregate "order", and <away>
    When three orders each record an event
    Then "OrderSummary" is handed none of them, no letter is written, and an alert is raised at each try to connect that fails, once the few quick ones are spent
    And once it is back, "OrderSummary" projects all three, with no later event needed

    Examples:
      | away                                             |
      | its business process cannot be reached           |
      | the store that keeps what it has handled is away |

  @readiness
  @C-1544
  Scenario Outline: While the key store is away, only what needs it waits
    Given a policy "OrderToInventory" translating from "order" to "inventory", and the key store is away
    When order "order-1" records OrderPlaced, <needs>, and then OrderConfirmed, and order "order-2" records an event for which no sensitive value is needed
    Then "OrderToInventory" handles the event of order "order-2"
    And it has not handled OrderPlaced, nor is it handed OrderConfirmed, of order "order-1", an alert is raised and no letter is written
    And once the key store is back, it handles both events of order "order-1", in that order, with no later event needed

    Examples:
      | needs                                                                           |
      | which holds a sensitive value                                                   |
      | which holds none, but which it answers with a command holding a sensitive value |

  @readiness
  @C-1549
  Scenario: While the coordinator that recorded an event is away, a handler that has to read there waits
    # Proposed.
    Given a projector "OrderSummary" of aggregate "order" fed by a broker, which has yet to handle two events of order "order-1"
    And the coordinator that holds "order" is away
    When the broker brings the second of them
    Then "OrderSummary" is handed nothing of order "order-1", an alert is raised and no letter is written
    And once that coordinator is back, it projects both events, in that order
