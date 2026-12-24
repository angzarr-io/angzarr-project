Feature: State - what business logic decides on
  The state, and what it is told beside its message. That a component's own
  code is handed it whole: ../handler-contract/context.feature.

  @AGG-STATE-001
  Rule: The business logic is given its message and everything the stream has recorded, all in current form; an event that must be read, and that this release does not know or cannot read, stops the decision

    The business logic need only know current forms. A decision that passed
    over an event in silence would rest on a wrong state, and nobody would
    know. One of an unknown type is a failure that may pass, since a newer
    copy may have recorded it; one whose content does not decode is a permanent failure. An
    event the release knows and does not use is the author's choice and stops
    nothing; nor does angzarr's own shred event, which no aggregate
    need declare. One behind a usable snapshot is not read. A
    shredded value can be read: it reads as erased. An old event becomes
    exactly one current event, since a sequence names one event.

  @C-0283
  Scenario Outline: The business logic decides on every event of the stream, in order
    Given order "order-1" holds <history>
    When a client sends <message> to order "order-1"
    Then business logic is given <message>, and the state <state>

    Examples:
      | history                                                                                          | message                               | state                                                    |
      | no events                                                                                        | a CreateOrder command                 | of an order that has none, empty                         |
      | OrderCreated                                                                                     | an AddItem command for "fig"          | of an order with no items                                |
      | OrderCreated, ItemAdded "apple" and ItemAdded "pear"                                             | an AddItem command for "fig"          | of an order with the items "apple" and "pear"            |
      | OrderCreated, ItemAdded "apple" and ItemAdded "pear"                                             | a RecordItemDelivery fact for "apple" | of an order with the items "apple" and "pear"            |
      | OrderCreated, ItemAdded "apple", ItemRemoved "apple", ItemAdded "pear", and ItemRemoved "pear"    | an AddItem command for "fig"          | of an order with no items                                |
      | OrderCreated, ShippingAddressChanged to "Oslo" and ShippingAddressChanged to "Bergen"            | an AddItem command for "fig"          | of an order that goes to "Bergen"                        |

  @upcasting
  @C-0584
  Scenario: An old event is seen in its current form, and stays as it was stored
    Given the "order" upcaster turns OrderPlacedV1 into OrderPlaced
    And order "order-1" has a stored OrderPlacedV1 event at sequence 0
    When a client sends an AddItem command to order "order-1"
    Then business logic is given an OrderPlaced event at sequence 0, and never an OrderPlacedV1
    And the stored event at sequence 0 is still an OrderPlacedV1

  @upcasting
  @C-0537
  Scenario Outline: An old command or fact is decided on in its current form
    Given the "order" upcaster turns AddItemV1 into AddItem, and RecordItemDeliveryV1 into RecordItemDelivery
    When a client sends <old> for "apple" to order "order-1"
    Then business logic is given <current> for "apple", and never the old form
    And the answer is accepted

    Examples:
      | old                             | current                       |
      | an AddItemV1 command            | an AddItem command            |
      | a RecordItemDeliveryV1 fact     | a RecordItemDelivery fact     |

  @upcasting
  @C-1003
  Scenario Outline: An upcaster gives exactly one event for each old one; more or fewer is its error
    Given the "order" upcaster takes OrderPlacedV1 and OrderNotedV1
    And order "order-1" has a stored OrderPlacedV1 event at sequence 0, and an OrderNotedV1 at sequence 1
    And for these two the upcaster gives <answer>
    When a client sends an AddItem command to order "order-1"
    Then the call fails INTERNAL as the upcaster's error, an alert is raised, business logic is not asked, and nothing is recorded

    Examples:
      | answer                                                                         |
      | an OrderPlaced and a PaymentRequested for sequence 0, and an OrderNoted for 1  |
      | one OrderPlaced for both                                                       |
      | an OrderPlaced for sequence 0, and nothing for sequence 1                      |

  @C-0293
  Scenario Outline: An event that must be read and cannot be stops the decision; a shredded value does not
    Given order "order-1" holds <history>
    When a client sends an AddItem command to order "order-1"
    Then <outcome>

    Examples:
      | history                                                                                | outcome                                                                                                                                                          |
      | an ItemAdded event whose content does not decode                                       | the call fails DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE, kind "event" and its type, an alert is raised, and nothing is recorded                  |
      | an ItemAdded event that decodes, but that business logic fails to apply                | the call fails INTERNAL with reason ANGZARR_REASON_FOLD_FAILED, naming its sequence, an alert is raised, and nothing is recorded                                |
      | an ItemAdded event whose content does not decode, and a usable snapshot after it       | the command is accepted, and its event recorded                                                                                                                  |
      | an OrderPlaced event whose customer name was shredded                                  | the command is accepted, its event recorded, and business logic is given the OrderPlaced with the customer name erased and every other value as it was          |
      | a usable snapshot that holds a customer name that was shredded                         | the command is accepted, its event recorded, and business logic is given the state with the customer name erased and every other value as it was                |

  @C-0288
  Scenario Outline: An event the release knows and does not use is passed over; one it does not know stops the decision
    Given order "order-1" holds an OrderCreated event, then an OrderNoteAdded event, and <release>
    When a client sends an AddItem command to order "order-1"
    Then <outcome>

    Examples:
      | release                                                                          | outcome                                                                                                                                                                       |
      | the "order" aggregate declares OrderNoteAdded, and does not use it for its state | the command is accepted, decided on the state that the other event gives                                                                                                      |
      | the "order" aggregate does not declare OrderNoteAdded, and no upcaster takes it  | the call fails UNAVAILABLE, naming the type OrderNoteAdded, business logic is not asked, nothing is recorded, and the command's log line says so; sent again once the release is one that declares it, the command is accepted |

  @PLATFORM-CALL-001
  Rule: With each message, business logic is told its stream, its correlation if it has one, the message that caused it, its sequence once it has one, and when it was recorded or accepted

    Business logic then needs no clock and no lookup, and decides the same when
    it is asked again. A command or a fact has no sequence yet.

  @recorded_at
  @C-0675
  Scenario Outline: The coordinator stamps when it accepted the input on the delivery
    Given the coordinator's clock reads "2026-10-28T12:00:00Z"
    When <input> is accepted for an "order" aggregate
    # Handle for a command, Record for a fact (decision 14.121): either
    # request's recorded_at is stamped before the handler runs.
    Then the request delivered to business code has recorded_at "2026-10-28T12:00:00Z"

    Examples:
      | input                      |
      | an AddItem command         |
      | a RecordItemDelivery fact  |

  @C-2122
  Scenario Outline: Business logic is told where its message belongs, what caused it, and when
    Given all that happens here has correlation "0192f3a4-5b6c-7d8e-9f01-23456789ab02"
    When <message> is given to the business logic of <component> at "2026-10-28T12:00:00Z"
    Then it is told the stream <stream> and that correlation
    And that the message was caused by <cause>, and has <sequence>
    And that it was <when>

    Examples:
      | message                                                                                                  | component                      | stream          | cause                                    | sequence     | when                                                          |
      | a client's AddItem command for order "order-1"                                                           | the aggregate "order"          | order "order-1" | a client                                 | no sequence  | accepted at "2026-10-28T12:00:00Z"                            |
      | an AddItem command for order "order-1", sent by a policy for the event at sequence 4 of shipping "ship-1" | the aggregate "order"         | order "order-1" | the event at sequence 4 of shipping "ship-1" | no sequence | accepted at "2026-10-28T12:00:00Z"                         |
      | a RecordItemDelivery fact for order "order-1", from the carrier's message "ship-S1"                      | the aggregate "order"          | order "order-1" | the carrier's message "ship-S1"          | no sequence  | accepted at "2026-10-28T12:00:00Z"                            |
      | the ItemAdded event that the command "cmd-1" recorded at sequence 3 of order "order-1" at "2026-10-28T11:00:00Z"       | the policy "OrderToInventory"  | order "order-1" | the command "cmd-1"                      | sequence 3   | recorded at "2026-10-28T11:00:00Z"                            |
      | the ItemAdded event that the command "cmd-1" recorded at sequence 3 of order "order-1" at "2026-10-28T11:00:00Z"       | the reactor "ShipmentBooker"   | order "order-1" | the command "cmd-1"                      | sequence 3   | recorded at "2026-10-28T11:00:00Z"                            |
      | the ItemAdded event that the command "cmd-1" recorded at sequence 3 of order "order-1" at "2026-10-28T11:00:00Z"       | the projector "OrderSummary"   | order "order-1" | the command "cmd-1"                      | sequence 3   | recorded at "2026-10-28T11:00:00Z"                            |
