# Editions: forks, the not-forked rule and ending

**Status:** normative (decisions 14.32, 14.36, 14.65, 14.86; decisions 14.106, 14.107, 14.129, 14.142, 14.143, 14.144, 14.152 and 14.177). The messages are `io/angzarr/v1/types.proto`'s `meta_events` region (`MetaEvent`, `EditionCreated`, `EditionEnded`), `Cover.edition` and the `editions` region (§6 to §9 moved from their comments, decision 14.109); the administration RPCs are `io/angzarr/transport/distributed/v1/meta.proto`'s `EditionAdminService`.

**What editions are for.** An edition's main use is operations research
and experimenting: a what-if run of real commands against a fork of real
streams. It is not restricted to that, and it may hold real data. An
edition is a deliberately crafted system, so explicit creation is the
rule: whoever builds one decides which streams it holds, and forks each
with ForkStream (the owner, 2026-11-02: "the explicit creation is
absolutely permissable because they're crafted systems"; decision 14.107,
ruled 2026-11-02).

## 1. A fork is explicit, per stream

An edition X is a set of per-stream forks and nothing else: there is no
edition registry and no separate metadata store. A stream (D, X, R) exists
in X from its fork, and every fork is made explicitly, by
`EditionAdminService.ForkStream`, at the `fork_sequence` the caller states
(decision 14.107: there is no automatic propagation).

ForkStream appends one `EditionCreated` to (D, X, R) at that sequence: its
own EventPage.sequence IS the fork point (decision 14.86), stated nowhere
else, and the page's cover names the edition. A stream is forked from a
parent: main, or another edition P that holds the stream (decision
14.142); `EditionCreated.parent` names it (unset is main). (D, X, R)
reads its parent's timeline below the fork point, then X's own (the fork
event first); the parent's later events never reach it. A parent's
timeline is read the same way, so X's timeline is its ancestors' history
up to each fork point, walked back to main, then its own events.

