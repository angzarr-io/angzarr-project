Feature: Policy facts - a policy emits what its destination declares
  A policy translates its source's events into what its destination takes
  (decision 14.69): a command for a type the destination declares a
  command, which it may refuse (policy_refusal.feature), and a fact for a
  type it declares a fact (its own option, (io.angzarr.v1.fact);
  decision 14.91), which it records and never refuses. One reaction may
  hold both arms (Output's oneof body: command or fact), in the order
  business code returned them; which arm a type takes is the destination's
  declaration, read by generated code, never business code's choice.

  The policy's coordinator checks a fact as it checks a command
  (policy_addressing.feature) and stamps it the same identity, in a
  reference book through Record (decisions 14.119 and 14.121): its fact_id
  is the reaction id of its trigger, the policy's name and its index in the
  reaction's output, commands and facts counted in one index space; its
  provenance is produced (the trigger, the policy, the causation depth) and
  its correlation the trigger's. A fact cannot be refused. One that cannot
  be recorded is answered a status, and is sent again, with growing delays,
  until it is recorded, whatever the cause (decision 14.195): the
  destination's own bug, an unreachable destination, a lost race, a stream
  not forked in the edition. One alert says that it waits, and the policy is
  degraded meanwhile. Only a time limit the policy's host sets, in seconds,
  gives it up: it is then dead-lettered as rejected_fact and alerted, and
  the policy goes on; redriven, it is recorded. A fact answered
  ANGZARR_REASON_EDITION_ENDED is logged and skipped (the owner's ruling
  Q4, 2026-12-09; edition_forks.feature).
  A fact Record rejects as malformed is not a failure to retry but the
  policy's bad output: its trigger follows the policy's failure setting,
  as any output its destination refuses as the policy's (C-0978), and the
  fact itself is never dead-lettered. A fact its destination cannot
  decode is the policy's bad output too. A policy may address its own aggregate, at
  another root, never its trigger's own stream (decision 14.71).
  The correlation ids below are UUIDs, as in every scenario (decision
  14.18).

  Background:
    Given an "order" aggregate "order-1" on the main timeline
    And an "inventory" aggregate "inv-7" on the main timeline
    And the inventory aggregate declares RecordStockHoldRequest a fact, with the (fact) option

  @policy_facts
  @C-0775
  Scenario: A policy's fact for a type its destination declares is recorded with its reaction's identity
    Given a policy "OrderToInventory" translating from "order" to "inventory" that sends the fact RecordStockHoldRequest to "inventory" "inv-7" on OrderPlaced
    When an OrderPlaced event with correlation "0192a6b0-0000-7000-8000-000000000060" is recorded for order "order-1"
    Then "inventory" "inv-7" records the RecordStockHoldRequest fact
    And the fact's fact_id is the reaction id of that OrderPlaced event, the policy "OrderToInventory" and index 0
    And the events it records carry the fact cause with that fact_id and the produced provenance naming that OrderPlaced event and "OrderToInventory"
    And the events it records carry correlation_id "0192a6b0-0000-7000-8000-000000000060"
    And nothing is dead-lettered and no alert is raised

  @policy_facts
  @C-0776
  Scenario: A reaction's commands and facts share one index space
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a ReserveStock command and then a RecordStockHoldRequest fact for "inventory" "inv-7"
    When an OrderPlaced event is recorded for order "order-1"
    Then "inventory" "inv-7" handles ReserveStock
    And "inventory" "inv-7" records the RecordStockHoldRequest fact
    And the ReserveStock command's command_id is the reaction id of that OrderPlaced event, the policy "OrderToInventory" and index 0
    And the fact's fact_id is the reaction id of that OrderPlaced event, the policy "OrderToInventory" and index 1

  @policy_facts
  @C-0977
  Scenario: A policy's fact its destination cannot be reached for is sent again with backoff, holding the policy's source stream
    # Sent directly, the position waits on the fact, so what the policy
    # sends for later events of the stream arrives after it (decisions
    # 14.194 and 14.195).
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a RecordStockHoldRequest fact for "inventory" "inv-7", its outputs sent directly
    And "inventory"'s business process answers the RecordStockHoldRequest fact UNAVAILABLE
    When an OrderPlaced event is recorded for order "order-1"
    Then the policy sends the RecordStockHoldRequest fact again, with growing delays, and one alert says that it waits
    And no dead letter is written for it
    And the policy "OrderToInventory"'s position on order "order-1" does not pass the OrderPlaced event meanwhile, and other orders' events are handed to it

  @policy_facts @fact_stall
  @C-1095
  Scenario: A fact given up at its host's time limit is dead-lettered on the destination's side when the bug is the destination's
    # Decision 14.195: with a time limit set, the fact is kept where the
    # bug is, for that aggregate's operators.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a RecordStockHoldRequest fact for "inventory" "inv-7", its host having set a time limit
    And "inventory"'s business process answers every RecordStockHoldRequest fact with an event its emits does not list
    When an OrderPlaced event is recorded for order "order-1"
    Then Record answers the RecordStockHoldRequest fact INTERNAL with reason ANGZARR_REASON_UNDECLARED_EVENT
    And the policy sends the fact again until the time limit
    And at the limit a dead letter is published to "angzarr.dlq.inventory", holding the RecordStockHoldRequest fact as rejected_fact with its fact_id and provenance as sent
    And its reason is ANGZARR_REASON_UNDECLARED_EVENT as last answered, its retry_count the retries made, and its source_component "inventory", an aggregate
    And an alert is raised
    And nothing is appended to stream "inventory" root "inv-7"

  @policy_facts @fact_stall
  @C-1096
  Scenario: Once a fact is given up at the time limit, the sending policy goes on
    # The sender did nothing wrong: its trigger is not dead-lettered and
    # its failure setting does not apply.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a RecordStockHoldRequest fact for "inventory" "inv-7", its host having set a time limit
    And "inventory"'s business process answers every RecordStockHoldRequest fact with an event its emits does not list
    And order "order-1" records OrderPlaced and then OrderConfirmed
    When the RecordStockHoldRequest fact is dead-lettered at the limit
    Then the policy "OrderToInventory"'s position on order "order-1" passes the OrderPlaced event
    And the policy is handed the OrderConfirmed event
    And the OrderPlaced event is not dead-lettered

  @policy_facts @fact_stall
  @C-1097
  Scenario: A dead-lettered fact redriven after the fix is recorded, with its own identity
    # A fact is always accepted: parked is not lost. A redrive is the same
    # message with the same ids, so it is recorded once however often it
    # is redriven.
    Given the RecordStockHoldRequest fact "OrderToInventory" sent to "inventory" "inv-7" is dead-lettered as rejected_fact
    And "inventory"'s business process records RecordStockHoldRequest facts as its emits declares
    When the dead letter is replayed
    Then "inventory" "inv-7" records the RecordStockHoldRequest fact, delivery APPLIED
    And the events it records carry the fact cause with the fact_id and the produced provenance the fact was sent with
    And replaying the dead letter again is answered DUPLICATE, and nothing more is recorded

  @policy_facts @fact_stall
  @C-1098
  Scenario Outline: A fact that keeps failing for a cause that may pass is given up only at a time limit its host set
    # Decision 14.195: by default nothing is given up. A host that sets a
    # limit accepts that the fact may yet arrive after later ones.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a RecordStockHoldRequest fact for "inventory" "inv-7", its host having set a time limit
    And <cause> for as long as the policy sends it
    And order "order-1" records OrderPlaced and then OrderConfirmed
    When the time limit is reached
    Then a dead letter is published to "angzarr.dlq.inventory", holding the RecordStockHoldRequest fact as rejected_fact with its fact_id and provenance as sent
    And its reason is <reason> as last answered, and its retry_count the retries made
    And an alert is raised
    And the policy "OrderToInventory"'s position on order "order-1" passes the OrderPlaced event, which is not dead-lettered
    And the policy is handed the OrderConfirmed event

    Examples:
      | cause                                                                            | reason                             |
      | "inventory"'s business process cannot be reached                                 | the retryable key it was answered  |
      | every write of the RecordStockHoldRequest fact loses its race until the race cap | ANGZARR_REASON_RETRY_CAP_EXHAUSTED |
      | "inventory" "inv-7" is not forked in the trigger's edition                       | ANGZARR_REASON_EDITION_NOT_FORKED  |

  @policy_facts @fact_stall
  @C-1099
  Scenario: An outage heals by itself, with no dead letter
    # Decision 14.195: however long it lasts, nothing is lost and nobody
    # has to send anything again.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a RecordStockHoldRequest fact for "inventory" "inv-7", with no time limit set
    And "inventory"'s business process cannot be reached for two days
    When an OrderPlaced event is recorded for order "order-1"
    Then "inventory" "inv-7" records the RecordStockHoldRequest fact once, after the outage
    And no dead letter is written for it, and one alert was raised
    And the policy "OrderToInventory"'s position on order "order-1" passes the OrderPlaced event once the fact is recorded

  @policy_facts
  @C-1068
  Scenario: A policy's fact that Record rejects as malformed is the policy's bug, handled by its failure setting
    # The owner's ruling Q9, reframed: the policy produced bad output, so
    # its trigger follows its failure setting as C-0978's does; the fact is
    # never dead-lettered.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a RecordStockHoldRequest fact for "inventory" "inv-7"
    And "inventory"'s coordinator rejects the RecordStockHoldRequest fact INVALID_ARGUMENT as malformed
    When an OrderPlaced event is recorded for order "order-1"
    Then the policy's step fails as a bug in the policy, and the fact is not sent again
    And the OrderPlaced trigger is dead-lettered as rejected_events with the destination's reason, and an alert is raised
    And no dead letter holds the RecordStockHoldRequest fact
    And the policy "OrderToInventory"'s position on order "order-1" follows its failure setting

  @policy_facts
  @C-1145
  Scenario Outline: A policy's fact its destination cannot decode is the policy's bug, never sent again, its trigger held by its failure setting
    # Decision 14.160: the same bytes would fail again. A fact that does not
    # decode is the fact's own badness, as a malformed one is (C-1068): the
    # policy produced bad output, the fact is never dead-lettered, and the
    # trigger waits as for any failure (decision 14.197).
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose failure setting is <setting>, whose business code answers an OrderPlaced event with a RecordStockHoldRequest fact for "inventory" "inv-7"
    And "inventory"'s router cannot decode the RecordStockHoldRequest fact's payload
    When an OrderPlaced event is recorded for order "order-1"
    Then "inventory"'s coordinator answers the fact DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE and arg kind "fact", once
    And the policy's step fails as a bug in the policy, and the fact is not sent again
    And the OrderPlaced trigger is dead-lettered as rejected_events with that reason, and an alert is raised
    And no dead letter holds the RecordStockHoldRequest fact
    And <what follows>

    Examples:
      | setting | what follows                                     |
      | PARK    | order "order-1" is parked for "OrderToInventory" |
      | HALT    | "OrderToInventory" is halted                     |

  @policy_facts
  @C-0978
  Scenario Outline: An output whose kind its destination does not take is refused there as a bug
    # Commands travel through Handle and facts through Record (decision
    # 14.121); the destination's router refuses a type its handlers do not
    # take in that verb.
    Given a policy "OrderToInventory" translating from "order" to "inventory" that sends <type> as a <arm> to "inventory" "inv-7" on OrderPlaced
    When an OrderPlaced event is recorded for order "order-1"
    Then "inventory"'s router answers the <type> <arm> INTERNAL with reason <reason>
    And nothing is appended to stream "inventory" root "inv-7"

    Examples:
      | type                   | arm     | reason                              |
      | ReserveStock           | fact    | ANGZARR_REASON_NO_FACT_HANDLER      |
      | RecordStockHoldRequest | command | ANGZARR_REASON_UNKNOWN_COMMAND_TYPE |

  @policy_facts
  @C-1080
  Scenario Outline: A policy's output whose cause is not a page of its book is the policy's bug
    # An Output names the handed event that caused it (decision 14.141).
    # A cause that is missing, or names a page the handed book does not
    # hold, is malformed output: the policy's bug, and the trigger follows
    # its failure setting as C-0978's does.
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with a ReserveStock command for "inventory" "inv-7" whose cause is <cause>
    When an OrderPlaced event is recorded for order "order-1" at sequence 2
    Then the policy's answer is refused INTERNAL with reason ANGZARR_REASON_CAUSE_NOT_IN_BOOK, naming component "OrderToInventory", stream order "order-1" and sequence "<sequence>"
    And nothing is sent to "inventory" "inv-7"
    And the OrderPlaced trigger is dead-lettered as rejected_events with that reason, and an alert is raised
    And the policy "OrderToInventory"'s position on order "order-1" follows its failure setting

    Examples:
      | cause      | sequence |
      | unset      |          |
      | sequence 5 | 5        |

  @policy_facts
  @C-0780
  Scenario: A policy may address its own aggregate, at another root
    # Owner's ruling (decision 14.69): a same-aggregate policy is allowed.
    Given a policy "OrderToOrder" translating from "order" to "order" that sends AddItem to "order" "order-2" on OrderPlaced
    When an OrderPlaced event is recorded for order "order-1"
    Then "order" "order-2" handles AddItem
    And nothing is dead-lettered and no alert is raised

  @policy_facts
  @C-0784
  Scenario Outline: A policy's output addressed to its trigger's own stream is a policy bug
    # Owner's ruling (decision 14.71): a same-aggregate policy is allowed, as
    # long as it never addresses its trigger's exact stream (its aggregate,
    # its root, and its edition, which every output is stamped with). Its
    # own aggregate at another root stays allowed (C-0780).
    Given "order" "order-1" is forked into edition "what-if"
    And a policy "OrderToOrder" translating from "order" to "order" that sends AddItem as a <arm> to "order" "order-1" on OrderPlaced
    When an OrderPlaced event is recorded for order "order-1" <timeline>
    Then the policy's answer is refused INTERNAL with reason ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER, naming the trigger's stream and command_type AddItem
    And nothing is delivered and nothing is appended to stream "order" root "order-1"
    And the OrderPlaced trigger is dead-lettered with reason ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER as rejected_events, retry_count 0, and an alert is raised

    Examples:
      | arm     | timeline             |
      | command | on the main timeline |
      | fact    | on the main timeline |
      | command | in edition "what-if" |

  @BUS-ORDER-003
  Rule: An event counts as handled only when each message the handler sent for it has been accepted or refused by its target, or saved for delivery

    Otherwise a later event's message could arrive before an earlier one's. A
    purged stream or an ended edition can never accept, so its answer is final.
    "Saved" means in an outbox.

  @policy_facts @order
  @C-1494
  Scenario Outline: One handler's messages reach a destination in the order of the events that caused them
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers each event with a fact for "inventory" "inv-7", its outputs <composition>
    And "inventory" "inv-7" cannot be reached when order "order-1" records OrderPlaced and then OrderConfirmed
    When "inventory" "inv-7" can be reached again
    Then "inventory" "inv-7" records the fact OrderPlaced caused, and then the fact OrderConfirmed caused, once each

    Examples:
      | composition                   |
      | sent directly                 |
      | sent through a message outbox |

  @handler_failure
  @C-1487
  Scenario Outline: A message to a stream that is over holds nothing up
    Given a policy "OrderToInventory" translating from "order" to "inventory"
    And the "inventory" stream "inv-7" is over in <edition>: it was <ended>
    And order "order-1" records, in <edition>, OrderPlaced and then OrderConfirmed, and "OrderToInventory" answers OrderPlaced with a <message> for "inv-7"
    When "OrderToInventory" is handed the events of order "order-1"
    Then <outcome>
    And "OrderToInventory" is handed the OrderConfirmed event

    Examples:
      | edition         | ended  | message              | outcome                                                                                       |
      | main            | purged | ReserveStock command | the command is dead-lettered with reason ANGZARR_REASON_STREAM_PURGED, and an alert is raised |
      | main            | purged | OrderShipped fact    | the fact is logged and skipped, and nothing is dead-lettered                                  |
      | edition "trial" | ended  | ReserveStock command | the command is dead-lettered with reason ANGZARR_REASON_EDITION_ENDED, and an alert is raised |
      | edition "trial" | ended  | OrderShipped fact    | the fact is logged and skipped, and nothing is dead-lettered                                  |

  @policy_refusal
  @C-1488
  Scenario: Sent directly, a refusal is answered before the event that caused the command counts as handled
    Given a policy "OrderToInventory" translating from "order" to "inventory", its outputs sent directly, that answers OrderPlaced with a ReserveStock command and the refusal of it with a RecordStockDecline fact for the order
    And "inventory" "inv-7" refuses ReserveStock, and "order" "order-1" cannot be reached for the fact
    When order "order-1" records OrderPlaced
    Then "OrderToInventory"'s position does not pass the OrderPlaced event
    And once "order" "order-1" can be reached, it records the RecordStockDecline fact once, and the position passes the OrderPlaced event

  @policy_facts @taken
  @C-1495
  Scenario: A crash between sending and recording sends nothing twice
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with two RecordStockHoldRequest facts, for "inventory" "inv-7" and "inv-8", its outputs sent directly
    And "inventory" "inv-7" recorded the first, and the policy's coordinator crashed before sending the second
    When the policy is handed the OrderPlaced event again
    Then "inventory" "inv-7" answers the first fact DUPLICATE and records nothing more
    And "inventory" "inv-8" records the second
    And the policy's position passes the OrderPlaced event

  @policy_facts @taken
  @C-1496
  Scenario Outline: Through a message outbox, what was saved before a crash is sent once after it, and the handler is not asked again
    Given <handler>, its outputs sent through a message outbox
    And its coordinator crashed <when>
    When the coordinator restarts
    Then <sent>, and <not asked again>

    Examples:
      | handler                                                                                              | when                                                                            | sent                                                             | not asked again                                            |
      | a policy "OrderToInventory" that answers OrderPlaced with a fact for "inventory" "inv-7"             | after saving that answer and before sending it                                  | "inventory" "inv-7" records the fact once                        | "OrderToInventory" is not handed OrderPlaced again         |
      | a process manager "Fulfillment" that answers OrderPlaced with its own event and a ReserveStock command | after saving the event and the command in one write and before sending the command | the ReserveStock command is sent once                            | "Fulfillment" is not handed OrderPlaced again, its own event recorded once |
      | a policy "OrderToInventory" whose ReserveStock was refused and answered with a RecordStockDecline fact | before saving that answer                                                       | ReserveStock is refused again, and RecordStockDecline is recorded once | "OrderToInventory" is not handed OrderPlaced again         |
