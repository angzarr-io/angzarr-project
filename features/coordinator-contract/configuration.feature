Feature: Configuration - what an application's settings are read from
  An application's settings may stand in a file, "angzarr.yaml", and in
  environment variables. Its platform reads both and hands them over; angzarr
  itself never looks at the environment (PLATFORM-GIVEN-001). This is how a
  twelve-factor application is deployed: the same program everywhere, and
  what differs between two places in the environment.

  @PLATFORM-CONFIG-001
  Rule: Each setting may be given by an environment variable, which goes before the file, as the file goes before the default

    No file is needed. The name is ANGZARR_ and the key in upper case, its
    parts joined by "_": "store.path" is ANGZARR_STORE_PATH. A part that is a
    component's or an aggregate's name has "_" for "-". A variable that names
    no setting is only warned of, since a platform may add such by itself, as
    Kubernetes does for a service.

  @C-2540
  Scenario Outline: A variable goes before the file, and the file before the default
    Given an application whose file of settings <file>
    And an environment that <environment>
    When its platform starts it, handing it the file and the environment
    And order "order-1" accepts a CreateOrder command
    Then the event is in the database "<database>", and in no other

    Examples:
      | file                            | environment                                        | database    |
      | names the database "file.db"    | sets the variable of the database to "variable.db" | variable.db |
      | names the database "file.db"    | sets nothing                                       | file.db     |
      | is not there                    | sets the variable of the database to "variable.db" | variable.db |
      | is not there                    | sets nothing                                       | angzarr.db  |

    # [proposed] An empty variable counts as not set, as OpenTelemetry has it.
    Examples:
      | file                         | environment                               | database |
      | names the database "file.db" | leaves the variable of the database empty | file.db  |

  @C-2542
  Scenario: A variable that names no setting is told of, and changes nothing
    Given an application whose file of settings is not there
    And an environment that sets ANGZARR_STORE_PATHS and ANGZARR_TILL_SERVICE_HOST, which name no setting
    When its platform starts it, handing it the file and the environment
    Then it starts, and one warning names both variables, and not what they hold

  # [proposed] A rule of its own.
  @PLATFORM-CONFIG-002
  Rule: A variable that cannot be used keeps the application from starting, and its platform is told which

    What it held is not told: it may be a secret, put in the wrong place.

  @C-2541
  Scenario Outline: A variable that its setting cannot take keeps an application from starting
    Given an application whose file of settings is not there
    And an environment that sets <variable> to "<value>"
    When its platform starts it, handing it the file and the environment
    Then the start fails, and the platform is told <variable> and what it may be, but not what it was
    And no database was made

    Examples:
      | variable                  | value   |
      | ANGZARR_RETRY_MAX_RETRIES | often   |
      | ANGZARR_RETRY_MAX_RETRIES | -1      |
      | ANGZARR_STORE_IN_MEMORY   | perhaps |

  @C-2543
  Scenario: Two components whose variables would have one name do not start together
    Given an application with the components "gift-card" and "gift_card"
    When its platform starts it, handing it the file and the environment
    Then the start fails, and the platform is told both components, and the name that both would have
