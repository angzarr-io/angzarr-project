Feature: An ingester - an outside feed's records, recorded as facts
  An ingester (decision 14.224) turns the records of an outside feed into
  facts, each with the record's own id. Its coordinator keeps them in a buffer
  until their aggregates have recorded them, and keeps where the feed stands.
  Some sources, such as a webhook's sender, keep their own place. A fact to a
  stream that is over: C-2509. See docs/design/ingesters.md.

  Background:
    Given an ingester "PaymentFeed" that turns each settled payment of the feed "payments-0" into the fact PaymentSettled for aggregate "payment"
    And the feed "payments-0" holds the settled payments "pi_1" to "pi_4", in that order

  @INGEST-TAKE-001
  Rule: What an ingester hands in is confirmed once it is saved, together with the place in its feed, whatever its aggregate does meanwhile

    A source may forget what was confirmed to it. So a target that is away, or
    a fact that cannot be recorded, stops no source. The buffer is limited by
    the ingester's database alone: when that takes nothing more, nothing is
    confirmed, and the source keeps the record.

  @ingester_delivery
  @C-2510
  Scenario Outline: Records are taken in while their aggregate is away
    Given an ingester whose source is <source>
    And aggregate "payment" cannot be reached
    When payments "pi_1" and "pi_2" are handed in
    Then both are confirmed, and nothing is on the DLQ
    And once "payment" can be reached, it records PaymentSettled once for each of them, with nothing more handed in

    Examples:
      | source                         |
      | a feed whose place angzarr has |
      | a webhook                      |

  @ingester_delivery
  @C-2511
  Scenario Outline: When the ingester's database takes nothing more, nothing is confirmed
    Given an ingester whose source is <source>, and whose store, <store>, takes nothing more
    When payment "pi_3" is handed in
    Then it is not confirmed, the ingester is told so, and an alert is raised that the store cannot be written
    And once the store takes writes again, and the source has handed "pi_3" over once more, it is recorded once

    Examples:
      | source                         | store      |
      | a feed whose place angzarr has | SQLite     |
      | a feed whose place angzarr has | PostgreSQL |
      | a webhook                      | SQLite     |

  @ingester_delivery
  @C-2512
  Scenario: Records that hold nothing of interest move the feed on
    Given the feed "payments-0" goes on with "pi_5" and "pi_6", which are not settled
    When "PaymentFeed" has read the feed to its end, and is started again
    Then it reads on after "pi_6", and nothing was recorded for "pi_5" and "pi_6"

  @INGEST-FEED-001
  Rule: An ingester goes on after the last record that was confirmed to it, and a record that is handed in twice is recorded once

    angzarr keeps where each feed stands, and the ingester asks before it reads.
    Where nobody can say, nothing is read: that is never taken for a feed that
    was never read. A crash or a slow answer can bring a record twice, and a
    source may tell one again for another stream. The ingester keeps the ids of
    the last days' records, and never their content; after that the aggregate
    still knows the record in the stream that has it.

  @ingester_delivery
  @C-1297
  Scenario: An ingester that starts again reads on where its feed stands
    Given the payments "pi_1" to "pi_3" were confirmed
    When "PaymentFeed" is started again
    Then it reads the feed "payments-0" after "pi_3", and nothing before it
    And PaymentSettled is recorded once for each of "pi_1" to "pi_4"

  @ingester_delivery
  @C-1298
  Scenario Outline: A record that comes twice is recorded once
    Given an ingester whose source is <source>
    And it stopped without warning <moment>
    When it is started again, and the source has handed over what was not confirmed to it
    Then PaymentSettled is recorded once for "pi_4"

    Examples:
      | source                         | moment                                                               |
      | a feed whose place angzarr has | after "pi_4" was saved, and before that was confirmed                |
      | a webhook                      | after "pi_4" was saved, and before that was confirmed                |
      | a feed whose place angzarr has | after "pi_4" was recorded, and before it was removed from the buffer |

  @ingester_delivery
  @C-2590
  Scenario Outline: A record that its source tells again later is not recorded again
    Given an ingester whose source is <source>
    And the payment "pi_4" was recorded for account "acc-1"
    When its source hands over "pi_4" again, for account <account>, together with the new payment "pi_5"
    Then "PaymentFeed" is told that "pi_4" was there already and "pi_5" was taken in
    And only "pi_5" is recorded

    Examples:
      | source                         | account |
      | a feed whose place angzarr has | "acc-1" |
      | a feed whose place angzarr has | "acc-2" |
      | a webhook                      | "acc-2" |

  @ingester_delivery
  @C-2591
  Scenario: Of two calls that hand in one record at the same moment, one takes it in
    Given an ingester whose source is a webhook, and two copies of it
    When both are handed the payment "pi_5" at the same moment
    Then one says that "pi_5" was taken in and the other that it was there already, and it is recorded once

  @ingester_delivery
  @C-2594
  Scenario Outline: Two facts from one record need two ids, whatever their types
    Given a transfer "tr_7" that gives one fact that account "acc-1" was debited and one that account <credited> was credited
    When "PaymentFeed" hands them in one after the other, both with the id "tr_7"
    Then it is told that the first was taken in and the second was there already, and only the debit is recorded
    And once it hands the credit in with an id of its own, that is recorded too

    Examples:
      | credited |
      | "acc-1"  |
      | "acc-2"  |

  @ingester_delivery
  @C-2592
  Scenario: A record is known for as long as its ingester keeps ids
    Given an ingester whose source is a webhook, and which keeps ids for 30 days
    And the payment "pi_4" was recorded for account "acc-1"
    When 31 days later the payment "pi_5" is handed in, and after it "pi_4" again for account "acc-1"
    Then the ingester's store no longer knew "pi_4", and "payment" has recorded it once

  @ingester_delivery
  @C-1299
  Scenario: While nobody can say where a feed stands, nothing of it is read
    Given the store of "PaymentFeed" cannot be reached
    When "PaymentFeed" is started
    Then nothing of the feed "payments-0" is read
    And once the store can be reached, it reads on where the feed stands, and not from its beginning

  @ingester_delivery
  @C-2513
  Scenario: Of two copies that read the same feed, one takes in each record
    Given the payments "pi_1" and "pi_2" were confirmed, and two copies of "PaymentFeed" run during a release
    When the first has handed in "pi_3", and the second hands in "pi_3" as well
    Then the second is refused with reason ANGZARR_REASON_POSITION_MOVED, and finds the feed after "pi_3" once it asks again
    And PaymentSettled is recorded once for "pi_3"

  @ingester_delivery
  @C-2514
  Scenario: What a copy that is gone for good had taken in is recorded by another
    Given two copies of "PaymentFeed" run, and one has confirmed "pi_4" and is gone for good before that is recorded
    When the feed "payments-0" brings nothing more
    Then the other copy sees to it that PaymentSettled is recorded once for "pi_4"

  @INGEST-SEND-001
  Rule: The facts of one feed are recorded in the feed's order, and nothing of a fact stays with the ingester once its aggregate has recorded it

    angzarr keeps no history of what came in: the aggregate's stream is the
    record. What a file or a database server still holds of removed content:
    STORE-DELETE-002. A source that keeps its own place has no order of its own,
    and only facts for the same stream wait for one another.

  @ingester_delivery
  @C-2515
  Scenario: The facts of one feed are recorded in its order, whichever streams they are for
    Given payments "pi_1" to "pi_4" are of different accounts, each a stream of its own
    When "PaymentFeed" hands them all in at once
    Then each is recorded before the one after it is sent

  @ingester_delivery
  @C-2516
  Scenario Outline: Nothing of a recorded fact stays with the ingester
    Given the store of "PaymentFeed" is <store>
    And payment "pi_4" of "Ada Lovelace" was confirmed
    When its aggregate has recorded PaymentSettled for it
    Then "Ada Lovelace" is found in <where>
    And the feed "payments-0" still stands after "pi_4"

    Examples:
      | store      | where                                                                               |
      | SQLite     | no table of that store, and in none of its bytes once its last connection is closed |
      | PostgreSQL | no table of that store                                                              |

  @INGEST-STUCK-001
  # The title is [proposed].
  Rule: A fact that its aggregate cannot record leaves a dead letter, and what follows in its feed waits until the aggregate can record it or an operator throws it out; taking in goes on

    The source was told that the record is done, so the dead letter is the only
    copy: while its feed waits for it, it is thrown out only by an operator who
    says that the fact may be lost. Where the source keeps its own place, no
    feed waits, and he need not say it.
    The fact stays as it was handed in, so a
    release of the aggregate mends it, and one of the ingester does not. How
    often a failure is tried: BUS-STUCK-002. A stream that is over holds
    nothing up: BUS-STUCK-008. As the fact is given again it goes back to its place in
    the buffer, in the write that takes its dead letter away, so it is always in one of
    the two (C-2624). From then on it cannot be thrown out, until it has failed for good again.

  @ingester_delivery
  @C-1300
  Scenario Outline: A fact that its aggregate fails on holds its feed until a release of the aggregate
    Given aggregate "payment" fails for good on the fact of "pi_3"
    When "PaymentFeed" hands in "pi_3" and "pi_4"
    Then both are confirmed, one dead letter of "PaymentFeed" holds the fact of "pi_3" with its feed, and an alert is raised
    And the fact of "pi_4" is not sent
    When a release of "payment" can record it, and <what comes next>
    Then "pi_3" and then "pi_4" are recorded, once each, and the dead letter has left the DLQ

    Examples:
      | what comes next                        |
      | the operator puts the dead letter back |
      | the feed brings its next record        |

  @ingester_delivery
  @C-2624
  Scenario: A fact that is put back is not lost in a crash, and keeps its place
    Given a dead letter of "PaymentFeed" holds the fact of "pi_3", the fact of "pi_4" waits behind it, and aggregate "payment" can record both now
    When the operator puts the dead letter back, and the program crashes before the fact is sent
    And the program starts again, and the feed brings nothing more
    Then "pi_3" and then "pi_4" are recorded, once each, and no dead letter holds either

  @ingester_delivery
  @C-2517
  Scenario: Without a feed, a fact that cannot be recorded holds up only its own stream
    Given an ingester whose source is a webhook, and aggregate "payment" fails for good on the fact of "pi_1" for account "acc-1"
    When payment "pi_2" of account "acc-1" and payment "pi_3" of account "acc-2" are handed in after it
    Then "pi_3" is recorded, and "pi_2" waits behind the dead letter of "pi_1"

  @ingester_delivery
  @C-2520
  Scenario: The only copy of a fact that others wait behind is not thrown out by accident
    Given dead letter 41 of "PaymentFeed" holds the fact of "pi_3", on which aggregate "payment" fails, and the fact of "pi_4" waits behind it
    When the operator throws out dead letter 41
    Then the call fails FAILED_PRECONDITION with reason ANGZARR_REASON_DEAD_LETTER_ONLY_COPY, and dead letter 41 is as it was
    And he is told which fact would be lost, by its type, its stream and its id

  @ingester_delivery
  @C-2599
  Scenario: An operator who says that the fact may be lost has its feed go on without it
    Given dead letter 41 of "PaymentFeed" holds the fact of "pi_3", on which aggregate "payment" fails, and the fact of "pi_4" waits behind it
    When the operator throws out dead letter 41, saying that its only copy may be lost
    Then dead letter 41 and its alert are gone, "pi_3" is never recorded, and "pi_4" is recorded
    And the feed "payments-0" still stands after "pi_4"
    And the log warns which fact was lost, by its type, its stream and its id, and holds nothing of what it says

  @ingester_delivery
  @C-2595
  Scenario: Without a feed, a fact that cannot be recorded may be thrown out
    Given an ingester whose source is a webhook, and dead letter 41 of "PaymentFeed" holds the fact of "pi_1", on which aggregate "payment" fails, and payment "pi_2" of the same account waits behind it
    When the operator throws out dead letter 41
    Then "pi_1" is in no dead letter and is never recorded, and "pi_2" is recorded
    And "pi_1" may be handed in again

  @ingester_delivery
  @C-2593
  Scenario: A record whose dead letter was thrown out may be handed in again
    Given the fact of "pi_3" was for an account's stream that was ended, and is in a dead letter of "PaymentFeed"
    When the operator throws the dead letter out
    And the source hands over "pi_3" again, corrected, for another account
    Then "pi_3" is recorded for that account

  @INGEST-CALL-001
  Rule: Only the ingester's own program can hand facts in, and only facts that the ingester declares and that can be sent

    Whoever could call could move a feed. What can be known to be wrong when it
    is handed in is refused then, while the source still has the record.

  @ingester_delivery
  @C-1301
  Scenario: An ingester records facts only
    Given an ingester's declaration whose sends name the command "ChargeCard"
    When its code is generated
    Then that is refused, naming "ChargeCard"

  @ingester_delivery
  @C-2518
  Scenario Outline: What cannot be sent is refused as it is handed in
    When "PaymentFeed" hands in "pi_1" and <what>
    Then the call fails <answer>
    And neither is saved, and the feed "payments-0" stands where it stood

    Examples:
      | what                                          | answer                                                |
      | a fact of a type that its sends do not list   | INTERNAL with reason ANGZARR_REASON_UNDECLARED_OUTPUT |
      | a fact that names no root                     | INVALID_ARGUMENT                                      |
      | a fact with no id, nor marked parts of one    | INVALID_ARGUMENT                                      |
      | a fact larger than the ingester's store takes | INTERNAL with reason ANGZARR_REASON_WRITE_TOO_LARGE   |

  @ingester_delivery
  @C-2519
  Scenario Outline: Nobody but the ingester's own program can hand facts in
    Given "PaymentFeed" runs in a pod beside its coordinator
    When <who> asks to hand in a fact
    Then <outcome>

    Examples:
      | who                                              | outcome                        |
      | the ingester's own program                       | it is taken in                 |
      | a program elsewhere that reaches the pod's ports | it finds no such service there |
