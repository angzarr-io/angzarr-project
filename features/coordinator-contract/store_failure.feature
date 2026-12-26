Feature: When the store fails
  What callers, handlers and an operator are told while a store cannot be
  used, and how the work goes on. What the business logic did wrong, a write
  too large for the store included, is not the store's failure (C-1456). A
  store that is refused when it is opened: wire_versioning.feature.

  @STORE-FAIL-001
  Rule: While a store cannot be written, callers whose call must write to it are told to try again, its handlers are given nothing new, and an operator is alerted; the application stays ready, and finds out by trying the waiting work again, with growing pauses, when it can go on

    A full disk and a database server that is away are meant. A store that
    others are writing to is only busy: whoever waits is told to try again,
    and nobody is alerted. A restart would free no disk, and nobody but this
    application could answer.

  @C-1187
  Scenario Outline: A store that cannot be written stops only what must write to it
    Given a started application that keeps "order" in one store and "payment" in another, each <store>
    And <trouble>
    When a client sends a command that records an event on order "order-1"
    Then it is answered UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE, and nothing is recorded
    And an alert is raised, and the application reports that store as unwritable
    And the application is ready and asks for no restart, and a command to payment "pay-1" is accepted
    And <reading>

    Examples:
      | store  | trouble                                  | reading                           |
      | SQLite | the disk of the store of "order" is full | order "order-1" can still be read |

    @parked
    Examples:
      | store             | trouble                                    | reading                           |
      | a database server | the server of the store of "order" is away | payment "pay-1" can still be read |

  @C-1189
  Scenario Outline: A store that is only busy raises no alert
    Given a started application whose store, <store>, another writer keeps busy
    When a command's write fails because the store is busy
    Then the caller is answered UNAVAILABLE ANGZARR_REASON_STORE_UNAVAILABLE
    And no alert is raised, and the application reports no condition and is ready

    Examples:
      | store  |
      | SQLite |

  @C-2268
  Scenario Outline: A write that hangs is reported, and a restart is asked for only if it helps
    Given a started application whose store is <store>, a write of which has hung because <cause>
    When it has hung for longer than the application allows
    Then an alert is raised that names the store and says that <cause>
    And <restart>

    Examples:
      | store  | cause                                      | restart                 |
      | SQLite | another process holds the store            | no restart is asked for |
      | SQLite | another write of this application holds it | a restart is asked for  |

  @C-1190
  Scenario Outline: While the store cannot be written, its handlers are given nothing new
    Given a projector "OrderSummary" of aggregate "order", which handled an event of order "order-1" that could not be saved as handled, the disk of the store, <store>, being full
    And an event of order "order-2" that was recorded before, and that "OrderSummary" had not been handed
    When the disk stays full
    Then "OrderSummary" is not handed the event of order "order-2", and no dead letter is written
    And once the disk has room, "OrderSummary" handles both events, with no later event needed

    Examples:
      | store  |
      | SQLite |

  @C-1188
  Scenario Outline: The application finds out by itself when it can go on
    Given an application whose store, <store>, has a full disk, an event of order "order-1" waiting for the projector "OrderSummary", and a client's command that failed for it
    When the disk has room again, and nobody calls the application
    Then "OrderSummary" handles that event, and the application reports no condition
    And the command has written nothing until its client sends it again

    Examples:
      | store  |
      | SQLite |

  @C-2269
  Scenario Outline: The first write that succeeds sets all the waiting work going, whoever makes it
    Given an application whose store, <store>, had a full disk, and an event of order "order-1" waiting for the projector "OrderSummary", its next try a minute away
    And the disk has room again
    When a client sends order "order-2" a command, and its event is recorded
    Then "OrderSummary" is handed the waiting event at once, before that minute is over

    Examples:
      | store  |
      | SQLite |

  @C-1503
  Scenario Outline: The pauses between the tries grow while the store still cannot be written
    Given an application whose store, <store>, has a full disk, and an event of order "order-1" waiting for the projector "OrderSummary"
    When that work has been tried again several times, and could not be saved
    Then the pauses grew, up to a limit, and none after that was longer
    And an alert was raised at each try that failed

    Examples:
      | store  |
      | SQLite |

  @STORE-FAIL-002
  Rule: When a store is damaged, or lost until a restart, an operator is alerted and told which of a repair or a restart is needed, and no handler or command is blamed; the application stays ready

    No try mends either of them, and a dead letter would send an operator to the
    wrong place. Lost is a file that was replaced under the application, or a
    save that broke off so that nothing after it can be trusted.

  @C-1191
  Scenario Outline: A command that meets a damaged or lost store is told so, and an operator is told what is needed
    Given a started application whose store is <store>
    When a command finds the store <state>
    Then the caller is answered <status> <key>
    And an alert is raised that names the store, its failure, and that <needed> is needed

    Examples:
      | store  | state                | status      | key                          | needed    |
      | SQLite | damaged              | DATA_LOSS   | ANGZARR_REASON_STORE_DAMAGED | a repair  |
      | SQLite | lost until a restart | UNAVAILABLE | ANGZARR_REASON_STORE_LOST    | a restart |

  @C-1192
  Scenario Outline: Damage that a handler meets is not the handler's fault
    Given a projector "OrderSummary" of aggregate "order", and a store, <store>, in which <damage>
    When "OrderSummary" is to be handed the next event of order "order-1"
    Then an alert is raised that names the store, its failure, and that a repair is needed
    And no dead letter is written, "OrderSummary" is not suspended, and its position on order "order-1" is as it was

    Examples:
      | store  | damage                                                                                                   |
      | SQLite | the events of order "order-1" are damaged                                                                |
      | SQLite | an event of order "order-1" that "OrderSummary" has yet to handle is absent, though a later one is there |

  @C-1193
  Scenario Outline: A store lost while a handler works leaves its event as a crash leaves it
    Given a projector "OrderSummary" of aggregate "order", and a store, <store>
    When the store is lost while "OrderSummary" is handling an event
    Then an alert is raised that says that a restart is needed, and no dead letter is written for that event
    And once the application has restarted and that stream records its next event, "OrderSummary" is handed the event again, and then the new one

    Examples:
      | store  |
      | SQLite |
