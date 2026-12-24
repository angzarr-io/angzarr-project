Feature: What a handler sends, and what angzarr adds to it
  A policy, a reactor and a process manager answer an event with messages:
  commands, which their target may refuse (policy_refusal.feature), and
  facts. See docs/design/policies.md sections 2 to 5. The correlation ids
  below are UUIDs, as in every scenario.

  Background:
    Given an "order" aggregate "order-1" on the main timeline
    And an "inventory" aggregate "inv-7" on the main timeline, which declares ReserveStock a command and RecordStockHoldRequest a fact

  @HANDLER-SEND-001
  Rule: A handler says what to send and to which root; angzarr does the rest of the addressing

    Business logic knows whom it means; how a message gets there must not
    differ from one handler to the next. angzarr also measures how deep a
    chain of reactions has become, and stops none. When a message is sent
    again, and in what order, is the bus's.

  @policy_addressing
  @C-0656
  Scenario Outline: What a handler sends reaches the root it names, whichever kind of handler sends it
    Given <handler> answers the OrderPlaced event with <message> for <target>
    When order "order-1" records OrderPlaced at sequence 3 with correlation "0192a6b0-0000-7000-8000-000000000040"
    Then <target> is given that message once, and what it records for it carries that correlation
    And the message's provenance is produced, naming the OrderPlaced event at sequence 3 and the handler
    And the handler's position on order "order-1" passes the OrderPlaced event, and nothing is dead-lettered

    Examples:
      | handler                                                                        | message                                                        | target                                               |
      | the policy "OrderToInventory"                                                  | a ReserveStock command                                         | "inventory" "inv-7"                                  |
      | the policy "OrderToInventory"                                                  | a RecordStockHoldRequest fact                                  | "inventory" "inv-7"                                  |
      | the policy "OrderToInventory"                                                  | a ReserveStock command whose (root) field sku holds "SKU-42"   | "inventory" root compute_root("inventory", "SKU-42") |
      | the policy "OrderToOrder"                                                      | an AddItem command                                             | "order" "order-2"                                    |
      | the process manager "Fulfillment"                                              | a ReserveStock command                                         | "inventory" "inv-7"                                  |
      | the process manager "Fulfillment"                                              | a RecordFulfillment fact                                       | "order" "order-1"                                    |
      | the reactor "ShipmentBooker"                                                   | a ReserveStock command                                         | "inventory" "inv-7"                                  |
      | the reactor "ShipmentBooker"                                                   | a ConfirmOrder command                                         | "order" "order-1"                                    |
      | the reactor "ShipmentBooker"                                                   | a RecordBooking fact                                           | "order" "order-1"                                    |
      | the reactor "ShipmentBooker", which finds the effect already done and says so, | a RecordBooking fact                                           | "order" "order-1"                                    |

  @policy_addressing
  @C-1364
  Scenario Outline: Of an answer, only each message's root and payload are the handler's; angzarr sets the rest
    Given a policy "OrderToInventory" whose business code answers OrderPlaced with a ReserveStock command for root "inv-7" and then a RecordStockHoldRequest fact for root "inv-8", the cover of each naming <cover>
    When order "order-1" records OrderPlaced on the main timeline at sequence 3 with correlation "0192a6b0-0000-7000-8000-000000000049"
    Then the command is sent to aggregate "inventory" root "inv-7" and the fact to aggregate "inventory" root "inv-8", both on the main timeline, and nothing to any other aggregate or edition
    And the command's command_id is the reaction id of (the OrderPlaced event, "OrderToInventory", 0), and the fact's fact_id that of index 1
    And each carries that correlation, and produced provenance naming order "order-1" at sequence 3 as its cause and "OrderToInventory"
    And the command carries no expected sequence, "OrderToInventory" having stated none

    Examples:
      | cover                                     |
      | neither an aggregate nor an edition       |
      | aggregate "order" and no edition          |
      | aggregate "inventory" and edition "trial" |

  @policy_addressing
  @C-1453
  Scenario Outline: A message of a type its sender's process does not know goes to the aggregate its cover names, which decides it
    Given a policy "OrderToBilling" whose sends lists IssueInvoice, <knowledge>
    And its business code answers OrderPlaced with an IssueInvoice command whose cover names aggregate <aggregate>, root "bill-1"
    When order "order-1" records OrderPlaced
    Then <outcome>

    Examples:
      | knowledge                                                                            | aggregate                              | outcome                                                                                                                                                                                                      |
      | of which its process has no declaration                                              | "billing", which declares IssueInvoice | "billing" "bill-1" handles IssueInvoice                                                                                                                                                                      |
      | of which its process has no declaration                                              | "audit", which does not                | "audit"'s coordinator refuses it as a command it does not take, and "OrderToBilling"'s position does not pass the OrderPlaced event                                                                          |
      | of which its process has no declaration                                              | unset                                  | nothing is sent, and the OrderPlaced event is dead-lettered as rejected_events with INTERNAL ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE, naming command_type IssueInvoice, its retry_count 0, and an alert is raised       |
      | declared a command of "billing", an aggregate no coordinator known to this one holds | "billing"                              | nothing is sent, and the OrderPlaced event is dead-lettered as rejected_events with INTERNAL ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE, naming aggregate "billing" and command_type IssueInvoice, its retry_count 0, and an alert is raised |

  @policy_addressing
  @C-0993
  Scenario: Each message is one step deeper than its cause, and no chain is stopped by its depth
    Given a policy "OrderToOrder" whose business code answers each of the first nine ItemAdded events with an AddItem command for another order, a new one each time
    When a client's AddItem command for "order" "order-1" is handled
    Then the provenance of the first reaction names causation depth 1, and that of the ninth, sent like the first, depth 9
    And the coordinator's causation-depth measure records 9 for "order"
    And nothing is dead-lettered for the chain's depth

  @upcasting @upcast_split
  @C-1005
  Scenario Outline: The parts of a split event come in one call, and each message answered to them is its own
    # A position counts whole events, so part of one can be neither
    # handled nor waited for.
    Given order "order-1" holds an OrderPlacedV1 at sequence 0, which the "order" upcaster sidecar splits into OrderPlaced and PaymentRequested
    And a policy "OrderToBilling" that answers each of the two with a RequestInvoice command for "billing" "bill-1"
    And <circumstance>
    When the event at sequence 0 of order "order-1" arrives for "OrderToBilling"
    Then <outcome>

    Examples:
      | circumstance                                                                          | outcome                                                                                                                                                                                                                                                                                   |
      | both parts are in the book                                                            | "OrderToBilling" is handed OrderPlaced and then PaymentRequested in one call, "billing" "bill-1" handles two RequestInvoice commands with different command ids, each naming sequence 0 of order "order-1", and no part of it, as its cause, and the position of "OrderToBilling" passes both |
      | its business code fails on PaymentRequested the first time, with a failure that can pass | nothing is sent for that call and the position does not move, and "OrderToBilling" is then handed both parts again in one call                                                                                                                                                              |
      | the book holds part 0 alone, which carries a part count of 2                          | the book is refused INVALID_ARGUMENT with reason ANGZARR_REASON_SPLIT_INCOMPLETE, naming the stream, sequence 0 and the part count 2, and "OrderToBilling" is not called                                                                                                                      |

  @HANDLER-SEND-002
  Rule: A message, a wipe included, that its handler did not declare, or that its target cannot read or does not know, is the handler's bug: it is not sent again, and waits for a person

    Sending it again changes nothing. It is not a refusal, which is an
    answer to a message that was understood. The whole answer is checked
    before any of it is sent; when only the target finds the fault, what
    other targets took already stands. What follows a bug is the bus's
    (BUS-STUCK-002).

  @policy_addressing
  @C-0992
  Scenario Outline: An answer with one message or event that is wrong is refused whole, before anything of it is sent
    Given the sends of <handler> lists the "inventory" command ReserveStock and fact RecordStockHoldRequest, and the "order" command and fact AddItem and RecordStockNote
    And its business code answers OrderPlaced with a ReserveStock command for "inventory" "inv-7", and with <fault>
    When order "order-1", and its fork in edition "what-if", each record OrderPlaced
    Then nothing of either answer is sent or recorded, the ReserveStock commands included
    And a dead letter for each stream holds its OrderPlaced event as rejected_events, <why>, its retry_count 0, and an alert is raised
    And the handler's position on neither stream passes its OrderPlaced event

    Examples:
      | handler                                                             | fault                                                                      | why                                                                                                            |
      | a policy "OrderToInventory"                                         | a ReleaseStock command, which its sends does not list                      | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "OrderToInventory" and output_type ReleaseStock     |
      | a process manager "Fulfillment"                                     | a CreateShipment command, which its sends does not list                    | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "Fulfillment" and output_type CreateShipment        |
      | a reactor "ShipmentBooker", which finds the effect already done,    | an InvoiceIssued fact, which its sends does not list                       | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "ShipmentBooker" and output_type InvoiceIssued      |
      | a policy "OrderToInventory"                                         | a fact with no payload                                                     | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "OrderToInventory" and an empty output_type         |
      | a policy "OrderToInventory"                                         | a second ReserveStock command, which names no root                         | INTERNAL ANGZARR_REASON_POLICY_COMMAND_NO_ROOT naming aggregate "inventory" and command_type ReserveStock      |
      | a policy "OrderToInventory"                                         | a RecordStockHoldRequest fact that states an expected sequence             | the letter naming the fault                                                                                    |
      | a process manager "Fulfillment"                                     | a ShipmentBooked event of its own, which it does not declare               | INTERNAL ANGZARR_REASON_UNDECLARED_EVENT naming component "Fulfillment" and event_type ShipmentBooked          |
      | a process manager "Fulfillment", registered with rules version "2.0.1", | rules version "2.0.2"                                                  | INTERNAL ANGZARR_REASON_RULES_VERSION_MISMATCH                                                                 |
      | a policy "OrderToInventory"                                         | an AddItem command for order "order-1", the stream it answers              | INTERNAL ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER naming the trigger's stream and command_type AddItem        |
      | a policy "OrderToInventory"                                         | a RecordStockNote fact for order "order-1", the stream it answers          | INTERNAL ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER naming the trigger's stream and command_type RecordStockNote |

  @policy_facts
  @C-1167
  Scenario Outline: A message its target rejects as the sender's own fault is not sent again
    Given a policy "OrderToInventory", its outputs sent directly, whose business code answers OrderPlaced with a ReserveStock command for "inventory" "inv-8" and then <message> for "inventory" "inv-7"
    And "inventory" "inv-8" takes its command, and the other message is answered <rejection>
    When order "order-1" records OrderPlaced
    Then that message is not sent again, nothing is recorded in "inventory" "inv-7", and the refusal callback of "OrderToInventory" is not called
    And one dead letter holds the OrderPlaced event as rejected_events with the target's reason, none holds the message, and an alert is raised
    And the position of "OrderToInventory" does not pass the OrderPlaced event, and what "inventory" "inv-8" recorded stands

    Examples:
      | message                                       | rejection                                                                      |
      | a ReserveStock command                        | INVALID_ARGUMENT, as malformed                                                 |
      | a ReserveStock command                        | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM                     |
      | a RecordStockHoldRequest fact                 | INVALID_ARGUMENT, as malformed                                                 |
      | a RecordStockHoldRequest fact                 | DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE and arg kind "fact"   |
      | ReserveStock, a command there, sent as a fact | INTERNAL with reason ANGZARR_REASON_NO_FACT_HANDLER                            |
      | RecordStockHoldRequest, a fact there, sent as a command | INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE             |

  @purge_meta_event
  @C-1437
  Scenario Outline: A wipe is sent only by a handler that declares it, and never by a policy to the stream it answers
    Given the application is built with purge
    And <handler> answers a customer's "ErasureRequested" by sending the purge meta-event to <target>
    When customer "cust-1" records "ErasureRequested"
    Then <outcome>

    Examples:
      | handler                                                             | target             | outcome                                                                                                                                                                  |
      | a reactor "CustomerEraser", which declares that it sends wipes,     | that same customer | customer "cust-1" is purged, its purge event naming its "ErasureRequested" as its cause, and "CustomerEraser" is handed that purge event                                 |
      | a process manager "Erasure", which declares that it sends wipes,    | that same customer | customer "cust-1" is purged, its purge event naming its "ErasureRequested" as its cause, and nothing is dead-lettered                                                    |
      | a process manager "Erasure", which declares that it sends wipes,    | order "order-1"    | order "order-1" is purged, its purge event naming that "ErasureRequested" as its cause, and no other stream is                                                           |
      | a policy "CustomerErasure", which declares that it sends wipes,     | order "order-1"    | order "order-1" is purged, its purge event naming that "ErasureRequested" as its cause, and no other stream is                                                           |
      | a reactor "CustomerEraser", which does not declare it,              | order "order-1"    | no stream is purged, and the "ErasureRequested" event is dead-lettered with INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT, and an alert is raised                            |
      | a policy "CustomerErasure", which declares that it sends wipes,     | that same customer | no stream is purged, and the "ErasureRequested" event is dead-lettered with INTERNAL ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER, and an alert is raised                   |
