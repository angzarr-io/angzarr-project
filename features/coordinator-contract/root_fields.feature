Feature: Root fields - an input whose type names its stream lands on that stream
  A command or fact may mark one field (root) (the owner's ruling R9,
  2026-12-10; decision 14.150): a string field is a natural key, naming
  the stream rooted at compute_root of the type's aggregate and the key; an
  io.angzarr.v1.UUID field is the root itself. The generated senders
  derive the root from the field, so a generated output always lands on
  the stream its own field names. The coordinator checks every input of
  such a type, whoever sent it, after upcasting and before business code:
  one addressed to another stream would record one entity's events on
  another's, so it is malformed, INVALID_ARGUMENT
  ANGZARR_REASON_NOT_ITS_STREAM, the sender's mistake and no typed refusal.

  Background:
    Given an "inventory" aggregate whose command ReserveStock marks its string field "sku" (root)
    And its fact RecordStockCount marks its io.angzarr.v1.UUID field "bin" (root)

  @root_field
  @C-1104
  Scenario: A policy's output of a rooted type lands on the stream its field names
    Given a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock with sku "SKU-42" on OrderPlaced
    When order "order-1" records OrderPlaced
    Then "inventory" records the ReserveStock decision on the stream rooted at compute_root("inventory", "SKU-42")

  @root_field
  @C-1105
  Scenario Outline: An input addressed to a stream other than the one its root field names is malformed
    When a client sends <input> to "inventory" root <root> through <rpc>
    Then the call fails INVALID_ARGUMENT with reason ANGZARR_REASON_NOT_ITS_STREAM, naming the stream, input_type <type> and key <key>
    And business code is not invoked
    And nothing is appended

    Examples:
      | input                                   | root                                    | rpc    | type         | key                                    |
      | a ReserveStock with sku "SKU-42"         | compute_root("inventory", "SKU-7")      | Handle | ReserveStock | "SKU-42"                               |
      | a ReserveStock with sku ""               | compute_root("inventory", "SKU-42")     | Handle | ReserveStock | ""                                     |
      | a RecordStockCount with bin "0192a6b0-0000-7000-8000-000000000070" | "0192a6b0-0000-7000-8000-000000000071" | Record | RecordStockCount | "0192a6b0-0000-7000-8000-000000000070" |

  @root_field
  @C-1106
  Scenario: An input addressed to the stream its root field names is handled as any input
    When a client sends a ReserveStock with sku "SKU-42" to "inventory" root compute_root("inventory", "SKU-42") through Handle
    Then business code is invoked with it
    And the decision is recorded on that stream

  @root_field
  @C-1107
  Scenario: A rooted command no caller waits for, sent to another stream, is dead-lettered
    When a client sends a ReserveStock with sku "SKU-42" to "inventory" root compute_root("inventory", "SKU-7") through HandleAsync
    Then the command is dead-lettered as rejected_command with reason ANGZARR_REASON_NOT_ITS_STREAM, and an alert is raised
    And nothing is appended
