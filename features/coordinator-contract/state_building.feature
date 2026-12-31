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
    nothing. One behind a usable snapshot is not read. An old event becomes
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
    Then the upcaster is given that payload alone, with no page and no sequence, and its answer is marked as having no sequence
    And business logic is given <current> for "apple", and never the old form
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
  Scenario Outline: An event that must be read and cannot be stops the decision
    Given order "order-1" holds <history>
    When a client sends an AddItem command to order "order-1"
    Then <outcome>

    Examples:
      | history                                                                                | outcome                                                                                                                                                          |
      | an ItemAdded event whose content does not decode                                       | the call fails DATA_LOSS with reason ANGZARR_REASON_PAYLOAD_UNDECODABLE, kind "event" and its type, an alert is raised, and nothing is recorded                  |
      | an ItemAdded event that decodes, but that business logic fails to apply                | the call fails INTERNAL with reason ANGZARR_REASON_FOLD_FAILED, naming its sequence, an alert is raised, and nothing is recorded                                |
      | an ItemAdded event whose content does not decode, and a usable snapshot after it       | the command is accepted, and its event recorded                                                                                                                  |

  @C-0288
  Scenario Outline: An event the release knows and does not use is passed over; one it does not know stops the decision
    Given order "order-1" holds an OrderCreated event, then an OrderNoteAdded event, and <release>
    When a client sends an AddItem command to order "order-1"
    Then <outcome>

    Examples:
      | release                                                                          | outcome                                                                                                                                                                       |
      | the "order" aggregate declares OrderNoteAdded, and does not use it for its state | the command is accepted, decided on the state that the other event gives                                                                                                      |
      | the "order" aggregate does not declare OrderNoteAdded, and no upcaster takes it  | the call fails UNAVAILABLE, naming the type OrderNoteAdded, business logic is not asked, nothing is recorded, and the command's log line says so; sent again once the release is one that declares it, the command is accepted |

  @AGG-STATE-003
  Rule: An event that its aggregate cannot work into its state is not recorded

    Once in the history it would fail every later loading of its stream, and
    history is never corrected. So a decision is recorded only if the state
    can take all its events: all of them, or none. That holds for the release
    that decides; an event that a later one cannot apply: C-0293. Handlers have
    no say in it. To its sender it is a failure of the business logic like any
    other: AGG-FAIL-001, PLATFORM-FAIL-001.

  @C-2600
  Scenario Outline: If the state cannot take one event of a decision, none of them is recorded, and the client is told
    Given order "order-1" holds OrderCreated and ItemAdded "apple"
    And the projector "OrderSummary" follows "order", and has handled both
    And business logic answers <message> with <events>, and <trouble> when it applies the DiscountApplied
    When a client sends <message> to order "order-1"
    Then order "order-1" holds OrderCreated and ItemAdded "apple", and nothing more
    And no event waits for "OrderSummary"
    And the call fails <error>, which tells it <repeat>
    And an alert is raised, naming "order"
    When a client sends an AddNote command to order "order-1"
    Then its OrderNoteAdded event is the next that "OrderSummary" is handed, and the only one

    Examples:
      | message                   | events                             | trouble | error                                                                                                      | repeat                               |
      | an AddItem command        | a DiscountApplied                  | fails   | INTERNAL with reason ANGZARR_REASON_FOLD_FAILED_EMITTED, sequence "2"                                      | not to send the same again           |
      | a RecordItemDelivery fact | a DiscountApplied                  | fails   | INTERNAL with reason ANGZARR_REASON_FOLD_FAILED_EMITTED, sequence "2"                                      | not to send the same again           |
      | an AddItem command        | a DiscountApplied                  | crashes | UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and cause "ANGZARR_REASON_HANDLER_PANICKED" | that sending the same again may help |
      | a RecordItemDelivery fact | a DiscountApplied                  | crashes | UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and cause "ANGZARR_REASON_HANDLER_PANICKED" | that sending the same again may help |
      | an AddItem command        | an ItemAdded and a DiscountApplied | fails   | INTERNAL with reason ANGZARR_REASON_FOLD_FAILED_EMITTED, sequence "3"                                      | not to send the same again           |
      | a RecordItemDelivery fact | an ItemAdded and a DiscountApplied | crashes | UNAVAILABLE with reason ANGZARR_REASON_UNHANDLED_HANDLER_ERROR and cause "ANGZARR_REASON_HANDLER_PANICKED" | that sending the same again may help |

  @C-2601
  Scenario Outline: The next message is decided on the state as it was
    Given order "order-1" holds OrderCreated and ItemAdded "apple"
    And business logic answers an AddItem command with an ItemAdded and a DiscountApplied, and <trouble> when it applies the DiscountApplied
    And a client's AddItem command to order "order-1" has failed on that
    When a client sends a RecordItemDelivery fact to order "order-1"
    Then it is decided on the state of an order with the items "apple"
    And its event is recorded at sequence 2

    Examples:
      | trouble |
      | fails   |
      | crashes |

  @C-2602
  Scenario Outline: A handler's message whose event the state cannot take leaves the event that led to it on the DLQ
    Given order "order-1" holds OrderCreated and ItemAdded "apple"
    And business logic answers <message> with a DiscountApplied, and <trouble> when it applies the DiscountApplied
    And the policy "ShipmentToOrder" of aggregate "shipping", set to three crashes, answers ShipmentDelayed with <message> for order "order-1"
    When shipping "ship-1" records ShipmentDelayed
    Then order "order-1" holds OrderCreated and ItemAdded "apple", and nothing more
    And the message was decided <times>, and one dead letter of "ShipmentToOrder" holds the ShipmentDelayed event, with <reason>
    And an alert is raised once

    Examples:
      | message                   | trouble | times       | reason                             |
      | an AddItem command        | fails   | once        | ANGZARR_REASON_FOLD_FAILED_EMITTED |
      | a RecordItemDelivery fact | fails   | once        | ANGZARR_REASON_FOLD_FAILED_EMITTED |
      | an AddItem command        | crashes | three times | ANGZARR_REASON_HANDLER_PANICKED    |

  @PLATFORM-CALL-001
  Rule: With each message, business logic is told its stream, its correlation if it has one, the message that caused it, its sequence once it has one, and when it was recorded or accepted

    Business logic then needs no clock and no lookup, and decides the same when
    it is asked again. A command or a fact has no sequence yet.

  @recorded_at
  @C-0675
  Scenario Outline: The coordinator stamps when it accepted the input, and says the same when it asks again
    Given <input> is accepted for an "order" aggregate at "2026-10-28T12:00:00Z"
    And another event is recorded while business logic decides on it
    When business logic is asked again five seconds later, on the state that includes that event
    # Handle for a command, Record for a fact (decision 14.121): either
    # request's recorded_at is stamped before the handler runs.
    Then both requests delivered to business code have recorded_at "2026-10-28T12:00:00Z"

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

  @C-2255
  Scenario: A command that came with no correlation begins one
    Given a client's AddItem command "0192f3a4-5b6c-7d8e-9f01-23456789ab03" for order "order-1" that carries no correlation
    When it is given to the business logic of the aggregate "order"
    Then the correlation that it is told is "0192f3a4-5b6c-7d8e-9f01-23456789ab03", the command's own id