The parent is authoritative, period (the owner, 2026-11-02: "the parent
should never have any concept of forks/branches. It is authoritative,
period."): main's stream holds nothing of any edition, records no fork,
and is never written, read for, or held back by an edition's lifecycle,
but for one thing: it is not purged while a stream forked from it exists,
since the purge would erase the history that stream reads (decision
14.192; [bus-interface.md](bus-interface.md) §7). A
store accepts any stated sequence at or below the parent's head for that
stream (the sequence the parent's version would use next) and refuses one above it as a
conflict; it never moves a fork to the head. The fork point is per stream:
no cross-stream snapshot is promised.

## 2. The not-forked rule

A command or fact in X addressed to a stream with no `EditionCreated` in
X is an error, whoever sent it: refused FAILED_PRECONDITION
`ANGZARR_REASON_EDITION_NOT_FORKED` (args `stream`, `edition`), checked
when the input is loaded, before business code runs; nothing runs and
nothing is persisted (the owner: "propagation of an edition without
edition created should be an error").

- A client's input is answered this status (an error status, never a
  refusal: decision 14.124); the client forks the stream and resends.
- An event handler's command or fact in X to a stream not forked in X is sent
  again with backoff, the stream being forkable yet, until it is forked or a
  time limit the handler's host set is reached, when it is dead-lettered with
  this key (decision 14.195; [command-handling.md](command-handling.md) §3).
  It is a status, not a typed refusal, so it never reaches HandleRefusal. The one
  exception is a process manager's own stream, which begins there unforked
  (HANDLER-FORK-001). An
  event handler that works in an edition needs every stream it reaches forked
  first.
- A process manager's step for a trigger in X whose instance stream is not
  forked in X is refused the same, before business code runs, and held: tried
  again with backoff until the stream is forked, or until a time limit its
  host set, when the trigger is dead-lettered with this key under the process
  manager's failure setting (decisions 14.152 and 14.195;
  [process-managers.md](process-managers.md) §3).
- The same rule refuses an input in an edition that was never created:
  no stream of it holds an `EditionCreated`.

An input in X (main included, §4.1), but a purge (§4), to a stream whose
`EditionEnded` is written is answered FAILED_PRECONDITION
`ANGZARR_REASON_EDITION_ENDED` (args `stream`, `edition`), checked per stream
when it is loaded, before business code (the owner's ruling Q4, 2026-12-09). A
client is answered it; an event handler's command is dead-lettered with it,
its sender going on; an event handler's fact so answered is logged and
skipped, a ruled exception to facts not being dropped
([command-handling.md](command-handling.md) §3).

A query of a stream not forked in X reads main's version (identical so
far) and forks nothing; subscriptions are
[queries-and-subscriptions.md](queries-and-subscriptions.md) §6. A query or subscription naming an
edition no stream is forked in is refused NOT_FOUND.

## 3. Meta-events

A meta-event is a real event, appended to a stream and stamped like any
other, but the framework's, not an aggregate's. It is told apart by TYPE: an
EventPage's body is `oneof { google.protobuf.Any event; MetaEvent
meta_event }` (decision 14.106). The `meta_event` arm has two:
`EditionCreated`, a
fork's first event (decision 14.107), and `EditionEnded`, the last event
of an ended stream, in its edition, main included: a fork's when its
edition ends (decision 14.129), or any one stream's when that stream is
ended (§4.1; decision 14.177). A purge's `StreamClosed`
([bus-interface.md](bus-interface.md) §7) is the framework's too, told by
its type in the `event` arm.

- Stores act on the `meta_event` arm: a store reads an edition stream
  through its `EditionCreated`, and `ListEditions` and `EndEdition`
  enumerate an edition's streams by it.
- No business code is handed an `EditionCreated`. An `EditionEnded` is
  on the meta-event list ([event-receivers.md](event-receivers.md) §2.2;
  decision 14.174): every event handler following the stream is handed
  it, in the page's `meta_event` arm, and it is how they learn the
  stream is over in its edition. An aggregate's fold never sees either.
- No input carries either: a CommandPage has no meta arm, so a command
  whose payload happens to be an `EditionCreated` is an ordinary command of
  an unknown type. A purge request does carry a `StreamClosed`, as its
  command ([bus-interface.md](bus-interface.md) §7.1).

## 4. Ending by enumeration

Editions END; they are never deleted (decision 14.129), so an edition is
append-only and works in the default build, which has no purge.
`EditionAdminService.EndEdition` enumerates X's forked streams from their
`EditionCreated` events, as `ListEditions` reads them, and appends one
`EditionEnded` meta-event to each. Nothing is removed, nothing is
appended to main, and EndEdition calls no handler itself: each is handed
the `EditionEnded` through its own delivery path. Only X's
streams are touched.

It is idempotent per stream and all or retry (the owner's ruling Q5,
2026-12-09): a stream already ended is a no-op; a stream whose append
fails is retried within the call; EndEdition answers OK only when every
one of X's streams holds its `EditionEnded`, in one transaction where the
store allows, and otherwise UNAVAILABLE
`ANGZARR_REASON_STORE_UNAVAILABLE`, keeping what it ended, and the caller
calls again.

Purging an ended edition's stream is allowed in the build variants that
have purge (the `purge` feature; decision 14.144): an ended stream is
purged as any stream is, by the host's call or by a purge an
event handler sends ([bus-interface.md](bus-interface.md) §7.1), and its
`EditionEnded` is no bar to it. The
default build has no purge.

### 4.1 Ending one stream

Main is an edition: the unnamed one, Cover.edition unset (§6). Any one
stream may be ENDED in its edition, main included (decision 14.177): one
`EditionEnded` is appended to that stream at its next sequence, every
event kept. Every later input to it but a purge (§4) is refused
FAILED_PRECONDITION
`ANGZARR_REASON_EDITION_ENDED` before business code (§2), as for a
stream of an ended edition; every event handler of it is handed the
`EditionEnded` (§3). It appends and removes nothing else, so it works in
the default build, which has no purge. Ending one stream of a named
edition leaves the edition's other streams open; EndEdition, which ends
every one, is unchanged (§4).

Two may end a stream:

- **An operator**, by EditionAdminService.EndStream (§5), naming the
  stream (aggregate, root and edition, main allowed), beside EndEdition.
  Idempotent: a stream already ended is answered OK and nothing is
  written.
- **The aggregate itself**, its business code DECIDING the terminal
  meta-event `EditionEnded` as the last event of its answer (decision
  14.177; event-receivers.md §2.2): no flag and no type option, the same
  event EndEdition and an operator's end write. The answer's events and
  the end land in one write, together or not at all. A process manager,
  an aggregate under decision 14.168, may end its own root the same way.

The coordinator reads an answer's `io.angzarr.v1.EditionEnded`, the
spec's own type, by its fully-qualified name (Accepted.events are
`Any`s, with no arm), and writes it in the EventPage's meta_event arm,
where the store and the bus tell it apart (decision 14.106). It refuses
as malformed, INTERNAL `ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST`, an
answer with an event after a terminal meta-event (two terminal
meta-events included): the component's fatal-bug path, as
`ANGZARR_REASON_UNDECLARED_EVENT`'s (reason-keys.md §10.78), nothing of
the answer recorded or sent.

A process manager that ends its root is answered for each later trigger
of that correlation as any input to an ended stream: refused
`ANGZARR_REASON_EDITION_ENDED` before business code, the trigger
dead-lettered as rejected_events with that reason, and its failure
setting (on_handler_failure) then applies, PARK by default
(process-managers.md §3 and §6; decision 14.177, a
consequence).

How business code builds the terminal meta-event (the owner's ruling,
decision 14.177): `EditionEnded` is empty, so the
answer's last `Any` packs `io.angzarr.v1.EditionEnded {}`; each client
library offers it ready-made, and the generated answer builder of an
aggregate and of a process manager offers `end_stream()`, which appends
it after the events already decided and takes no event after it, so the
malformed answer cannot be built through the builder. A process manager's,
under a book, takes the end's cause too, as each of its events names one
([process-managers.md](process-managers.md) §2). With it, ruled:
an `EditionEnded` is listed in no emits and is not refused
`ANGZARR_REASON_UNDECLARED_EVENT`, since every aggregate and process
manager may end its own stream; a `StreamClosed` in an aggregate's
answer is refused `ANGZARR_REASON_UNDECLARED_EVENT`, since only a purge
writes it.

Ending is one of three operations on a stream's life, kept apart: ENDING
keeps every event and refuses what follows; a PURGE erases the stream
and spends its root (bus-interface.md §7), its `StreamClosed` saying
the data was erased, which a reader must be able to tell from an end; and
CRYPTO-SHREDDING, specified apart.

## 5. The administration RPCs

EditionAdminService's RPC behaviour (moved from
`proto/io/angzarr/transport/distributed/v1/meta.proto`'s comments,
decision 14.109). What an edition is, and its summary, are core's
(io/angzarr/v1/meta.proto; decision 14.64).

Every edition operation is authorised as an operator action from the
call's credentials; a caller not allowed one is refused PERMISSION_DENIED
(decision 14.143), and who performed one goes to the deployment's
security log, never into the data
([identity-and-streams.md](identity-and-streams.md) §8). Nothing here
writes to, records in or indexes against main (§7), and main can be
neither forked into nor ended as an edition (moved from
`proto/io/angzarr/v1/meta.proto`'s header, decision 14.109); one main
stream may be ended (§4.1).
ForkStream forks one stream into an edition at the sequence the request
states (fork_sequence): it appends EditionCreated at that sequence to
(the stream's aggregate, edition, root), creating the edition if no fork
event of it exists yet (§1). Every stream an edition holds is forked
this way: there is no automatic propagation, and an input in the edition
to a stream not forked is refused ANGZARR_REASON_EDITION_NOT_FORKED (§2;
decision 14.107). It answers the fork event's EventRef.

The request's stream is named in the edition to create or extend:
aggregate, root, and edition (required, non-empty). Its parent's
version is forked: main's, or the version of the edition `parent` names,
which must hold the stream (else FAILED_PRECONDITION
ANGZARR_REASON_EDITION_NOT_FORKED, naming the parent). The fork is per stream (one aggregate and root): there is no global
position to fork at and no cross-stream snapshot (decisions 14.35 and
14.36). The fork point is always stated by the caller (decision 14.36):
the sequence the EditionCreated is appended at, which is its own fork
point (decision 14.86). Main is authoritative and is never written for
it: the fork is the edition's alone. 0 is a valid fork at the start of
the stream; there is no "head when unset". Any sequence at or below
the parent's head (its next sequence for the stream, as the parent reads
it) is taken; one above it is refused ABORTED (the store's conflict, the status for a failed
test-and-set), writing nothing.

```text
  INVALID_ARGUMENT     edition is empty or unset (main is unnamed and
                       cannot be forked into), the cover names no
                       aggregate or root, or parent is set empty or is
                       the edition itself;
  ALREADY_EXISTS       the stream is already forked in this edition;
  FAILED_PRECONDITION  the parent does not hold the stream
                       (ANGZARR_REASON_EDITION_NOT_FORKED), or the
                       stream was purged in this edition or in its
                       parent, its root spent there
                       (ANGZARR_REASON_STREAM_PURGED, naming the purged
                       stream; bus-interface.md §7);
  ABORTED              fork_sequence is above the parent's head for the
                       stream;
  PERMISSION_DENIED    the caller is not allowed to fork.
