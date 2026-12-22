# Projectors: delivery, positions and per-stream projection

**Status:** normative (decisions 14.37, 14.41, 14.68, 14.96, 14.97, 14.105, 14.107, 14.118, 14.163, 14.165, 14.168, 14.174); §7, a projector keeping its own position, is decision 14.172 (ruled 2026-12-16, its open questions 2026-12-17 and 2026-12-20). The service is `io.angzarr.component.v1.ProjectorService`, its messages (`ProjectRequest`, `ProjectResponse`) beside it, under the component layer's rule ([handler-contract.md](handler-contract.md) §2).

A projector is client logic that projects events to read models. Client
logic does not care about sync: the coordinator decides.

## 1. What Project is handed

Project is handed a run of one stream's events (decision 14.78), in
order, upcast: one event, or one or more as the projector declares
(ProjectorDecl.per_call, one event by default; decision 14.174;
[event-receivers.md](event-receivers.md) §2.1). A projector folds the run
into one write, reading each page's context from its EventMeta; a
projector that declares a book folds long runs with fewer writes, and
fails, retries and is lettered a run at a time. The projector persists its read model
and answers the projection; the coordinator builds core's Projection from
it (§5).

## 2. Per-stream projection: no cross-stream order

A projector over several aggregates receives each stream's run independently,
in any order across streams: there is NO cross-stream order (decision
14.96). Within one stream the pages are in sequence order.

Multi-aggregate projectors should be rare. They are not substitutes for
process managers or business logic: the capability exists for system
capabilities such as the timekeeping module, global logging and the like
(the owner, 2026-11-02; decision 14.96).

## 3. Editions

A projector keys its read model by edition (Cover.edition; the edition is
part of stream identity, [edition-meta-events.md](edition-meta-events.md)
§6), as by stream.

Events from a non-main edition are projected like any others; the
projection's output follows that edition's storage configuration (an
in-memory edition's projections are kept in memory;
[edition-meta-events.md](edition-meta-events.md) §9).
Its CloudEvents publish to the configured sinks like main's (decision
14.107).

## 4. Delivery and positions

Delivery (decision 14.97; the owner: "coordinator should not mark
as done until business logic responds with an affirmative"). The
coordinator records a run's position (its processed state, decision
14.68) ONLY after the projector's affirmative ProjectResponse. A run that
fails is never marked as projected: a retryable failure is held and
delivered again, up to the retry cap if one is set; at the cap, or at
once for a fatal one, the run is dead-lettered and the position moves past it, the letter
standing for the run (§6; [bus-interface.md](bus-interface.md) §6). No
answer at all (a crash before it) leaves the run unmarked, and it is
delivered again.

So a run whose read-model write landed but whose mark did not (a crash
between them) is delivered again: the projector skips what it has already
applied, by (stream, sequence), which every page of the request carries.

A projector that declares keeps_position keeps its position itself, and
the coordinator records none for it (§7).

Credit (docs/design/bus-interface.md §2). The coordinator serves each
projector subscription at a credit: at most its instances' runs in
Project at once, and one run of a stream, so a stream is projected one run
at a time, in order, and its position is one mark (bus-interface.md §3).

A replay of a projector's letter whose event is below its position is
handed to it only when it declares accepts_resequenced
(ProjectorDecl, options.proto): one book of that event, with
ProjectRequest.resequenced set, the position untouched. Its answer may
carry ProjectResponse.preview, its own account of the change, kept in the
replay's record for the operator and opaque to angzarr. A projector that
does not declare it has the replay recorded FAILED
ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE (decision 14.168;
[event-receivers.md](event-receivers.md) §4.1).

## 5. What the coordinator builds from the answer

What Project answers is the projection, and nothing the coordinator knows.
The coordinator builds core's Projection from it: cover the run's,
projector the component's registered name, next_sequence the last page's
sequence + 1. A HandleSync whose events the projector was already past
answers next_sequence its position and no projection
([command-handling.md](command-handling.md) §10). That is what HandleSync answers its caller
(io.angzarr.transport.distributed.v1.CommandSyncResult.projections) and
what the projector's position records.

