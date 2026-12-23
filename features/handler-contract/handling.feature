Feature: Handling a delivered command or fact - versions, unknown types, answers and Emit
  What the client library's router does around business code when the
  coordinator delivers a command through CommandHandlerService.Handle or a
  fact through CommandHandlerService.Record (two verbs, decision 14.121): it
  reports the business binary's version, picks the handler, folds the state
  it is given, and answers. A business answer is an OK answer: Handle's is
  accepted (the events and the state) or refused (the typed refusal), and
  Record's is accepted only, so a refused fact cannot be expressed. A status
  means there is no business answer: a bug, infrastructure trouble, a bad
  request (decision 14.124). It never upcasts: the coordinator has already brought every
  payload and event up to date through the component's upcaster sidecar
  (decision 14.39; coordinator-contract/upcasting.feature), and has dropped
  the pages the delivered snapshot covers (decision 14.40). It never
  admits, never guards an envelope, never checks a descriptor and never
  checks an expected sequence: those are the coordinator's (decisions 14.42
  and 14.94). With this tier's other features it is the router's complete
  contract, run against every router (the Rust one and the Python one).

  The request carries the input book (a CommandBook for Handle, a
  ReferenceBook for Record, each page with its provenance), the stream's
  history and when the input was accepted. The answer carries the events as
  payloads, the state after them and the rules version, or the refusal, and
  nothing the coordinator stamps.

  The business binary's version is fixed when it is built. The library
  gives it when the coordinator asks the process to describe its
  component, and with every answer, and never judges a
  snapshot by it: the coordinator delivers only snapshots it has already
  judged compatible.

  The order aggregate keeps a quantity per item, a shipping address and
  free-form notes (fixture/order.proto). AddItem(item) records
  ItemAdded(item), or is refused with its typed refusals ItemOutOfStock or
  PriceMoved, and
  the fact RecordItemDelivery(item) is recorded as ItemDelivered(item). Nothing handles
  RemoveEverything.

  Background:
    Given an "order" business binary built as version "1.4.2+build.7"

  # ===========================================================================
  # Reporting the version
  # ===========================================================================

  @rules_version
  @C-0533
  Scenario: Every answer reports the build version
    When AddItem "apple" is handled over no prior events
    Then the answer reports rules version "1.4.2+build.7"

  @rules_version
  @C-0962
  Scenario: A process manager's answer reports its build version
    Given a "fulfillment" process manager built as version "2.0.1"
    When the process manager handles an OrderPlaced event
    Then the answer reports rules version "2.0.1"

  @rules_version
  @C-0536
  Scenario: A delivered snapshot is used whatever version recorded it
    Given a delivered snapshot of the order state recorded under rules version "0.9.0"
    When AddItem "apple" is handled over that snapshot
    Then business code decides on the snapshot's state
    And the command is accepted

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

  @snapshot_source
  @C-0570
  Scenario Outline: Every answer carries the state after the delivery, whether or not business code asks
    Given business code that never mentions snapshots
    When <delivery> over ItemAdded "pear"
    Then the answer carries the order state with <items> as its state

    Examples:
      | delivery                                                       | items                             |
      | AddItem "apple" is handled                                     | items "pear" and "apple"          |
      | a command that business code answers with no events is handled | item "pear"                       |
      | a fact RecordItemDelivery "apple" is recorded                  | item "pear" and "apple" delivered |

  # ===========================================================================
  # Unknown types
  # ===========================================================================

  @unknown_type
  @C-0682
  Scenario: A type no handler claims is refused naming the type it was given
    When RemoveEverything "apple" is handled over no prior events
    Then the command is refused INTERNAL with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE, which is also its status message
    And the refusal's error info carries type_url "/orders.v1.RemoveEverything"
    And the refusal's error info carries no upcast_type_url
    And business code is not invoked

  # ===========================================================================
  # Answers: a business answer is OK; a status means no business answer
  # (decision 14.124)
  # ===========================================================================

  @outcomes
  @C-0964
  Scenario: A refusal is an OK answer carrying the typed refusal
    Given business code refuses AddItem with the refusal object ItemOutOfStock with item "apple" and on_hand 0
    When AddItem "apple" is handled over no prior events
    Then the answer is refused, carrying the ItemOutOfStock with item "apple" and on_hand 0
    And the call does not fail
    And no events are answered

  @outcomes
  @C-0965
  Scenario Outline: An outcome with no business answer is a gRPC error status, never an answer
    Given business code for AddItem <outcome>
    When AddItem "apple" is handled over no prior events
    Then the call fails with status <status> and reason <reason>
    And neither an accepted nor a refused answer is given

    Examples:
      | outcome                                              | status   | reason                                 |
      | fails with an unclassified error                     | INTERNAL | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |
      | fails with code LEDGER_OFFLINE and arg ledger "main" | INTERNAL | ANGZARR_REASON_UNHANDLED_HANDLER_ERROR |

  @outcomes
  @C-0844
  Scenario: An accepted answer carries only what business code decided
    When AddItem "apple" is handled over no prior events
    Then the answer is accepted
    And the answer's events are one ItemAdded "apple" payload
    And the answer carries the order state with item "apple" as its state
    And the answer reports rules version "1.4.2+build.7"
    And the answer carries no cover, no sequence, no command id and no event metadata

  @outcomes
  @C-0845
  Scenario Outline: Recording a fact never refuses: any error it answers is a bug's status
    # Record's answer has no refused arm (decision 14.121); its sender
    # retries a failed fact (decision 14.120; coordinator-contract
    # fact_flow.feature).
    Given business code for the fact RecordItemDelivery <fails>
    When a fact RecordItemDelivery "apple" is recorded over no prior events
    Then the call fails with status <status> and reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And the refusal's error info carries <cause>
    And the answer carries no refusal_type and no status details

    Examples:
      | fails                                                                                   | status      | cause                                          |
      | fails with an unclassified error                                                        | INTERNAL    | no cause                                       |
      | fails with code LEDGER_OFFLINE and arg ledger "main"                                    | INTERNAL    | cause "LEDGER_OFFLINE" and cause.ledger "main" |
      | fails with a retryable bug under UNAVAILABLE, code LEDGER_OFFLINE and arg ledger "main" | UNAVAILABLE | cause "LEDGER_OFFLINE" and cause.ledger "main" |

  @outcomes
  @C-0875
  Scenario: A refusal converted with Bug::from_error is demoted to a bug whose cause is the refusal's key
    # The conversion is explicit, with no blanket From (decision 14.110): a
    # refusal passed through it is no longer a refusal.
    Given business code for the fact RecordItemDelivery fails by passing the refusal object ItemOutOfStock with item "apple" and on_hand 0 through Bug::from_error
    When a fact RecordItemDelivery "apple" is recorded over no prior events
    Then the call fails with status INTERNAL and reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And the refusal's error info carries cause "orders.v1.ItemOutOfStock", the refusal's key
    And the answer carries no refusal_type and no status details

  # ===========================================================================
  # Refusals are typed only (decision 14.95)
  # ===========================================================================

  @error_keys @typed_refusals
  @C-0846
  Scenario: A rejection that is not a typed refusal crosses as a bug, never as a business status
    # A command whose refuses names nothing cannot refuse (decision 14.95):
    # a key business code raises of its own is a handler bug, and no
    # refused answer is given without its typed refusal object.
    Given AddItem declares no refuses types
    And business code rejects AddItem with code ORDER_CLOSED and arg order_state "closed", and logs "this order is closed" for itself
    When AddItem "apple" is handled over no prior events
    Then the command is refused INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, which is also its status message
    And the refusal's error info carries cause "ORDER_CLOSED" and cause.order_state "closed"
    And the refusal's error info carries no refusal_type
    And no part of the answer carries the text "this order is closed"

  # ===========================================================================
  # Errors are a key and an argument map, never English (decision 14.37)
  # ===========================================================================

  @error_keys
  @C-0669
  Scenario Outline: A handler bug is answered with a code, never the text of what escaped
    # Decision 14.42: in a language with only exceptions (Python), the
    # client library exports a named unclassified exception
    # (angzarr_client.UnclassifiedError); raising it is
    # "an unclassified error" below, and any other exception is "panics".
    Given business code for AddItem <fails>
    When AddItem "apple" is handled over no prior events
    Then the command is refused INTERNAL with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, which is also its status message
    And the refusal's error info carries <cause>
    And no part of the answer carries the text "<text>"

    Examples:
      | fails                                                             | cause                                   | text                |
      | fails with an unclassified error whose text is "connection reset" | no cause                                | connection reset    |
      | panics with "index out of bounds"                                 | cause "ANGZARR_REASON_HANDLER_PANICKED" | index out of bounds |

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

  @outcomes
  @C-1060
  Scenario: A price that moved since the caller looked is a typed refusal, never ABORTED
    # ABORTED is the coordinator's alone (its three keys); a handler that
    # wants its caller to re-read and decide again refuses with a refusal
    # its command declares (the owner's ruling Q1, 2026-12-09).
    Given AddItem declares the refusal PriceMoved
    And business code refuses AddItem with the refusal object PriceMoved with item "apple", and logs "the price moved" for itself
    When AddItem "apple" is handled over no prior events
    Then the answer is refused, carrying the PriceMoved with item "apple"
    And the call does not fail
    And no part of the answer carries the text "the price moved"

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
  # What a handler returns: Emit, with no step cap (decision 14.104;
  # docs/design/command-handling.md §9)
  # ===========================================================================

  @emit
  @C-0848
  Scenario: A continuation's events are answered after the handler's own, as one list
    Given business code for AddItem returns Emit of ItemAdded "apple", then a step that records OrderNoteAdded "restock apple" when an item's quantity reaches 1 and continues nowhere
    When AddItem "apple" is handled over no prior events
    Then the answer's events are ItemAdded "apple" and OrderNoteAdded "restock apple", in that order
    And the answer carries the order state with both folded in as its state

  @emit
  @C-0849
  Scenario: A step decides on the state with the earlier events folded in
    Given business code for AddItem returns Emit of ItemAdded "apple", then a step
    When AddItem "apple" is handled over ItemAdded "pear"
    Then the step saw items "pear" and "apple" in its state

  @emit
  @C-0966
  Scenario: A refusal in any step refuses the whole decision
    # All of it is one decision: nothing of the earlier steps is answered.
    Given business code for AddItem returns Emit of ItemAdded "apple", then a step that refuses with the refusal object ItemOutOfStock with item "apple" and on_hand 0
    When AddItem "apple" is handled over no prior events
    Then the answer is refused, carrying that ItemOutOfStock
    And no events are answered

  @emit
  @C-0967
  Scenario: A bug in any step fails the whole decision
    Given business code for AddItem returns Emit of ItemAdded "apple", then a step that fails with code LEDGER_OFFLINE and arg ledger "main"
    When AddItem "apple" is handled over no prior events
    Then the call fails with status INTERNAL and reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
    And no events are answered

  @emit
  @C-0851
  Scenario: A fact's handler returns a FactEmit
    # A command handler returns an Emit, a fact handler a FactEmit, which
    # carries events and steps the same way and fails only with a Bug
    # (decisions 14.104 and 14.110).
    Given business code for the fact RecordItemDelivery returns FactEmit of the fact's own event, then a step that records OrderNoteAdded "delivered apple"
    When a fact RecordItemDelivery "apple" is recorded over no prior events
    Then the answer's events are the fact's own event and OrderNoteAdded "delivered apple", in that order

  @emit
  @C-0852
  Scenario: There is no step cap: a long chain of steps is answered whole
    # The step cap is gone, with its key (decision 14.104: "the step cap is
    # accidental complexity"). A step that always continues never
    # terminates: a handler bug with no framework guard.
    Given business code for AddItem returns Emit of ItemAdded "apple", then 40 steps, each recording one OrderNoteAdded and continuing to the next
    When AddItem "apple" is handled over no prior events
    Then the answer's events are ItemAdded "apple" and 40 OrderNoteAdded events, in order
    And the call is not refused

  @emit
  @C-0853
  Scenario Outline: The library's test helper checks that a step is idempotent on its own result
    # A step run again on the state its own events produce must emit
    # nothing and continue nowhere (decision 14.104).
    Given a step that <behaves>
    When the client library's step-idempotence test helper runs it
    Then the helper <verdict>

    Examples:
      | behaves                                                                        | verdict                                         |
      | records OrderNoteAdded "restock apple" only while no such note is in the state | passes                                          |
      | records OrderNoteAdded "restock apple" whenever it runs                        | fails, naming the events the second run emitted |

  @emit
  @C-0878
  Scenario Outline: The library's test helper checks that a fact's step is idempotent on its own result
    # The same rule for a FactEmit's steps (decisions 14.104 and 14.110).
    Given a fact step that <behaves>
    When the client library's fact step-idempotence test helper runs it
    Then the helper <verdict>

    Examples:
      | behaves                                                                          | verdict                                         |
      | records OrderNoteAdded "delivered apple" only while no such note is in the state | passes                                          |
      | records OrderNoteAdded "delivered apple" whenever it runs                        | fails, naming the events the second run emitted |

  # ===========================================================================
  # Folding what it is given (decision 14.40)
  # ===========================================================================

  @folding
  @C-0688
  Scenario: Every delivered page is folded onto the starting state, whatever the snapshot's sequence
    # The coordinator drops the pages a snapshot covers; the router has no
    # covered-page guard of its own (owner, 2026-10-29).
    Given a delivered snapshot at sequence 5 of the order state with item "pear"
    And the delivery's pages are ItemAdded "plum" at sequence 5 and ItemAdded "fig" at sequence 6
    When AddItem "apple" is handled over that delivery
    Then business code saw items "pear", "plum" and "fig" in its state

  # ===========================================================================
  # Event handlers: one interface (decision 14.118); the router translates,
  # the coordinator checks (decision 14.42)
  # ===========================================================================

  @policy
  @C-0968
  Scenario: A policy is handed one stream's book of events, and each output names the event that caused it
    # Every event handler is handed one stream's EventBook per call, one
    # event or one or more as it declares (decisions 14.118 and 14.174), so
    # a book keeps derived ids and refusal callbacks working.
    Given an "order-fulfillment" policy translating "order" events into "inventory" inputs, that declares a book per call
    And its business code answers each OrderPlaced event with one ReserveStock command
    When React is handed a book of order "order-1" holding OrderPlaced at sequences 3 and 4
    Then the answer holds two ReserveStock outputs in the command arm
    And the first names sequence 3 as its cause and the second sequence 4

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
