Feature: Wire versioning - a package per break, and a store that another release wrote
  Every wire break is a new proto package; each released package is kept
  frozen and compiled in (14.113, docs/design/wire-versioning.md). A store
  notes the package that wrote each row and the newest it has seen, so a later
  release can read it. How a store is opened that this release did not write,
  and what follows when another release changes it meanwhile.

  @wire-versioning
  @C-0883
  Scenario Outline: A new store is stamped with the build's package
    Given a store, <store>, that the build opens for the first time
    When the store is opened
    Then the store's stamp is oldest "io.angzarr.v1" and newest "io.angzarr.v1"

    Examples:
      | store  |
      | SQLite |

  @wire-versioning
  @C-0884
  Scenario Outline: A stamped store's version reads back without migrating it
    Given a store, <store>, written by "io.angzarr.v1"
    When the stamp is read at its path before any open
    Then the stamp is oldest "io.angzarr.v1" and newest "io.angzarr.v1"
    And the store is as it was

    Examples:
      | store  |
      | SQLite |

  # C-0892 (a changed frozen package is refused) and C-0893 (a breaking change
  # is refused) are retired: they describe work on the specification, not what
  # angzarr does. The first is `just proto-frozen`'s.

  @STORE-OPEN-001
  Rule: A store written by an earlier release, and noting its format, is brought up to date when it is opened, unless the platform keeps that for a step of its own, as angzarr's own program does on a shared database; everything in it can then be read, and its recorded events are not rewritten

    From the first release on. Before it, a store from before a breaking change
    is refused (C-1194), and no code is written to read what an unreleased build
    wrote. An earlier release may still have the store open, and an operator
    must stop it first where many share one. This is about the form angzarr
    itself writes; the application's own old types are AGG-STATE-001's.

  @wire-versioning
  @C-0886
  Scenario Outline: Everything in a store of an earlier release can be read
    Given a store, <store>, written by an earlier release, noting its format, that holds order "order-1", the position of the projector "OrderSummary" on it, and a dead letter of "OrderSummary"
    When this release opens it
    Then each event of order "order-1" reads in the present format, with the sequence, content, cause, correlation, time and version it was recorded with
    And "OrderSummary" is handed no event that it had handled, and its dead letter is listed as before

    Examples:
      | store  |
      | SQLite |

  @wire-versioning
  @C-0887
  Scenario Outline: Events recorded by an earlier release are not rewritten
    Given a store, <store>, written by an earlier release, noting its format, that holds events of order "order-1"
    When this release opens it, and a command records another event on order "order-1"
    Then the events of the earlier release are stored byte for byte as they were
    And the new event is stored in the present format

    Examples:
      | store  |
      | SQLite |

  @wire-versioning
  @C-1807
  Scenario Outline: A platform may keep the update for a step of its own
    Given a store, <store>, written by an earlier release, noting its format
    When <program> is started on it
    Then <outcome>

    Examples:
      | store  | program                                                                            | outcome                                                                                                                            |
      | SQLite | a program that embeds angzarr, its platform saying nothing about updates,          | the store is brought up to date, and the application runs                                                                          |
      | SQLite | a program that embeds angzarr, its platform keeping updates for a step of its own, | it does not start, for reason ANGZARR_REASON_STORE_UPDATE_NEEDED, the store is as it was, and after that step the application runs |

    @parked
    Examples:
      | store             | program                                                   | outcome                                                                                                                                             |
      | a database server | angzarr's own program, the store being a shared database, | it does not start, for reason ANGZARR_REASON_STORE_UPDATE_NEEDED, the store is as it was, and after an operator ran the update the application runs |

  @STORE-OPEN-002
  Rule: A store that is damaged, newer than this release, or not in a form it knows is refused when it is opened and left as it was, and the application does not start, or stops if the store was away and proves so when it comes back; one that is only away or full keeps no application from starting

    A guess would write over what it misread. What is away or full comes back,
    and the application then goes on by itself. Opening does not search for
    damage.

  @wire-versioning
  @C-1194
  Scenario Outline: A store that cannot be used safely is refused, and left as it was
    Given a store, <store>, <fault>
    When an application is started on it
    Then it does not start, and its platform is told <why>
    And that store is as it was, and so is any other that the application was given

    Examples:
      | store  | fault                                                                                         | why                                                                                              |
      | SQLite | that is found damaged as it is opened                                                         | ANGZARR_REASON_STORE_DAMAGED                                                                     |
      | SQLite | written by a newer release                                                                    | the store's code angzarr-ports-store-wire-newer-than-build                                       |
      | SQLite | written by a newer release, beside one of an earlier release that could be brought up to date | the store's code angzarr-ports-store-wire-newer-than-build                                       |
      | SQLite | that notes no format                                                                          | the store's code angzarr-ports-store-wire-unrecognised, and that an earlier release can note one |
      | SQLite | whose tables something other than angzarr has changed                                         | the store's code angzarr-ports-store-wire-unrecognised                                           |
      | SQLite | of an earlier release, holding something that this release has no place for                   | ANGZARR_REASON_STORE_CONTENT_UNPLACED, naming that                                               |
      | SQLite | of an earlier release, its platform wanting a backup first, which cannot be made              | that the backup cannot be made                                                                   |
      | SQLite | written before the first release, and before a breaking change                                | ANGZARR_REASON_STORE_BEFORE_FIRST_RELEASE, and that only a new store can be begun                |

  @wire-versioning
  @C-1808
  Scenario Outline: A store that is only away or full keeps no application from starting
    Given a store, <store>, <trouble>
    When an application is started on it
    Then the application starts, and an alert is raised
    And a command that records an event is answered UNAVAILABLE with reason ANGZARR_REASON_STORE_UNAVAILABLE
    And once that has passed, the command is accepted when it is sent again, the application not having been restarted

    Examples:
      | store  | trouble            |
      | SQLite | whose disk is full |

    @parked
    Examples:
      | store             | trouble              |
      | a database server | whose server is away |

  @wire-versioning
  @parked
  @C-1809
  Scenario Outline: A store that was away and proves unfit when it comes back stops the application
    Given a store, <store>, whose server <away>
    When that server is back, and its store <fault>
    Then the application stops, and its platform is told <why>
    And the store is as it was

    Examples:
      | store             | away                                  | fault                 | why                                                                                                          |
      | a database server | was away when the application started | is of a newer release | the store's code angzarr-ports-store-wire-newer-than-build                                                   |
      | a database server | was away when the application started | is found damaged      | ANGZARR_REASON_STORE_DAMAGED                                                                                 |
      | a database server | went away while the application ran   | is of a newer release | ANGZARR_REASON_STORE_FORMAT_CHANGED, and that it must be restarted, with a release that knows the new format |

  @STORE-FORMAT-001
  Rule: A program writes to a store only while the store's format is the one that it found at opening; if another release has changed it, nothing is written, and the program stops and says that it must be restarted

    An earlier release may still have the store open when a newer one updates
    it, and would write its own form into it.

  @wire-versioning
  @C-1810
  Scenario Outline: A program whose store another release has updated writes nothing more, and stops
    Given an application running on a store, <store>, and a newer release that has since brought that store up to date
    When <write>
    Then nothing of it is saved
    And the application stops, and its platform is told ANGZARR_REASON_STORE_FORMAT_CHANGED, and that it must be restarted, with a release that knows the new format

    Examples:
      | store  | write                                                          |
      | SQLite | a client sends the application a command that records an event |
      | SQLite | a projector of the application has handled an event            |
