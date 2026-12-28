Feature: Commands and facts - what is recorded, and what the sender is told
  A client sends a command to be decided, and a fact to be recorded. A fact
  travels in a ReferenceBook, through Record or RecordSync, and names where it
  came from (docs/design/identity-and-streams.md).

  Background:
    Given an "order" aggregate that takes the commands AddItem and CapturePayment, and the facts RecordShipmentDispatch and RecordPaymentCapture
    And a projector "OrderSummary" following "order", and a projector "StockLevels" and a policy "StockToSupplier" following "inventory" only
    And an "inventory" aggregate whose command ReserveStock names its stream by its string field "sku", and whose fact RecordStockCount names it by its io.angzarr.v1.UUID field "bin"

  @AGG-DECIDE-002
  Rule: A fact has already happened, so the business logic may not refuse it, even where it would refuse a command asking for the same

    Refusing what has happened would make the record wrong; doing so is an error
    (AGG-DECIDE-003). The aggregate may record that it did not expect the
    fact. The errors of AGG-FAIL-001, AGG-STATE-001 and AGG-OVER-001 meet a
    fact too.

  @C-0186
  Scenario Outline: A fact is recorded even when a command asking for the same would be refused
    Given order "order-2" was cancelled, its OrderCancelled event at sequence 3 its last
    And a CapturePayment command for order "order-2" is refused
    When a RecordPaymentCapture fact is recorded on order "order-2", and its business logic answers <events>
    Then the answer is accepted, with delivery APPLIED, holding <events>
    And order "order-2" holds <events> from sequence 4 on, and nothing after

    Examples:
      | events                                                                        |
      | a PaymentCaptured event                                                       |
      | a PaymentCaptured event and then a PaymentUnexpected event, which flags the fact |

  @AGG-FAIL-001
  Rule: When a client's command or fact is malformed or meets a failure, nothing is recorded; the client is told, and told whether sending it again may help; a permanent failure or a crash of the aggregate also raises an alert

    A broker that is away is no failure of the message, which is recorded:
    BUS-DONE-002. The client still holds its message, so no dead letter is kept. Logic that
    crashes or hangs has met a failure that may pass, not a permanent one. A
    permanent failure or a crash is likely to meet every client, and a person
    must hear of it even if none of them says so. A write that broke off may have been recorded all the same: only the
    same id makes it safe to send again (C-1125). Every failure is logged
    (AGG-RECORD-002). Damage to the store is alerted whoever finds it (C-1192). A handler's message:
    BUS-STUCK-002.

  @C-1069
  Scenario Outline: A malformed message is answered as its sender's mistake
    When a client sends <message>
    Then the call fails <error>, which tells it not to send the same again
    And business logic is not asked, and nothing is recorded on any stream
    And no alert is raised, and no dead letter is kept

    Examples:
      | message                                                                                         | error                                                                                                                  |
      | an AddItem command that does not say who sent it, through Handle                                | INVALID_ARGUMENT, naming the provenance field                                                                          |
      | a RecordShipmentDispatch fact that does not say where it came from, through Record              | INVALID_ARGUMENT, naming the provenance field                                                                          |
      | a command with no content                                                                       | INVALID_ARGUMENT, naming the payload field                                                                             |
      | an AddItem command whose content does not decode                                                | DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE, kind "command" and its type                                  |
      | an ArmAlarm command for an instant that does not exist, of two billion nanoseconds              | DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE, kind "command", its type and the field "at"                 |
      | a command for the aggregate "nonexistent"                                                       | INVALID_ARGUMENT, naming the aggregate                                                                                 |
      | an AddItem command through HandleSync, naming no handler                                        | INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_NO_HANDLERS                                                         |
      | an AddItem command through HandleSync, naming "OrderSummary" and "StockLevels"                  | INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_HANDLER_NOT_SUBSCRIBED, aggregate "order" and handler "StockLevels" |
      | an AddItem command through HandleSync, naming "OrderSummary" and the unknown "NoSuchHandler"  | INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_HANDLER_NOT_SUBSCRIBED, aggregate "order" and handler "NoSuchHandler" |
      | an AddItem command through HandleSync, naming the policy "StockToSupplier"                      | INVALID_ARGUMENT with reason ANGZARR_REASON_SYNC_HANDLER_NOT_SUBSCRIBED, aggregate "order" and handler "StockToSupplier"                                                                 |
      | a ReserveStock command with sku "SKU-42" to the stream that "SKU-7" names                       | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM, naming the stream, type ReserveStock and key "SKU-42"      |
      | a ReserveStock command with an empty sku to the stream that "SKU-42" names                      | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM, naming the stream, type ReserveStock and key ""            |
      | a RecordStockCount fact for one bin to the stream of another                                    | INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM, naming the stream, type RecordStockCount and the bin sent  |

  @root_field
  @parked
  @C-2391
  Scenario Outline: A message to another stream than its own content names is refused in every format
    Given <sent>, its business message written in <format>
    When it reaches the coordinator
    Then its sender is answered INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM, which tells it not to send the same again
    And the author's code is not called, nothing is recorded on any stream, and no alert is raised

    Examples:
      | sent                                                                               | format   |
      | a client's ReserveStock command with sku "SKU-42" to the stream that "SKU-7" names | protobuf |
      | a client's ReserveStock command with sku "SKU-42" to the stream that "SKU-7" names | json     |
      | a client's RecordStockCount fact for one bin to the stream of another              | protobuf |
      | a client's RecordStockCount fact for one bin to the stream of another              | json     |

  @C-2291
  Scenario Outline: A message that names an edition is refused, since no edition is known
    # Editions are planned; until they are built, none exists.
    Given order "order-1" holds events
    When a client sends <message> whose stream is order "order-1" in the edition "what-if"
    Then the call fails INVALID_ARGUMENT, naming the edition field, and saying that the edition is unknown
    And nothing is recorded, and no event is answered

    Examples:
      | message                        |
      | an AddItem command             |
      | a RecordShipmentDispatch fact  |
      | a query for events             |
      | a subscription                 |

  @C-0682
  Scenario Outline: A message of a type the aggregate does not take is answered as its sender's mistake
    Given the "order" upcaster turns AddLine into AddLineItem, which "order" does not take
    When a client sends <message>
    Then the call fails INTERNAL with reason <reason>, which tells it not to send the same again
    And business logic is not asked, and nothing is recorded
    And no alert is raised, and no dead letter is kept

    Examples:
      | message                                             | reason                                                                                                                      |
      | a RemoveEverything command, unknown to "order"      | ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, type_url "/orders.v1.RemoveEverything"                                                 |
      | an AddLine command                                  | ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, type_url "/orders.v1.AddLine" and upcast_type_url "/orders.v1.AddLineItem"              |
      | a RecordShipmentDispatch fact, as a command         | ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, naming its type                                                                        |
      | a RecordOrderRefund fact, unknown to "order"        | ANGZARR_REASON_NO_FACT_HANDLER, naming its type                                                                             |
      | an AddItem command, as a fact                       | ANGZARR_REASON_NO_FACT_HANDLER, naming its type                                                                             |

  @C-0965
  Scenario Outline: A permanent failure of the aggregate is told to the client and to a person
    # Only angzarr answers INVALID_ARGUMENT and ABORTED: the one would blame
    # the client for a permanent failure, the other tell it to decide again.
    Given business logic, given <message>, <fails>
    When a client sends <message>
    Then the call fails INTERNAL with reason <reason>, which tells it not to send the same again
    And the answer holds nothing of the text of what went wrong
    And an alert is raised, naming "order"
    And nothing is recorded, and no dead letter is kept
    And the runtime reports its store writable, and the next command that business logic can decide is accepted

    Examples:
      | message                       | fails                                                                   | reason                                                                                                              |
      | an AddItem command            | fails with an error it gave no code, "connection reset"                 | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, with no cause                                                               |
      | a RecordShipmentDispatch fact | fails with an error it gave no code, "connection reset"                 | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, with no cause                                                               |
      | an AddItem command            | fails with its own code LEDGER_OFFLINE and arg ledger "main"            | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, cause "LEDGER_OFFLINE" and cause.ledger "main"                              |
      | a RecordShipmentDispatch fact | fails with its own code LEDGER_OFFLINE and arg ledger "main"            | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, cause "LEDGER_OFFLINE" and cause.ledger "main"                              |
      | an AddItem command            | answers INVALID_ARGUMENT with its own code ITEM_REJECTED and arg item "apple" | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, cause "ITEM_REJECTED", cause.item "apple" and cause.status "INVALID_ARGUMENT" |
      | an AddItem command            | answers ABORTED with its own code ITEM_REJECTED and arg item "apple"    | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, cause "ITEM_REJECTED", cause.item "apple" and cause.status "ABORTED"        |
      | an AddItem command            | answers with events larger than the store takes                         | ANGZARR_REASON_WRITE_TOO_LARGE, naming "order" and the stream                                                       |

  @C-0786
  Scenario Outline: A failure that may pass is answered as one, and the same message sent again is then recorded once
    Given order "order-1" holds 3 events, and <trouble>
    When a client sends <message> to order "order-1"
    Then the call fails <error>, which tells it that sending the same again may help
    And nothing is recorded, and no dead letter is kept
    And once that has passed, the client sends the same again, and it is accepted, its events recorded once, from sequence 3

    Examples:
      | trouble                                                                         | message                       | error                                                                                                      |
      | business logic fails, saying that it may pass, with its own code LEDGER_OFFLINE | a RecordShipmentDispatch fact | UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and cause "LEDGER_OFFLINE"                  |
      | business logic crashes on the message, though its process lives                 | an AddItem command            | UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and cause "ANGZARR_REASON_HANDLER_PANICKED" |
      | business logic hangs, past the time the platform allows it                      | an AddItem command            | UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE                                                 |
      | an earlier call for "order-1" still hangs in the application's own process      | an AddItem command            | with no second call to business logic, UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE          |
      | "order" has as many calls waiting as it has room for                            | an AddItem command            | at once, UNAVAILABLE with reason ANGZARR_REASON_COMPONENT_BUSY, naming "order"                             |
      | "order" has stopped                                                             | an AddItem command            | at once, UNAVAILABLE with reason ANGZARR_REASON_COMPONENT_STOPPED, naming "order"                          |
      | the store cannot be written                                                     | an AddItem command            | UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE                                                   |

    @parked
    Examples:
      | trouble                                           | message                       | error                                                                       |
      | the business process of "order" cannot be reached | an AddItem command            | UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE                  |
      | the business process of "order" cannot be reached | a RecordShipmentDispatch fact | UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE                  |
      | the upcaster of "order" cannot be reached         | an AddItem command            | UNAVAILABLE with reason ANGZARR_REASON_UPCASTER_UNAVAILABLE, naming component "order" |

  @C-1714
  Scenario Outline: A crash is alerted each time, though sending the same again may help
    Given business logic crashes on every AddItem command, though its process lives
    When a client sends an AddItem command <times>
    Then each call fails UNAVAILABLE, which tells it that sending the same again may help
    And <alerts> naming "order", and nothing is recorded, and no dead letter is kept

    Examples:
      | times | alerts                |
      | once  | one alert is raised   |
      | twice | two alerts are raised |

  @C-1124
  Scenario Outline: A call cut short before its write begins records nothing
    Given order "order-1" holds 3 events, and business logic has not yet answered a client's AddItem command for it
    When <cut>
    Then <answer>
    And the command records nothing, even when business logic then answers it
    And sent again with the same id, it is decided afresh, its ItemAdded event recorded at sequence 3 with delivery APPLIED

    Examples:
      | cut                          | answer                                                                                                                                        |
      | the client's deadline passes | the call fails, as it passes, DEADLINE_EXCEEDED with reason ANGZARR_REASON_DEADLINE_PASSED, arg deadline the instant that passed, and no text |
      | the client drops the call    | the client is answered nothing                                                                                                                |

  @C-1530
  Scenario Outline: An error too long for the answer that carries it keeps its key, its longest argument shortened
    # An answer past what the transport carries would lose its key, or arrive
    # as a failure to be tried again.
    Given the store of the "order" aggregate fails with an error of another library whose text is longer than an answer may carry
    When an AddItem command for order "order-1" is sent over <command path>, awaiting the decision
    Then the caller is answered with the status and the reason that failure always has, every arg named, the library's text shortened
    And the coordinator's log holds that text whole

    Examples:
      | command path |
      | gRPC         |

  @AGG-RECORD-001
  Rule: Every event names what caused it, where that came from, and the version of the business logic that decided it

    A person can follow what happened, and find what a faulty release
    recorded. The cause is a command or a fact. A person's end or delete of a
    stream names the request for it; no business logic decided it.

  @C-0973
  Scenario Outline: Every event of an answer names its cause and carries its correlation
    When <message>, of correlation "0192f3a4-5b6c-7d8e-9f01-23456789ab02", records two events on order "order-1"
    Then both name as their cause <cause>
    And both carry that correlation

    Examples:
      | message                                                                                                     | cause                                                                                              |
      | a client's AddItem command                                                                                  | the command, by its id, and a client as its sender                                                 |
      | a RecordShipmentDispatch fact from outside, with external_id "ship-S1" and description "carrier webhook"    | the fact, by the id derived from "ship-S1", and that origin                                        |
      | a RecordShipmentDispatch fact that the policy "shipping-to-order" sent for the event at sequence 4 of shipping "ship-1" | the fact, by its id, and that event, "shipping-to-order" and how deep in the chain it is |
      | an AddItem command that the policy "shipping-to-order" sent for the event at sequence 4 of shipping "ship-1" | the command, by its id, and that event, "shipping-to-order" and how deep in the chain it is       |

  @C-0518
  Scenario: Every event names the whole version of the copy that decided it
    Given the "order" business logic runs as two copies, at versions "1.4.2+build.7" and "1.5.0+build.9"
    When the first copy decides a command that records an ItemAdded and a ShippingQuoted event on order "order-1"
    And the second copy then decides a command that records an ItemAdded event on it
    Then the first two events name version "1.4.2+build.7", and the third "1.5.0+build.9"

  @C-2280
  Scenario Outline: A person's end or delete names the request for it, and carries its correlation
    Given the application is a delete build, and a policy "OrderClosure" follows "order"
    When a person asks for order "order-1" to be <over>, by a request with id "0192f3a4-5b6c-7d8e-9f01-23456789ab03" and <correlation>
    Then the <event> names that request as its cause, and no version of the business logic
    And it carries the correlation "<carried>", as does what "OrderClosure" sends because of it

    Examples:
      | over    | event  | correlation                                        | carried                              |
      | ended   | end    | correlation "0192f3a4-5b6c-7d8e-9f01-23456789ab04" | 0192f3a4-5b6c-7d8e-9f01-23456789ab04 |
      | deleted | delete | correlation "0192f3a4-5b6c-7d8e-9f01-23456789ab04" | 0192f3a4-5b6c-7d8e-9f01-23456789ab04 |
      | ended   | end    | no correlation                                     | 0192f3a4-5b6c-7d8e-9f01-23456789ab03 |
      | deleted | delete | no correlation                                     | 0192f3a4-5b6c-7d8e-9f01-23456789ab03 |

  @C-2281
  Scenario Outline: An end or a delete that is asked for without an id is refused
    Given the application is a delete build, and order "order-1" holds 3 events
    When a person asks for order "order-1" to be <over>, by a request without an id
    Then the call fails INVALID_ARGUMENT, naming the request_id field
    And order "order-1" holds the same 3 events, and takes the next command

    Examples:
      | over    |
      | ended   |
      | deleted |

  @AGG-RECORD-002
  Rule: One log line says what became of a command or fact, each time a well-formed one arrives

    A refused command leaves nothing in the record, so the log is the only
    place that names it. A malformed one may have no id or stream to name; it
    is logged with its error and what could be read of it.

  @C-1600
  Scenario Outline: Each arrival of a message leaves one log line that says what became of it
    Given order "order-1" holds 3 events, at sequences 0 to 2
    When a client sends <message> to order "order-1", <circumstance>
    Then exactly one log line names that arrival: the message's id, that it is a <kind>, and the stream
    And it says <outcome>, with <sequences> and <reason>
    And when the client sends the same again, one more line says what became of that

    Examples:
      | message                       | circumstance                                   | kind    | outcome        | sequences          | reason                                    |
      | an AddItem command            | and it records two events                      | command | accepted       | first 3 and last 4 | no reason                                 |
      | an AddItem command            | and another write comes first twice            | command | accepted       | first 5 and last 5 | no reason                                 |
      | a RecordShipmentDispatch fact | and it records one event                       | fact    | accepted       | first 3 and last 3 | no reason                                 |
      | an AddItem command            | which already recorded the event at sequence 2 | command | repeated       | first 2 and last 2 | no reason                                 |
      | an AddItem command            | and business logic refuses it with OrderClosed | command | refused        | no sequence        | the refusal's type, OrderClosed           |
      | an AddItem command            | stating expected sequence 1                    | command | sequence error | no sequence        | ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH |
      | an AddItem command            | and business logic fails with an error         | command | failed         | no sequence        | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR    |
      | a RecordOrderRefund fact      | whose type "order" does not take               | fact    | failed         | no sequence        | ANGZARR_REASON_NO_FACT_HANDLER            |

    @parked
    Examples:
      | message                       | circumstance                                 | kind | outcome | sequences   | reason                             |
      | a RecordShipmentDispatch fact | while the business process cannot be reached | fact | failed  | no sequence | ANGZARR_REASON_HANDLER_UNAVAILABLE |

  @C-2260
  Scenario Outline: A malformed message is logged with its error and what could be read of it
    When a client sends an AddItem command <malformed>
    Then the client is answered INVALID_ARGUMENT
    And exactly one log line gives that error, and <what could be read>

    Examples:
      | malformed                          | what could be read                        |
      | for order "order-1", without an id | that it is a command, and order "order-1" |
      | that names no stream               | that it is a command, and its id          |
