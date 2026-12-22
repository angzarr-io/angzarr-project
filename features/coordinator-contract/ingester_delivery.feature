Feature: An ingester - an outside feed's records, recorded as facts
  ON HOLD, not normative (decision 14.173): the owner answered against
  this draft, which has the ingester keep its own position.
  An ingester is the inbound mirror of a projector (decision 14.173):
  woken by an outside feed, never by angzarr events, it turns the feed's
  records into facts, each keyed by the record's own id, so a record read
  again is a duplicate. It keeps its own position in the feed; angzarr
  keeps none and asks it, with the contract of a projector that keeps its
  own position (decision 14.172). See docs/design/ingesters.md.

  Background:
    Given an ingester "PaymentFeed" that records each settled payment of feed "payments-0" as "PaymentSettled" on aggregate "payment"
    And feed "payments-0" holds the settled payments "pi_1" to "pi_4", in that order

  @ingester_delivery
  @C-1297
  Scenario: An ingester resumes from its own position
    # Decision 14.173: the ingester's position is its own; angzarr asks
    # it, and reads after it.
    Given "PaymentFeed" holds feed "payments-0" past "pi_3"
    And the coordinator holds no position of "PaymentFeed"
    When the coordinator starts
    Then "PaymentFeed" is asked where it is before anything is read
    And the payment of "pi_4" is recorded
    And nothing of "pi_1" to "pi_3" is recorded again
    And "PaymentFeed" holds feed "payments-0" past "pi_4"

  @ingester_delivery
  @C-1298
  Scenario: A record read again is recorded once
    # Decision 14.173: each fact is keyed by the outside record's own id,
    # so the re-read after a lost advance is answered DUPLICATE.
    Given the payment of "pi_4" was recorded from feed "payments-0"
    And "PaymentFeed" still holds feed "payments-0" past "pi_3"
    When feed "payments-0" is read again past "pi_3"
    Then the payment of "pi_4" is answered DUPLICATE
    And the payment holds "PaymentSettled" for "pi_4" once
    And "PaymentFeed" holds feed "payments-0" past "pi_4"

  @ingester_delivery
  @C-1299
  Scenario: An ingester that cannot say where it is reads nothing, and never starts its feed again
    # Decision 14.173: as for a projector that keeps its own position, an
    # unanswered position is never read as "never read".
    Given "PaymentFeed" cannot open its own store
    When the coordinator starts
    Then nothing of feed "payments-0" is read
    And "PaymentFeed" reports degraded with UNAVAILABLE ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED

  @ingester_delivery
  @C-1300
  Scenario Outline: A fact the ingester got wrong follows its failure setting
    # Decision 14.173: an ingester's failure setting is every handler's.
    Given "PaymentFeed" holds feed "payments-0" past "pi_2"
    And "PaymentFeed" turns "pi_3" into a fact with no root
    And "PaymentFeed"'s failure setting is <setting>
    When feed "payments-0" is read past "pi_2"
    Then the fact of "pi_3" is dead-lettered and alerted
    And <outcome>

    Examples:
      | setting | outcome                                                                                       |
      | SKIP    | the payment of "pi_4" is recorded, and "PaymentFeed" holds feed "payments-0" past "pi_4"        |
      | PARK    | feed "payments-0" is parked for "PaymentFeed" past "pi_2", and "pi_4" is not recorded           |

  @ingester_delivery
  @C-1301
  Scenario: An ingester records facts only
    # Decision 14.173: a fact is the kind that crosses a boundary and is
    # always accepted; an ingester sends no command.
    Given an ingester declaration whose sends name the command "ChargeCard"
    When its descriptor is registered
    Then it is refused with ANGZARR_REASON_UNDECLARED_OUTPUT naming "ChargeCard"
