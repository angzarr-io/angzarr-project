Feature: Handling a delivered command or fact - what the client library's router does around business code
  It reports the business binary's version, picks the handler, folds the
  state it is given, and answers: the events as payloads, the state after
  them and the version, or the typed refusal. A status means that there is no
  business answer. Bringing old forms up to date, choosing the snapshot, and
  checking the envelope, the descriptor and the expected sequence are the
  coordinator's (docs/design/handler-contract.md). What a client meets in the
  end: the @AGG rules of the coordinator-contract tier. Every router runs this
  tier. The fixtures: fixture/order.proto.

  Background:
    Given an "order" business binary built as version "1.4.2+build.7"

  @describe
  @C-0580
  Scenario Outline: A business process refuses to register a second component of any kind
    # One business process is one component (decision 14.19). One owner,
    # the router, and one arg set, each a component name (decisions 14.87
    # and 14.88).
    Given the "order" business binary has its "order" aggregate registered
    When a <kind> component "<name>" is registered in the same business process
    Then the registration is refused INTERNAL with reason ANGZARR_REASON_DUPLICATE_COMPONENT
    And the refusal's error info carries registered "order" and refused "<name>"
    And the business process describes only the "order" aggregate

    Examples:
      | kind      | name              |
      | aggregate | payment           |
      | policy    | order-fulfillment |
      | projector | order-summary     |
      | reactor   | shipment-booker   |

  # ===========================================================================
  # Errors are a key and an argument map, never English (decision 14.37)
  # ===========================================================================

  @error_keys
  @C-0672
  Scenario: A handler bug with its own code crosses as that code and its args, nested under ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    Given business code for AddItem fails with code LEDGER_OFFLINE and arg ledger "main", and logs "the ledger is offline" for itself
    When AddItem "apple" is handled over no prior events
    Then the command is refused INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, which is also its status message
    And the refusal's error info carries cause "LEDGER_OFFLINE" and cause.ledger "main"
    And no part of the answer carries the text "the ledger is offline"

  @error_keys
  @C-0678
  Scenario Outline: A handler bug it marks retryable crosses as the status it picks, its code nested under ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    # Decision 14.37 (owner's rulings, 2026-10-29, latest): the handler
    # picks the retryable status, and they are not interchangeable:
    # UNAVAILABLE resend, DEADLINE_EXCEEDED resend only if idempotent,
    # RESOURCE_EXHAUSTED wait longer.
    Given business code for AddItem fails with a retryable bug under <status>, code LEDGER_OFFLINE and arg ledger "main", and logs "the ledger is offline" for itself
    When AddItem "apple" is handled over no prior events
    Then the command is refused <status> with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, which is also its status message
    And the refusal's error info carries cause "LEDGER_OFFLINE" and cause.ledger "main"
    And no part of the answer carries the text "the ledger is offline"

    Examples:
      | status             |
      | UNAVAILABLE        |
      | DEADLINE_EXCEEDED  |
      | RESOURCE_EXHAUSTED |

  @error_keys
  @C-0670
  Scenario Outline: Every distinct condition has its own reason key
    # The conditions angzarr-router's error.rs told apart only by English text
    # (decision 14.37's inventory); each now has a key of its own, and its
    # details travel in the ErrorInfo metadata.
    When <condition>
    Then it is refused <status> with reason <reason>, which is also its status message
    And the refusal's error info carries <metadata>

    Examples:
      | condition                                                                                      | status        | reason                              | metadata                                                    |
      | the state fold fails on a persisted event at sequence 3                                        | INTERNAL      | ANGZARR_REASON_FOLD_FAILED          | sequence "3" and state_type_url                             |
      | the state fold fails on an event the command emitted at sequence 4                             | INTERNAL      | ANGZARR_REASON_FOLD_FAILED_EMITTED  | sequence "4" and state_type_url                             |
      | the state fold fails on an event the fact emitted at sequence 4                                | INTERNAL      | ANGZARR_REASON_FOLD_FAILED_EMITTED  | sequence "4" and state_type_url                             |
      | a command of type "/orders.v1.Unknown" arrives                                                 | INTERNAL      | ANGZARR_REASON_UNKNOWN_COMMAND_TYPE | type_url "/orders.v1.Unknown"                               |
      | a fact of type "/orders.v1.Unheard" arrives                                                    | INTERNAL      | ANGZARR_REASON_NO_FACT_HANDLER      | type_url "/orders.v1.Unheard"                               |
      | a policy written by hand with no refusal callback is given a refusal of a ReserveStock it sent | INTERNAL      | ANGZARR_REASON_NO_REFUSAL_HANDLER   | command_type "/orders.v1.ReserveStock"                      |
      | a policy is dispatched to the business process hosting the "order" aggregate                   | UNIMPLEMENTED | ANGZARR_REASON_NO_COMPONENT_OF_KIND | no other metadata                                           |
      | the router is built with the "order" aggregate and then a "payment" aggregate                  | INTERNAL      | ANGZARR_REASON_DUPLICATE_COMPONENT  | registered "order" and refused "payment"                    |
      | a fact RecordItemDelivery arrives whose payload does not decode                                | DATA_LOSS     | ANGZARR_REASON_PAYLOAD_UNDECODABLE  | kind "fact" and message_type "orders.v1.RecordItemDelivery" |

  @error_keys
  @C-2603
  Scenario Outline: A state fold that crashes on a new event is answered as a crash, and its events are not
    # The coordinator records what it is answered, so what the state cannot
    # take must never be answered: AGG-STATE-003.
    When the state fold crashes on an event the <message> emitted at sequence 4
    Then it is refused UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, which is also its status message
    And the refusal's error info carries cause "ANGZARR_REASON_HANDLER_PANICKED"

    Examples:
      | message |
      | command |
      | fact    |

  # ===========================================================================
  # When the input was accepted (decision 14.37)
  # ===========================================================================

  @recorded_at
  @C-0671
  Scenario Outline: Business code reads when its input was accepted
    Given the delivery says its input was accepted at "2026-10-28T12:00:00Z"
    When <input> over no prior events
    Then business code read "2026-10-28T12:00:00Z" as when its input was accepted
    And business code read no clock of its own for it

    Examples:
      | input                                         |
      | AddItem "apple" is handled                    |
      | a fact RecordItemDelivery "apple" is recorded |
