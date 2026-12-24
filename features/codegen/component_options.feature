Feature: Component declarations - lint warnings and errors
  angzarr-cli reads the component options from compiled descriptors, lints
  the declarations across the whole proto tree, and generates per-component
  handler interfaces and dispatch tables (docs/design/component-options.md).
  A component is declared on its anchor message by
  (io.angzarr.v1.component): its one required component_name and a kind
  oneof, aggregate { aggregate, state }, process_manager { aggregate, starting_types,
  sends }, policy { sends } or projector {} (decisions
  14.78, 14.87, 14.126, 14.170, 14.180). An event handler's sources (a policy's, a process
  manager's, a projector's) are never declared: they are derived from the
  events its (event) entries name, from one aggregate or several (decision
  14.118). A command carries (command), a fact its own option (fact), never
  both (decision 14.91); both belong to an aggregate, since a process
  manager takes events only. A command names its conflict mode, and an
  event the events it commutes with (decision 14.122). These scenarios pin what `angzarr lint` reports: cross-component
  warnings for declarations that compile but are unlikely to work (a
  warning leaves the exit status unaffected), and errors for declarations
  the contract forbids, which are the generator's own failures (an error
  fails the run; component-options.md §14), each under its reason key, as
  every misconfiguration is (decision 14.157).

  @C-0514
  Scenario: A command emitting an event its aggregate has no applier for is a lint warning
    Given an aggregate component "OrderState" owning aggregate "order"
    And a command "order.ShipOrder" for "OrderState" whose (command).emits lists "order.OrderShipped"
    And no (event) entry for "order.OrderShipped" names "OrderState"
    When the protos are linted
    Then lint reports warning ANZ100 naming command "order.ShipOrder" and event "order.OrderShipped"
    And lint exits with status 0

  # C-0515 (a policy whose output aggregate no aggregate component owns,
  # warned ANZ101) is retired: a policy declares no output aggregate
  # (decision 14.180), and a sends entry naming no aggregate's command or
  # fact fails generation (C-1043). Its id is never reused.

  @C-0516
  Scenario: A policy whose derived source no aggregate produces is a lint warning
    # Its source is derived from the events it names (decision 14.78); an
    # event whose owner is outside the descriptor set names its aggregate by
    # the (event) entry's override.
    Given an aggregate component "InventoryState" owning aggregate "inventory"
    And a policy "Fulfillment"
    And an (event) entry for "order.OrderPlaced" naming "Fulfillment" with the aggregate override "order"
    And no component in the descriptor set folds "order.OrderPlaced"
    When the protos are linted
    Then lint reports warning ANZ102 naming "Fulfillment" and source aggregate "order"
    And lint exits with status 0

  @C-1036
  Scenario: A process manager naming another aggregate's event handles it, and that aggregate is one of its sources
    # A process manager is an event handler with its own stream (decision
    # 14.118): another aggregate's event is its trigger, its own events are
    # folded into its state.
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And a process manager "Fulfillment" owning aggregate "fulfillment" that folds "fulfillment.FulfillmentStarted"
    And an (event) entry for "order.OrderPlaced" naming "Fulfillment"
    When the handler interfaces are generated
    Then "Fulfillment" has a handler for "order.OrderPlaced" and an applier for "fulfillment.FulfillmentStarted"
    And its descriptor's input_aggregates are "order"

  @C-1037
  Scenario: An event folded by two aggregates fails generation
    # An event has one owner (component-options.md §4).
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And an aggregate component "AuditState" owning aggregate "audit" that folds "order.OrderPlaced"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_EVENT_FOLDED_TWICE naming "order.OrderPlaced" and its two stateful consumers "OrderState" and "AuditState"
    And lint exits with a non-zero status

  @C-0517
  Scenario: An aggregate declaring no inputs or events is a lint warning
    # An event handler naming no event fails generation instead (C-0855).
    Given an aggregate component "Idle" owning aggregate "idle" that no (command), (fact) or (event) entry names
    When the protos are linted
    Then lint reports warning ANZ103 naming "Idle"
    And lint exits with status 0

  @C-0855
  Scenario Outline: An event handler naming no event fails generation
    # Its sources are derived from the events it names (decision 14.78), so
    # one naming none would react to nothing.
    Given <kind> "Idle" that no (event) entry names
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_EVENT_HANDLER_NO_EVENT naming "Idle": it names no event
    And lint exits with a non-zero status

    Examples:
      | kind                                             |
      | a policy                                         |
      | a projector                                      |
      | a process manager owning aggregate "fulfillment" |

  @C-1038
  Scenario: A process manager whose events come from several aggregates has each as a source
    # A process manager or a projector may follow several aggregates; a
    # policy and a reactor follow one.
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And an aggregate component "PaymentState" owning aggregate "payment" that folds "payment.PaymentCaptured"
    And a process manager "Fulfillment" owning aggregate "fulfillment", its starting_types "order.OrderPlaced"
    And (event) entries naming "Fulfillment" for "order.OrderPlaced" and "payment.PaymentCaptured"
    When the protos are linted
    Then lint reports no error for "Fulfillment"
    And its descriptor's input_aggregates are "order" and "payment"

  @C-0857
  Scenario: An aggregate override on an event whose owner is in the set fails generation
    # EventConsumer.aggregate is an override only, for an owner outside the
    # descriptor set (decision 14.78).
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And a policy "Fulfillment"
    And an (event) entry for "order.OrderPlaced" naming "Fulfillment" with the aggregate override "order"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_OVERRIDE_ON_OWNED_EVENT naming "order.OrderPlaced" and the override on its entry for "Fulfillment"
    And lint exits with a non-zero status

  @C-0858
  Scenario: A consumer outside the generated set is skipped with a warning naming it
    # A reference, not an error (decision 14.50), but warned by name
    # (decision 14.99): cross-aggregate references, which generally should not
    # exist, are flagged so they get checked.
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And an (event) entry for "order.OrderPlaced" naming the component "shipping.ShippingPolicy"
    And no message "shipping.ShippingPolicy" is in the descriptor set being generated
    When the protos are generated
    Then generation warns that consumer "shipping.ShippingPolicy" of "order.OrderPlaced" is outside this generation and was skipped
    And no handler is generated for that entry
    And generation exits with status 0

  # C-0582 (a policy declaring no destination aggregate, refused) is
  # retired: a policy declares none (decision 14.180). Its id is never
  # reused.

  @C-0859
  Scenario Outline: A component name that is empty or ill-formed fails generation
    # component_name is the one required name: lower-case ASCII letters,
    # digits and "-", starting with a letter; no default (decision 14.87).
    Given an aggregate anchored on "order.OrderState" owning aggregate "order" whose component_name is <name>
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMPONENT_NAME_INVALID naming "order.OrderState" and its component_name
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
    Given an aggregate anchored on "order.OrderState" whose component_name is "order"
    And a projector anchored on "order.OrderView" whose component_name is "order"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_DUPLICATE_COMPONENT naming the component_name "order"
    And lint exits with a non-zero status

  @C-0611
  Scenario: A process manager listing no starting types is a generator warning
    # It could never start an instance (component-options.md §9).
    Given a process manager "Fulfillment" owning aggregate "fulfillment"
    And "Fulfillment" declares no starting_types
    When the protos are linted
    Then lint reports a warning naming "Fulfillment" and its empty starting_types
    And lint exits with status 0

  @C-1040
  Scenario: A starting type that is not an event the process manager handles fails generation
    # A process manager takes events only (decision 14.118), so it starts
    # from one.
    Given a process manager "Fulfillment" owning aggregate "fulfillment" whose (event) entries name "order.OrderPlaced"
    And an aggregate component "OrderState" owning aggregate "order" with command "order.PlaceOrder"
    And "Fulfillment" declares starting_types "order.PlaceOrder"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_STARTING_TYPE_NOT_HANDLED naming "Fulfillment" and its starting type "order.PlaceOrder"
    And lint exits with a non-zero status

  @C-1041
  Scenario Outline: A command or a fact naming a process manager fails generation
    # A process manager takes events only (decision 14.118).
    Given a process manager "Fulfillment" owning aggregate "fulfillment"
    And the message "fulfillment.<message>" carries <option> naming "Fulfillment"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_INPUT_FOR_PROCESS_MANAGER naming "fulfillment.<message>" and "Fulfillment": a process manager takes no <kind>
    And lint exits with a non-zero status

    Examples:
      | message                | option    | kind    |
      | StartFulfillment       | (command) | command |
      | RecordStockReservation | (fact)    | fact    |

  @C-1111
  Scenario Outline: A command, a fact or a refusal declared outside its aggregate's package fails generation
    # An aggregate's commands, facts and refusals are its own contract,
    # generated in its own package (decision 14.154).
    Given an aggregate component "WalletState" owning aggregate "wallet" in package "wallet"
    And the <kind> "ledger.<message>" of "WalletState" is declared in package "ledger"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE naming "ledger.<message>", its package "ledger" and its aggregate's package "wallet"
    And lint exits with a non-zero status

    Examples:
      | kind    | message           |
      | command | HoldFunds         |
      | fact    | RecordDeposit     |
      | refusal | InsufficientFunds |

  @C-1257
  Scenario: An aggregate anchored on a marker takes its state from another package
    # The marker anchors the aggregate and its inputs; the state it names
    # may be versioned in a package of its own whenever its fold changes,
    # without versioning the inputs (decision 14.170).
    Given an aggregate component "Wallet" owning aggregate "wallet" in package "wallet.v1" whose state is "wallet.state.v1.WalletState"
    And the command "wallet.v1.HoldFunds" of "Wallet" is declared in package "wallet.v1"
    When the component's descriptor is generated
    Then its aggregate arm carries aggregate "wallet" and state type_name "wallet.state.v1.WalletState"

  @C-1258
  Scenario: An aggregate whose declared state names no message fails generation
    # The state is a type reference, resolved as every other is (decision
    # 14.170; component-options.md section 2).
    Given an aggregate component "Wallet" owning aggregate "wallet" in package "wallet.v1" whose state is "wallet.state.v1.WalletState"
    And no message "wallet.state.v1.WalletState" is declared
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED naming "wallet.state.v1.WalletState" and the component "Wallet"
    And lint exits with a non-zero status

  @C-1259
  Scenario: A command declared in the package of an aggregate's state, not its anchor's, fails generation
    # An aggregate's inputs are declared in its anchor's package, the
    # marker's, never its state's (decisions 14.154 and 14.170).
    Given an aggregate component "Wallet" owning aggregate "wallet" in package "wallet.v1" whose state is "wallet.state.v1.WalletState"
    And the command "wallet.state.v1.HoldFunds" of "Wallet" is declared in package "wallet.state.v1"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE naming "wallet.state.v1.HoldFunds", its package "wallet.state.v1" and its aggregate's package "wallet.v1"
    And lint exits with a non-zero status

  @C-0879
  Scenario: A policy naming an event that no component folds and no override covers fails generation
    # Section 4 of component-options.md: an event's owner is the aggregate
    # or process manager that folds it; with none in the set and no
    # EventConsumer.aggregate override, the policy's source is unknown.
    Given a policy "Fulfillment"
    And an (event) entry for "order.OrderPlaced" naming "Fulfillment"
    And no aggregate or process manager folds "order.OrderPlaced"
    And the entry for "Fulfillment" has no aggregate override
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_EVENT_SOURCE_UNKNOWN naming "Fulfillment" and the event "order.OrderPlaced": it has no owner
    And lint exits with a non-zero status

  @C-1042
  Scenario Outline: A generated event handler has one refusal callback over exactly the answers its commands can bring back
    # Codegen narrows the callback from the sends (decision 14.126), so
    # matching is exhaustive with no hand-written bug branch. A reactor
    # may also be told that its target has moved; a policy never states
    # the sequence that could (decision 14.196).
    Given an aggregate component "InventoryState" owning aggregate "inventory" with commands "inventory.ReserveStock" and "inventory.ReleaseStock"
    And "inventory.ReserveStock" refuses with "inventory.OutOfStock" and "inventory.SkuUnknown"
    And "inventory.ReleaseStock" refuses with "inventory.StockNotHeld"
    And an aggregate component "OrderState" owning aggregate "order" with fact "order.RecordStockUnavailable"
    And a <kind> "OrderToInventory" whose (event) entries name "order.OrderPlaced"
    And its sends lists "inventory.ReserveStock" only
    When the handler interfaces are generated
    Then "OrderToInventory" must implement one refusal callback taking the refused command and what came back
    And the refused command is a choice of exactly "inventory.ReserveStock"
    And what came back is a choice of exactly <choice>
    And the callback answers a list of a choice of exactly its sends types and the purge meta-event, or a Bug, and cannot decline

    Examples:
      | kind    | choice                                                                    |
      | policy  | "inventory.OutOfStock" and "inventory.SkuUnknown"                         |
      | reactor | "inventory.OutOfStock", "inventory.SkuUnknown" and "the target has moved" |

  @C-1043
  Scenario Outline: A sends entry that names no command or fact of an aggregate fails generation
    Given an aggregate component "InventoryState" owning aggregate "inventory" with command "inventory.ReserveStock"
    And an aggregate component "PaymentState" owning aggregate "payment" with command "payment.Charge"
    And a policy "OrderToInventory" whose (event) entries name "order.OrderPlaced"
    And its sends lists "<type>"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_SENDS_NOT_INPUT naming "OrderToInventory" and its sends entry "<type>"
    And lint exits with a non-zero status

    Examples:
      | type                    |
      | inventory.NoSuchCommand |
      | payment.NoSuchFact      |

  @C-1044
  Scenario: A generated reaction can return only what the handler sends
    # The coordinator also refuses an unlisted output as a bug
    # (ANGZARR_REASON_UNDECLARED_OUTPUT), for handlers not generated. The
    # purge meta-event is listed in no sends, and any handler that sends
    # may send it (decision 14.174); its typed root names the aggregate.
    Given an aggregate component "InventoryState" owning aggregate "inventory" with command "inventory.ReserveStock" and fact "inventory.RecordStockHoldRequest"
    And a policy "OrderToInventory" whose (event) entries name "order.OrderPlaced"
    And its sends lists "inventory.ReserveStock" only
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" returns a list of a choice of exactly "inventory.ReserveStock" and the purge meta-event under a typed root
    And a reaction returning "inventory.RecordStockHoldRequest" does not compile

  @C-1045
  Scenario: The component graph built from sends and subscriptions warns on a cycle
    # Cycles are found at generation, not at run time (decision 14.126); a
    # warning, since a game loop is a legitimate cycle.
    Given an aggregate component "TableState" owning aggregate "table" with command "table.DealNext" that emits "table.HandDealt"
    And a policy "table-loop" whose (event) entries name "table.HandDealt" and whose sends lists "table.DealNext"
    When the protos are linted
    Then lint reports a warning naming the cycle "table.HandDealt" -> "table-loop" -> "table.DealNext" -> "table.HandDealt"
    And lint exits with status 0

  @C-0861
  Scenario Outline: A sent command that cannot refuse adds no refusal to what the callback takes
    # An empty refuses means the command cannot refuse (decision 14.95). A
    # reactor's target may still have moved past the sequence it stated; a
    # policy states none, so nothing can come back to it (decision 14.196).
    Given an aggregate component "InventoryState" owning aggregate "inventory" with command "inventory.ReserveStock"
    And "inventory.ReserveStock" declares no refuses
    And an aggregate component "OrderState" owning aggregate "order" that takes no fact
    And a <kind> "OrderToInventory" whose (event) entries name "order.OrderPlaced" and whose sends lists "inventory.ReserveStock"
    When the protos are linted
    Then lint reports no error for "OrderToInventory"
    And "OrderToInventory" is generated with <callback>

    Examples:
      | kind    | callback                                                                 |
      | policy  | no refusal callback                                                      |
      | reactor | one required refusal callback, its choice exactly "the target has moved" |

  @C-1046
  Scenario: A command that cannot refuse is a generator warning
    # A warning, not an error: an explicit-sequence "set" command is
    # legitimate (decision 14.132).
    Given an aggregate component "OrderState" owning aggregate "order" with command "order.SetNote"
    And "order.SetNote" declares no refuses
    When the protos are linted
    Then lint reports a warning naming "order.SetNote": never refused, should this be a fact?
    And lint exits with status 0

  @C-1047
  Scenario: A command's refuses shapes its generated handler and its clients' answer
    # A refusal is an OK answer (decision 14.124); codegen emits a
    # per-command refusal union, so a client matches it exhaustively
    # (decision 14.132).
    Given an aggregate component "WalletState" owning aggregate "wallet" with command "wallet.HoldFunds"
    And a command "wallet.HoldFunds" for "WalletState" whose (command).refuses lists "wallet.InsufficientFunds" and "wallet.WalletClosed"
    When the handler interfaces are generated
    Then the HoldFunds handler returns either its events or one of InsufficientFunds and WalletClosed
    And the generated client answer for HoldFunds is accepted, or refused with a choice of exactly InsufficientFunds and WalletClosed

  @C-1048
  Scenario: An AGGREGATE_HANDLES command's handler is handed the window and answers only through it
    # Only authors who choose AGGREGATE_HANDLES see a Window; forgetting it
    # does not compile (decision 14.122).
    Given an aggregate component "OrderState" owning aggregate "order" with command "order.AddItem" naming conflict mode AGGREGATE_HANDLES
    When the handler interfaces are generated
    Then the AddItem handler takes the window of events after the command's expected sequence
    And it can answer only through the window's resolve
    And the handlers of commands naming another mode take no window

  @C-1049
  Scenario Outline: A commuting event that is not one of its aggregate's own events fails generation
    # A window holds the stream's own events, so a pair names two of them.
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.ItemAdded" and "order.OrderNoteAdded"
    And an aggregate component "PaymentState" owning aggregate "payment" that folds "payment.PaymentCaptured"
    And the event "order.ItemAdded" declares it commutes with "<other>"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMMUTING_NOT_OWN_EVENT naming "order.ItemAdded" and its commuting event "<other>"
    And lint exits with a non-zero status

    Examples:
      | other                   |
      | payment.PaymentCaptured |
      | order.NoSuchEvent       |

  @C-1070
  Scenario: A commuting pair declared on one side only fails generation, naming the declaration to add
    # Both sides must declare a pair (the owner's ruling Q8, 2026-12-09):
    # commuting is symmetric, so a one-sided pair is a slip.
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.ItemAdded" and "order.OrderNoteAdded"
    And the event "order.ItemAdded" declares it commutes with "order.OrderNoteAdded"
    And the event "order.OrderNoteAdded" declares no commuting event
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMMUTING_ONE_SIDED naming "order.ItemAdded" and "order.OrderNoteAdded": the pair is declared on one side only
    And the error gives the declaration to add to "order.OrderNoteAdded": option (io.angzarr.v1.commutes_with) = "order.ItemAdded";
    And lint exits with a non-zero status

  @C-1050
  Scenario: A commuting event declared on a process manager's event fails generation
    # Conflict modes are an aggregate's only (decision 14.122).
    Given a process manager "Fulfillment" owning aggregate "fulfillment" that folds "fulfillment.FulfillmentStarted" and "fulfillment.StockReserved"
    And the event "fulfillment.FulfillmentStarted" declares it commutes with "fulfillment.StockReserved"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMMUTING_ON_PROCESS_MANAGER naming "fulfillment.FulfillmentStarted" and "Fulfillment": conflict modes are an aggregate's
    And lint exits with a non-zero status

  @C-0626
  Scenario: A refuses type from another aggregate fails generation
    # Another aggregate's message is in another package (decision 14.154),
    # so it is a refusal declared outside its aggregate's package
    # (decision 14.157).
    Given an aggregate component "WalletState" owning aggregate "wallet" with command "wallet.HoldFunds"
    And an aggregate component "TableState" owning aggregate "table" with message "table.SeatNotConfirmable"
    And a command "wallet.HoldFunds" for "WalletState" whose (command).refuses lists "table.SeatNotConfirmable"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE naming the refuses type "table.SeatNotConfirmable", its package "table" and its aggregate's package "wallet"
    And lint exits with a non-zero status

  @C-0627
  Scenario: A refuses type that does not resolve fails generation
    Given an aggregate component "WalletState" owning aggregate "wallet" with command "wallet.HoldFunds"
    And a command "wallet.HoldFunds" for "WalletState" whose (command).refuses lists "wallet.NoSuchRefusal"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED naming "wallet.HoldFunds" and the unresolved refuses type "wallet.NoSuchRefusal"
    And lint exits with a non-zero status

  @C-0648
  Scenario Outline: The message's option, command or fact, shapes how its handler is routed and its signature
    # The message's option says what its handler is (decision 14.110): a
    # command's handler is routed as a command handler, returns Emit and
    # may refuse; a fact's is routed as a fact handler, returns FactEmit
    # and fails only with a Bug (decisions 14.91, 14.95).
    Given an aggregate component "WalletState" owning aggregate "wallet" with input "wallet.<input>"
    And the message "wallet.<input>" carries <option> naming "WalletState"
    When angzarr-cli scaffolds the component
    Then its handler for "wallet.<input>" is routed as a <kind> handler
    And its generated signature returns <returns>

    Examples:
      | input             | option    | kind    | returns                         |
      | HoldFunds         | (command) | command | Result<Emit<Self>, Refuses<..>> |
      | RecordFundsCredit | (fact)    | fact    | Result<FactEmit<Self>, Bug>     |

  @C-0864
  Scenario: Converting a message from a command to a fact changes its option, how its handler is routed and its signature
    # Decision 14.110: how the handler is routed and what it returns
    # follow the option. The conversion is a change of meaning (decision 14.121): its
    # senders change verb, from Handle to Record.
    Given an aggregate component "WalletState" owning aggregate "wallet" with input "wallet.CreditFunds" carrying (command)
    When "wallet.CreditFunds"'s option is changed to (fact) with the same component and emits
    And the handler interfaces are generated again
    Then its handler is routed as a fact handler
    And its generated signature returns Result<FactEmit<Self>, Bug>

  @C-0865
  Scenario: A message carrying both (command) and (fact) fails generation
    # A message is a command or a fact, never both (decision 14.91).
    Given an aggregate component "WalletState" owning aggregate "wallet"
    And the message "wallet.RecordFundsCredit" carries (command) and (fact) naming "WalletState"
    When the protos are linted
    Then lint reports an error with reason ANGZARR_REASON_COMMAND_AND_FACT naming "wallet.RecordFundsCredit" and both its options
    And lint exits with a non-zero status

  @C-0876
  Scenario: A fact handler's step cannot return a refusal
    # FactEmit's failure type is Bug, which holds no refusal, no typed
    # refusal and no re-run (decision 14.110): the mistake is a failure to
    # generate or compile, never a runtime answer.
    Given an aggregate component "OrderState" owning aggregate "order" with the fact "order.RecordItemDelivery"
    And its handler, routed as a fact handler, has a step returning the refusal object "order.ItemOutOfStock"
    When the handler is generated and compiled
    Then it fails: a fact handler's failure type is Bug, which cannot hold the refusal "order.ItemOutOfStock"

  @C-0877
  Scenario Outline: A message whose handler is routed as the other kind's fails generation
    # How a handler is routed, as a command or a fact handler, must agree
    # with its message's option (decision 14.110).
    Given an aggregate component "OrderState" owning aggregate "order" with the message "order.<message>" carrying <option> naming "OrderState"
    And its handler is routed as a <kind> handler
    When the handler interfaces are generated
    Then generation fails with reason ANGZARR_REASON_HANDLER_KIND_MISMATCH naming "order.<message>", its option <option> and its handler's kind <kind>
    And generation exits with a non-zero status

    Examples:
      | message            | option    | kind    |
      | RecordItemDelivery | (fact)    | command |
      | AddItem            | (command) | fact    |

  @C-0794
  Scenario Outline: A policy's generated code sends each output in the arm its destination declares
    # Decision 14.69: business code never picks the arm; the policy's
    # generated code reads the destination's option, (command) or (fact),
    # and fills Output's command or fact arm (decision 14.91), in every
    # language the generator writes (decision 14.73).
    Given an aggregate component "WalletState" owning aggregate "wallet" that folds "wallet.FundsHeld"
    And an aggregate component "TableState" owning aggregate "table" with input "table.<input>"
    And the message "table.<input>" carries <option> naming "TableState"
    And a policy "WalletToTable" whose (event) entries name "wallet.FundsHeld" and whose sends lists "table.<input>"
    When the handler interfaces are generated
    Then the reaction of "WalletToTable" to "wallet.FundsHeld" may return "table.<input>"
    And the generated code of "WalletToTable" sends "table.<input>" in the Output's <arm> arm

    Examples:
      | input             | option    | arm     |
      | ConfirmSeat       | (command) | command |
      | RecordSeatFunding | (fact)    | fact    |

  @C-0797
  Scenario Outline: A handler returns a list of its component's events
    # Decision 14.75: there is no emits cardinality; a handling returns a
    # list of events, empty, one or many, in every language the generator
    # writes.
    Given an aggregate component "OrderState" owning aggregate "order" with <input> "order.<message>" whose emits lists "order.OrderPlaced"
    When the handler interfaces are generated
    Then the <message> handler returns a list of the component's events
    And it may return an empty list

    Examples:
      | input   | message        |
      | command | PlaceOrder     |
      | fact    | RecordPayment  |

  # C-0799 (a source taking no fact refused for a refusable sent command)
  # is retired: the refusal callback answers outputs, possibly none
  # (decision 14.140).

  @C-1078
  Scenario: A policy's sends may list its source's fact, which its reaction and its refusal callback may each answer
    # A policy's HandleRefusal answers as React does, to any aggregate its
    # sends lists (decision 14.140): a compensation back to the source is
    # an output, so the source's fact is in the sends. A policy declares no
    # destination (decision 14.180), so React may send any of its sends
    # too.
    Given an aggregate component "InventoryState" owning aggregate "inventory" with command "inventory.ReserveStock"
    And "inventory.ReserveStock" refuses with "inventory.OutOfStock"
    And an aggregate component "OrderState" owning aggregate "order" with fact "order.RecordStockUnavailable"
    And a policy "OrderToInventory" whose (event) entries name "order.OrderPlaced" and whose sends lists "inventory.ReserveStock" and "order.RecordStockUnavailable"
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" returns a list of a choice of exactly "inventory.ReserveStock", "order.RecordStockUnavailable" and the purge meta-event under a typed root
    And its refusal callback returns a list of a choice of exactly "inventory.ReserveStock", "order.RecordStockUnavailable" and the purge meta-event under a typed root

  @root_field
  @C-1100
  Scenario: An output whose type marks a root field is sent with no root: its root is derived from the field
    # The owner's ruling R9 (2026-12-10): rooted_by lives in the proto, as
    # the (root) field option, so the generator can type roots. A natural
    # key names its stream by compute_root under the type's aggregate.
    Given an aggregate component "InventoryState" owning aggregate "inventory" with command "inventory.ReserveStock"
    And "inventory.ReserveStock"'s string field "sku" is marked (root)
    And a policy "OrderToInventory" whose (event) entries name "order.OrderPlaced" and whose sends lists "inventory.ReserveStock"
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" sends a ReserveStock with no root argument
    And the generated code addresses it to the root compute_root("inventory", its sku)

  @root_field
  @C-1101
  Scenario Outline: An output whose type marks no root field takes a typed root of its aggregate, never bytes
    # A root names a stream of one aggregate; a typed root cannot be
    # handed to another aggregate's output.
    Given an aggregate component "InventoryState" owning aggregate "inventory" with <input> "inventory.<message>" marking no root field
    And a policy "OrderToInventory" whose (event) entries name "order.OrderPlaced" and whose sends lists "inventory.<message>"
    When the handler interfaces are generated
    Then the reaction of "OrderToInventory" sends a <message> with a root of the "inventory" aggregate's root type
    And the root type is built from a UUID or from a natural key under "inventory"
    And sending it with another aggregate's root, or with raw bytes, does not compile

    Examples:
      | input   | message                |
      | command | ReleaseStock           |
      | fact    | RecordStockHoldRequest |

  @root_field
  @C-1102
  Scenario Outline: A root field the generator cannot derive a root from fails generation
    Given an aggregate component "InventoryState" owning aggregate "inventory"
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
