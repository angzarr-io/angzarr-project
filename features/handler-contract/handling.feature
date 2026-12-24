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

  # ===========================================================================
  # Reporting the version
  # ===========================================================================

  @rules_version
  @C-0962
  Scenario: A process manager's answer reports its build version
    Given a "fulfillment" process manager built as version "2.0.1"
    When the process manager handles an OrderPlaced event
    Then the answer reports rules version "2.0.1"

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
      | kind            | name              |
      | aggregate       | payment           |
      | policy          | order-fulfillment |
      | process manager | fulfillment       |
      | projector       | order-summary     |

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
      | a command of type "/orders.v1.Unknown" arrives                                                 | INTERNAL      | ANGZARR_REASON_UNKNOWN_COMMAND_TYPE | type_url "/orders.v1.Unknown"                               |
      | a fact of type "/orders.v1.Unheard" arrives                                                    | INTERNAL      | ANGZARR_REASON_NO_FACT_HANDLER      | type_url "/orders.v1.Unheard"                               |
      | a policy written by hand with no refusal callback is given a refusal of a ReserveStock it sent | INTERNAL      | ANGZARR_REASON_NO_REFUSAL_HANDLER   | command_type "/orders.v1.ReserveStock"                      |
      | a policy is dispatched to the business process hosting the "order" aggregate                   | UNIMPLEMENTED | ANGZARR_REASON_NO_COMPONENT_OF_KIND | no other metadata                                           |
      | the router is built with the "order" aggregate and then a "payment" aggregate                  | INTERNAL      | ANGZARR_REASON_DUPLICATE_COMPONENT  | registered "order" and refused "payment"                    |
      | a fact RecordItemDelivery arrives whose payload does not decode                                | DATA_LOSS     | ANGZARR_REASON_PAYLOAD_UNDECODABLE  | kind "fact" and message_type "orders.v1.RecordItemDelivery" |

  # ===========================================================================
  # Event handlers: one interface (decision 14.118); the router translates,
  # the coordinator checks (decision 14.42)
  # ===========================================================================

  @policy
  @C-0968
  Scenario: A policy is handed one event, and each output names it as its cause
    Given an "order-fulfillment" policy translating "order" events into "inventory" inputs
    And its business code answers an OrderPlaced event with two ReserveStock commands
    When React is handed a book of order "order-1" holding only OrderPlaced at sequence 3
    Then the answer holds two ReserveStock outputs in the command arm
    And each names sequence 3 as its cause

  @policy
  @C-0969
  Scenario: A policy's outputs are a Cover naming a root, a payload and their cause, answered as business code returned them
    # The coordinator addresses, stamps and checks every output, a missing
    # root included (coordinator-contract policy_addressing.feature).
    Given an "order-fulfillment" policy translating "order" events into "inventory" inputs
    And its business code answers an OrderPlaced event with a ReserveStock command that names no root
    When React is handed a book holding only that OrderPlaced event
    Then the answer's one output carries that ReserveStock in the command arm, with no root, naming that event as its cause
    And the output carries no aggregate, no edition, no command id and no correlation
    And the call does not fail

  @policy
  @C-0970
  Scenario: A policy's facts come back beside its commands, in the order business code returned them
    # A policy emits what its destination declares (decision 14.69): the
    # arm is the destination's declaration, picked by generated code
    # (decision 14.91); the coordinator checks and stamps both.
    Given an "order-fulfillment" policy translating "order" events into "inventory" inputs
    And its business code answers an OrderPlaced event with a ReserveStock command and then a RecordStockHoldRequest fact
    When React is handed a book holding only that OrderPlaced event
    Then the answer's outputs are the ReserveStock in the command arm and then the RecordStockHoldRequest in the fact arm, unchanged

  @policy @policy_refusal
  @C-0971
  Scenario: A policy's refusal callback answers the refusal with outputs, as React answers events
    # The one refusal path (decision 46 #5) and the one callback (decision
    # 14.126): HandleRefusal is handed the trigger, the command as sent and
    # the typed refusal, and answers as React does (decision 14.140).
    Given an "order-fulfillment" policy whose sends lists the "order" fact RecordStockUnavailable, and whose refusal callback answers a ReserveStock refused StockShort with that fact for the trigger's root
    When HandleRefusal is handed the refusal StockShort with item "apple" and on_hand 0 of a ReserveStock it sent
    Then the callback is called with that ReserveStock and that StockShort
    And the answer's outputs are the RecordStockUnavailable in the fact arm, with the trigger's root and the trigger as its cause
    And the answer sets no cover, no provenance and no identity

  @policy @policy_refusal
  @C-1509
  Scenario: A handler whose stated expected sequence no longer holds is told that the target moved
    # Decision 14.196: the one refusal callback, for the one other way a
    # sent command can end without being done.
    Given a "stock-desk" reactor of "inventory" events whose refusal callback handles a ReserveStock whose target moved
    When HandleRefusal is handed a ReserveStock it sent to the stream of its trigger with expected sequence 4, its target moved, actual 6
    Then the callback is called with that ReserveStock, expected 4 and actual 6, and no refusal
    And the answer's outputs are whatever the callback returned

  @policy @policy_refusal
  @C-0854
  Scenario: A refusal the callback does not handle is answered as a bug, never a fact
    # The callback's type is narrowed to the refusals of the commands the
    # policy sends (decision 14.126); a hand-written one that answers a Bug
    # for an arm has answered a bug.
    Given an "order-fulfillment" policy whose refusal callback answers a Bug for every refusal but StockShort
    When HandleRefusal is handed a refusal of another type of a ReserveStock it sent
    Then the call fails with status INTERNAL and reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And no output is answered

  @process_manager
  @C-0972
  Scenario: A process manager records an event it reacts to with its own state, and answers its events and its outputs
    # A process manager is handed each event it handles as a fact to
    # record (decision 14.168): its answer is an accepted one, never a
    # refusal, and its outputs name the event as their cause like a
    # policy's.
    Given a "fulfillment" process manager whose business code answers an OrderPlaced event with a FulfillmentStarted event and a ReserveStock command
    When the process manager records OrderPlaced of order "order-1" at sequence 3, over its state with no prior events
    Then the answer is accepted, and its events are one FulfillmentStarted payload
    And the answer's state has FulfillmentStarted folded in
    And the answer's one output is a ReserveStock in the command arm naming sequence 3 as its cause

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
