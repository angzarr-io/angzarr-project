# docs:start:command_builder_contract
Feature: CommandBuilder - Fluent Command Construction
  The CommandBuilder provides a fluent API for constructing commands.
  It handles serialization, caller-set correlation IDs, expected sequences, and
  type URLs while providing compile-time and runtime validation. A built
  command is sent with execute or execute_sync, named after the coordinator
  RPCs Handle and HandleSync.

  The builder pattern enables both OO-style client usage and can be
  adapted for router-based implementations.
# docs:end:command_builder_contract

  Background:
    Given a mock CommandHandlerClient for testing
    And each command is built with an id of the caller's, where a scenario says nothing else

  # ==========================================================================
  # Basic Command Construction
  # ==========================================================================

  @C-0303
  Scenario: Build command with all required fields
    When I build a command for aggregate "orders" root "order-001"
      And I set the command type to "CreateOrder"
      And I set the command payload
    Then the built command should have aggregate "orders"
    And the built command should have root "order-001"
    And the built command should have type URL containing "CreateOrder"

  @parked
  @C-0304
  Scenario: Build command for new aggregate (auto-generates client-side UUID)
    # Per audit decision 2026-04-27 (finding #20 / P2.4a closed):
    # `command_new(aggregate)` auto-generates a fresh UUID v4 for the
    # root. Aggregate roots are always client-assigned across all
    # languages — you cannot create an aggregate without a root.
    When I build a command for a new root in aggregate "orders"
      And I set the command type to "CreateOrder"
      And I set the command payload
    Then the built command should have aggregate "orders"
    And the built command should have an auto-generated UUID root
    And the auto-generated root should be a valid UUID

  # ==========================================================================
  # Validation
  # ==========================================================================

  @C-0309
  Scenario: Build without command type fails
    When I build a command for aggregate "orders"
      And I do NOT set the command type
    Then building should fail
    And the error should indicate missing type URL

  @C-0310
  Scenario: Build without payload fails
    When I build a command for aggregate "orders"
      And I set the command type to "CreateOrder"
      And I do NOT set the payload
    Then building should fail
    And the error should indicate missing payload

  # ==========================================================================
  # Fluent Chaining
  # ==========================================================================

  @C-0311
  Scenario: Builder methods can be chained
    When I build a command using fluent chaining:
      """
      client.command("orders", root)
        .with_id("0192f3a4-5b6c-7d8e-9f01-23456789ab03")
        .with_correlation_id("0192f3a4-5b6c-7d8e-9f01-23456789ab02")
        .with_expected_sequence(3)
        .with_command("CreateOrder", payload)
        .build()
      """
    Then the build should succeed
    And all chained values should be preserved

  @C-0312
  Scenario: Builder is immutable-friendly
    Given a builder configured for aggregate "orders"
    When I create two commands with different roots
    Then each command should have its own root
    And builder reuse should not cause cross-contamination

  # ==========================================================================
  # Execute Integration
  # ==========================================================================

  @parked
  @C-0313
  Scenario: Builder can execute directly
    When I build and execute a command for aggregate "orders"
    Then the command should be sent to the gateway
    And the response should be returned

  @parked
  @C-0314
  Scenario: Execute without building explicitly
    When I use the builder to execute directly:
      """
      client.command("orders", root)
        .with_id("0192f3a4-5b6c-7d8e-9f01-23456789ab04")
        .with_command("CreateOrder", payload)
        .execute()
      """
    Then the command should be built and executed in one call

  # ==========================================================================
  # Retired
  # ==========================================================================

  # C-0315 and C-0316 (a builder's default and explicit conflict
  # resolution) are retired: a caller states only the sequence it expects
  # (C-0307, C-0308), and what happens when the stream has moved past it is
  # declared with the command, as its conflict mode (AGG-SEQ-001).

  # ==========================================================================
  # Extension Traits
  # ==========================================================================

  @parked
  @C-0317
  Scenario: Client provides command builder shortcut
    Given a CommandHandlerClient implementation
    When I call client.command("orders", root)
    Then I should receive a CommandBuilder for that aggregate and root

  @parked
  @C-0318
  Scenario: Client provides command_new shortcut
    # Per finding #20 / P2.4a closed: command_new auto-generates a
    # client-side UUID v4 for the root in every language. Shortcut
    # returns a CommandBuilder with both aggregate and root populated.
    Given a CommandHandlerClient implementation
    When I call client.command_new("orders")
    Then I should receive a CommandBuilder for that aggregate and an auto-generated root

  # C-0575 (a single command never gets a minted correlation ID) is retired:
  # it is C-0305.

  @GEN-CLIENT-001
  Rule: The client library sends a message as its caller stated it, and what the caller left out, such as a sequence, stays left out; a command's id cannot be left out, and a fact's only if its type marks the parts of one

    A sequence that nobody chose would be judged as if it had been chosen. Only
    the caller knows whether a second message is meant as a second one, so the
    library makes up no id. How a fact is known without one: AGG-REPEAT-002.

  @C-0305
  Scenario: Build leaves the correlation ID unset when not provided
    # What an absent correlation becomes is the coordinator's rule.
    When I build a command for aggregate "orders"
      And I set the command type and payload
    Then the built command should have no correlation ID

  @C-0306
  Scenario: Build with explicit correlation ID
    When I build a command for aggregate "orders"
      And I set correlation ID to "0192f3a4-5b6c-7d8e-9f01-23456789ab01"
      And I set the command type and payload
    Then the built command should have correlation ID "0192f3a4-5b6c-7d8e-9f01-23456789ab01"

  @C-0307
  Scenario: Build with an expected sequence
    When I build a command for aggregate "orders" root "order-002"
      And I set the expected sequence to 5
      And I set the command type and payload
    Then the built command should have expected sequence 5

  @C-0308
  Scenario: Build without an expected sequence leaves it unset
    # Unset means the client stated none, and the command is decided on
    # the current state; the coordinator never stamps it, and there is no
    # default of 0 (decision 14.94).
    When I build a command for aggregate "orders"
      And I set the command type and payload
    Then the built command should have no expected sequence

  @C-2150
  Scenario Outline: An id that cannot be left out is asked for when the message is built
    Given <message>, and a caller in <language> who names no id for it
    When the caller builds and sends it
    Then <outcome>

    Examples:
      | message                                                                      | language | outcome                       |
      | an AddItem command                                                           | Rust     | it does not compile           |
      | a RecordShipmentDispatch fact, whose type marks no parts of an id            | Rust     | it does not compile           |
      | a RecordPriceSeen fact, whose type marks shop and day as the parts of its id | Rust     | it is sent, and carries no id |

    @parked
    Examples:
      | message                                                                      | language | outcome                                                             |
      | an AddItem command                                                           | Python   | it is refused where it is built, naming the id, and nothing is sent |
      | a RecordShipmentDispatch fact, whose type marks no parts of an id            | Python   | it is refused where it is built, naming the id, and nothing is sent |
      | a RecordPriceSeen fact, whose type marks shop and day as the parts of its id | Python   | it is sent, and carries no id                                       |

  @C-2151
  Scenario Outline: An id that the caller names is sent as it is, each time
    Given a caller who builds <message> with an id of its own, and sends it
    When the caller sends the same message again, and then builds one anew with that id and sends it
    Then all three carry the id that the caller named

    Examples:
      | message                                                                      |
      | an AddItem command                                                           |
      | a RecordPriceSeen fact, whose type marks shop and day as the parts of its id |