```

ListEditions lists the editions: a query over the edition stores' fork
events (no record is kept anywhere else, and main is never read for it).

EndEdition ends an edition by enumeration, as §4 describes (decision
14.129): it finds every stream forked in it by its EditionCreated, as
ListEditions does, and appends an EditionEnded to each not yet ended
(§4). Main is never touched. The name is required and non-empty.

```text
  INVALID_ARGUMENT  name is empty (a name is required; main is unnamed
                    and is never ended as a whole by EndEdition: one
                    main stream is ended by ending it, §4.1);
  PERMISSION_DENIED the caller is not allowed to end editions (decision
                    14.143), as every denied call is answered;
  NOT_FOUND         the edition is unknown (no stream of it is
                    forked);
  UNAVAILABLE       some stream could not be ended within the call
                    (ANGZARR_REASON_STORE_UNAVAILABLE): call again.
```

An edition already ended is answered OK and nothing is written.

EndStream ends one stream in its edition, main included (§4.1; decision
14.177): it appends one EditionEnded at the stream's next sequence,
every event kept, and answers its EventRef; a stream already ended is
answered OK with the existing EditionEnded's EventRef, and nothing is
written. `POST /v1/admin/streams:end`, permission `end-stream`
([admin.md](admin.md) §1). The request's stream names the aggregate and
root (required) and the edition (unset is main).

```text
  INVALID_ARGUMENT     the cover names no aggregate or root, or its
                       edition is set empty;
  FAILED_PRECONDITION  a named edition's stream not forked there
                       (ANGZARR_REASON_EDITION_NOT_FORKED), or a purged
                       root (ANGZARR_REASON_STREAM_PURGED; bus-interface.md
                       §7);
  PERMISSION_DENIED    the caller is not allowed to end streams (decision
                       14.143);
  UNAVAILABLE          the append failed
                       (ANGZARR_REASON_STORE_UNAVAILABLE): call again.
