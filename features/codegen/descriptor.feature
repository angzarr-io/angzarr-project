Feature: The generated component descriptor
  angzarr-cli generates a component's whole ComponentDescriptor at build
  time from its protos: its name and, in the arm of its kind (the
  descriptor's kind oneof, decision 14.78), what that kind has: an
  aggregate component's aggregate name, state, commands (each with its
  emits, conflict mode and refusals), facts (each with its emits) and every
  one of its events (each with the events it commutes with); a process
  manager's aggregate, state, own events, derived input aggregates,
  starting events and sends; a policy's derived input aggregates, its output aggregate and its sends;
  a projector's derived input aggregates; with the build's baked-in version as
  its rules version. The descriptor is always the generated one: no
  business process writes its own (decision 14.146). The coordinator checks
  every answer against it: an event an input's emits or a process manager's
  own events do not list, a refusal a command does not list, an output a
  handler's sends does not list, a stale command by its conflict mode
  (decisions 14.122, 14.124, 14.126, 14.146). Types are named by their fully-qualified NAME, never a
  type URL (StateDescriptor.type_name; decision 14.101). The business
  process answers ComponentService.Describe with it unchanged; the router
  neither builds nor checks it, and the coordinator validates it (decision
  14.42; coordinator-contract component_discovery.feature, C-0687). C-0535
  and C-0565 moved here from handler-contract.

  @descriptor
  @C-0535
  Scenario: The generated descriptor carries the build version and the state type's name
    Given an aggregate component "order" owning aggregate "order" whose state message is "orders.v1.OrderState"
    And the business binary is built as version "1.4.2+build.7"
    When the component's descriptor is generated
    Then the descriptor carries rules version "1.4.2+build.7"
    And its aggregate arm carries aggregate "order" and state type_name "orders.v1.OrderState"

  @descriptor
  @C-0565
  Scenario: The business process describes its one component with the generated descriptor
    Given an "order" business binary built as version "1.4.2+build.7" from its generated descriptor
    When the coordinator asks the "order" business binary to describe its component
    Then the answer describes one component:
      | name  | kind      | aggregate | rules version | state type_name      |
      | order | aggregate | order  | 1.4.2+build.7 | orders.v1.OrderState |
    And the answer is the generated descriptor, unchanged
    And business code is not invoked

  @descriptor
  @C-1261
  Scenario: An aggregate declaring no state has no state type in its descriptor
    # State is declared to opt in to snapshots; one declaring none is never
    # snapshotted, and its descriptor says so by carrying no state
    # (decision 14.170).
    Given an aggregate component "order" owning aggregate "order" that declares no state
    When the component's descriptor is generated
    Then its aggregate arm carries aggregate "order" and no state

  @descriptor
  @C-1033
  Scenario: A policy's descriptor names its derived input aggregates, its one output aggregate and what it sends
    # Every event handler may have several sources (decision 14.118); sends
    # is declared (decision 14.126).
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And an aggregate component "ReturnsState" owning aggregate "returns" that folds "returns.ReturnReceived"
    And a policy "to-inventory" with output_aggregate "inventory" whose (event) entries name "order.OrderPlaced" and "returns.ReturnReceived"
    And its sends lists "inventory.ReserveStock"
    When the component's descriptor is generated
    Then the descriptor's policy arm carries input_aggregates "order" and "returns", output_aggregate "inventory" and sends "inventory.ReserveStock"
    And the descriptor has no aggregate, process_manager or projector arm

  @descriptor
  @C-0716
  Scenario Outline: Each kind's descriptor carries only what its arm has
    # The kind is a oneof (decision 14.78): nothing can be set on a kind
    # that may not have it. A projector names at least one event (C-0855),
    # here "order.OrderPlaced", which the order aggregate folds, so its
    # input_aggregates is "order". A state is carried only when declared
    # (decision 14.170; C-0535, C-1261).
    Given <kind> component "<name>" <names>
    When the component's descriptor is generated
    Then the descriptor's <arm> arm is set, carrying <carries>
    And no other kind arm is set

    Examples:
      | kind              | name                 | names                                          | arm             | carries                          |
      | an aggregate      | order                |                                                | aggregate       | aggregate name                      |
      | a process manager | fulfillment          | whose (event) entries name "order.OrderPlaced" | process_manager | aggregate, events, input_aggregates, starting_types and sends |
      | a projector       | projector-order-view | whose (event) entries name "order.OrderPlaced" | projector       | input_aggregates only               |

  @descriptor
  @C-1034
  Scenario: A process manager's descriptor names its own aggregate, its sources, its starting events and what it sends
    # A process manager takes events only (decision 14.118): its starting
    # types are events it handles, and its sources are derived from them.
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And a process manager "fulfillment" owning aggregate "fulfillment" whose state message is "fulfillment.v1.FulfillmentState"
    And an (event) entry for "order.OrderPlaced" naming "fulfillment"
    And an (event) entry for "fulfillment.FulfillmentStarted", which no aggregate folds, naming "fulfillment"
    And "fulfillment" declares starting_types "order.OrderPlaced" and sends "inventory.ReserveStock"
    When the component's descriptor is generated
    Then its process_manager arm carries aggregate "fulfillment" and input_aggregates "order"
    And its events are "fulfillment.FulfillmentStarted", the events it folds, and not "order.OrderPlaced"
    And its state type_name is "fulfillment.v1.FulfillmentState"
    And its starting_types are "order.OrderPlaced", a name with no type URL prefix
    And its sends are "inventory.ReserveStock"

  @descriptor
  @C-1035
  Scenario: An aggregate's descriptor names each command's emits, conflict mode and refusals, and each event's commuting events
    # The coordinator judges a stale command and checks every answer from
    # these (decisions 14.122, 14.124, 14.146).
    Given an aggregate component "OrderState" owning aggregate "order"
    And a command "order.AddItem" for "OrderState" emitting "order.ItemAdded", naming conflict mode COMMUTATIVE and refuses "order.OrderClosed"
    And a command "order.CloseOrder" for "OrderState" emitting "order.OrderClosedOut", naming no conflict mode
    And the event "order.ItemAdded", folded by "OrderState", declaring it commutes with "order.OrderNoteAdded"
    When the component's descriptor is generated
    Then its aggregate arm lists command "order.AddItem" with emits "order.ItemAdded", conflict mode COMMUTATIVE and refuses "order.OrderClosed"
    And command "order.CloseOrder" with emits "order.OrderClosedOut", conflict mode STRICT and no refuses
    And event "order.ItemAdded" commuting with "order.OrderNoteAdded"

  @descriptor
  @C-1094
  Scenario: An aggregate's descriptor names each fact's emits and every one of its events
    # The run-time checks need the whole set (decision 14.146): an
    # aggregate's events are those it folds and those its commands and
    # facts emit, each listed once, commuting or not; an empty emits is
    # carried as empty, meaning none.
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.ItemAdded" and "order.PaymentRecorded"
    And a command "order.AddItem" for "OrderState" emitting "order.ItemAdded" and "order.OrderAudited", which nothing folds
    And a command "order.NoteSeen" for "OrderState" emitting nothing
    And a fact "order.RecordPayment" for "OrderState" emitting "order.PaymentRecorded"
    When the component's descriptor is generated
    Then its aggregate arm lists fact "order.RecordPayment" with emits "order.PaymentRecorded"
    And command "order.NoteSeen" with no emits
    And events "order.ItemAdded", "order.OrderAudited" and "order.PaymentRecorded", each once

  @descriptor
  @C-0867
  Scenario: A projector's descriptor lists each aggregate whose events it names
    # Derived from the events it names (decision 14.78); no wildcard aggregate
    # (decision 14.53).
    Given an aggregate component "OrderState" owning aggregate "order" that folds "order.OrderPlaced"
    And an aggregate component "PaymentState" owning aggregate "payment" that folds "payment.PaymentCaptured"
    And a projector "projector-billing" whose (event) entries name "order.OrderPlaced" and "payment.PaymentCaptured"
    When the component's descriptor is generated
    Then its projector arm lists input_aggregates "order" and "payment"

  @descriptor @root_field
  @C-1103
  Scenario: An aggregate's descriptor names each input's root field, by number and kind
    # The coordinator is business-blind: it reads the root field from the
    # payload by its number, and derives the root by its kind (decision
    # 14.150).
    Given an aggregate component "InventoryState" owning aggregate "inventory"
    And a command "inventory.ReserveStock" whose string field "sku", number 1, is marked (root)
    And a fact "inventory.RecordStockCount" whose io.angzarr.v1.UUID field "bin", number 3, is marked (root)
    And a command "inventory.ReleaseStock" marking no root field
    When the component's descriptor is generated
    Then its aggregate arm lists command "inventory.ReserveStock" with root field number 1, kind NATURAL_KEY
    And fact "inventory.RecordStockCount" with root field number 3, kind UUID
    And command "inventory.ReleaseStock" with no root field
