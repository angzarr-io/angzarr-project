Feature: An application - what it is given, where its parts run, and how it starts
  An application is one or more components, each with a coordinator of its
  own, put together by its platform: the program that uses angzarr as a
  library, and hands it all that it may use. The platform also decides where
  each component's business logic runs. How an application stops:
  component_admission.feature.

  @PLATFORM-GIVEN-001
  Rule: angzarr uses only the stores, key store, connections, files, clock, tasks and random numbers that its platform hands it, and opens, reads or starts nothing that the platform did not ask for

    The platform must be able to see, share and replace all that its process
    does. A connection that is made again, with what the platform gave, is
    not a new one.

  @C-2100
  Scenario Outline: An application uses what it was handed, and nothing else that its process could reach
    Given a platform hands an application a store that is <store>, a connection to a component in another process, a clock that reads "2026-10-28T12:00:00Z", a random source that always gives the same numbers, and tasks to run on
    And the environment names another store and another address, and the machine's own clock reads another time
    When the application is started, handles a CreateOrder command whose OrderCreated event the projector "OrderSummary" projects, and is stopped
    Then the OrderCreated event is in the store that was handed in, recorded at "2026-10-28T12:00:00Z"
    And a second application, handed the same in a new store, gives every id that it makes the same value
    And the application opened no file or connection, started no thread or process, and listened on no address, beyond what it was handed
    And it read no setting from the environment, and left the store and the address named there alone

    Examples:
      | store  |
      | SQLite |

  @C-2101
  Scenario Outline: A target in another process is reached over the connection that the platform supplies
    # The process that holds the target may be one that nobody can call: it
    # listens nowhere, and has itself opened the connection.
    Given a policy "OrderToInventory" of this process, answering OrderPlaced with <message> for "inventory" "inv-7"
    And another process holds "inventory" "inv-7", and messages reach it over <command path>, by a way that the platform supplies and that <opened>
    When order "order-1" records OrderPlaced
    Then "inventory" "inv-7" records what it decided on that message, once
    And the position of "OrderToInventory" on order "order-1" passes the OrderPlaced event
    And neither process opened another connection for it

    Examples:
      | command path | message                       | opened                                                       |
      | gRPC         | a ReserveStock command        | this process opened                                          |
      | gRPC         | a ReserveStock command        | the other process opened, which itself listens on no address |
      | gRPC         | a RecordStockHoldRequest fact | the other process opened, which itself listens on no address |

    Examples:
      | command path | message                       | opened              |
      | gRPC         | a RecordStockHoldRequest fact | this process opened |

  @C-2102
  Scenario Outline: Where several processes each hold some streams of one aggregate, the platform's connection leads to the one that holds the stream
    Given a policy "OrderToInventory" that answers OrderPlaced with a ReserveStock command for "inventory" "inv-7" and one for "inventory" "inv-8"
    And one process holds "inventory" "inv-7" and another "inventory" "inv-8", each reached over <command path>, by a connection that it opened to this process
    And the platform says for each stream which connection leads to it
    When order "order-1" records OrderPlaced
    Then "inventory" "inv-7" and "inventory" "inv-8" each record their own reservation, once, each in the process that holds it

    Examples:
      | command path |
      | gRPC         |

  @C-2300
  Scenario Outline: What a target in another process answers is what it would answer beside its sender
    # Proposed.
    Given a policy "OrderToInventory" that answers OrderPlaced with a ReserveStock command for "inventory" "inv-7", which another process holds and which is reached over <command path>
    And <case>
    When order "order-1" records OrderPlaced
    Then <outcome>

    Examples:
      | command path | case                                                    | outcome                                                                                                                          |
      | gRPC         | "inventory" "inv-7" refuses it with OutOfStock          | the refusal callback of "OrderToInventory" is handed the whole refusal, and its compensation is recorded in order "order-1"      |
      | gRPC         | the process that holds "inventory" "inv-7" does not run | the event waits, with an alert and no dead letter, and once that process runs "inv-7" records it once                            |
      | gRPC         | "inventory" "inv-7" records it, and its answer is lost  | it is sent again under the same id, answered as a repeat, recorded once, and the position of "OrderToInventory" passes the event |

  @C-2301
  Scenario Outline: Commands between two processes go on once a dropped connection can be made again
    # Proposed.
    Given two processes that send each other commands over <command path>, and whose connections dropped and can be made again
    When each process records an event whose policy sends the other a command
    Then each command is recorded once by its target, and neither process was started again

    Examples:
      | command path |
      | gRPC         |

  @C-2303
  Scenario Outline: A command that takes long holds up no other stream reached over the same connection
    # Proposed.
    Given the business code of "inventory" has not answered a ReserveStock command for "inv-7", sent to its process over <command path>
    When a ReserveStock command for "inventory" "inv-8" is sent over the same connection
    Then "inv-8" records it, and its sender is answered, while the first still waits

    Examples:
      | command path |
      | gRPC         |

  @PLATFORM-PLACE-001
  Rule: Whether a component's business logic runs in the same process, in a child process or across a network, and which bus and store it uses, is its platform's choice, and changes nothing in the business logic

    An application begins in one process, and moves without being written
    anew. That the bus keeps the same rules everywhere is BUS-FEED-002.

  @C-2103
  Scenario Outline: The same business logic gives the same record wherever it runs
    Given the business logic of an "order" aggregate, a policy "OrderToInventory" and an "inventory" aggregate, the same in every row
    And the platform runs it <logic runs>, with <event bus> and a store that is <store>
    When a client sends order "order-1" a CreateOrder command, an AddItem command that it refuses, and a RecordShipmentDispatch fact
    Then the client is answered accepted, refused, and accepted
    And order "order-1" holds the OrderCreated and ShipmentDispatched events, and "inventory" what the policy's command for OrderCreated led to
    And each piece of business logic was given the same requests as in every other row

    Examples:
      | logic runs                       | event bus          | store  |
      | in the application's own process | the in-process bus | SQLite |

    @parked
    Examples:
      | logic runs                                                                     | event bus          | store             |
      | in a child process                                                             | the in-process bus | SQLite            |
      | across a network                                                               | the in-process bus | SQLite            |
      | the aggregates in the application's own process, the policy in a child process | the in-process bus | SQLite            |
      | in the application's own process                                               | NATS               | SQLite            |
      | in the application's own process                                               | the in-process bus | a database server |
      | in the application's own process                                               | RabbitMQ           | SQLite            |

  @PLATFORM-COORD-001
  Rule: Each component has a coordinator of its own, in one process as across many, so a component that fails, hangs or is away holds up only the streams it was working on, and what waits for its answer; in the application's own process, each call that hangs also keeps a thread, and nothing more of its stream is given to the logic until it has ended

    Components that shared a coordinator would share its troubles. A crash of
    a process that several share still ends them all, and enough calls that
    hang take all its threads: logic that may hang belongs in a child process.
    What follows for the handler's own stream: BUS-STUCK-001 and -002, and
    C-1538.

  @C-2104
  Scenario Outline: A component in trouble holds up nothing of the others
    Given aggregates "order" and "payment", and projectors "OrderSummary" and "OrderAudit" of "order", their coordinators <where>
    And <trouble>
    When orders "order-1" and "order-2" and payment "pay-1" are each sent a command
    Then <held up>
    And meanwhile <goes on>

    Examples:
      | where              | trouble                                                                  | held up                                                           | goes on                                                                                                         |
      | all in one process | "OrderSummary" hangs on every event of order "order-1"                   | "OrderSummary" projects nothing of order "order-1"                | all three commands are accepted, "OrderSummary" projects order "order-2", and "OrderAudit" projects both orders |
      | all in one process | "OrderSummary" fails INTERNAL on every event of order "order-1"          | "OrderSummary" projects nothing of order "order-1"                | all three commands are accepted, "OrderSummary" projects order "order-2", and "OrderAudit" projects both orders |
      | all in one process | the business logic of "order" hangs on every command for order "order-1" | whoever sent the command for order "order-1" is told to try again | the other two commands are accepted, and both projectors project order "order-2"                                |

    @parked
    Examples:
      | where                        | trouble                                                                     | held up                                                           | goes on                                                                                                         |
      | all in one process           | the business logic of "payment" runs in a process of its own, which is away | whoever sent the command for payment "pay-1" is told to try again | the other two commands are accepted, and both projectors project both orders                                    |
      | each in a process of its own | "OrderSummary" hangs on every event of order "order-1"                      | "OrderSummary" projects nothing of order "order-1"                | all three commands are accepted, "OrderSummary" projects order "order-2", and "OrderAudit" projects both orders |

  @C-2105
  Scenario Outline: Each call that hangs in the application's own process keeps a thread, and business logic is given nothing more of its stream until it has ended
    Given the business logic of "order", running <logic runs>, has hung on a command for each of the orders "order-1", "order-2" and "order-3", past the time that the platform allows
    When a client sends each of these three orders two more AddItem commands, and order "order-4" one
    Then order "order-4" accepts its command
    And the other six are each answered UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE, which tells the client that sending the same again may help, and business logic is not given them
    And three of the threads that the platform gave are taken by calls that hang, and no more
    When these three calls have ended, and the client sends the six commands again
    Then each is accepted, and no thread is still taken

    Examples:
      | logic runs                       |
      | in the application's own process |

  @C-2306
  Scenario Outline: The platform sets how long business logic may take, for the application and for one component, or sets no limit
    Given aggregates "order" and "payment", whose business logic runs <logic runs> and answers a command after <takes>
    And the platform allows business logic 2 seconds, and for "payment" <its own limit>
    When a client sends order "order-1" a command, and another client sends payment "pay-1" one
    Then the first client is answered, once 2 seconds have passed, UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE
    And the second client is answered <answer>

    Examples:
      | logic runs                       | takes      | its own limit | answer                                                                                 |
      | in the application's own process | 3 seconds  | 5 seconds     | accepted, after 3 seconds                                                              |
      | in the application's own process | 10 seconds | 5 seconds     | UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE, once 5 seconds have passed |
      | in the application's own process | 10 minutes | no limit      | accepted, after 10 minutes                                                             |

    @parked
    Examples:
      | logic runs         | takes     | its own limit | answer                    |
      | in a child process | 3 seconds | 5 seconds     | accepted, after 3 seconds |
      | across a network   | 3 seconds | 5 seconds     | accepted, after 3 seconds |

  @C-2307
  Scenario Outline: Business logic is given up after 30 seconds where the platform says nothing of it
    Given an aggregate "order", whose business logic answers a command after <takes>, and a platform that says nothing of how long that may take
    When a client sends order "order-1" a command
    Then the client is answered <answer>

    Examples:
      | takes      | answer                                                                                  |
      | 29 seconds | accepted, after 29 seconds                                                              |
      | 31 seconds | UNAVAILABLE with reason ANGZARR_REASON_HANDLER_UNAVAILABLE, once 30 seconds have passed |

  @C-2308
  Scenario Outline: A coordinator in another process that does not answer is given up after 30 seconds, or after what the platform sets for it
    Given a policy "OrderToInventory" that answers OrderPlaced with a ReserveStock command for "inventory", whose coordinator runs in another process and is reached over <command path>
    And the platform <sets> how long that coordinator may take, and the coordinator does not answer
    When order "order-1" records OrderPlaced
    Then the command is given up once <limit> have passed, and is sent again under the same id, as after any failure that may pass

    Examples:
      | command path | sets              | limit      |
      | gRPC         | says nothing of   | 30 seconds |
      | gRPC         | sets at 5 seconds | 5 seconds  |

  @PLATFORM-START-001
  Rule: An application whose parts do not fit together, or whose store is refused, does not start; one whose store was away and is refused when it comes stops; its platform is told why; a store or a component that is only away does not keep it from starting

    A wiring fault is found before it does harm. An absence passes, and must
    not stop what does not need the missing part. Which stores are refused is
    the store's to say: C-1194.

  @C-2106
  Scenario Outline: Parts that do not fit together keep an application from starting
    Given an application whose parts are <parts>
    When its platform starts it
    Then the start fails, and the platform is told <why>
    And no call is answered, no event is handed to a handler, and nothing is written to a store

    Examples:
      | parts                                                                                                               | why                                                                                          |
      | an aggregate and a projector, both named "order"                                                                    | ANGZARR_REASON_DUPLICATE_COMPONENT, naming "order"                                           |
      | a policy "ShippingToOrder" that follows "shipping", which is neither here nor reached by a connection it was handed | ANGZARR_REASON_INPUT_AGGREGATE_ABSENT, naming "ShippingToOrder" and the aggregate "shipping" |
      | a projector "OrderSummary", which its platform sets to be suspended once 0 streams have stopped it                  | which setting is wrong, and that the number is at least 1                                    |
      | an aggregate "order", for which no store was handed in                                                              | ANGZARR_REASON_AGGREGATE_NO_STORE, naming the aggregate "order"                              |

  @C-2107
  Scenario Outline: What is only away does not keep an application from starting
    Given an application with aggregates "order" and "payment", each with a store of its own, and <away>
    When its platform starts it
    Then it starts, and order "order-1" accepts a CreateOrder command
    And an operator is alerted for as long as that goes on
    And a command for "payment" is answered UNAVAILABLE, which tells its sender that sending the same again may help
    When what was away is there
    Then the command for "payment", sent again, is accepted, and nobody started the application again

    Examples:
      | away                                               |
      | the disk that holds the store of "payment" is full |

    @parked
    Examples:
      | away                                                                 |
      | the server that holds the store of "payment" cannot be reached       |
      | the process of the business logic of "payment" cannot be reached     |
      | the child process launched for "payment" never says that it is ready |
      | the child process launched for "payment" ends at once                |

  @parked
  @C-2108
  Scenario Outline: A store that was away and is refused when it comes stops the application
    Given an application whose store is <store>, and that started while the server that holds it could not be reached
    When the server can be reached, and the store on it is one that this release refuses
    Then the application stops, and its platform is told which store was refused, and why
    And the store is as it was

    Examples:
      | store             |
      | a database server |

  @PLATFORM-OBJECT-001
  Rule: Between Rust components inside one program a message is handed over as the object it is; an event is encoded once, to be stored, and decoded once for each reading from the store

    An application in one process must not pay for a network that is not there.
    A component in another process is sent bytes, and its business logic
    cannot tell the difference: PLATFORM-PLACE-001.

  @C-2109
  Scenario Outline: What one component sends another in the same program is never turned into bytes on the way
    Given Rust components in one program: <sender>, and an "inventory" aggregate
    When order "order-1" records OrderPlaced
    Then the business logic of "inventory" is given the very object that <sender> answered with
    And that <kind> was neither encoded nor decoded on its way

    Examples:
      | sender                                                                    | kind    |
      | a policy "OrderToInventory" that answers with a ReserveStock command      | command |
      | a policy "OrderToInventory" that answers with a RecordStockHoldRequest fact | fact  |
      | a reactor "ShipmentBooker" that answers with a ReserveStock command       | command |
      | a reactor "ShipmentBooker" that answers with a RecordStockHoldRequest fact | fact   |

  @C-2110
  Scenario: An event reaches every handler in the same program as the object that was recorded, encoded once and never decoded
    Given Rust components in one program: an "order" aggregate, a projector "OrderSummary", a policy "OrderToInventory" and a reactor "ShipmentBooker" that follow it
    When the business logic of "order" answers a command with an OrderPlaced event
    Then each of the three handlers is given that very OrderPlaced object
    And the event was encoded once, for the store, and never decoded

  @C-2111
  Scenario Outline: An event read from the store is decoded once for that reading
    Given a program of Rust components, started again after order "order-1" recorded three events
    When <reading>
    Then each of the three events was decoded once, and none was encoded

    Examples:
      | reading                                                                                                           |
      | a client sends order "order-1" an AddItem command, which its business logic refuses after being given all three  |
      | a projector "OrderSummary" that had handled none of them is given all three                                      |
