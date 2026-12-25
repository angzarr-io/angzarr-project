Feature: Concurrency - a repeated message, and one that others overtook
  Terms and conflict modes: docs/design/pipeline.md §4 and §5. A handler is
  told that its command met a sequence error by its refusal callback
  (policy_refusal.feature).

  Background:
    Given order "order-1" holds events:
      | sequence | type           |
      | 0        | OrderCreated   |
      | 1        | ItemAdded      |
      | 2        | OrderNoteAdded |
    And its next event will be at sequence 3

  @AGG-REPEAT-001
  Rule: The same id on the same stream is the same message again, even if the stream has since moved on or ended: nothing runs twice, and it is answered with the events it recorded; one that recorded nothing is decided afresh

    A sender whose answer was lost can safely send again. The id is looked up
    before anything else about the stream is judged or its events are read, and
    the content is not compared. What a repeat hears of a projector it names:
    BUS-CALL-001. A deleted root has no events left to know a repeat
    by (AGG-OVER-001).

  @C-0728
  Scenario Outline: A repeated message is answered with the events it recorded, and nothing runs again
    Given <message> was applied to order "order-1", recording an event at sequence 3, and <since>
    When it is sent again with the same id, <stating>
    Then the answer is accepted, with delivery DUPLICATE, holding that event at sequence 3 and no other
    And business logic is not asked, and nothing is recorded

    Examples:
      | message                                                            | since                                       | stating                          |
      | a client's AddItem command, STRICT                                 | nothing else happened                       | stating the sequence 3 it stated |
      | a client's AddItem command, STRICT                                 | the stream has moved on to sequence 7       | stating the sequence 3 it stated |
      | a client's AddItem command, STRICT                                 | nothing else happened                       | stating sequence 9               |
      | a client's AddItem command, its type declared AGGREGATE_HANDLES    | the stream has moved on to sequence 7       | stating the sequence 3 it stated |
      | a client's AddItem command, its type declared COMMUTATIVE          | the stream has moved on to sequence 7       | stating the sequence 3 it stated |
      | a client's AddItem command                                         | the stream was ended                        | stating no sequence              |
      | a client's AddItem command                                         | an event of a type that this release does not know was recorded at sequence 4 | stating no sequence |
      | a policy's AddItem command                                         | the stream has moved on to sequence 7       | stating no sequence              |
      | a reactor's AddItem command, STRICT                                | the stream has moved on to sequence 7       | stating the sequence 3 it stated |
      | a carrier's RecordShipmentDispatch fact, external_id "ship-S1"     | the stream has moved on to sequence 7       | naming the same external_id      |
      | a client's AddItem command for "apple"                             | nothing else happened                       | naming "pear" in place of "apple" |

  @C-1602
  Scenario: Two copies of one command at the same moment are recorded once, and neither is a conflict
    Given AddItem's type is declared STRICT
    And two copies of a client's AddItem command, with the same id and both stating sequence 3, are being decided at the same moment
    When both have been answered
    Then order "order-1" holds one ItemAdded event of it, at sequence 3
    And both answers are accepted and hold that event, one with delivery APPLIED and the other DUPLICATE

  @C-1125
  Scenario Outline: A call cut short once its write has begun completes its step, and a resend finds it
    Given a caller's AddItem command for order "order-1", with its own command_id, whose write has begun
    When <cut>
    Then the AddItem command's ItemAdded event is persisted at sequence 3
    And the caller is not answered the decision, nor told that nothing was recorded
    And a resend of it with the same command_id is answered accepted, holding the same ItemAdded event with delivery DUPLICATE

    Examples:
      | cut                          |
      | the caller's deadline passes |
      | the caller drops the call    |
      | the store takes the write, and its connection breaks before it says so |

  @expected_sequence
  @C-1492
  Scenario Outline: A late copy of a refused command is accepted only if it stated no expected sequence
    # A refusal records nothing, so nothing stops a copy delayed on the way
    # once the target could accept it. A stated number stops that copy; a
    # command should state one where its handler can.
    Given wallet "p-1" at sequence 4 refused a reactor "BuyInDesk"'s HoldFunds, sent because of wallet "p-1"'s own FundsDeposited, which <stated>
    And wallet "p-1" has since recorded a deposit that would cover it
    When a copy of that HoldFunds, delayed on the way, reaches wallet "p-1"
    Then <outcome>

    Examples:
      | stated                                      | outcome                                                           |
      | expected sequence 4, HoldFunds being STRICT | it is answered that the target has moved, and nothing is recorded |
      | stated no expected sequence                 | wallet "p-1" decides on it, and records the hold                  |

  @AGG-REPEAT-002
  Rule: A client's command is known by the id that its sender gave it; a fact from outside by that too or, without one, by the fields that its type marks as the parts of its id; without any of these it is refused, and nothing is recorded

    Only the sender knows whether a second command is meant as a second one.
    A fact has already happened, so its own fields can say which one it is.
    A handler's message gets its id from the event it answers.

  @C-1719
  Scenario Outline: A client's message that nothing identifies is refused
    When a client sends <message>
    Then the call fails INVALID_ARGUMENT, naming the id, which tells it not to send the same again
    And business logic is not asked, and nothing is recorded on order "order-1"

    Examples:
      | message                                                                                              |
      | an AddItem command without an id                                                                     |
      | a RecordShipmentDispatch fact without an id, its type marking no parts of one                        |
      | a RecordPriceSeen fact without an id, its type marking shop and day, and both are empty              |

  @C-1720
  Scenario Outline: A fact without an id is known by the fields its type marks as the parts of one
    Given RecordPriceSeen marks shop and day as the parts of its id, and not the time it was sent
    And order "order-1" recorded a RecordPriceSeen fact without an id, for shop "north" and day 3
    When a client sends another without an id, <differing>
    Then the answer is accepted, with delivery <delivery>, and order "order-1" holds <held>

    Examples:
      | differing                                             | delivery  | held                    |
      | for shop "north" and day 3, sent an hour later        | DUPLICATE | one event of such facts |
      | for shop "north" and day 4                            | APPLIED   | two events of such facts |
      | for shop "south" and day 3                            | APPLIED   | two events of such facts |

  @C-1721
  Scenario: A fact that brings its own id is known by that, whatever its fields hold
    Given RecordPriceSeen marks shop and day as the parts of its id
    And order "order-1" recorded a RecordPriceSeen fact with the id "seen-1", for shop "north" and day 3
    When a client sends one with the id "seen-2", for shop "north" and day 3
    Then the answer is accepted, with delivery APPLIED, and order "order-1" holds two events of such facts

  @AGG-SEQ-001
  Rule: A command may state the sequence it expects; one ahead of the stream is always a sequence error; for one the stream has passed, the command's type says whether it is a sequence error, is for the business logic to settle, or is decided on the stream as it is because the changes do not conflict

    A sender who decided on an old view must not overwrite what it did not
    see. The type's author knows which changes conflict; unless the type says
    otherwise it is an error. A sequence error is a status and no refusal: the
    sender reads again and decides again.

  @expected_sequence
  @C-0160
  Scenario Outline: A command that states the stream's next sequence is decided, whatever happens on other streams
    Given <stream>, and a command whose type is declared <mode>
    And another order records an event while the command is being decided
    When <sender> sends it that command, stating sequence <next>
    Then business logic decides once, with nothing the sender had not seen
    And the command's event is recorded at sequence <next>

    Examples:
      | sender    | mode              | stream                                                                            | next |
      | a client  | STRICT            | order "order-1"                                                                   | 3    |
      | a client  | AGGREGATE_HANDLES | order "order-1"                                                                   | 3    |
      | a client  | COMMUTATIVE       | order "order-1"                                                                   | 3    |
      | a reactor | STRICT            | order "order-1"                                                                   | 3    |
      | a client  | STRICT            | a new order, with no events                                                       | 0    |
      | a client  | STRICT            | an order with a snapshot at sequence 50, and events at sequences 51 and 52        | 53   |

  @expected_sequence
  @C-1008
  Scenario Outline: A command that states another sequence is answered a sequence error, and can be decided again
    Given AddItem's type declares <mode>
    When <sender> sends an AddItem command that states sequence <stated> to <stream>, and <meanwhile>
    Then the call fails ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "<stated>" and actual "<actual>"
    And business logic was asked <times>, and nothing of the command is recorded
    And the same command, stating sequence <actual>, is then decided

    Examples:
      | sender    | mode              | stated | stream                      | meanwhile                                                       | actual | times  |
      | a client  | no conflict mode  | 1      | order "order-1"             | nothing else happens                                            | 3      | never  |
      | a client  | no conflict mode  | 2      | order "order-1"             | nothing else happens                                            | 3      | never  |
      | a client  | no conflict mode  | 4      | order "order-1"             | nothing else happens                                            | 3      | never  |
      | a client  | AGGREGATE_HANDLES | 5      | order "order-1"             | nothing else happens                                            | 3      | never  |
      | a client  | COMMUTATIVE       | 5      | order "order-1"             | nothing else happens                                            | 3      | never  |
      | a client  | no conflict mode  | 5      | a new order, with no events | nothing else happens                                            | 0      | never  |
      | a client  | no conflict mode  | 3      | order "order-1"             | another write comes first, at sequence 3, while it is decided   | 4      | once   |
      | a reactor | STRICT            | 1      | order "order-1"             | nothing else happens                                            | 3      | never  |

  @expected_sequence
  @C-1013
  Scenario Outline: An outdated AGGREGATE_HANDLES command is decided with what its sender had not seen
    Given AddItem's type is declared AGGREGATE_HANDLES, and business logic adds the item whatever came between
    When <sender> sends order "order-1" an AddItem command that states sequence <stated>, and <meanwhile>
    Then business logic last decides on the state after sequence <last>, and is told that the sender had not seen <unseen>
    And one ItemAdded event of the command is recorded, right after that

    Examples:
      | sender    | stated | meanwhile                                                                       | last | unseen                                                         |
      | a client  | 1      | nothing else happens                                                            | 2    | the ItemAdded at sequence 1 and the OrderNoteAdded at sequence 2 |
      | a reactor | 1      | nothing else happens                                                            | 2    | the ItemAdded at sequence 1 and the OrderNoteAdded at sequence 2 |
      | a client  | 2      | another write comes first, a DiscountApplied at sequence 3, while it is decided | 3    | the OrderNoteAdded at sequence 2 and the DiscountApplied at sequence 3 |

  @expected_sequence
  @C-1016
  Scenario Outline: An outdated COMMUTATIVE command that conflicts with nothing since is recorded
    Given AddItem's type is declared COMMUTATIVE, and ItemAdded is declared to commute with OrderNoteAdded
    When <sender> sends order "order-1" an AddItem command that states sequence <stated>, though <unseen> is there
    Then business logic decides once, on the state after sequence <stated>
    And the command is accepted, its ItemAdded event recorded right after that

    Examples:
      | sender    | stated | unseen            |
      | a client  | 2      | an OrderNoteAdded |
      | a reactor | 2      | an OrderNoteAdded |

  @expected_sequence
  @C-2259
  Scenario: Several COMMUTATIVE commands that were decided on one view are all recorded
    Given AddItem's type is declared COMMUTATIVE, and ItemAdded is declared to commute with itself
    And three clients have each read order "order-1" as it is, its next event to be at sequence 3
    When each of the three sends it an AddItem command that states sequence 3
    Then all three are accepted, their ItemAdded events recorded at sequences 3, 4 and 5

  @expected_sequence
  @C-1017
  Scenario Outline: An outdated COMMUTATIVE command that conflicts with one change since is a sequence error
    Given AddItem's type is declared COMMUTATIVE, and ItemAdded is declared to commute with OrderNoteAdded and nothing else
    When <sender> sends order "order-1" an AddItem command that states sequence <stated>, and <meanwhile>
    Then the call fails ABORTED with reason ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH, expected "<stated>" and actual "<actual>"
    And nothing of the command is recorded

    Examples:
      | sender    | stated | meanwhile                                                                       | actual |
      | a client  | 1      | nothing else happens, an ItemAdded being there at sequence 1                    | 3      |
      | a reactor | 1      | nothing else happens, an ItemAdded being there at sequence 1                    | 3      |
      | a client  | 2      | another write comes first, an OrderCancelled at sequence 3, while it is decided | 4      |

  @AGG-SEQ-002
  Rule: A command that states no sequence, and every fact, is decided on the stream as it is, and again if another write came first

    The sender said that it does not depend on what it saw. Its message is not
    lost to a race.

  @C-0155
  Scenario Outline: A message that states no sequence is decided on the present state
    When <sender> sends <message> to <stream>
    Then business logic decides on all of that stream's <held> events
    And its event is recorded at sequence <held>

    Examples:
      | sender    | message                                                 | stream                                              | held |
      | a client  | an AddItem command that states no sequence              | order "order-1"                                     | 3    |
      | a policy  | an AddItem command that states no sequence              | order "order-1"                                     | 3    |
      | a carrier | a RecordShipmentDispatch fact                           | order "order-1"                                     | 3    |
      | a client  | a CreateOrder command that states no sequence           | a new order                                         | 0    |
      | a client  | a CreateOrder command that states no sequence           | a new order that follows one that was deleted       | 0    |

  @write_race
  @C-0719
  Scenario Outline: A message that another write overtakes is decided again, on the new state
    Given business logic is deciding <message> for order "order-1"
    When another write lands an event at sequence 3 first
    Then business logic decides again, knowing that event
    And the message is accepted, and only what was decided the second time is recorded, at sequence 4

    Examples:
      | message                                      |
      | an AddItem command that states no sequence   |
      | a RecordShipmentDispatch fact                |

  @write_race
  @C-1011
  Scenario Outline: A message overtaken at every try is given back to its sender
    Given another write to order "order-1" comes first each time business logic decides
    When a client sends <message> through <rpc>
    Then the call fails ABORTED with reason ANGZARR_REASON_RETRY_CAP_EXHAUSTED, which tells it to try again later
    And nothing of the message is recorded, and no dead letter is kept

    Examples:
      | message                                    | rpc        |
      | an AddItem command that states no sequence | Handle     |
      | an AddItem command that states no sequence | HandleSync |
      | a RecordShipmentDispatch fact              | Record     |
      | a RecordShipmentDispatch fact              | RecordSync |
