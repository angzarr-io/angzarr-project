Feature: Traces - where the time of a request went, and in which program
  An operator sees that a request is slow, or that something did not follow,
  and can tell which step took the time: the business logic, the store, a
  wait for the stream, or the target of a message. A trace, as OpenTelemetry
  and W3C Trace Context have the word, is the steps of one request, each
  under the step that led to it. It is a tool for finding faults. What caused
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
      | in a program of their own      | NATS         |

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
      | NATS         | brings no trace                   |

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
      | it answered UNAVAILABLE to every try, which left a dead letter | the policy can handle it now, and its platform has such dead letters put back after an hour | that hour has passed                                                          | a new trace                                           |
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
