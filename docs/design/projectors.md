# Projectors: delivery, positions and per-stream projection

**Status:** normative (decisions 14.37, 14.41, 14.68, 14.96, 14.97, 14.105, 14.107, 14.118, 14.163, 14.165, 14.168). The service is `io.angzarr.component.v1.ProjectorService`, its messages (`ProjectRequest`, `ProjectResponse`) beside it, under the component layer's rule ([handler-contract.md](handler-contract.md) §2).

A projector is client logic that projects events to read models. Client
logic does not care about sync: the coordinator decides.

## 1. What Project is handed

Project is handed a run of one stream's events (decision 14.78), in
order, upcast. A projector folds the run into one write, reading each
page's context from its EventMeta. The projector persists its read model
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
sequence + 1. That is what HandleSync answers its caller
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
the decision commits fails that call with UNAVAILABLE
ANGZARR_REASON_SYNC_PROJECTION_FAILED: the decision stays committed, and
the caller's retry with the same id is answered DUPLICATE and waits on the
projectors again. That key is never a dead letter's reason (decision
14.105; [command-handling.md](command-handling.md) §1).
