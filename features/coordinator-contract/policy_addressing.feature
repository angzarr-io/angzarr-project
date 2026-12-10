Feature: Who a policy's output addresses, and the identity it carries
  A policy sends commands, and the facts its destination declares
  (decision 14.69), to aggregates; every rule below holds for its facts as
  for its commands. A policy's answer is a list of Outputs, each the
  destination stream's root, the payload in the arm of its kind and the
  event that caused it (io.angzarr.component.v1.Output; decision 14.118),
  and nothing else: the policy's coordinator addresses and stamps every one
  as a CommandBook or a reference book (decision 14.119): the destination
  domain (the descriptor's one output domain), the trigger's edition, the
  derived id, the trigger's correlation_id, and the produced provenance:
  the causing event's EventRef, the policy's component name and the
  causation depth, one more than the trigger's (decision 14.126). A policy
  cannot carry another correlation, address another domain, or set an
  identity, a Handling or a fact origin: none of those is representable.
  Every output's type is one the policy lists in its `sends`; any other is
  a policy bug (decision 14.126). A policy names its output's root: nothing
  fills one in, and an output with no root is a policy bug
  (ANGZARR_REASON_POLICY_COMMAND_NO_ROOT). The correlation ids below are
  UUIDs, as in every scenario (decision 14.18).

  Background:
    Given an "order" aggregate "order-1" on the main timeline
    And an "inventory" aggregate "inv-7" on the main timeline

  @policy_addressing
  @C-0656
  Scenario: A policy's command to an aggregate lands on the root it names, with the trigger's correlation
    Given a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock to "inventory" "inv-7" on OrderPlaced
    When an OrderPlaced event with correlation "0192a6b0-0000-7000-8000-000000000040" is recorded for order "order-1"
    Then "inventory" "inv-7" handles ReserveStock
    And the ReserveStock command carries correlation_id "0192a6b0-0000-7000-8000-000000000040"
    And the events it records carry correlation_id "0192a6b0-0000-7000-8000-000000000040"

  @policy_addressing
  @C-0657
  Scenario: A policy's command naming no root is a policy bug
    Given a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock with no root on OrderPlaced
    When an OrderPlaced event with correlation "0192a6b0-0000-7000-8000-000000000041" is recorded for order "order-1"
    Then the policy's answer fails INTERNAL with reason ANGZARR_REASON_POLICY_COMMAND_NO_ROOT, naming domain "inventory" and command_type ReserveStock
    And nothing is sent, no root is filled in, and nothing is appended to any "inventory" stream
    And the OrderPlaced trigger is dead-lettered with reason ANGZARR_REASON_POLICY_COMMAND_NO_ROOT as rejected_events, and an alert is raised

  @policy_addressing
  @C-0992
  Scenario: An output whose type the policy does not list in its sends is a policy bug
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose sends lists ReserveStock only
    And its business code answers an OrderPlaced event with a ReleaseStock command for "inventory" "inv-7"
    When an OrderPlaced event is recorded for order "order-1"
    Then the policy's answer fails INTERNAL with reason ANGZARR_REASON_UNDECLARED_OUTPUT, naming component "OrderToInventory" and output_type ReleaseStock
    And nothing is sent
    And the OrderPlaced trigger is dead-lettered with that reason as rejected_events, and an alert is raised

  @policy_addressing
  @C-0993
  Scenario: Each output's causation depth is one more than its trigger's, and the coordinator measures it
    # A client's input is depth 0 (decision 14.126). Cycles are found by
    # the generator; runaways show in the depth measured here.
    Given a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock to "inventory" "inv-7" on OrderPlaced
    And an OrderPlaced event recorded for order "order-1" by a command whose provenance names causation depth 2
    When the policy reacts to that OrderPlaced event
    Then the ReserveStock command's provenance names causation depth 3
    And the coordinator's causation-depth measure records 3 for "inventory"

  @policy_addressing
  @C-0994
  Scenario: A policy reacts to events of each domain it names, and its outputs keep their own triggers
    # Every event handler may subscribe to more than one source (decision
    # 14.118).
    Given a policy "ToInventory" translating OrderPlaced from "order" and ReturnReceived from "returns" into ReserveStock for "inventory"
    When an OrderPlaced event is recorded for order "order-1" and a ReturnReceived event for returns "ret-1"
    Then "inventory" handles two ReserveStock commands
    And one names the OrderPlaced event of order "order-1" as its causation and the other the ReturnReceived event of returns "ret-1"

  @policy_addressing
  @C-0583
  Scenario: Every output of a policy is addressed to its one destination by its coordinator
    Given a policy "OrderToInventory" translating from "order" to "inventory", whose descriptor names output domain "inventory"
    And its business code answers an OrderPlaced event with two command Outputs, ReserveStock for root "inv-7" and ReserveStock for root "inv-8"
    When an OrderPlaced event with correlation "0192a6b0-0000-7000-8000-000000000048" is recorded for order "order-1"
    Then both commands are addressed to domain "inventory", roots "inv-7" and "inv-8", on the main timeline
    And nothing is sent to any other domain

  @policy_addressing
  @C-0995
  Scenario Outline: The coordinator stamps every field of a policy's output but its root, payload and cause
    Given a policy "OrderToInventory" translating from "order" to "inventory" whose business code answers an OrderPlaced event with one <arm> Output ReserveStock for root "inv-7"
    When an OrderPlaced event with correlation "0192a6b0-0000-7000-8000-000000000049" is recorded for order "order-1" at sequence 3
    Then the sent <book>'s <field> is <value>

    Examples:
      | arm     | book           | field              | value                                                                          |
      | command | CommandBook    | cover              | domain "inventory", root "inv-7", the trigger's edition                        |
      | command | CommandBook    | command_id         | the reaction id derived from (the OrderPlaced EventRef, "OrderToInventory", 0) |
      | command | CommandBook    | correlation_id     | "0192a6b0-0000-7000-8000-000000000049"                                         |
      | command | CommandBook    | produced causation | the EventRef of "order" "order-1" sequence 3                                   |
      | command | CommandBook    | produced component | "OrderToInventory"                                                             |
      | command | CommandBook    | provenance         | produced, with no Handling                                                     |
      | fact    | reference book | fact_id            | the reaction id derived from (the OrderPlaced EventRef, "OrderToInventory", 0) |
      | fact    | reference book | produced component | "OrderToInventory"                                                             |

  # Decision 14.49: conditions any coordinator may enforce on a policy's
  # reactions, each keyed.
  @policy_addressing
  @C-0736
  Scenario: A policy's reaction command for a domain its coordinator cannot route is a policy bug
    Given a policy "OrderToInventory" translating from "order" to "inventory", whose descriptor names output domain "inventory"
    And no component of "inventory" is registered with the policy's coordinator, and it knows no coordinator for "inventory"
    And its business code answers an OrderPlaced event with a ReserveStock command for "inventory" "inv-7"
    When an OrderPlaced event with correlation "0192a6b0-0000-7000-8000-000000000050" is recorded for order "order-1"
    Then the policy's answer fails INTERNAL with reason ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_DOMAIN, naming domain "inventory" and command_type ReserveStock
    And nothing is sent
    And the OrderPlaced trigger is dead-lettered with reason ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_DOMAIN as rejected_events, retry_count 0, and an alert is raised

  @policy_addressing
  @C-0737
  Scenario: A chain of reactions deeper than the coordinator's limit stops at the limit
    # A limit a coordinator may enforce, read from each input's causation
    # depth (a caller's input at depth 0). Each reaction
    # addresses another order: a policy never addresses its trigger's own
    # stream (C-0784; decision 14.71).
    Given a coordinator whose chain depth limit is 8
    And a policy "OrderToOrder" translating from "order" to "order" whose business code answers every ItemAdded event with an AddItem command for another order, a new one each time
    When an AddItem command for "order" "order-1" is handled
    Then the reaction at depth 9 is not sent
    And the ItemAdded event that triggered it is dead-lettered with reason ANGZARR_REASON_CHAIN_TOO_DEEP and arg limit "8" as rejected_events, retry_count 0, and an alert is raised
