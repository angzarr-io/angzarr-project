Feature: What a handler sends, and what angzarr adds to it
  A policy and a reactor answer an event with messages:
  commands, which their target may refuse (policy_refusal.feature), and
  facts. See docs/design/policies.md sections 2 to 5. The correlation ids
  below are UUIDs, as in every scenario.

  Background:
    Given an "order" aggregate "order-1"
    And an "inventory" aggregate "inv-7", which declares ReserveStock a command and RecordStockHoldRequest a fact

  @HANDLER-SEND-001
  Rule: A handler says what to send and to which root; angzarr does the rest of the addressing

    Business logic knows whom it means; how a message gets there must not
    differ from one handler to the next. angzarr also counts how deep a chain
    of reactions has become; how deep it may become is HANDLER-SEND-003's. When
    a message is sent again is the bus's.

  @policy_addressing
  @C-0656
  Scenario Outline: What a handler sends reaches the root it names, whichever kind of handler sends it
    Given <handler> answers the OrderPlaced event with <message> for <target>
    When order "order-1" records OrderPlaced at sequence 3 with correlation "0192a6b0-0000-7000-8000-000000000040"
    Then <target> is given that message once, and what it records for it carries that correlation
    And the message's provenance is produced, naming the OrderPlaced event at sequence 3 and the handler
    And the handler's position on order "order-1" passes the OrderPlaced event, and nothing is dead-lettered

    Examples:
      | handler                                                                        | message                                                      | target                                               |
      | the policy "OrderToInventory"                                                  | a ReserveStock command                                       | "inventory" "inv-7"                                  |
      | the policy "OrderToInventory"                                                  | a RecordStockHoldRequest fact                                | "inventory" "inv-7"                                  |
      | the policy "OrderToInventory"                                                  | a ReserveStock command whose (root) field sku holds "SKU-42" | "inventory" root compute_root("inventory", "SKU-42") |
      | the policy "OrderToOrder"                                                      | an AddItem command                                           | "order" "order-2"                                    |
      | the policy "OrderToOrder"                                                      | an AddItem command                                           | "order" "order-1"                                    |
      | the reactor "ShipmentBooker"                                                   | a ReserveStock command                                       | "inventory" "inv-7"                                  |
      | the reactor "ShipmentBooker"                                                   | a ConfirmOrder command                                       | "order" "order-1"                                    |
      | the reactor "ShipmentBooker"                                                   | a RecordBooking fact                                         | "order" "order-1"                                    |
      | the reactor "ShipmentBooker", which finds the effect already done and says so, | a RecordBooking fact                                         | "order" "order-1"                                    |

  @policy_addressing
  @C-1364
  Scenario Outline: Of an answer, only each message's root and payload are the handler's; angzarr sets the rest
    Given a policy "OrderToInventory" whose business code answers OrderPlaced with two ReserveStock commands for root "inv-7" and then a RecordStockHoldRequest fact for root "inv-8", the cover of each naming <cover>
    When order "order-1" records OrderPlaced at sequence 3 with correlation "0192a6b0-0000-7000-8000-000000000049"
    Then the commands are sent to aggregate "inventory" root "inv-7" and the fact to aggregate "inventory" root "inv-8", and nothing to any other aggregate
    And the id of each is the reaction id of the OrderPlaced event, "OrderToInventory", the stream it goes to, its type, and its rank among the messages of that type to that stream: 0 and 1 for the commands, 0 for the fact
    And each carries that correlation, and produced provenance naming order "order-1" at sequence 3 as its cause and "OrderToInventory"

    Examples:
      | cover             |
      | no aggregate      |
      | aggregate "order" |

  @policy_addressing
  @C-1453
  Scenario Outline: A message of a type its sender's process does not know goes to the aggregate its cover names, which decides it
    Given a policy "OrderToBilling" whose sends lists IssueInvoice, <knowledge>
    And its business code answers OrderPlaced with an IssueInvoice command whose cover names aggregate <aggregate>, root "bill-1"
    When order "order-1" records OrderPlaced
    Then <outcome>

    Examples:
      | knowledge                                                                            | aggregate                              | outcome                                                                                                                                                                                                     |
      | of which its process has no declaration                                              | "billing", which declares IssueInvoice | "billing" "bill-1" handles IssueInvoice                                                                                                                                                                     |
      | of which its process has no declaration                                              | "audit", which does not                | "audit"'s coordinator refuses it as a command it does not take, and "OrderToBilling"'s position does not pass the OrderPlaced event                                                                         |
      | of which its process has no declaration                                              | unset                                  | nothing is sent, and the OrderPlaced event is dead-lettered with INTERNAL ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE, naming command_type IssueInvoice, and an alert is raised                         |
      | declared a command of "billing", an aggregate no coordinator known to this one holds | "billing"                              | nothing is sent, and the OrderPlaced event is dead-lettered with INTERNAL ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE, naming aggregate "billing" and command_type IssueInvoice, and an alert is raised |

  @policy_addressing
  @C-0993
  Scenario: Each message is one step deeper than its cause
    Given a policy "OrderToOrder" whose business code answers each of the first nine ItemAdded events with an AddItem command for another order, a new one each time
    When a client's AddItem command for "order" "order-1" is handled
    Then the provenance of the first reaction names causation depth 1, and that of the ninth, sent like the first, depth 9
    And the coordinator's causation-depth measure records 9 for "order"
    And nothing is dead-lettered for the chain's depth

  @HANDLER-SEND-002
  Rule: A message, a delete included, that its handler did not declare, or that its target cannot read or does not know, is the handler's error, and leaves a dead letter at once; only a fact that any aggregate may take is passed over, with an alert, where its target does not take it

    Sending it again changes nothing. It is not a refusal, which is an
    answer to a message that was understood. The whole answer is checked
    before any of it is sent; when only the target finds the fault, what
    other targets took already stands. What follows a permanent failure is the bus's
    (BUS-STUCK-002). The one exception is an alarm whose target takes none:
    SCHED-FIRE-006.

  @policy_addressing
  @C-0992
  Scenario Outline: An answer with one message or event that is wrong is refused whole, before anything of it is sent
    Given the sends of <handler> lists the "inventory" command ReserveStock and fact RecordStockHoldRequest, and the "order" command and fact AddItem and RecordStockNote
    And its business code answers OrderPlaced with a ReserveStock command for "inventory" "inv-7", and with <fault>
    When order "order-1" records OrderPlaced
    Then nothing of the answer is sent or recorded, the ReserveStock commands included
    And a dead letter holds the OrderPlaced event, <why>, and an alert is raised
    And the handler's position on order "order-1" does not pass the OrderPlaced event

    Examples:
      | handler                                                             | fault                                                                      | why                                                                                                             |
      | the policy "OrderToInventory"                                       | a ReleaseStock command, which its sends does not list                      | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "OrderToInventory" and output_type ReleaseStock      |
      | the reactor "ShipmentBooker", which finds the effect already done,  | a RecordInvoiceIssued fact, which its sends does not list                  | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "ShipmentBooker" and output_type RecordInvoiceIssued |
      | the reactor "ShipmentBooker", which finds the effect already done,  | a delete of order "order-2", without declaring that it sends deletes       | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "ShipmentBooker"                                     |
      | the policy "OrderToInventory", which declares that it sends deletes | a delete whose request names order "order-2", addressed to order "order-3" | the dead letter naming the fault                                                                                |
      | the policy "OrderToInventory"                                       | a fact with no payload                                                     | INTERNAL ANGZARR_REASON_UNDECLARED_OUTPUT naming component "OrderToInventory" and an empty output_type          |
      | the policy "OrderToInventory"                                       | a second ReserveStock command, which names no root                         | INTERNAL ANGZARR_REASON_POLICY_COMMAND_NO_ROOT naming aggregate "inventory" and command_type ReserveStock       |
      | the policy "OrderToInventory", which declares that it sends deletes | a delete of order "order-2" that states an expected sequence               | the dead letter naming the fault                                                                                |
      | the policy "OrderToInventory", which declares that it sends deletes | a delete of order "order-2" that names "OrderSummary" to be waited for     | the dead letter naming the fault                                                                                |

  @policy_addressing @scheduler
  @C-2264
  Scenario Outline: An alarm that cannot be set is its sender's error
    Given an application that contains the scheduler, and a policy "PaymentDeadline" from "order" that answers OrderPlaced with an ArmAlarm <fault>
    When order "order-1" records OrderPlaced
    Then a dead letter holds that event for "PaymentDeadline", and an alert is raised
    And no alarm is set

    Examples:
      | fault                        |
      | that has no instant          |
      | that has no name             |
      | whose target names no stream |

  @policy_facts
  @C-1167
  Scenario Outline: A message its target rejects as the sender's own fault is not sent again
    Given a policy "OrderToInventory" whose business code answers OrderPlaced with a ReserveStock command for "inventory" "inv-8" and <message> for "inventory" "inv-7"
    And "inventory" "inv-8" takes its command, and the other message is answered <rejection>
    When order "order-1" records OrderPlaced
    Then that message is not sent again, nothing is recorded in "inventory" "inv-7", and the refusal callback of "OrderToInventory" is not called
    And one dead letter holds the OrderPlaced event with the target's reason, and an alert is raised
    And the position of "OrderToInventory" does not pass the OrderPlaced event, and what "inventory" "inv-8" recorded stands

    Examples:
      | message                                                 | rejection                                                                    |
      | a ReserveStock command                                  | INVALID_ARGUMENT, as malformed                                               |
      | a ReserveStock command                                  | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM                   |
      | a RecordStockHoldRequest fact                           | INVALID_ARGUMENT, as malformed                                               |
      | a RecordStockHoldRequest fact                           | DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE and arg kind "fact" |
      | ReserveStock, a command there, sent as a fact           | INTERNAL with reason ANGZARR_REASON_NO_FACT_HANDLER                          |
      | RecordStockHoldRequest, a fact there, sent as a command | INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE                     |

  @HANDLER-SEND-003
  Rule: A message is not sent if it would be more than 100 reactions away from the client's or outside message that began the chain, or more than the number its platform sets, nor is the rest of its answer; the event that led to it leaves a dead letter at once

    Handlers whose messages lead back to each other would otherwise go on for
    ever, and fill the store. The count is the message's causation depth, its hop
    count: a client's command and an outside fact are at 0. An alarm that goes
    off is told from outside, so one that sets itself again is never stopped. A
    delete counts as any message, and so does what a handler answers to a refusal.
    What the chain recorded before stands. What follows a permanent failure is
    the bus's (BUS-STUCK-002).

  @policy_addressing
  @C-2311
  Scenario Outline: A chain of reactions without end is stopped at the limit
    Given <handler> of aggregate "order", its platform setting <limit>, which answers every event of an order with <message> for another order, a new one each time
    When a client's AddItem command for "order" "order-1" is handled
    Then <last> messages are sent, one at each causation depth from 1 to <last>
    And a dead letter holds the event that the last of them recorded, INTERNAL ANGZARR_REASON_HOP_COUNT_EXCEEDED naming the handler, the message's type and the limit <last>, after one try, and an alert is raised
    And the handler's position on that order does not pass the event

    Examples:
      | handler                   | message                | limit               | last |
      | the policy "OrderToOrder" | an AddItem command     | no limit of its own | 100  |
      | the reactor "OrderEcho"   | a RecordStockNote fact | no limit of its own | 100  |
      | the policy "OrderToOrder" | an AddItem command     | a limit of 3        | 3    |
      | the reactor "OrderEcho"   | a RecordStockNote fact | a limit of 3        | 3    |

  @policy_addressing
  @C-2312
  Scenario Outline: A chain that ends exactly at the limit is sent whole
    Given <handler> of aggregate "order", its platform setting <limit>, which answers each of the first <last> events of the chain with <message> for another order, a new one each time
    When a client's AddItem command for "order" "order-1" is handled
    Then <last> messages are sent, one at each causation depth from 1 to <last>
    And the handler has handled the event that the last of them recorded, and nothing is dead-lettered

    Examples:
      | handler                   | message                | limit               | last |
      | the policy "OrderToOrder" | an AddItem command     | no limit of its own | 100  |
      | the reactor "OrderEcho"   | a RecordStockNote fact | a limit of 3        | 3    |

  @policy_addressing
  @C-2313
  Scenario: A chain of reactions is counted on through a delete that comes from another process
    Given the application is a delete build, and a policy "OrderClosure" follows "order"
    When a handler in another process has order "order-1" deleted, by a message at causation depth 4
    Then the delete names the event that led to it as its cause, and that handler
    And what "OrderClosure" sends because of it is at causation depth 5

  @HANDLER-DELETE-002
  Rule: A handler can have a stream deleted, also the one it answers: the delete goes last, when all else of the answer is answered

    A delete of the stream it answers would otherwise take the rest of that
    answer with it. It is sent directly, as every message is, and nothing is
    saved before. The event counts as handled once the delete is answered too:
    BUS-ORDER-003.

  @delete_meta_event
  @C-1437
  Scenario Outline: A handler's delete is sent last, whatever stream it names
    Given the application is a delete build
    And <handler>, which declares that it sends deletes, answers a customer's "ContractExpired" with a delete of <target> and <also>
    When customer "cust-1" records "ContractExpired"
    Then <outcome>

    Examples:
      | handler                      | target             | also                                 | outcome                                                                                                                                                                                  |
      | the reactor "CustomerCloser" | that same customer | a CloseAccount command for "billing" | "billing" handles CloseAccount, and then customer "cust-1" is deleted, its delete naming that "ContractExpired" as its cause, and "CustomerCloser" is handed that delete                 |
      | the policy "CustomerClosure" | that same customer | a CloseAccount command for "billing" | "billing" handles CloseAccount, and then customer "cust-1" is deleted, its delete naming that "ContractExpired" as its cause, and "CustomerClosure" is handed that delete                |
      | the policy "CustomerClosure" | order "order-1"    | a CloseAccount command for "billing" | "billing" handles CloseAccount, and then order "order-1" is deleted, and no other stream is                                                                                              |
      | the policy "CustomerClosure" | order "order-1"    | a CloseAccount command for "billing" | "billing" handles CloseAccount, and the application crashes before the delete is sent; once it is started again, order "order-1" is deleted, and "billing" has handled CloseAccount once |
      | the policy "CustomerClosure" | that same customer | a delete of order "order-1"          | order "order-1" is deleted, and then customer "cust-1" is deleted, its delete naming that "ContractExpired" as its cause, and "CustomerClosure" is handed that delete                    |

  @delete_meta_event
  @C-1724
  Scenario: A handler's delete waits until every other message of the answer is taken
    Given the application is a delete build
    And a policy "CustomerClosure", which declares that it sends deletes, answers a customer's "ContractExpired" with a delete of that same customer and a CloseAccount command for "billing", which cannot be reached
    When customer "cust-1" records "ContractExpired"
    Then customer "cust-1" keeps its events, and no dead letter is written
    And once "billing" can be reached, "billing" handles CloseAccount once, and then customer "cust-1" is deleted

  @delete_meta_event
  @C-2507
  Scenario Outline: A handler's delete goes though another message of its answer is for a stream that is over
    # Proposed.
    Given the application is a delete build
    And <handler>, which declares that it sends deletes, answers a customer's "ContractExpired" with a delete of order "order-1" and a CloseAccount command for "billing" "acc-1", which was ended
    When customer "cust-1" records "ContractExpired"
    Then order "order-1" is deleted
    And one dead letter holds the "ContractExpired" event, with reason ANGZARR_REASON_STREAM_ENDED naming "billing" "acc-1"

    Examples:
      | handler                      |
      | the policy "CustomerClosure" |
      | the reactor "CustomerCloser" |

  @delete_meta_event
  @C-2292
  Scenario: A refused command beside a delete comes back to the handler before the delete goes
    Given the application is a delete build
    And a policy "CustomerClosure", which declares that it sends deletes, answers a customer's "ContractExpired" with a delete of that same customer and a CloseAccount command for "billing", which refuses it
    And its refusal callback compensates with a RecordOpenAccount fact
    When customer "cust-1" records "ContractExpired"
    Then "CustomerClosure" is handed the refusal, customer "cust-1" records the fact, and then customer "cust-1" is deleted
    And nothing is dead-lettered

  @delete_meta_event
  @C-1713
  Scenario Outline: A handler is not told what became of the delete it sent
    Given a policy "CustomerClosure" answers a customer's "ContractExpired" with a delete of order "order-1", and <state>
    When customer "cust-1" records "ContractExpired"
    Then <outcome>
    And the business code of "CustomerClosure" is not called about the delete

    Examples:
      | state                                          | outcome                                                                                               |
      | there is no such order                         | the event counts as handled, and nothing is dead-lettered                                             |
      | the order was deleted before                   | the event counts as handled, and nothing is dead-lettered                                             |
      | the order was ended                            | the order is deleted, the event counts as handled, and nothing is dead-lettered                       |
      | the process that holds the order cannot delete | one dead letter holds the "ContractExpired" event, an alert is raised, and the order keeps its events |

  @HANDLER-DELETE-003
  Rule: A program whose handler declares deletes does not start in a build that cannot delete

    Found at the start, before any event: left until the handler answers with a
    delete, the event would count as handled and the stream would stay. What such a
    program could do beside that is given up. A target in another process that
    cannot delete is found when the delete arrives: C-1713.

  @delete_meta_event
  @C-1349
  Scenario Outline: A handler that declares deletes keeps its program from starting in a build that cannot delete
    Given the application is not a delete build
    And <handler>, which declares that it sends deletes
    When its platform starts it
    Then the start fails, and the platform is told ANGZARR_REASON_HANDLER_DELETES_NOT_ENABLED, naming <named>
    And no event is handed to a handler, and nothing is written to a store

    Examples:
      | handler                                                              | named             |
      | a policy "CustomerClosure"                                           | "CustomerClosure" |
      | a reactor "CustomerCloser"                                           | "CustomerCloser"  |
      | a policy "CustomerClosure", which is suspended for every stream      | "CustomerClosure" |
      | a policy "CustomerClosure" in another process, which its host starts | "CustomerClosure" |
