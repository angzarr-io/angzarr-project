Feature: Notices - presence is transient, per stream, and never stored
  Whether a process holds a stream is a notice, not an event
  (docs/design/notices.md, decision 14.117). A notice is a statement about
  the present: unsequenced, live only, packed into an event book that has
  no pages and no snapshot (a notice book). A subject is one stream. It is
  present while at least one live call holds it. A follower joining is told
  the present state (a roster), then every change (Up, Down). Nothing a
  notice says is persisted, so a follower that was away is told what is
  true now, never what it missed. Every reader permitted to read a stream
  sees who held it and why they stopped.

  Background:
    Given the domains "order" and "payment"
    And an identity "supervisor" permitted to follow both domains

  # ---------------------------------------------------------------
  # What a joining follower is told
  # ---------------------------------------------------------------

  @notices @roster
  @C-0894
  Scenario: A follower that joins is told, first, every stream present in its domains that it may read
    Given holder "runner-1" holds order "order-1" present
    And holder "runner-2" holds order "order-2" present
    And the identity "supervisor" may read order "order-1" but not order "order-2"
    When "supervisor" follows the domain "order"
    Then before any committed book it is sent one roster of the domain "order"
    And the roster lists order "order-1" with its holder "runner-1"
    And the roster does not list order "order-2"

  @notices @roster
  @C-0895
  Scenario: A roster may list no one
    Given no stream of the domain "payment" is held present
    When "supervisor" follows the domain "payment"
    Then it is sent a roster of the domain "payment" that lists no stream

  @notices @roster
  @C-0896
  Scenario: Every followed domain gets its own roster
    When "supervisor" follows the domains "order" and "payment"
    Then it is sent one roster of the domain "order" and one roster of the domain "payment"

  # ---------------------------------------------------------------
  # Changes
  # ---------------------------------------------------------------

  @notices @presence
  @C-0897
  Scenario: A stream that becomes present is announced with its holder
    Given "supervisor" follows the domain "order"
    When holder "runner-1" begins to hold order "order-1" present
    Then "supervisor" is sent that order "order-1" is up
    And the notice names the holder "runner-1"

  @notices @presence
  @C-0898
  Scenario: A stream whose holder leaves is reported down, after the grace, with its holder and why
    Given holder "runner-1" holds order "order-1" present
    And "supervisor" follows the domain "order"
    When holder "runner-1" ends its call
    Then nothing is reported until the grace has passed
    And then "supervisor" is sent that order "order-1" is down
    And the notice names the holder "runner-1" and says that its call ended

  @notices @presence @scope
  @C-0899
  Scenario: A down is reported only to readers entitled to the stream
    Given holder "runner-1" holds order "order-1" present
    And the identity "supervisor" may read order "order-1"
    And the identity "stranger" follows the domain "order" but may not read order "order-1"
    And both are following
    When holder "runner-1" ends its call
    Then after the grace "supervisor" is sent that order "order-1" is down
    And "stranger" is sent nothing about order "order-1"

  @notices @presence
  @C-0900
  Scenario: A holder that rejoins within the grace is not reported down
    Given holder "runner-1" holds order "order-1" present
    And "supervisor" follows the domain "order"
    And holder "runner-1" ended its call
    When holder "runner-1" holds order "order-1" present again before the grace has passed
    Then "supervisor" is sent no notice about order "order-1"
    And order "order-1" is still the same unbroken presence

  @notices @presence
  @C-0901
  Scenario: A second concurrent holder of a present stream changes nothing a reader sees
    Given holder "runner-1" holds order "order-1" present
    And "supervisor" follows the domain "order"
    When holder "runner-2" also holds order "order-1" present
    Then "supervisor" is sent no notice about order "order-1"

  @notices @presence
  @C-0902
  Scenario: A stream is not reported down while another holder remains
    Given holder "runner-1" and holder "runner-2" both hold order "order-1" present
    And "supervisor" follows the domain "order"
    When holder "runner-1" ends its call
    Then after the grace "supervisor" is sent no notice about order "order-1"

  @notices @presence
  @C-0924
  Scenario: A stream is reported down naming the holder whose hold ended last
    Given holder "runner-1" and holder "runner-2" both hold order "order-1" present
    And holder "runner-1" ended its call
    And "supervisor" follows the domain "order"
    When holder "runner-2" ends its call
    Then after the grace "supervisor" is sent that order "order-1" is down
    And the notice names the holder "runner-2"

  @notices @presence
  @C-0903
  Scenario Outline: A down says why the holding ended
    Given holder "runner-1" holds order "order-1" present
    And "supervisor" follows the domain "order"
    When <cause>
    Then after the grace "supervisor" is sent that order "order-1" is down because <reason>

    Examples:
      | cause                                          | reason                            |
      | holder "runner-1" ends its call                | its call ended                    |
      | holder "runner-1" closes its sending side      | its call ended                    |
      | the writer drops holder "runner-1" as too slow | the writer dropped it as too slow |
      | the credential of holder "runner-1" is revoked | its credential was revoked        |

  # ---------------------------------------------------------------
  # Liveness
  # ---------------------------------------------------------------

  @notices @liveness @lapse
  @C-0904
  Scenario: A holder that stops sending heartbeats is reported down as lapsed
    Given holder "runner-1" holds order "order-1" present and sends heartbeats
    And "supervisor" follows the domain "order"
    When holder "runner-1" stops sending heartbeats while its call stays open
    Then once the heartbeat interval and the timeout have passed the call of holder "runner-1" ends UNAVAILABLE, so that it knows to rejoin
    And after the grace "supervisor" is sent that order "order-1" is down because its heartbeats lapsed

  @notices @liveness @lapse @proxy
  @C-0905
  Scenario: A holder behind a proxy that answers pings itself is still reported down when its heartbeats stop
    Given holder "runner-1" holds order "order-1" present through a proxy that answers transport pings itself
    And "supervisor" follows the domain "order"
    When holder "runner-1" stops sending heartbeats while the proxy keeps its connection open
    Then after the interval, the timeout and the grace "supervisor" is sent that order "order-1" is down because its heartbeats lapsed

  @notices @liveness
  @C-0906
  Scenario: A slow follower that still sends heartbeats keeps its presence
    Given holder "runner-1" holds order "order-1" present and sends heartbeats
    And holder "runner-1" has stopped reading its books
    When the heartbeat interval and the timeout pass
    Then order "order-1" is still present

  @notices @liveness
  @C-0934
  Scenario: A slow follower's presence ends when the writer drops it
    Given holder "runner-1" holds order "order-1" present and sends heartbeats
    And "supervisor" follows the domain "order"
    When the writer drops holder "runner-1" as too slow
    Then after the grace "supervisor" is sent that order "order-1" is down because the writer dropped it as too slow

  # ---------------------------------------------------------------
  # What a follower that was away is told
  # ---------------------------------------------------------------

  @notices @reconnect
  @C-0907
  Scenario: A follower that was away is told the present state, not what it missed
    Given "supervisor" followed the domain "order" and then lost its call
    And holder "runner-1" held order "order-1" present, ended, and was reported down while "supervisor" was away
    When "supervisor" follows the domain "order" again
    Then it is sent a roster that does not list order "order-1"
    And it is sent no down notice for order "order-1"
    And it concludes nothing about order "order-1" from having lost its call

  @notices @reconnect
  @C-0908
  Scenario: A follower can tell that a presence was replaced while it was away
    Given "supervisor" saw order "order-1" present as one presence
    And "supervisor" then lost its call
    And order "order-1" went down and came back as a new presence in the same writer start
    When "supervisor" follows the domain "order" again
    Then the roster lists order "order-1" as a different presence from the one "supervisor" saw
    And what it missed in between is not replayed

  @notices @reconnect
  @C-0909
  Scenario: A presence that continued unbroken is told to be the same one
    Given "supervisor" saw order "order-1" present as one presence
    And "supervisor" then lost its call while holder "runner-1" kept holding order "order-1"
    When "supervisor" follows the domain "order" again
    Then the roster lists order "order-1" as the same presence that "supervisor" saw

  @notices @reconnect
  @C-0910
  Scenario: A down from an older presence is ignored
    Given "supervisor" holds the knowledge that order "order-1" is present as its current presence
    When it is sent a down for order "order-1" that names an older presence
    Then "supervisor" still treats order "order-1" as present

  # ---------------------------------------------------------------
  # After the writer restarts
  # ---------------------------------------------------------------

  @notices @restart
  @C-0911
  Scenario: After the writer restarts, presence is reported unsettled until holders have had one grace to return
    Given the writer has just restarted
    When "supervisor" follows the domain "order"
    Then the roster it is sent is marked unsettled
    And a stream absent from an unsettled roster is unknown, not down
    And streams are announced up as their holders return

  @notices @restart
  @C-0912
  Scenario: When the grace after a restart has passed, every follower is sent a settled roster
    Given the writer restarted and "supervisor" follows the domain "order" with an unsettled roster
    And holder "runner-1" returned and holds order "order-1" present
    When one grace has passed since the writer started
    Then "supervisor" is sent a fresh roster of the domain "order", marked settled
    And a stream absent from a settled roster is down

  @notices @restart
  @C-0913
  Scenario: A follower knows that a writer restart voids every earlier presence
    Given "supervisor" saw order "order-1" present
    And the writer then restarted
    When "supervisor" follows the domain "order" again
    Then the roster is of a new start of the writer
    And every presence "supervisor" saw before is void

  # ---------------------------------------------------------------
  # Who may hold
  # ---------------------------------------------------------------

  @notices @holding @refusal
  @C-0914
  Scenario: A holder may not hold a stream it does not own
    Given the identity "runner-1" does not own order "order-9"
    When "runner-1" follows the domain "order" holding order "order-9" present
    Then the call is refused PERMISSION_DENIED
    And no presence of order "order-9" begins

  @notices @holding @refusal
  @C-0915
  Scenario: A holder may not hold presence without the right to
    Given the identity "runner-1" owns order "order-1" and may follow but may not hold presence
    When "runner-1" follows the domain "order" holding order "order-1" present
    Then the call is refused PERMISSION_DENIED
    And no presence of order "order-1" begins

  @notices @holding
  @C-0916
  Scenario: Being allowed to follow a stream does not make it present
    Given the identity "runner-1" owns order "order-1" and may hold its presence
    When "runner-1" follows the domain "order" holding nothing present
    Then order "order-1" is not present

  # ---------------------------------------------------------------
  # Never stored, never placed
  # ---------------------------------------------------------------

  @notices @never-stored
  @C-0917
  Scenario: A notice is never stored
    Given holder "runner-1" held order "order-1" present and ended
    When order "order-1" is read, a projection is rebuilt from it and the store is exported
    Then the read, the rebuilt projection and the export show no trace of presence

  @notices @never-stored
  @C-0918
  Scenario Outline: A book carrying notices is refused by every path that writes books to a store
    Given a notice book for order "order-1"
    When it is offered to <path>
    Then <path> refuses it
    And nothing is written to the store

    Examples:
      | path                                    |
      | the import of an exported store         |
      | a relay that forwards books to a store  |
      | the append of a book's pages            |

  @notices @never-stored
  @C-0919
  Scenario: A book loaded from any store carries no notices
    Given a store holds events for order "order-1" while order "order-1" is held present
    When order "order-1" is loaded
    Then the loaded book carries no notices

  @notices @never-placed
  @C-0920
  Scenario: A relay drops notice books instead of forwarding them to a store
    Given a relay following a writer that is sent a notice book for order "order-1"
    When the relay forwards the books it received
    Then the notice book is not forwarded
    And the committed books are forwarded

  @notices @never-placed
  @C-0921
  Scenario: A notice never reaches a projector or a policy
    Given a projector and a policy of the domain "order"
    And a notice handler registered for the domain "order"
    When order "order-1" becomes present and then goes down
    Then the notice handler is handed that order "order-1" is up and then that it is down
    And the projector is handed no book and keeps no position for it
    And the policy is handed no book

  @notices @never-placed
  @C-0922
  Scenario: A notice handler is handed the roster when the application starts
    Given holder "runner-1" holds order "order-1" present
    When an application with a notice handler for the domain "order" starts
    Then the handler is handed the roster of the domain "order" first
    And then the changes of the domain "order"

  @notices @never-placed
  @C-0923
  Scenario: A notice handler that is slow is not waited for
    Given a notice handler for the domain "order" that does not return
    When further presence changes of the domain "order" occur
    Then the committing of events is not delayed
    And the notices the handler missed are not delivered later
    And the handler is handed a fresh roster once it can take notices again

  # ---------------------------------------------------------------
  # Subscribe
  # ---------------------------------------------------------------

  @notices @subscribe
  @C-0925
  Scenario: A stream subscriber is told its stream's presence after its catch-up, then its changes
    Given holder "runner-1" holds order "order-1" present
    And order "order-1" has events at sequences 0 to 2
    When a client subscribes to order "order-1" from_sequence 0
    Then it receives the pages at sequences 0 to 2 first
    And then one roster of order "order-1" listing its presence
    And then every change of order "order-1" presence

  @notices @subscribe
  @C-0926
  Scenario: A subscriber that cannot hold presence can still watch it
    Given a client subscribed to order "order-1"
    When holder "runner-1" begins to hold order "order-1" present
    Then the client receives that order "order-1" is up with the holder "runner-1"

  @notices @subscribe
  @C-0927
  Scenario: A correlation subscriber is sent no notices
    Given holder "runner-1" holds order "order-1" present
    And order "order-1" has events in correlation "0192a6b0-0000-7000-8000-0000000000c1"
    When a client subscribes to correlation "0192a6b0-0000-7000-8000-0000000000c1" with no cursors
    Then the client receives order "order-1"'s pages
    And it receives no roster and no notice of any stream

  @notices @subscribe @resume
  @C-0928
  Scenario: A notice book moves no resume point
    Given a client subscribed to order "order-1" from_sequence 0 and received pages at sequences 0 to 2
    When it is sent a notice book of order "order-1"
    Then the next sequence it resumes from is 3

  # ---------------------------------------------------------------
  # Scope
  # ---------------------------------------------------------------

  @notices @scope
  @C-0929
  Scenario: A follower is sent notices only of the domains it follows
    Given holder "runner-1" holds payment "pay-1" present
    When "supervisor" follows the domain "order" only
    Then it is sent no notice about payment "pay-1"

  @notices @scope
  @C-0930
  Scenario: Every reader permitted to read the stream sees the holder's name
    Given holder "runner-1" holds order "order-1" present
    And the identity "auditor" may read order "order-1" and holds nothing
    When "auditor" follows the domain "order"
    Then the roster names the holder "runner-1" for order "order-1"

  @notices @scope
  @C-0931
  Scenario: A reader that knows no kind of notice keeps its connection
    Given a follower that does not know the notice kind of a notice book it is sent
    When it is sent that notice book
    Then it takes the book as one with a cover and no pages
    And it keeps its connection

  # ---------------------------------------------------------------
  # In-process holders
  # ---------------------------------------------------------------

  @notices @in-process
  @C-0932
  Scenario: Presence held in-process is seen by remote followers, and presence held remotely by in-process handlers
    Given an in-process holder holds order "order-1" present
    And a remote follower follows the domain "order"
    And holder "runner-1" holds order "order-2" present remotely
    And a notice handler is registered for the domain "order" in the process
    Then the remote follower is told that order "order-1" is present
    And the notice handler is told that order "order-2" is present

  @notices @in-process
  @C-0933
  Scenario: An in-process holder that releases its hold is reported down after the grace
    Given an in-process holder holds order "order-1" present
    And a notice handler is registered for the domain "order"
    When the holder releases its hold
    Then after the grace the handler is told that order "order-1" is down because it was released