## 6. Failures

A projector never refuses (decision 14.41): it records what happened,
`ProjectorService` declares no refusals, and the events it is handed are
committed. A run it cannot fold is its own bug, never a business answer.

Its failure is classed by its status alone, as every framework retry
loop's is ([command-handling.md](command-handling.md) §3; decision 14.37,
as 14.41 applies it to a projector):

```text
  Retryable   UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED and every
              status outside the other classes. Held and handed again after the retry
              policy's delay (exponential backoff and jitter), up to the
              retry cap; at the cap, dead-lettered. A retry policy with
              no cap never dead-letters a retryable failure: it holds its
              stream, handed again after each delay, until it is mended
              ([bus-interface.md](bus-interface.md) §2.2 and §6 name
              each runtime's default).
  Fatal       INTERNAL, UNKNOWN, DATA_LOSS, and a status of the caller's
              class (FAILED_PRECONDITION and the others), which from a
              projector is its bug. A projector's own INVALID_ARGUMENT or
              ABORTED is remapped by the runtime to INTERNAL
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, the status kept as
              the cause arg `status` (decision 14.163;
              command-handling.md §3). Never retried: dead-lettered at
              once.
```

Dead-lettered, the run's book is the letter's payload (rejected_events),
its reason the failure's key as last answered, its source_component the
projector ([dead-letters.md](dead-letters.md) §2 and §4), and it is
alerted. What the position does then is the projector's failure setting,
the one every event handler has (on_handler_failure; decision 14.163;
[bus-interface.md](bus-interface.md) §6): SKIP keeps the letter in the
write that moves the position past the run, and the stream goes on;
PARK, the default, keeps it and holds that stream at the run, its later
events waiting behind it while the projector's other streams flow, until
the letter's replay lands or the letter is deleted; HALT keeps it and
stops the whole projector until every letter holding it is cleared; past
the park bound (100 streams by default) PARK halts. A run that does not
decode moves past under every setting: bad parsing is never held. The
letter is the record to replay: a replay re-delivers the book to this
projector alone, never to every subscriber, and is delivered to a parked
stream or a halted projector alike
([dead-letters.md](dead-letters.md) §7).

A failure that is not dead-lettered holds its run: a retryable one
before its cap, a letter the store did not keep, or an upcast that failed
before the call ([bus-interface.md](bus-interface.md) §6). The run is
handed again after its delay; its stream waits there, and the projector's
other streams go on. Every failure is reported in `Served`'s failures.
A projector run inline (angzarr-embedded's sync inline, its hub driven
by the caller's call; decision 14.171) is never retried within the call
and ignores its failure setting while sync: a permanent failure is
dead-lettered, but its failure is not the caller's, its position
stays, and the run is owed, handed again when the stream's next event
arrives, at the next start (the restart cursor), or at a catch-up an
operator triggers. A transient failure writes no letter: the hold is kept
in the runtime's memory (decisions 14.165 and 14.166).

A projector that dead-lettered a run reports DEGRADED until the letter is
replayed or deleted, and one holding a stream at a failure (a parked
stream among them) reports DEGRADED, naming the stream, served or inline
alike (decision 14.166). So a projector run inline whose position stays
reports DEGRADED, the stream held. A halted projector, served, reports
HALTED besides
([bus-interface.md](bus-interface.md) §2.3; decisions 14.159, 14.161 and
14.163).

A projector a caller waits for (HandleSync, RecordSync) that fails after
the decision commits, or that cannot be handed the call's events because
its stream is parked or suspended or it is halted, fails that call with UNAVAILABLE
ANGZARR_REASON_SYNC_PROJECTION_FAILED: the decision stays committed, and
the caller's retry with the same id is answered DUPLICATE and waits on the
projectors again. That key is never a dead letter's reason (decision
14.105; [command-handling.md](command-handling.md) §1).

