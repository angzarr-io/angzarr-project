Feature: Root fields - an input whose type names its stream lands on that stream
  A command or fact may mark one field (root) (the owner's ruling R9,
  2026-12-10; decision 14.150): a string field is a natural key, naming
  the stream rooted at compute_root of the type's aggregate and the key; an
  io.angzarr.v1.UUID field is the root itself. The generated senders
  derive the root from the field, so a generated output always lands on
  the stream its own field names. One addressed to another stream is
  malformed: AGG-FAIL-001.

  Background:
    Given an "inventory" aggregate whose command ReserveStock marks its string field "sku" (root)
    And its fact RecordStockCount marks its io.angzarr.v1.UUID field "bin" (root)

  @root_field
  @C-1104
  Scenario: A policy's output of a rooted type lands on the stream its field names
    Given a policy "OrderToInventory" translating from "order" to "inventory" that sends ReserveStock with sku "SKU-42" on OrderPlaced
    When order "order-1" records OrderPlaced
    Then "inventory" records the ReserveStock decision on the stream rooted at compute_root("inventory", "SKU-42")
