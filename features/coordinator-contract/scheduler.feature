Feature: The scheduler - an aggregate is told that a time it waits for has come
  The scheduler is a package of ordinary components that an application adds
  if it wants alarms. An alarm is a wish to be told once a time is reached;
  its target is the stream that is told, and its name is unique within that
  target. The alarm fires when the scheduler records that its time was
  reached. What a passed time means is the target's to decide, and it
  compares what it is told with its own state, since a cancel or a new time
  can cross an alarm that has just fired. See docs/design/scheduler.md.

  Background:
    Given an application that contains the scheduler, whose platform says that it is 10:00
    And an "order" aggregate and a "payment" aggregate, which both take alarms

  @SCHED-SET-001
  Rule: When the time an alarm is set for is reached, its target is given a fact that names the alarm and that time

    "That time" is the one the alarm was set for, not the one at which it
    fired: the target knows by it whether the alarm is an old one.

  @scheduler
  @C-1920
  Scenario: The target is told the name of its alarm, and the time it was set for
    Given the alarm "pay" of order "order-1" is set for 10:15
    When the scheduler finds it due at 10:17
    Then order "order-1" is given one RecordAlarm fact, which names "pay" and 10:15
    And no other stream is given one

  @scheduler
  @C-2309
  Scenario Outline: An alarm that lacks its time, its name or its target is not set, and its sender's operator hears of it
    Given the alarm "pay" of order "order-1" is set for 10:15
    And a policy "PaymentDeadline" from "order" answers OrderPlaced with an alarm <lacking>
    When order "order-1" records OrderPlaced
    Then "PaymentDeadline" has a dead letter for that event at once, and an alert is raised
    And the scheduler records nothing for it, and "pay" still fires at 10:15

    Examples:
      | lacking                                         |
      | "remind" for order "order-1" that names no time |
      | for order "order-1" and 10:30 that has no name  |
      | "remind" for 10:30 whose target names no stream |

  @SCHED-SET-002
  Rule: When an alarm is set again before it fires, only the new time counts

  @scheduler
  @C-1921
  Scenario Outline: An alarm that was moved fires once, at its new time
    Given the alarm "pay" of order "order-1" was set for 10:15, and then set again for <new time>
    When the time goes from 10:00 to 11:00
    Then order "order-1" is given one RecordAlarm fact for "pay", which names <new time>, and none that names another time

    Examples:
      | new time |
      | 10:05    |
      | 10:30    |

  @scheduler
  @C-2265
  Scenario: An alarm set again for the same time stays as it is
    Given the alarm "pay" of order "order-1" is set for 10:15
    When it is set again for 10:15
    Then the scheduler records nothing for that
    And once 10:15 is reached, order "order-1" is given one RecordAlarm fact for "pay"

  @SCHED-SET-003
  Rule: When an alarm is set for a time that has passed, it fires as soon as the scheduler next looks

    Refusing it would lose the deadline whenever the handler that sets it was
    behind.

  @scheduler
  @C-1922
  Scenario: An alarm for a time that has passed is not lost
    When the alarm "pay" of order "order-1" is set for 09:45
    Then order "order-1" is given a RecordAlarm fact that names "pay" and 09:45, though it is still 10:00

  @SCHED-SET-004
  Rule: When an alarm is set again after it fired, it fires again

  @scheduler
  @C-1923
  Scenario Outline: An alarm that has fired can be set anew
    Given the alarm "pay" of order "order-1" was set for 10:15 and has fired
    When it is set again for <time>, and that time is reached
    Then order "order-1" is given a second RecordAlarm fact, which names "pay" and <time>, and is not taken for a repeat of the first

    Examples:
      | time  |
      | 10:45 |
      | 10:15 |

  @SCHED-CANCEL-001
  Rule: When an alarm is cancelled before it fires, its target is not told of it

    If the alarm fired first, its fact is already on its way, and the target
    passes it over.

  @scheduler
  @C-1924
  Scenario: A cancelled alarm stays silent, and the target's others do not
    Given the alarms "pay" and "remind" of order "order-1" are both set for 10:15
    And "pay" was cancelled at 10:10
    When 10:15 is reached
    Then order "order-1" is given a RecordAlarm fact for "remind", and none for "pay"

  @SCHED-CANCEL-002
  Rule: When an alarm that is not set is cancelled, the cancel is accepted and nothing changes

  @scheduler
  @C-1925
  Scenario Outline: Cancelling what is not set does no harm
    Given the alarm "pay" of order "order-1" <state>
    And the alarm "remind" of order "order-1" is set for 10:30
    When "pay" is cancelled
    Then the cancel is accepted, and the scheduler records nothing
    And "remind" still fires at 10:30

    Examples:
      | state                       |
      | was never set               |
      | has fired                   |
      | was cancelled a moment ago  |

  @SCHED-CANCEL-004
  Rule: If a cancel does not name its alarm, it is an error of its sender, and no alarm is cancelled

  @scheduler
  @C-1926
  Scenario: A cancel without a name cancels nothing, and its sender's operator hears of it
    Given the alarm "pay" of order "order-1" is set for 10:15
    And a policy "PaymentDeadline" from "order" answers OrderPaid with a cancel that names no alarm
    When order "order-1" records OrderPaid
    Then "PaymentDeadline" has a dead letter for that event, and an alert is raised
    And "pay" still fires at 10:15

  @SCHED-FIRE-001
  Rule: An alarm never fires before its time, by the time the platform gives

  @scheduler
  @C-1927
  Scenario: An alarm waits for its time to the end
    Given the alarm "pay" of order "order-1" is set for 10:15
    When the scheduler looks at one second before 10:15, and again at 10:15
    Then the first look gives order "order-1" nothing, and the second gives it the RecordAlarm fact

  @SCHED-FIRE-002
  Rule: However often the scheduler is told that an alarm is due, its target is given it as one and the same fact

  @scheduler
  @C-1928
  Scenario Outline: An alarm that is found due twice is recorded once by its target
    Given the alarm "pay" of order "order-1" is set for 10:15
    When 10:15 is reached, and <why twice>
    Then every RecordAlarm fact that order "order-1" is given for it has the same id
    And order "order-1" records it once

    Examples:
      | why twice                                                                                                         |
      | two copies of the application both find the alarm due                                                             |
      | the scheduler finds it due again, its own list being behind                                                       |
      | the application crashes just after the fact was given and before that is saved, and is started again              |
      | the application crashes after the alarm was recorded as fired and before the fact was given, and is started again |

  @scheduler
  @C-2467
  Scenario Outline: An alarm on its way at a crash still reaches its target, with no further alarm needed
    # An order that nobody pays records nothing more: the alarm was to cause it.
    Given an application whose events are carried by <event bus>, and a policy that sets the alarm "pay" for 10:15 once order "order-1" is placed
    And the application crashed <moment>
    When it is started again, and nobody does anything more
    Then order "order-1" is given the RecordAlarm fact of "pay", not before 10:15, and records it once

    Examples:
      | event bus          | moment                                                              |
      | the in-process bus | just after the order was placed, before the policy heard of it      |
      | the in-process bus | just after the alarm was recorded as set, before the list had it    |
      | the in-process bus | just after the alarm was recorded as fired, before anybody was told |

    @parked
    Examples:
      | event bus | moment                                                                 |
      | NATS      | just after the alarm was recorded as fired, before the broker had that |
      | RabbitMQ  | just after the alarm was recorded as fired, before the broker had that |

  @scheduler
  @C-2615
  Scenario: An alarm is not lost when putting it on the scheduler's list takes too long
    # An order that nobody pays records nothing more: nobody would bring it back.
    Given the alarm "pay" of order "order-1" is set for 10:15, and the scheduler's list did not take it in the time that a step may last
    When the list can be written again, and nobody does anything more
    Then order "order-1" is given the RecordAlarm fact of "pay", not before 10:15, and records it once

  @SCHED-FIRE-003
  Rule: When alarms came due while the scheduler was not running, each fires once after the next start

  @scheduler
  @C-1929
  Scenario: Alarms that came due during a stop are caught up on
    Given the alarms "pay" of order "order-1", set for 10:15, and "pay" of order "order-2", set for 10:30
    And the application was stopped at 10:05
    When it is started again at 12:00, and once more at 13:00
    Then order "order-1" and order "order-2" are each given their RecordAlarm fact once, after the first of these starts, with no other event needed

  @SCHED-FIRE-004
  Rule: While one target cannot be told, or one alarm cannot be fired, the alarms of other targets still fire and reach them

  @scheduler
  @C-1930
  Scenario Outline: One alarm in trouble holds up no other target
    Given the alarm "settle" of payment "pay-1" is set for 10:15, and the alarm "pay" of order "order-1" for 10:20
    And <trouble>
    When 10:20 is reached
    Then order "order-1" is given its RecordAlarm fact

    Examples:
      | trouble                                                                |
      | the "payment" aggregate cannot be reached                              |
      | the scheduler fails each time it is told that "settle" is due          |

  @SCHED-FIRE-006
  Rule: When an alarm's target does not take alarms, an operator is alerted, the alarm is passed over, and those of other targets still reach them

    Its aggregate may have been retired, or its author forgot to declare the
    fact. A few such targets must not stop the alarms of all.

  @scheduler
  @C-1931
  Scenario Outline: An alarm for a target that takes none is passed over with an alert
    Given a "returns" aggregate that <takes none>
    And the alarm "expire" of returns "ret-1" is set for 10:15, and the alarm "pay" of order "order-1" for 10:20
    When 10:20 is reached
    Then an alert names returns "ret-1", and nothing is recorded there
    And no dead letter is kept, that alarm counts as handled, and it is not tried again
    And order "order-1" is given its RecordAlarm fact

    Examples:
      | takes none                               |
      | does not take alarms                     |
      | was retired after the alarm had been set |

  @SCHED-FIRE-005
  Rule: The fact given to a target carries the correlation of the event that led to the alarm

  @scheduler
  @C-1932
  Scenario: What an alarm causes belongs to the work that set it
    Given a policy "PaymentDeadline" from "order" that answers OrderPlaced with an alarm for that order
    And order "order-1" recorded OrderPlaced under correlation "0192a6b0-0000-7000-8000-0000000000c1", and order "order-2" under correlation "0192a6b0-0000-7000-8000-0000000000c2"
    When both alarms fire
    Then order "order-1" is given its RecordAlarm fact under correlation "0192a6b0-0000-7000-8000-0000000000c1", and order "order-2" under "0192a6b0-0000-7000-8000-0000000000c2"

  @SCHED-CLOCK-001
  Rule: The scheduler takes the time only from its platform

    So a test can set the time, and a changed clock is followed.

  @scheduler
  @C-1933
  Scenario: The computer's own clock counts for nothing
    Given the alarm "pay" of order "order-1" is set for 10:15
    When the computer's own clock passes 10:15 while the platform still says 10:00
    Then order "order-1" is given nothing
    When the platform says that it is 10:15
    Then order "order-1" is given its RecordAlarm fact

  @scheduler
  @C-2266
  Scenario Outline: A time that jumps is noticed within the scheduler's longest pause
    Given the alarm "pay" of order "order-1" is set for 10:15, and the scheduler waits for it
    And the platform <setting>
    When <jump>
    Then order "order-1" is given its RecordAlarm fact within <pause>

    Examples:
      | setting                             | jump                                               | pause      |
      | names no longest pause              | the platform's time is changed from 10:00 to 10:20 | a minute   |
      | names a longest pause of 10 seconds | the platform's time is changed from 10:00 to 10:20 | 10 seconds |
      | names no longest pause              | the computer sleeps from 10:05 to 11:00, and wakes | a minute   |

  @SCHED-CLOCK-002
  Rule: Starting the scheduler, and finding what is due, reads no event stream

    Neither gets slower as the history grows. Firing an alarm does read the
    scheduler's own stream for that one target, as every command does.

  @scheduler
  @C-1934
  Scenario: A long history costs a start nothing
    Given the alarms of a thousand orders were set, and all but that of order "order-1" have fired or been cancelled
    When the application is started again, and the scheduler finds the alarm of order "order-1" due
    Then no event was read, and no stream listed, to start the scheduler or to find that alarm