## 7. A projector that keeps its own position

Decision 14.172. A projector MAY keep its own position:
ProjectorDecl.keeps_position (options.proto), copied into
ProjectorDescriptor.keeps_position, which a client library's projector
handler answers (unset by default). Its view lives in a database of its
own, and there "view written" and "position advanced" are one
transaction, which no position in the coordinator's store can join.
Unset, the default, the coordinator tracks it as §4 says.

**What the projector undertakes.**

- Per stream, it stores the last sequence it applied (the book's
  `next_sequence` minus one, so a sequence a book counts but does not
  hand, an event of a type it does not name, is counted) in the transaction that writes its
  view, once per delivered book.
- It ignores any page at or below what it holds: a book handed again
  changes nothing and is answered as handled.
- An error from Project means its position did not move: the run is
  handed again. Delivery stays at least once; its effect is once.
- It answers `Positions` (a batch of streams, each its last applied
  sequence, unset for a stream it has never seen) as one cheap indexed
  read, and `ListPositions` a page at a time.
- It answers `Advance` (a stream, `past`, the event to move past, and
  `held`, the position the coordinator read): at or past `past`, it
  changes nothing; at `held`, it records `past` in one commit, its view
  unchanged; anywhere else it refuses ANGZARR_REASON_POSITION_MOVED, its
  position unchanged.
- A sequencing fault it finds it reports under the coordinator's own
  kinds, FAILED_PRECONDITION, `expected` and `actual` (or `found`) as next
  sequences (one past the last applied; 0, never seen):
  ANGZARR_REASON_POSITION_MOVED (its position is not where an ask
  expected it: another instance moved it, or the ask would move it
  backwards), ANGZARR_REASON_POSITION_DISCONTINUOUS (what it was handed
  does not continue its position: a gap, or out of order) and
  ANGZARR_REASON_POSITION_CONFLICT (a duplicate: its commit found the
  event already held by another write).
- It stamps its positions with the store identity the requests carry
  (`store`; for owner review, decision 14.172). Every event store keeps
  an identity, minted when it is created and again by an import. A
  request naming another identity means the history under it was
  replaced (a fresh store, an import): it clears its view and its
  positions before it answers, answering every stream unset.

**What the coordinator does.** It keeps NO position for it: no record, no
mark and no copy between asks; nothing under its name in the position
store is a position, and an export carries none of its positions. Where
it needs one, it asks:

```text
  start           after the projector opens, before anything is handed
  a first         a stream's first delivery of a serve, and every
  delivery        catch-up (an arriving event's, a released park's, a
                  triggered one): step 2 of the delivery path
                  (event-receivers.md §2)
  restart read    the streams the change feed names since the cursor,
                  one batch (bus-interface.md §16.4, item 9)
  readiness       the behind-streams diagnostic: the store's streams,
                  their positions asked in batches; a driven hub's quiet
                  point and the cursor's advance, likewise
  replay          whether a letter's event is at or below the position
```

The store's streams drive every catch-up, never the projector's list, so
a stream it has never seen is caught up from its start. A projector that
does not answer (it cannot open its store, its query fails) has failed:
it is reported, UNAVAILABLE ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED
with its own failure the cause, DEGRADED, and nothing is handed to it
until it answers. The miss is never read as "never seen": it never
starts from 0 silently.

**Its interactions.**

- **The restart cursor** stays the bus's, a place in the change feed and
  not a position; what it hands again is harmless, since the projector
  ignores what it holds. It is advanced once the streams it covers are at
  or past their heads by the projector's answers.