```

## 6. An edition is core, and part of stream identity

Moved from `proto/io/angzarr/v1/types.proto`'s comments on Cover.edition
and its `editions` region (decision 14.109).

An edition is the NAME of the timeline a stream belongs to (Cover.edition).
Editions are core, whatever the transport: the angzarr-embedded kernel and
core's coordinator alike keep and read editions (the angzarr system
layer); only their administration RPCs are the distributed transport's.

The main timeline is unset (absent). The main timeline has no name; there
is no magic value for it. A set edition is a named, non-main edition and
must be non-empty: a set empty string is malformed and refused
INVALID_ARGUMENT wherever a Cover is accepted. Editions are part of stream
identity on the wire (in Cover and in EventRef.stream), so an edition's
events can never be mistaken for, or copied as, main-timeline events.

A fork above its parent's head is a conflict (decision 14.36; §1). The
not-forked refusal (§2) is decisions 14.65 and 14.107.

## 7. Main knows nothing

An edition's forks are FRAMEWORK META-EVENTS in the edition's own streams
(decision 14.32): EditionCreated and EditionEnded, an EventPage's
meta_event arm (§3).

Main knows nothing (the owner's invariant). Every datum and message of an
edition's lifecycle lives in the edition's own streams (D, X, R), in the
edition's configured store, and every row of X carries X in its key. Nothing
is appended to, recorded in, indexed against or read from main's streams for
an edition's lifecycle (ending one main stream is that stream's own, §4.1),
except that a creation READS its parent's head (its fork sequence) and a
stream in X reads its parent's timeline below it (main's, at the root of every
ancestry). Listing editions and checking that one exists query X's own
creation events. X's pending messages, positions and deliveries are X's, kept
apart from main's. Main's coordinators, projectors and readers behave exactly
as if no edition existed: creating and ending an edition leaves main's
streams, pending messages and positions byte-for-byte unchanged. The one
exception is a purge of a main stream, which looks for editions' streams
forked from it and is refused while one exists, ended ones included (decision
14.192; [bus-interface.md](bus-interface.md) §7): it reads the editions' own
creation events, and main still records nothing of them.

## 8. What-if execution

A what-if is a command run in an edition: send an ordinary CommandBook
whose cover names the edition. There is no separate speculative RPC.
Reactions (policies) stay in the edition of the event they react to, and
so do the commands and facts they send, their refusal callbacks' included.

## 9. Storage and lifetime

Where an edition's rows live is configuration (an edition name, or
pattern, mapped to a store; otherwise the configured default edition
store), which may be in memory, redis, another persistent store, or the
existing production database (the edition is part of the storage key, and
the edition column stays in every database schema so the existing
database can host editions). Nothing is recorded about placement: there is
no record. Placement never changes the wire contract. Projector output
follows the edition's storage: an in-memory edition's projections are
kept in memory.

Lifetime follows the backend: memory lives as long as the process, redis
as long as its TTL, a database persists.
EditionAdminService.EndEdition (§5) ends a named edition; it removes
nothing (§4). Main cannot be named, so it can never be ended.
