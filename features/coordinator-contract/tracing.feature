Feature: Traces, measures and log lines - where the time of a request went, and in which program
  An operator sees that a request is slow, or that something did not follow,
  and can tell which step took the time: the business logic, the store, a
  wait for the stream, or the target of a message. A trace, as OpenTelemetry
  and W3C Trace Context have the word, is the steps of one request, each
  under the step that led to it. A measure shows what a single request does
  not: whether all of them are slow, late or failing. Both are tools for finding faults. What caused
  what is in the events, by cause and correlation, whether anybody traces or
  not. See docs/design/distributed-transport.md section 6.

  Background:
    Given an "order" aggregate that answers PlaceOrder with OrderPlaced, and a policy "OrderToInventory" that follows it and answers OrderPlaced with a ReserveStock command for "inventory" "inv-7"
    And an "inventory" aggregate that answers ReserveStock with StockReserved, and a projector "StockLevels" that follows it
    And a platform that has its traces shown to an operator

  @MANAGE-TRACE-001
  Rule: A trace follows a command or fact through every event it leads to and everything that handles them, projectors, policies, reactors and process managers, in whatever program each of them runs

    A process manager is here an integration aggregate with the policies that
    feed and follow it. A trace grows long where events lead to events, and
    the tool that shows it may cut it short.

  @parked
  @C-2400
  Scenario Outline: What follows from a client's command is one trace, across programs
    Given "inventory" and "StockLevels" run <where>, and messages reach "inventory" over <command path>
    When a client that traces its own request sends order "order-1" a PlaceOrder command
    Then the client's trace holds, each under the one before it:
      | step                                |
      | the client's own request            |
      | the PlaceOrder command at "order-1" |
      | OrderPlaced at "OrderToInventory"   |
      | the ReserveStock command sent       |
      | the ReserveStock command at "inv-7" |
      | StockReserved at "StockLevels"      |
    And no other trace holds any of these

    Examples:
      | where                          | command path |
      | in the same program as "order" | in process   |
      | in a program of their own      | gRPC         |

  @parked
  @C-2401
  Scenario Outline: An event stands in the trace of the command that recorded it, whichever handler it reaches and however it comes
    Given <handler> of aggregate "order", running <handler runs>, is fed over <event bus>, and is behind on nothing
    When a command records OrderPlaced on order "order-1"
    Then the command's trace holds OrderPlaced at <handler>, under the command

    Examples:
      | handler                       | handler runs       | event bus          |
      | the projector "OrderSummary"  | beside the store   | the in-process bus |
      | the policy "OrderToInventory" | beside the store   | the in-process bus |
      | the reactor "ShipmentBooker"  | beside the store   | the in-process bus |
      | the projector "OrderSummary"  | in another process | the in-process bus |
      | the projector "OrderSummary"  | in another process | NATS               |

  @parked
  @C-2402
  Scenario Outline: What the author's business logic traces itself stands under the call it was made in
    Given the business logic of "order", running <logic runs>, traces a step "price the basket" of its own
    When order "order-1" is sent a PlaceOrder command
    Then the command's trace holds "price the basket", under the business logic's step

    Examples:
      | logic runs                       |
      | in the application's own process |
      | in a child process               |
      | across a network                 |

  @parked
  @C-2403
  Scenario Outline: A message that brings no trace begins one, and is handled as any other
    When order "order-1" is sent a PlaceOrder command over <command path> that <brings>
    Then the command is accepted
    And a new trace begins with it, and holds what follows from it

    Examples:
      | command path | brings                            |
      | in process   | brings no trace                   |
      | gRPC         | brings no trace                   |
      | gRPC         | names a trace in a form not valid |

  @MANAGE-TRACE-002
  Rule: No trace is saved with an event: one that is read from the store is handled in the trace of what caused it to be read, the arriving event that showed the gap, or an operator's put-back or backfill; a new trace begins only where nothing with a trace caused it, and the correlation id joins the event to its own request

    An event comes with its message, and the trace comes along. What is read
    later shows in the trace of whatever had to wait for it. What a start
    hands on waited for nobody: each such event begins a trace [proposed]. A backfill of
    very many events is one very large trace, which a tracing system may cut.

  @parked
  @C-2404
  Scenario Outline: An event that is read from the store stands in the trace of what caused it to be read
    Given a command under correlation "0192a6b0-0000-7000-8000-0000000000d1" recorded OrderPlaced on order "order-1", which "OrderToInventory" has not handled, since <why>
    And <since then>
    When <cause>
    Then OrderPlaced at "OrderToInventory", and the ReserveStock command that it sends, stand in <the trace>
    And both show correlation "0192a6b0-0000-7000-8000-0000000000d1", as does the trace of the command that recorded OrderPlaced

    Examples:
      | why                                                            | since then                                                                                  | cause                                                                         | the trace                                             |
      | its program crashed right after OrderPlaced was recorded       | nothing more was recorded on order "order-1"                                                | its program starts again                                                      | a new trace                                           |
      | it failed on OrderPlaced for good, which left a dead letter    | the policy can handle it now                                                                | an operator puts the dead letter back                                         | the trace of the operator's put-back                  |
      | it was not part of the application yet                         | the application runs with it                                                                | an operator has it brought up to date on order "order-1"                      | the trace of the operator's backfill                  |
      | it was not part of the application yet                         | the application runs with it                                                                | a command under another correlation records OrderConfirmed on order "order-1" | the trace of the command that recorded OrderConfirmed |

  @parked
  @C-2405
  Scenario: An alarm that fires begins a trace, which the correlation id joins to the one it was set in
    Given the alarm "pay" of order "order-1" was set in a trace, under correlation "0192a6b0-0000-7000-8000-0000000000d2", for 10:15
    When 10:15 is reached
    Then a new trace begins, which holds the RecordAlarm fact at order "order-1" and what follows from it
    And both traces show correlation "0192a6b0-0000-7000-8000-0000000000d2"

  # [proposed] A broker keeps the whole message, so what it gives again
  # brings its trace, a restart between or not. That is not the store.
  @parked
  @C-2406
  Scenario Outline: An event that a broker gives again stays in its trace
    Given the projector "OrderSummary", fed over <event bus>, whose program stopped before it handled the OrderPlaced event of order "order-1"
    When the program has started again, and <event bus> gives it that event again
    Then OrderPlaced at "OrderSummary" stands in the trace of the command that recorded it

    Examples:
      | event bus |
      | NATS      |

  @MANAGE-TRACE-003
  Rule: Every step of every trace names what an operator searches by: the correlation id, the aggregate and its root, the event's sequence, the type, the id of the command or fact, and the handler; it says how long it took and how it ended, and never what a message says

    A step names what applies to it, one that loads a history too. The root is
    shown as it is, and there is no switch to leave it out: without it an
    operator cannot tell whose request was slow. So a root must never hold
    anything personal (docs/design/identity-and-streams.md section 5.1). What
    an author's own steps say is the author's.

  @parked
  @C-2412
  Scenario: An operator searches by the correlation id, and finds a request and all that followed it, in whichever traces
    Given a client's PlaceOrder command for order "order-1" under correlation "0192a6b0-0000-7000-8000-0000000000d3" recorded OrderPlaced, in the client's trace
    And "OrderToInventory" missed OrderPlaced, and handled it in the trace of a later command under another correlation, which showed the gap
    And its ReserveStock command was recorded by "inv-7", and "StockLevels" handled that in the same later trace
    When the operator searches all traces for correlation "0192a6b0-0000-7000-8000-0000000000d3"
    Then he finds PlaceOrder at "order-1", OrderPlaced at "OrderToInventory", ReserveStock at "inv-7" and StockReserved at "StockLevels"
    And of the later trace he finds no step that is of the later command alone

  @parked
  @C-2413
  Scenario Outline: An operator finds a step by whatever he knows of it
    Given order "order-1" was sent a PlaceOrder command with id "0192a6b0-0000-7000-8000-0000000000e1", which recorded OrderPlaced at sequence 0, and "OrderToInventory" handled it
    When the operator searches all traces for <what he knows>
    Then he finds, among others, <the steps>

    Examples:
      | what he knows                                   | the steps                                                                                                   |
      | the aggregate "order" and the root of "order-1" | the command, the loading of its history, its business logic, the write, and the event at "OrderToInventory" |
      | that root and sequence 0                        | the write, and the event at "OrderToInventory"                                                              |
      | the type OrderPlaced                            | the event at "OrderToInventory"                                                                             |
      | the command's id                                | the command, and the event at "OrderToInventory"                                                            |
      | the handler "OrderToInventory"                  | the event at it, and the command that it sent                                                               |

  @parked
  @C-2407
  Scenario Outline: An operator can tell which step took the time, and how it ended
    Given <what was slow or went wrong>
    When order "order-1" is sent a PlaceOrder command
    Then <the step> shows <how it ended>

    Examples:
      | what was slow or went wrong                                                                   | the step                                                                   | how it ended                                         |
      | the business logic of "order" takes 2 seconds                                                 | the business logic, under the command                                      | 2 seconds, accepted                                  |
      | the business logic of "order" refuses the command                                             | the command                                                                | that it was refused, and the refusal's type          |
      | the business logic of "order" fails INTERNAL                                                  | the command                                                                | that it failed, and the code of the failure          |
      | order "order-1" is busy with another command for 3 seconds                                    | the wait for the stream, under the command                                 | 3 seconds                                            |
      | the history of "order-1" takes 2 seconds to load                                              | the loading of the history, under the command                              | 2 seconds, and how many events were loaded           |
      | the history of "order-1" takes 1 second to be handed to the business logic in another process | the handing over of the history, under the command                         | 1 second                                             |
      | "OrderToInventory" missed the event before, which takes 1 second to load                      | the loading of what it missed, under OrderPlaced at "OrderToInventory"     | 1 second, and how many events were loaded            |
      | the store takes 1 second to save                                                              | the write to the store, under the command                                  | 1 second, and that one event was written             |
      | another write overtakes the command once                                                      | the business logic, twice under the command                                | which run each was, and that the first was overtaken |
      | "OrderToInventory" answers UNAVAILABLE twice, and then handles it                             | OrderPlaced at "OrderToInventory", three times under the command           | which try each was, and that the first two failed    |
      | the reactor "ShipmentBooker" says that OrderPlaced is to be acted on                          | its verdict and its act, each a step under OrderPlaced at "ShipmentBooker" | the verdict, and how the act ended                   |

  @parked
  @C-2408
  Scenario Outline: Nothing that a message says is in a trace or a measure
    Given a PlaceOrder command for order "order-1" whose customer is "Ada Lovelace", which stands in <where it stands> too
    When order "order-1" is sent the command, and <what becomes of it>
    Then "Ada Lovelace" is nowhere in the trace, nor in any measure
    And the root of order "order-1" is in the trace, as it is

    Examples:
      | where it stands         | what becomes of it                             |
      | the OrderPlaced event   | it is accepted, and every handler is given it  |
      | the refusal             | it is refused                                  |
      | the text of the failure | its business logic fails                       |
      | the dead letter         | "OrderToInventory" fails for good on the event |

  @MANAGE-TRACE-004
  Rule: angzarr says when each step begins and ends; the platform supplies who listens, and how a trace is read from a message and written to one; without that nothing is traced, and nothing else changes

    A library must not choose where an application's traces go. An
    implementation for OpenTelemetry comes with angzarr, for a platform that
    asks for it.

  @parked
  @C-2409
  Scenario Outline: An application does the same whatever its platform supplies for traces
    Given a platform that supplies <for traces>
    When a client that traces its own request sends order "order-1" a PlaceOrder command, "inventory" running in another program
    Then "order-1", "inv-7" and "StockLevels" record and show what they do with any other platform
    And <what the operator sees>

    Examples:
      | for traces                                                     | what the operator sees                                                             |
      | nothing                                                        | no trace of angzarr's exists                                                       |
      | angzarr's implementation for OpenTelemetry, and where it sends | one trace, in the tracing system that the platform named, and it went nowhere else |

    # [proposed] The local case must need nothing installed.
    Examples:
      | for traces                                      | what the operator sees                                                  |
      | a listener that writes to the program's own log | each step of this program in the log, with how long it took and its end |

  @MANAGE-MEASURE-002
  Rule: angzarr reports through OpenTelemetry how long commands and facts take, by aggregate, type and outcome, and how long a handler takes with an event, by handler and outcome

    A trace shows one request, a measure shows whether all of them grew slow.
    The measures go out on the meter that the platform hands in. No root is
    in one: each would make a series of its own.

  @parked
  @C-2410
  Scenario Outline: The measures say how long the work took, and how it ended
    Given <the work> takes <time>, and <ends>
    When order "order-1" is sent a PlaceOrder command, and the measures are read
    Then they hold one <measured> of <time>, under <told apart by>
    And no root, id or correlation is in them

    Examples:
      | the work                                      | time      | ends          | measured              | told apart by                             |
      | the PlaceOrder command                        | 2 seconds | is accepted   | duration of a command | "order", PlaceOrder and accepted          |
      | the PlaceOrder command                        | 1 second  | is refused    | duration of a command | "order", PlaceOrder and refused           |
      | the work of "OrderToInventory" on OrderPlaced | 3 seconds | it is handled | duration of an event  | the policy "OrderToInventory" and handled |
      | one try of "OrderToInventory" on OrderPlaced  | 1 second  | it fails      | duration of an event  | the policy "OrderToInventory" and failed  |

  @MANAGE-MEASURE-005
  Rule: angzarr reports through OpenTelemetry how late each handler is, and whether anything that the program needs is away or was lost meanwhile: its store, its broker or its business logic

    An operator sees at a glance whether it is late or broken, and since when. What
    an alert said once may have been missed. Late is counted from when an event
    was recorded until it was handled. What sends events to a broker is no
    handler here, or it would hide how late the application's own handlers
    are (proposed). See docs/design/measures.md.

  @C-2492
  Scenario Outline: The measures say how long after its recording an event was handled
    Given <handler> of aggregate "order", and an event of order "order-1" that <waited>
    When <handler> has handled it, and the measures are read
    Then they hold one event for <handler> that was handled <late> after its recording
    And of a try that failed before, they hold no such time

    Examples:
      | handler                       | waited                                                           | late        |
      | the projector "OrderSummary"  | was handled at the second try, a second after its recording      | a second    |
      | the policy "OrderToInventory" | waited ten minutes, "inventory" being away                       | ten minutes |
      | the projector "OrderSummary"  | was on the DLQ for two hours, until its dead letter was put back | two hours   |

  @parked
  @C-2502
  Scenario: An event passed over for its type is not counted among those that a handler handled
    # Not built: nothing tells the coordinator which types a handler follows,
    # neither its description nor its answer, so it cannot tell such an event
    # from a handled one (proposed). See docs/design/measures.md section 2.
    Given a projector "OrderSummary" of aggregate "order" that follows OrderPlaced alone
    When order "order-1" records an event of another type, and the measures are read
    Then they hold no time from its recording for "OrderSummary"

  @C-2493
  Scenario Outline: The measures say what is away, and what was lost meanwhile
    Given a started application whose measures say that nothing is away
    When <what happens>, and the measures are read
    Then they say that <they say>
    When <it is over>, and the measures are read
    Then they say that nothing is away, and still count <what was lost>

    Examples:
      | what happens                                                                    | they say                                                                       | it is over                                        | what was lost |
      | the disk of its store, SQLite, is full                                          | the store cannot be written                                                    | the disk has room again and a write has succeeded | nothing       |
      | the child process of the business logic of "order" crashes and does not come up | the business logic of a component is not there, and that of "order" ended once | a child process came up                           | that one end  |

    Examples:
      | what happens                                  | they say                                       | it is over                  | what was lost |
      | the connection to its broker, NATS, drops     | the broker is not connected, and was lost once | the connection stands again | that one loss |
      | the connection to its broker, RabbitMQ, drops | the broker is not connected, and was lost once | the connection stands again | that one loss |

  @MANAGE-MEASURE-006
  Rule: Where a command, a fact, an event or the store failed, the measures say why, and how long the store takes, so that an operator can tell the database from the business logic

    "Failed" alone sends an operator to the logs of every program. The cause
    is a code, never a text, so there are few of them. Which stream it was is
    in the trace and the log.

    One try of an event can send messages to several aggregates. It is measured
    once for each of them, under its name, as the message to that one ended, so
    that one that nothing gets through to shows beside others that all is well
    with. Of several messages to one, one that failed counts. Where the handler's own logic
    failed, or sent nothing, the try is measured once, under no aggregate's name.

  @C-2494
  Scenario Outline: The measures tell the causes of a failure apart
    Given a projector "OrderSummary" of aggregate "order"
    When <what happens> as it is given an event, and the measures are read
    Then they hold <one try> of "OrderSummary", with <the cause>

    Examples:
      | what happens                                            | one try         | the cause             |
      | its business logic crashes                              | one that failed | a crash               |
      | its business logic does not answer in time              | one that failed | the time limit        |
      | its business logic says that it cannot handle this one  | one that failed | the code that it gave |
      | its business logic in a child process cannot be reached | one that waits  | what is away          |

  @C-2607
  Scenario: The measures say which of its targets a handler does not get through to
    Given a policy "OrderToSuppliers" that sends each order to the aggregates "inventory" and "shipping"
    When order "order-1" is placed while "inventory" is away, and the measures are read
    Then they hold a try of "OrderToSuppliers" that waits for "inventory", and one that "shipping" took

  @C-2495
  Scenario Outline: The measures say how long the store took, and why it failed
    Given an application whose store is <store>
    When a client sends order "order-1" a command, <the store does>, and the measures are read
    Then they hold <a write>, apart from the time of the business logic

    Examples:
      | store  | the store does                           | a write                                              |
      | SQLite | and the write takes two seconds          | a write of two seconds                               |
      | SQLite | whose write fails since the disk is full | a write that failed, with the full disk as the cause |

    @parked
    Examples:
      | store    | the store does                          | a write                                                                       |
      | Postgres | and the server is silent past the limit | a write that failed, with a silent server as the cause                        |
      | Postgres | and the server takes no connection      | a write that failed, with the refused connection as the cause                 |
      | Postgres | while all connections stay in use       | a write that failed, since no connection was free                             |

  @C-2710
  Scenario Outline: The measures tell the time of the business logic apart from that of everything else
    Given <business logic> takes 2 seconds, and the store takes 3 seconds for each write
    When order "order-1" is placed, "OrderSummary" is given the event, and the measures are read
    Then they hold one call of <business logic> that took 2 seconds

    Examples:
      | business logic                                     |
      | the business logic of the aggregate "order"        |
      | the business logic of the projector "OrderSummary" |

  @C-2711
  Scenario: The measures show each crash of a command's business logic, and the command once
    Given the business logic of "order" crashes the first time, which is caught, and not the second
    When order "order-1" is placed, and the measures are read
    Then they hold two calls of the business logic of "order", the first with the crash as its cause
    And one command, which was accepted

  @C-2712
  Scenario: The measures count a command that was turned away since its aggregate was busy
    Given "order" has as many commands under way as it takes at once
    When a client sends order "order-1" one more, and the measures are read
    Then they hold a command of "order" that failed, with being busy as the cause

  @C-2713
  Scenario: The measures tell a write that waited for its turn from a slow disk
    Given an application whose store is SQLite, and another write that holds it for two seconds
    When a client sends order "order-1" a command meanwhile, and the measures are read
    Then they hold a wait of two seconds, which is a part of that command's write

  @C-2716
  Scenario: The measures hold a command that a stop cut off
    Given an application, and business logic of "order" that has not answered a command yet
    When the application is stopped without waiting for it, and the measures are read
    Then they hold that one command of "order", which failed, with the stop as the cause

  @C-2717
  Scenario: The measures tell how much of the time went into encoding and decoding events
    Given an order "order-1" with an event, in an application with a store of its own
    When a client sends it one more command, and the measures are read
    Then they hold time for events that were read from the store, and for events that were written to it

  @MANAGE-MEASURE-008
  Rule: angzarr reports through OpenTelemetry how many events each aggregate has recorded

    How many were handled says little alone: beside how many were recorded it says
    whether a handler keeps up.

  @C-2714
  Scenario: The measures count what was recorded, and nothing that was not
    Given an aggregate "order" that records two events for one command, and refuses another
    When both commands are sent, and the measures are read
    Then they count two events recorded by "order"

  @MANAGE-ALERT-001
  Rule: Whoever runs Prometheus installs angzarr's alert rules on their own, with thresholds of their own; no application's installation brings them

    One Prometheus may watch many applications, and each installation with rules
    of its own would call people several times for one thing. It takes the
    Prometheus Operator, whose kind the rules are, and applications that send
    their measures (MANAGE-MEASURE-007).

    An event that crashes its handler is tried again and may have no dead letter
    for long, so the alert is what tells people of a crash. A program that is
    not there has not crashed, nor has one that answers too late. See
    docs/design/measures.md section 7.

    A crash that was caught leaves the program running, so an alert tells of it
    though a later try of the command gets through. One that ended the program
    raises none if a later try gets through: whoever restarts the program counts
    that.

    A trial of an application has components of the same names as the one that
    customers use, so an alert says which of the two it is of. An application or
    a collector that has ended measures nothing, and no alert tells of that:
    Kubernetes' own do.

  @C-2608
  Scenario Outline: Whoever runs Prometheus is told of what a person has to look at, and by its name
    Given the alert rules with the thresholds that they have unless told otherwise
    When <what happens>
    Then an alert names <whom>, and it is over once that is

    Examples:
      | what happens                                                                     | whom                                    |
      | an event has waited for the policy "OrderToInventory" for over 5 minutes         | "OrderToInventory"                      |
      | nothing that "OrderToInventory" sends gets through to "inventory" for 5 minutes  | "OrderToInventory" and "inventory"      |
      | "OrderToInventory" has a dead letter                                             | "OrderToInventory"                      |
      | "OrderToInventory" is suspended                                                  | "OrderToInventory"                      |
      | an application has had no connection to its broker for two minutes               | the application and the broker          |
      | the logic of "OrderToInventory" crashes, for the first time or again             | "OrderToInventory"                      |
      | the logic of the aggregate "inventory" crashes on a command or a fact            | "inventory", and not who sent it        |
      | a crash of "inventory" is caught, and the command gets through on its next try   | "inventory"                             |

  @C-2715
  Scenario: A program that ended under a command which then got through is left to whoever restarts programs
    # Proposed: the alert could tell of it, but Kubernetes counts the restart.
    Given the program of the aggregate "inventory" ends at the first try of a command
    When it is started again, and the command gets through on its next try
    Then no alert names "inventory"

  @C-2680
  Scenario: Work that goes well in one application does not hide what fails in another
    Given two applications, each with a policy "OrderToInventory" and an aggregate "inventory"
    When nothing gets through to "inventory" for 5 minutes in one, and everything does in the other
    Then an alert names the policy, the aggregate and the application in which nothing gets through

  @C-2681
  Scenario: What was mended calls nobody any more
    Given nothing got through from the policy "OrderToInventory" to "inventory" for a while
    When a release mends it, and the event that waited is handled
    Then the alert is over, and stays so though nothing more happens

  @C-2609
  Scenario: An application is installed without alert rules
    When an application is installed
    Then no alert rule is installed with it, and none is asked for

  @MANAGE-MEASURE-007
  Rule: angzarr's own program sends its measures and traces to where OpenTelemetry's standard settings say, under the name of its component; without them it sends nothing, and it never waits for who receives them

    Whoever runs OpenTelemetry already has these settings, and needs no second
    kind. Most local setups have nobody to receive anything. A
    program that embeds angzarr hands in where its measures go
    (MANAGE-TRACE-004), unless angzarr's ready-made start starts it, which heeds
    the same settings. A program that sends says so in its log as it starts, and
    where to, without a password (proposed): it may have the settings from a
    shell where they were meant for another.

  @C-2496
  Scenario Outline: What angzarr's own program sends is where the settings say
    Given the coordinator of aggregate "order" in a program of its own, and <settings>
    When order "order-1" is sent a PlaceOrder command
    Then the client is told that it is accepted, as fast as without any settings
    And <what is received>

    Examples:
      | settings                                               | what is received                                                                                |
      | none of the standard settings for sending is given     | nothing is sent, and no connection is tried                                                     |
      | they name a collector                                  | it receives the measures and the trace of the command, from a service with the component's name |
      | they name a collector and another name for the service | it receives them from a service with that name                                                  |
      | they name a collector that is away                     | a warning is in the log, no alert is raised, and the coordinator is ready                       |

  @C-2497
  Scenario: A password in the settings is told to nobody but the collector
    Given the coordinator of aggregate "order" in a program of its own, set to send to a collector with a password in a header
    When the collector refuses it, and the coordinator logs that
    Then the password is in no line of its log, in no error and in no measure

  @MANAGE-LOG-001
  Rule: Every line that angzarr or one of its libraries logs is a fixed key with named fields, never a text with values in it; a thing has one name in every language, and in logs, traces and measures

    An alarm or a search goes by the key and the fields. A value inside the
    text makes each line another one, and a thing with two names is found by
    half. Where the lines go, and in which form, is the program's to decide.
    The names are in docs/design/logging.md. What no line may hold is said
    there too, and why a line is no part of a trace (MANAGE-TRACE-003).
    Not built yet: no line has these keys and names, so each scenario is parked.

  @parked
  @C-2627
  Scenario Outline: A log line carries its values as fields, and its key is the same whatever they are
    Given a component written in <language>, in a program that takes in each log line with its key and its fields
    When <what happens>, first for order "order-1" with <one value>, then for order "order-2" with <another value>
    Then two lines have the same key, which holds neither value
    And the field <field> holds <one value> in the first and <another value> in the second

    Examples:
      | language | what happens                                                                   | one value            | another value       | field                |
      | Rust     | the projector "OrderSummary" is given an event of a type it has no handler for | the type OrderTagged | the type OrderMoved | angzarr.message.type |
      | Python   | the projector "OrderSummary" is given an event of a type it has no handler for | the type OrderTagged | the type OrderMoved | angzarr.message.type |
      | Rust     | the business logic of "order" fails with an error that has no code             | the text "disk full" | the text "no quota" | exception.message    |
      | Python   | the business logic of "order" fails with an error that has no code             | the text "disk full" | the text "no quota" | exception.message    |

  @parked
  @C-2628
  Scenario: The same event told of by a component in Rust and by one in Python has the same key and the same field names
    Given the projector "OrderSummary", which does not handle OrderTagged, written once in Rust and once in Python
    When each of the two is given the OrderTagged event of order "order-1"
    Then each logs one line for it, and both lines have the same key
    And both hold these fields, and no other that angzarr names:
      | field                | holds        |
      | angzarr.handler.name | OrderSummary |
      | angzarr.message.type | OrderTagged  |

  @parked
  @C-2629
  Scenario: What a log line, a step of a trace and a measure all tell of a command has one name in all three
    Given the business logic of "order" fails INTERNAL on every PlaceOrder command
    When order "order-1" is sent a PlaceOrder command, and the measures are read
    Then the command's log line, its step in the trace and its measure each hold:
      | name                 | holds                   |
      | angzarr.aggregate    | order                   |
      | angzarr.message.type | PlaceOrder              |
      | angzarr.outcome      | failed                  |
      | error.type           | the code of the failure |
    And the log line and the step both hold the root under "angzarr.root" and the command's id under "messaging.message.id"

  @parked
  @C-2630
  Scenario Outline: A library's lines go where the program has them go, and the library sets nothing up itself
    Given a program with a component written in <language>, whose logging is <set up>
    When the component starts, and is given an event that it logs a warning for
    Then <what becomes of the line>
    And the program's logging has the receivers, the form and the level that it had before the component started

    Examples:
      | language | set up                                        | what becomes of the line                                   |
      | Rust     | set up by the program to write JSON to a file | the file holds it as one object, each field under its name |
      | Python   | set up by the program to write JSON to a file | the file holds it as one object, each field under its name |
      | Rust     | set up by the program to take errors alone    | it is nowhere                                              |
      | Python   | set up by the program to take errors alone    | it is nowhere                                              |
      | Rust     | not set up at all                             | it is nowhere                                              |
      | Python   | not set up at all                             | only what Python itself does with such a line is done      |