- **Park marks and letters** stay the coordinator's
  ([event-receivers.md](event-receivers.md) §1 and §5): its record holds
  the park mark and no position. A replay at the position is handed at
  its sequence, the projector recording it in its own write and the
  coordinator the replay's record and the mark's release in its own: a
  crash between them leaves a mark naming a letter whose event the
  projector has applied, its replay still PENDING, and the next ask
  settles it, recording the replay APPLIED and releasing the mark,
  nothing handed. A letter so passed with no replay PENDING is one whose
  delete was cut short (a pass, below): the next ask removes it and
  releases the mark, recording no replay. A resequenced
  replay (event-receivers.md §4.1) is handed with `resequenced` set: the
  projector applies it although it is below what it holds, its position
  unchanged.
- **Run inline** (decision 14.171): a failure leaves its position where
  its own commit left it, the stream held in the runtime's memory and
  run at its next event or at the next start, which asks.
- **HandleSync** hands a named projector the stream from its position,
  as any delivery does ([command-handling.md](command-handling.md) §10;
  decision 14.188): asked where it is, it is caught up and then handed the
  call's events, and handed nothing it holds.
- **A served hub's walk.** Within a serve the hub carries each stream's
  walk (its fill's next sequence) from the projector's answer, advancing
  it as each book is answered, so a lane does not ask before every book.
  It is the serve's memory, never written and never read at a later
  serve, which asks again.
- **A projector that clears itself** (a shape change: it drops its
  tables) answers every stream unset, and is handed each from its start
  at the next ask. A shape change is a deployment, so a restart: under a
  serve that goes on, the walk the hub carries is not refolded until the
  next serve.
- **Switching the opt-in.** At the first start that declares
  keeps_position, the coordinator deletes the positions it holds under
  the projector's name, before it asks or hands anything; its park
  marks, letters, replay records, suspensions and the restart cursor
  stay. The delete is idempotent, so a crash before it lands repeats it
  at the next start. From then on the projector's own answers are all
  there is, so they must match its view: a view built before the switch,
  for which it answers no position, is handed each stream from its start
  and reflects events twice unless it starts empty; so does one that
  answers a position kept from an earlier period of keeping its own,
  handed again what it applied since. A projector switched back to
  undeclared has no position in the coordinator's store, and each stream
  is handed from its start, as a new projector's is: it rebuilds its
  view, or reflects events twice.
- **Purge** (decisions 14.172 and 14.174): the purge event is the
  notice, handed at its own sequence, one past the stream's last event,
  whatever the projector's position: the events between are erased, and
  are no gap for its own check. The projector drops the
  stream's rows and records the purge event's sequence in one commit.
- **Rebuild** (for owner review, decision 14.172): a catch-up asked from
  the start (`CatchUpRequest.from_start`;
  [readiness-admin.md](readiness-admin.md) §6) first tells the projector
  to clear the scope (`ProjectorService.Clear`: the streams, or `all`),
  and only once it answers hands each stream from sequence 0. It is
  refused for any other receiver, whose position angzarr never moves
  back.
- **A pass**: where the coordinator moves a receiver past an event
  without handing it (a letter deleted, SKIP, a run that does not
  decode, an event of a type it does not name,
  an edition's fork), it tells the projector so,
  `ProjectorService.Advance`, from the position it read; the projector
  records the event as applied, its view unchanged. A letter for a run it
  is moved past (SKIP, a run that does not decode) is kept before the
  projector is advanced: a crash between the two hands the run again, and
  a failure raised again finds its letter kept
  ([dead-letters.md](dead-letters.md) §7), so no run is passed with no
  letter. A letter deleted advances it before the letter is removed, so a
  failure between the two leaves the letter, which the next ask settles
  by removing it (above); never the events handed again.
- **Its sequencing faults are the coordinator's own.** A fault it
  answers to `Positions`, `ListPositions` or `Advance` is handled as the
  coordinator handles its own of that kind, never as a position
  unanswered: ANGZARR_REASON_POSITION_MOVED at or past where an advance
  moves it covers the advance, and otherwise the position is read again;
  a discontinuity or a conflict leaves the stream owed and is reported. One
  answered to `Project` is its failure, as any (§6): dead-lettered under
  its failure setting.
