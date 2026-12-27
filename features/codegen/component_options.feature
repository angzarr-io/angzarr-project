Feature: Component declarations - lint warnings and errors
  angzarr-cli reads the component options from compiled descriptors, lints
  the declarations across the whole proto tree, and generates per-component
  handler interfaces and dispatch tables (docs/design/component-options.md).
  A component is declared by a marker message carrying
  (io.angzarr.v1.component): its one required component_name and its kind. What
  it takes, keeps, follows and sends is named by the fields of messages nested in
  the marker (Takes, Keeps, Follows, Sends; Keeps in an aggregate's only), as a command's emits and refuses
  and an event's commuting events are in theirs (Emits, Refuses, CommutesWith).
  An event names no aggregate: it belongs to the one whose commands and facts
  emit it (GEN-FOLLOW-001). A command carries (command), a fact (fact), never
  both (decision 14.91); both belong to an aggregate. A command names its conflict mode, and an
  event the events it commutes with (decision 14.122); one event of a pair
  declares it for both. The rules say which declarations are refused, each
  under its reason key, as every misconfiguration is (decision 14.157),
  what business logic may answer and must write, and how a message is
  addressed. The scenarios before the first rule pin what `angzarr lint`
  warns of: declarations that are generated but seldom meant (a warning
  leaves the exit status unaffected). How a description is made:
  descriptor.feature.

  # C-0514 (a command emitting an event with no applier, warned ANZ100) is
  # retired: such an aggregate does not build (GEN-ANSWER-002, C-2141).
  # C-0515 (a policy whose output aggregate no aggregate component owns,
  # warned ANZ101) is retired: a policy declares no output aggregate
  # (decision 14.180), and a sends entry naming no aggregate's command or
  # fact fails generation (C-1043). C-0582 (a policy declaring no destination
  # aggregate, refused) is retired with it. C-0799 (a source taking no fact
  # refused for a refusable sent command) is retired: the refusal callback
  # answers outputs, possibly none (decision 14.140). C-0627 and C-1258 (a
  # refusal and a state that no message is) are retired: such a name does not
  # compile. C-0857 (an aggregate override on an owned event) is retired: an
  # event's aggregate is stated nowhere. C-0858 (a consumer outside the
  # generated set, skipped) is retired: an event names no consumer; its other
  # half is C-0516. Their ids are never reused.

  @parked
  @C-0516
  Scenario: Following an event whose aggregate is generated elsewhere is a lint warning
    # Its file is imported, and not among those that are generated.
    Given a policy "Fulfillment" that follows "order.OrderPlaced"
    And "order.OrderPlaced" is declared in a file that is generated elsewhere, and nothing in the descriptor set emits it
    When the protos are linted
    Then lint reports warning ANZ102 naming "Fulfillment" and the event "order.OrderPlaced"
    And lint exits with status 0

  @parked
  @C-0517
  Scenario: An aggregate declaring no inputs or events is a lint warning
    # An event handler naming no event fails generation instead (C-0855).
    Given an aggregate component "Idle" owning aggregate "idle" that takes nothing
    When the protos are linted
    Then lint reports warning ANZ103 naming "Idle"
    And lint exits with status 0

  @parked
  @C-1045
  Scenario: The component graph built from sends and subscriptions warns on a cycle
    # Cycles are found at generation, not at run time (decision 14.126); a
    # warning, since a game loop is a legitimate cycle.
    Given an aggregate component "TableAggregate" owning aggregate "table" with command "table.DealNext" that emits "table.HandDealt"
    And a policy "table-loop" that follows "table.HandDealt" and whose sends lists "table.DealNext"
    When the protos are linted
    Then lint reports a warning naming the cycle "table.HandDealt" -> "table-loop" -> "table.DealNext" -> "table.HandDealt"
    And lint exits with status 0

  @parked
  @C-1046
  Scenario: A command that cannot refuse is a generator warning
    # A warning, not an error: an explicit-sequence "set" command is
    # legitimate (decision 14.132).
    Given an aggregate component "OrderAggregate" owning aggregate "order" with command "order.SetNote"
    And "order.SetNote" declares no refuses
    When the protos are linted
    Then lint reports a warning naming "order.SetNote": never refused, should this be a fact?
    And lint exits with status 0

  @GEN-FOLLOW-001
  Rule: The aggregates that a handler follows are worked out from the events it names; a projector may name events of several, and a policy or a reactor that does is refused

    Two statements could disagree, so an event's aggregate is stated nowhere:
    it is the one whose commands and facts emit the event. How many each kind of
    handler may follow is HANDLER-FOLLOW-001's.

  @C-1038
  Scenario: A projector whose events come from several aggregates has each as a source
    Given an aggregate component "OrderAggregate" owning aggregate "order" that emits "order.OrderPlaced"
    And an aggregate component "PaymentAggregate" owning aggregate "payment" that emits "payment.PaymentCaptured"
    And a projector "OrderBoard" that follows "order.OrderPlaced" and "payment.PaymentCaptured"
    When the protos are linted
    Then lint reports no error for "OrderBoard"
    And its descriptor's input_aggregates are "order" and "payment"

  @C-1730
  Scenario Outline: A policy or a reactor whose events come from two aggregates fails generation
    # What joins several aggregates is an aggregate of its own, fed with facts.
    Given an aggregate component "OrderAggregate" owning aggregate "order" that emits "order.OrderPlaced"
    And an aggregate component "PaymentAggregate" owning aggregate "payment" that emits "payment.PaymentCaptured"
    And <handler> that follows "order.OrderPlaced" and "payment.PaymentCaptured"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_TWO_INPUT_AGGREGATES naming "Fulfillment" and both aggregates "order" and "payment"
    And lint exits with a non-zero status

    Examples:
      | handler                   |
      | the policy "Fulfillment"  |
      | the reactor "Fulfillment" |

  @C-0879
  Scenario: A policy that follows an event which nothing emits fails generation
    Given a policy "Fulfillment" that follows "order.OrderPlaced"
    And "order.OrderPlaced" is among the messages that are generated, and no command or fact emits it
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_EVENT_SOURCE_UNKNOWN naming "Fulfillment" and the event "order.OrderPlaced"
    And lint exits with a non-zero status

  @GEN-REFUSE-001
  Rule: A declaration that cannot work stops generation before anything is written, and the error names the declaration and the mistake

    The author is the one who can mend it, and it costs least before anything
    runs. A platform that meets the same mistake at a start names it alike.
    Which of several mistakes is named first is left open.

  @C-2140
  Scenario Outline: A refused declaration leaves every file as it was
    Given <files>
    And one of the application's declarations is mistaken: its policy "OrderToInventory" lists the event "inventory.StockReserved" in its sends
    When the protos are generated
    Then generation fails, naming "OrderToInventory" and "inventory.StockReserved"
    And <left>

    Examples:
      | files                                                                       | left                                                   |
      | nothing was generated before                                                | no file is written, not for the other components either |
      | the files of an earlier generation, whose declarations were not mistaken    | those files are as they were                           |

  @C-1043
  Scenario Outline: A sends entry that names no command or fact of an aggregate fails generation
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with command "inventory.ReserveStock" that emits "inventory.StockReserved"
    And a policy "OrderToInventory" that follows "order.OrderPlaced"
    And its sends lists "<type>", and "scheduler.RecordAlarm", a fact that any aggregate may take and that none here does
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_SENDS_NOT_INPUT naming "OrderToInventory" and its sends entry "<type>"
    And it reports nothing of "scheduler.RecordAlarm"
    And lint exits with a non-zero status

    Examples:
      | type                     |
      | inventory.StockReserved  |
      | order.OrderAggregate     |

  @C-2284
  Scenario Outline: A misspelled part of a declaration fails generation
    # Passed over in silence, it would leave the part out.
    Given the <declaration>, whose nested message "<word>" is meant as "<meant>"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED naming the <declaration> and its nested message "<word>"
    And lint exits with a non-zero status

    Examples:
      | declaration               | word         | meant        |
      | policy "OrderToInventory" | Folows       | Follows      |
      | command "order.AddItem"   | Emit         | Emits        |
      | event "order.ItemAdded"   | ComutesWith  | CommutesWith |

  @C-2285
  Scenario: A nested message that a field uses is the author's own, not a part of the declaration
    Given an aggregate component "OrderAggregate" owning aggregate "order" with command "order.AddItem"
    And "order.AddItem" has a field "line" whose type is its nested message "Line"
    When the protos are linted
    Then lint reports no error for "order.AddItem"

  @C-2286
  Scenario Outline: A part that a declaration cannot have, or that names what it does not take, fails generation
    Given <declaration>
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED naming "<message>" and "<type>"
    And lint exits with a non-zero status

    Examples:
      | declaration                                                                                                    | message                | type                               |
      | a policy "order.OrderToInventory" that has a Keeps                                                             | order.OrderToInventory | order.OrderToInventory.Keeps       |
      | an aggregate "order.OrderAggregate" whose Takes names the event "order.ItemAdded"                              | order.OrderAggregate   | order.ItemAdded                    |
      | an aggregate "order.CartAggregate" that takes "order.AddItem", which "order.OrderAggregate" takes              | order.CartAggregate    | order.AddItem                      |
      | an aggregate "order.CartAggregate" whose Keeps names "order.CartState", and "order.CartTotals" besides         | order.CartAggregate    | order.CartTotals                   |
      | a projector "order.OrderView" that has a Keeps                                                                 | order.OrderView        | order.OrderView.Keeps              |
      | a reactor "order.ShipmentBooker" that has a Keeps                                                              | order.ShipmentBooker   | order.ShipmentBooker.Keeps         |
      | an aggregate "order.OrderAggregate" that declares events for a fact "RecordAlarn", and takes none of that name | order.OrderAggregate   | order.OrderAggregate.RecordAlarn   |
      | an aggregate "order.OrderAggregate" that declares events for "order.RecordPayment", a fact of its own package  | order.OrderAggregate   | order.OrderAggregate.RecordPayment |

  @C-2452
  Scenario Outline: An aggregate that takes a fact any aggregate may take, and does not say which events it records for it, fails generation
    # Passed over in silence, the only way to have such an event would be to
    # name it falsely under a command.
    Given an aggregate "order.OrderAggregate" that takes "scheduler.RecordAlarm", a fact that any aggregate may take, and <says>
    When the protos are linted
    Then <outcome>

    Examples:
      | says                                 | outcome                                                                                                                                                             |
      | says nothing of its events           | lint reports an error with reason ANGZARR_REASON_FACT_EVENTS_UNDECLARED naming "order.OrderAggregate" and "scheduler.RecordAlarm", and exits with a non-zero status |
      | says that it records no event for it | lint reports no error for "order.OrderAggregate"                                                                                                                    |

  @C-0626
  Scenario: A refuses type from another aggregate fails generation
    # Another aggregate's message is in another package (decision 14.154),
    # so it is a refusal declared outside its aggregate's package
    # (decision 14.157).
    Given an aggregate component "WalletAggregate" owning aggregate "wallet" with command "wallet.HoldFunds"
    And an aggregate component "TableAggregate" owning aggregate "table" with message "table.SeatNotConfirmable"
    And a command "wallet.HoldFunds" of "WalletAggregate" whose refuses lists "table.SeatNotConfirmable"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE naming the refuses type "table.SeatNotConfirmable", its package "table" and its aggregate's package "wallet"
    And lint exits with a non-zero status

  @C-0855
  Scenario Outline: An event handler that follows no event fails generation
    # Its sources are derived from the events it names (decision 14.78), so
    # one naming none would react to nothing.
    Given <handler> that follows no event
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_EVENT_HANDLER_NO_EVENT naming "Idle"
    And lint exits with a non-zero status

    Examples:
      | handler              |
      | the policy "Idle"    |
      | the projector "Idle" |
      | the reactor "Idle"   |

  @C-1049
  Scenario Outline: A commuting event that is not one of its aggregate's own events fails generation
    # A window holds the stream's own events, so a pair names two of them.
    Given an aggregate component "OrderAggregate" owning aggregate "order" that emits "order.ItemAdded" and "order.OrderNoteAdded"
    And an aggregate component "PaymentAggregate" owning aggregate "payment" that emits "payment.PaymentCaptured"
    And the event "order.ItemAdded" declares it commutes with "<other>"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMMUTING_NOT_OWN_EVENT naming "order.ItemAdded" and its commuting event "<other>"
    And lint exits with a non-zero status

    Examples:
      | other                   |
      | payment.PaymentCaptured |
      | order.AddItem           |

  @C-0859
  Scenario Outline: A component name that is empty or ill-formed fails generation
    # component_name is the one required name: lower-case ASCII letters,
    # digits and "-", starting with a letter; no default (decision 14.87).
    Given an aggregate declared by "order.OrderAggregate" owning aggregate "order" whose component_name is <name>
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMPONENT_NAME_INVALID naming "order.OrderAggregate" and its component_name
    And lint exits with a non-zero status

    Examples:
      | name       |
      | empty      |
      | "Order"    |
      | "1-order"  |
      | "order_v2" |

  @C-1039
  Scenario: Two components of one application with one name fail generation
    # The name seeds derived ids and routing (decisions 14.87, 14.132). It
    # is refused under the key a runtime answers for a name registered
    # twice (decision 14.157).
    Given an aggregate declared by "order.OrderAggregate" whose component_name is "order"
    And a projector declared by "order.OrderView" whose component_name is "order"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_DUPLICATE_COMPONENT naming the component_name "order"
    And lint exits with a non-zero status

  @C-2270
  Scenario Outline: An aggregate's name that is empty or ill-formed fails generation
    # ASCII letters, digits, "-" and "_", starting with a letter.
    Given an aggregate declared by "order.OrderAggregate" owning the aggregate <name>
    When the protos are linted
    Then lint reports an error naming "order.OrderAggregate" and its aggregate's name
    And lint exits with a non-zero status

    Examples:
      | name         |
      | ""           |
      | "1-order"    |
      | "order.line" |
      | "order line" |

  @C-2271
  Scenario: A command's field marked as a part of an id fails generation
    # Only a fact is known by its fields; a command's caller gives its id.
    Given an aggregate component "OrderAggregate" owning aggregate "order" with command "order.AddItem"
    And the field "sku" of "order.AddItem" is marked as a part of an id
    When the protos are linted
    Then lint reports an error naming "order.AddItem" and its field "sku"
    And lint exits with a non-zero status

  @C-0865
  Scenario: A message carrying both (command) and (fact) fails generation
    # A message is a command or a fact, never both (decision 14.91).
    Given an aggregate component "WalletAggregate" owning aggregate "wallet"
    And the message "wallet.RecordFundsCredit" carries (command) and (fact)
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMMAND_AND_FACT naming "wallet.RecordFundsCredit" and both its options
    And lint exits with a non-zero status

  @C-1037
  Scenario: An event that two aggregates emit fails generation
    # An event has one owner (component-options.md §4).
    Given an aggregate component "OrderAggregate" owning aggregate "order" that emits "order.OrderPlaced"
    And an aggregate component "AuditAggregate" owning aggregate "audit" that emits "order.OrderPlaced"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_EVENT_FOLDED_TWICE naming "order.OrderPlaced" and its two aggregates "OrderAggregate" and "AuditAggregate"
    And lint exits with a non-zero status

  @C-1111
  Scenario Outline: A command, a fact or a refusal declared outside its aggregate's package fails generation
    # An aggregate's commands, facts and refusals are its own contract,
    # generated in its own package (decision 14.154). A fact that any aggregate
    # may take is outside it too: it names no event itself, and the aggregate
    # that takes it declares them (C-2452).
    Given an aggregate component "WalletAggregate" owning aggregate "wallet" in package "wallet"
    And <declared> in package "ledger"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE naming "ledger.<message>", its package "ledger" and its aggregate's package "wallet"
    And lint exits with a non-zero status

    Examples:
      | declared                                                                                   | message           |
      | "WalletAggregate" takes the command "ledger.HoldFunds",                                    | HoldFunds         |
      | "WalletAggregate" takes the fact "ledger.RecordDeposit", which emits an event of "wallet", | RecordDeposit     |
      | a command that "WalletAggregate" takes is refused with "ledger.InsufficientFunds",         | InsufficientFunds |

  @C-1259
  Scenario: A command declared in the package of an aggregate's state, not its marker's, fails generation
    # An aggregate's inputs are declared in its marker's package,
    # never its state's (decisions 14.154 and 14.170).
    Given an aggregate component "Wallet" owning aggregate "wallet" in package "wallet.v1" whose state is "wallet.state.v1.WalletState"
    And the command "wallet.state.v1.HoldFunds" of "Wallet" is declared in package "wallet.state.v1"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE naming "wallet.state.v1.HoldFunds", its package "wallet.state.v1" and its aggregate's package "wallet.v1"
    And lint exits with a non-zero status

  @root_field
  @C-1102
  Scenario Outline: A root field the generator cannot derive a root from fails generation
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory"
    And <declaration>
    When the handler interfaces are generated
    Then generation fails with reason ANGZARR_REASON_ROOT_FIELD_UNUSABLE naming the message and the field

    Examples:
      | declaration                                                                                        |
      | a command "inventory.ReserveStock" whose fields "sku" and "warehouse" are both marked (root)       |
      | a command "inventory.ReserveStock" whose int64 field "sku" is marked (root)                        |
      | a command "inventory.ReserveStock" whose repeated string field "skus" is marked (root)             |
      | a command "inventory.ReserveStock" whose string field "sku", a member of a oneof, is marked (root) |
      | an event "inventory.StockReserved" whose string field "sku" is marked (root)                       |

  # C-1070 (a commuting pair declared on one side only, refused) is retired:
  # one side declares it for both (C-1035).

  @GEN-ANSWER-001
  Rule: Generated code offers business logic only the answers declared for the message it is given; any other answer does not build in a language that is checked before it runs, and in any other language is the component's error when it is given

    A wrong answer is found as early as the language allows. The
    coordinator checks every answer in any case: AGG-DECIDE-003 and
    HANDLER-SEND-002. A handler that has streams deleted declares it by listing
    the delete in its sends, like any message.

  @C-1047
  Scenario: A command's refuses shapes its generated handler and its clients' answer
    # A refusal is an OK answer (decision 14.124); codegen emits a
    # per-command refusal union, so a client matches it exhaustively
    # (decision 14.132).
    Given an aggregate component "WalletAggregate" owning aggregate "wallet" with command "wallet.HoldFunds"
    And a command "wallet.HoldFunds" of "WalletAggregate" whose refuses lists "wallet.InsufficientFunds" and "wallet.WalletClosed"
    When the handler interfaces are generated
    Then the HoldFunds handler returns either its events or one of InsufficientFunds and WalletClosed, and any other answer does not compile
    And the generated client answer for HoldFunds is accepted, or refused with a choice of exactly InsufficientFunds and WalletClosed

  @C-0797
  Scenario Outline: A handler returns a list of the events declared for its message
    # Decision 14.75: there is no emits cardinality; a handling returns a
    # list of events, empty, one or many, in every language the generator
    # writes.
    Given an aggregate component "OrderAggregate" owning aggregate "order" with <input> "order.<message>" whose emits lists "order.OrderPlaced"
    When the handler interfaces are generated
    Then the <message> handler returns a list of the events that its emits lists, which may be empty
    And one that answers with "order.OrderClosed", another event of the component, does not compile

    Examples:
      | input   | message        |
      | command | PlaceOrder     |
      | fact    | RecordPayment  |

  @C-0876
  Scenario: A fact's handler has no way to refuse
    # A message made a fact where it was a command changes its handler with
    # it (decisions 14.91 and 14.110).
    Given an aggregate component "OrderAggregate" owning aggregate "order" with the fact "order.RecordItemDelivery"
    When the handler interfaces are generated
    Then the RecordItemDelivery handler returns a list of the events that its emits lists, or fails
    And one that answers with the refusal "order.ItemOutOfStock" does not compile

  @C-2453
  Scenario: An aggregate answers a fact that any aggregate may take with the events that it declares for it, and no other
    Given aggregates "order" and "payment", which each take "scheduler.RecordAlarm", a fact that any aggregate may take
    And "order" declares "order.OrderCancelled" for it, which no command or fact of its own emits, and "payment" declares "payment.PaymentExpired"
    When the handler interfaces are generated
    Then the RecordAlarm handler of "order" returns a list of OrderCancelled events, which may be empty
    And one that answers with "order.OrderPlaced", another event of "order", does not compile
    And the RecordAlarm handler of "payment" returns a list of PaymentExpired events, which may be empty

  # C-0648 and C-0864 (a handler returning Emit or FactEmit) are retired: a
  # handler answers its events, or for a command a refusal, and no more
  # (C-1047, C-0797, C-0876).

  @C-0877
  Scenario Outline: A message whose handler is routed as the other kind's fails generation
    # How a handler is routed, as a command or a fact handler, must agree
    # with its message's option (decision 14.110).
    Given an aggregate component "OrderAggregate" owning aggregate "order" with the message "order.<message>" carrying <option>
    And its handler is routed as a <kind> handler
    When the handler interfaces are generated
    Then generation fails with reason ANGZARR_REASON_HANDLER_KIND_MISMATCH naming "order.<message>", its option <option> and its handler's kind <kind>
    And generation exits with a non-zero status

    Examples:
      | message            | option    | kind    |
      | RecordItemDelivery | (fact)    | command |
      | AddItem            | (command) | fact    |

  @C-1048
  Scenario: An AGGREGATE_HANDLES command's handler is handed the window and answers only through it
    # Only authors who choose AGGREGATE_HANDLES see a Window; forgetting it
    # does not compile (decision 14.122).
    Given an aggregate component "OrderAggregate" owning aggregate "order" with command "order.AddItem" naming conflict mode AGGREGATE_HANDLES
    When the handler interfaces are generated
    Then the AddItem handler takes the window of events after the command's expected sequence
    And it can answer only through the window's resolve
    And the handlers of commands naming another mode take no window

  @C-1042
  Scenario Outline: A generated event handler has one refusal callback over exactly the answers its commands can bring back
    # Codegen narrows the callback from the sends (decision 14.126), so
    # matching is exhaustive with no hand-written bug branch.
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with commands "inventory.ReserveStock" and "inventory.ReleaseStock"
    And "inventory.ReserveStock" refuses with "inventory.OutOfStock" and "inventory.SkuUnknown"
    And "inventory.ReleaseStock" refuses with "inventory.StockNotHeld"
    And an aggregate component "OrderAggregate" owning aggregate "order" with fact "order.RecordStockUnavailable"
    And <handler> that follows "order.OrderPlaced"
    And its sends lists <sends>
    When the handler interfaces are generated
    Then "OrderToInventory" must implement one refusal callback taking the refused command and what came back
    And the refused command is a choice of exactly "inventory.ReserveStock"
    And what came back is a choice of exactly <choice>
    And the callback answers <compensation>, or a Bug, and cannot decline

    Examples:
      | handler                        | sends                                                       | choice                                            | compensation                                  |
      | the policy "OrderToInventory"  | "inventory.ReserveStock" only                               | "inventory.OutOfStock" and "inventory.SkuUnknown" | nothing                                       |
      | the reactor "OrderToInventory" | "inventory.ReserveStock" only                               | "inventory.OutOfStock" and "inventory.SkuUnknown" | nothing                                       |
      | the policy "OrderToInventory"  | "inventory.ReserveStock" and "order.RecordStockUnavailable" | "inventory.OutOfStock" and "inventory.SkuUnknown" | one "order.RecordStockUnavailable" or nothing |

  @C-0861
  Scenario Outline: A handler whose commands cannot be refused has no refusal callback
    # An empty refuses means the command cannot refuse (decision 14.95).
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with command "inventory.ReserveStock"
    And "inventory.ReserveStock" declares no refuses
    And an aggregate component "OrderAggregate" owning aggregate "order" that takes no fact
    And <handler> that follows "order.OrderPlaced" and whose sends lists "inventory.ReserveStock"
    When the protos are linted
    Then lint reports no error for "OrderToInventory"
    And "OrderToInventory" is generated without a refusal callback

    Examples:
      | handler                        |
      | the policy "OrderToInventory"  |
      | the reactor "OrderToInventory" |

  @C-1044
  Scenario Outline: A generated reaction can return only what the handler sends
    # The coordinator also refuses an unlisted output as an error of the
    # handler (ANGZARR_REASON_UNDECLARED_OUTPUT), for handlers not generated.
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with command "inventory.ReserveStock" and fact "inventory.RecordStockHoldRequest"
    And a policy "OrderToInventory" that follows "order.OrderPlaced"
    And its sends lists <sends>
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" returns a list of a choice of exactly <choice>
    And a reaction returning <other> does not compile

    Examples:
      | sends                                  | choice                                                                                   | other                                                    |
      | "inventory.ReserveStock" only          | "inventory.ReserveStock"                                                                 | "inventory.RecordStockHoldRequest", or a delete,         |
      | "inventory.ReserveStock" and a delete  | "inventory.ReserveStock" and a delete, whose stream is named by its aggregate and a root | "inventory.RecordStockHoldRequest"                       |

  @C-1078
  Scenario: A policy's sends may list its source's facts, which its reaction may answer, and to which its compensation is narrowed
    # A compensation goes to the stream whose event caused the command, so it
    # is a fact of the source aggregate, and the source's fact is in the
    # sends. A policy declares no destination (decision 14.180), so React may
    # send any of its sends too.
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with command "inventory.ReserveStock"
    And "inventory.ReserveStock" refuses with "inventory.OutOfStock"
    And an aggregate component "OrderAggregate" owning aggregate "order" with fact "order.RecordStockUnavailable"
    And a policy "OrderToInventory" that follows "order.OrderPlaced" and whose sends lists "inventory.ReserveStock" and "order.RecordStockUnavailable"
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" returns a list of a choice of exactly "inventory.ReserveStock" and "order.RecordStockUnavailable"
    And its refusal callback returns one "order.RecordStockUnavailable", or nothing, or a Bug, and names no target

  @C-0794
  Scenario Outline: A policy's generated code sends each output in the arm its destination declares
    # Decision 14.69: business code never picks the arm; the policy's
    # generated code reads the destination's option, (command) or (fact),
    # and fills Output's command or fact arm (decision 14.91), in every
    # language the generator writes (decision 14.73).
    Given an aggregate component "WalletAggregate" owning aggregate "wallet" that emits "wallet.FundsHeld"
    And an aggregate component "TableAggregate" owning aggregate "table" with input "table.<input>"
    And the message "table.<input>" carries <option>, and "TableAggregate" takes it
    And a policy "WalletToTable" that follows "wallet.FundsHeld" and whose sends lists "table.<input>"
    When the handler interfaces are generated
    Then the reaction of "WalletToTable" to "wallet.FundsHeld" may return "table.<input>"
    And the generated code of "WalletToTable" sends "table.<input>" in the Output's <arm> arm

    Examples:
      | input             | option    | arm     |
      | ConfirmSeat       | (command) | command |
      | RecordSeatFunding | (fact)    | fact    |

  @parked
  @C-2143
  Scenario Outline: In a language that is not checked before it runs, a wrong answer is the component's error when it is given
    Given a component written in <language>, <component>
    When it is given <message>, and its business logic <answer>
    Then that is the component's error, a permanent failure, and names the component and what is wrong with the answer
    And nothing is recorded or sent for it

    Examples:
      | language | component                                                               | message                   | answer                                           |
      | Python   | an aggregate "order", whose AddItem lists ItemAdded in its emits        | an AddItem command        | answers an OrderClosed event                     |
      | Python   | an aggregate "order", whose AddItem lists ItemAdded in its emits        | an AddItem command        | ends without giving an answer                    |
      | Python   | an aggregate "order", which takes the fact RecordItemDelivery           | a RecordItemDelivery fact | answers with a refusal                           |
      | Python   | a policy "OrderToInventory", whose sends lists "inventory.ReserveStock" | an OrderPlaced event      | answers with an "inventory.ReleaseStock" command |

  @GEN-ANSWER-002
  Rule: A component without a function for each message it is declared to take, for each event that it records, for a refusal of a command it sends, or, in a reactor not declared idempotent, for "is this already done?" does not build, or, in a language not checked before it runs, does not start

    Found any later, the first message finds it. Who sends only commands
    that declare no refusal needs no function for one (C-0861).

  @C-2141
  Scenario Outline: A component that leaves out a function it needs does not build, or does not start
    Given <component>, written in <language>, whose author wrote every function but the one for <missing>
    When its author <tries>
    Then that fails, naming the component and <missing>

    Examples:
      | component                                                                                    | language | missing                                    | tries     |
      | an aggregate "order" that takes the command AddItem                                          | Rust     | AddItem                                    | builds it |
      | an aggregate "order" that takes the fact RecordItemDelivery                                  | Rust     | RecordItemDelivery                         | builds it |
      | an aggregate "order" whose AddItem lists ItemAdded in its emits                              | Rust     | bringing its state up to date by ItemAdded | builds it |
      | a projector "OrderSummary" that names the event OrderPlaced                                  | Rust     | OrderPlaced                                | builds it |
      | a policy "OrderToInventory" whose sends lists the command ReserveStock, which can be refused | Rust     | a refused command                          | builds it |
      | a reactor "ShipmentBooker" that is not declared idempotent                                   | Rust     | whether its act was already done           | builds it |

    @parked
    Examples:
      | component                                                                                       | language | missing                                          | tries     |
      | an aggregate "order" that takes the command AddItem                                             | Python   | AddItem                                          | starts it |
      | an aggregate "order" whose AddItem lists ItemAdded in its emits                                 | Python   | bringing its state up to date by ItemAdded       | starts it |
      | a policy "OrderToInventory" whose sends lists the command ReserveStock, which can be refused    | Python   | a refused command                                | starts it |
      | a reactor "ShipmentBooker" that is not declared idempotent                                      | Python   | whether its act was already done                 | starts it |
      | an aggregate "order" that takes the fact RecordItemDelivery                                     | Python   | RecordItemDelivery                               | starts it |
      | a projector "OrderSummary" that names the event OrderPlaced                                     | Python   | OrderPlaced                                      | starts it |
      | a reactor "ShipmentBooker" that follows OrderPlaced and OrderConfirmed, not declared idempotent | Python   | whether its act for OrderPlaced was already done | starts it |

    Examples:
      | component                                                                                       | language | missing                                                | tries     |
      | a reactor "ShipmentBooker" that follows OrderPlaced and OrderConfirmed, not declared idempotent | Rust     | whether its act for OrderPlaced was already done       | builds it |
      | a reactor "ShipmentBooker" whose command can be refused, not declared idempotent                | Rust     | whether its act for a refused command was already done | builds it |

  @C-2142
  Scenario Outline: A component is not asked for a function that nothing would call, or that its author may leave out
    Given <component>, whose author wrote no function for <function>
    When its author builds it
    Then it builds

    Examples:
      | component                                                                          | function                                      |
      | a policy "OrderToInventory" whose sends lists only the fact RecordStockHoldRequest | a refused command                             |
      | a reactor "ShipmentBooker" that is declared idempotent                             | whether its act was already done              |
      | a reactor "ShipmentBooker" that is not declared idempotent                         | whether its act for a delete was already done |
      | a reactor "ShipmentBooker" that is not declared idempotent                         | whether its act for an end was already done   |

  @GEN-ANSWER-003
  Rule: An unwritten answer to a delete or an end fails as unimplemented, and leaves a dead letter until it is written

    Passed over in silence, a handler would keep what was deleted, and nobody
    would know. A handler that has nothing to do says so in one line. What
    a handler that did write one is given: HANDLER-DELETE-001 and
    HANDLER-END-001.

  @C-2144
  Scenario Outline: A handler whose author wrote nothing for a delete or an end fails on it until it is written
    Given <handler> of aggregate "order", whose author wrote nothing for a stream's <over>
    And it has handled every event of order "order-1"
    When order "order-1" is <so>
    Then it fails UNIMPLEMENTED, once, a dead letter holds the <over>, and an alert is raised
    And it is handed the next event that order "order-2" records
    When its author has written the answer, and the dead letter is put back
    Then the <over> counts as handled, and the dead letter has left the DLQ

    Examples:
      | handler                       | over   | so      |
      | the projector "OrderSummary"  | delete | deleted |
      | the policy "OrderToInventory" | delete | deleted |
      | the reactor "ShipmentBooker"  | delete | deleted |
      | the projector "OrderSummary"  | end    | ended   |
      | the policy "OrderToInventory" | end    | ended   |
      | the reactor "ShipmentBooker"  | end    | ended   |

  @GEN-ADDRESS-001
  Rule: A message goes to the stream named by the field marked in its definition, and is refused if that field is empty; where none is marked, generated code asks for a root of the target's aggregate, or, for a fact that any aggregate may take, for the aggregate too; a root of another aggregate does not build, or, in a language not checked before it runs, is refused when it is given

    A wrong root sends the message into another stream, and nothing about it
    looks wrong.

  @root_field
  @C-1100
  Scenario: An output whose type marks a root field is sent with no root: its root is derived from the field
    # The owner's ruling R9 (2026-12-10): rooted_by lives in the proto, as
    # the (root) field option, so the generator can type roots. A natural
    # key names its stream by compute_root under the type's aggregate.
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with command "inventory.ReserveStock"
    And "inventory.ReserveStock"'s string field "sku" is marked (root)
    And a policy "OrderToInventory" that follows "order.OrderPlaced" and whose sends lists "inventory.ReserveStock"
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" sends a ReserveStock with no root argument
    And the generated code addresses it to the root compute_root("inventory", its sku)

  @root_field
  @C-1101
  Scenario Outline: An output whose type marks no root field takes a typed root of its aggregate, never bytes
    # A root names a stream of one aggregate; a typed root cannot be
    # handed to another aggregate's output.
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with <input> "inventory.<message>" marking no root field
    And a policy "OrderToInventory" that follows "order.OrderPlaced" and whose sends lists "inventory.<message>"
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" sends a <message> with a root of the "inventory" aggregate's root type
    And the root type is built from a UUID or from a natural key under "inventory"
    And sending it with another aggregate's root, or with raw bytes, does not compile

    Examples:
      | input   | message                |
      | command | ReleaseStock           |
      | fact    | RecordStockHoldRequest |

  @root_field
  @C-2145
  Scenario Outline: A message whose marked field is empty is refused, and reaches no stream
    # Every empty key would otherwise name one and the same stream.
    Given an aggregate component "InventoryAggregate" owning aggregate "inventory" with command "inventory.ReserveStock", whose <type> field "sku" is marked (root)
    When <sender> sends a ReserveStock whose sku is empty
    Then <refused>, naming "inventory.ReserveStock" and its field "sku"
    And nothing is recorded on any stream of "inventory"

    Examples:
      | type               | sender                                              | refused                                                                                                                  |
      | string             | a caller of the generated client                    | the caller is refused INVALID_ARGUMENT with reason ANGZARR_REASON_ROOT_FIELD_EMPTY                                       |
      | io.angzarr.v1.UUID | a caller of the generated client                    | the caller is refused INVALID_ARGUMENT with reason ANGZARR_REASON_ROOT_FIELD_EMPTY                                       |
      | string             | a policy "OrderToInventory", answering OrderPlaced, | that is the policy's error, under reason ANGZARR_REASON_ROOT_FIELD_EMPTY, and a dead letter holds the OrderPlaced event  |
      | string             | a reactor "ShipmentBooker", answering OrderPlaced,  | that is the reactor's error, under reason ANGZARR_REASON_ROOT_FIELD_EMPTY, and a dead letter holds the OrderPlaced event |

  @root_field
  @C-2146
  Scenario: A fact that any aggregate may take is sent with its aggregate and a root
    Given a fact "scheduler.RecordAlarm" that any aggregate may take, which aggregates "order" and "payment" each list among their facts, and "inventory" does not
    And a policy whose sends lists it
    When the handler interfaces are generated
    Then the policy's reaction names an aggregate and a root of it for each RecordAlarm that it sends
    And one sent for a stream of "order" and one sent for a stream of "payment" are each recorded there, by whichever of its own events the aggregate answers it with
    And one sent for a stream of "inventory" is recorded nowhere: an alert names it, no dead letter is kept, and the event that led to it counts as handled

  @root_field
  @parked
  @C-2147
  Scenario Outline: In a language that is not checked before it runs, a root of another aggregate is refused when it is given
    Given an aggregate "inventory" whose command ReleaseStock marks no root field, and <sender>, written in <language>
    When it gives a ReleaseStock <root>
    Then that is refused there and then, naming ReleaseStock and the aggregate "inventory"
    And nothing is sent

    Examples:
      | language | sender                           | root                            |
      | Python   | a policy whose sends lists it    | a root of the aggregate "order" |
      | Python   | a caller of the generated client | a root of the aggregate "order" |
      | Python   | a caller of the generated client | no root                         |
