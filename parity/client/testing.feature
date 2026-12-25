# Allocated: C-0115 .. C-0120
#
# Cross-language contract for the `testing` subpackage: UUID byte-equality
# under the shared DEFAULT_TEST_NAMESPACE, builder-shape parity for Cover /
# EventBook, and ScenarioContext reset.
Feature: Testing helpers

  @parked
  @C-0115
  Scenario: DEFAULT_TEST_NAMESPACE is shared across languages
    Then DEFAULT_TEST_NAMESPACE equals the UUID "a1b2c3d4-e5f6-7890-abcd-ef1234567890"

  @parked
  @C-0116
  Scenario Outline: uuid_for produces the same bytes in every language
    When I call uuid_for with the name "<name>"
    Then the 16 returned bytes match the hex "<hex>"

    Examples:
      | name        | hex                              |
      | alice       | 8e415de542f65dbc93694846af13f94b |
      | payment-1   | 4d9e369d4dd0592db5267aa09b8d890f |
      | inventory-1 | ae7b95fee7a2551f83ba7665f604d52b |
      | order-42    | bf1cb62ec5f35fd986552136859f9b17 |
      | empty-str   | 209192ada8d65340b7f90f0af561b918 |

  @parked
  @C-0117
  Scenario: uuid_for, uuid_str_for, and uuid_obj_for agree on the same name
    When I call uuid_for with the name "alice"
    And I call uuid_str_for with the name "alice"
    And I call uuid_obj_for with the name "alice"
    Then the bytes, string, and object all encode the same UUID

  @parked
  @C-0118
  Scenario: make_cover stores aggregate and root
    # A cover carries no correlation id: correlation is per command page
    # and per event (CommandPage.correlation_id, EventMeta.correlation_id).
    Given a 16-byte root derived from the name "alice"
    When I call make_cover with aggregate "order"
    Then the cover's aggregate is "order"
    And the cover's root bytes match the derived root

  @parked
  @C-0119
  Scenario: make_event_book defaults next_sequence to the page count
    Given a 16-byte root derived from the name "alice"
    And a cover with aggregate "order" for that root
    When I call make_event_book with that cover, no pages, and no explicit next_sequence
    Then the resulting event book has next_sequence equal to 0

  @parked
  @C-0120
  Scenario: ScenarioContext.reset clears all state
    Given a ScenarioContext with aggregate "order" and root bytes for "alice"
    When I reset the scenario context
    Then the context's aggregate is empty
    And the context's root is empty
    And the context's events list is empty
