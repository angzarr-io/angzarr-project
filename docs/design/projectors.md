# Projectors: delivery, entries and reading

**Status:** normative (decisions 14.37, 14.41, 14.68, 14.96, 14.97, 14.105, 14.107, 14.118, 14.163, 14.165, 14.168, 14.174). The rules are HANDLER-READ-001, HANDLER-READ-002, HANDLER-NAME-001, HANDLER-ENTRY-001 and HANDLER-ENTRY-002 (`projector_delivery.feature`, `reactor_delivery.feature`). The service is `io.angzarr.component.v1.ProjectorService`, its messages (`ProjectRequest`, `ProjectResponse`) beside it, under the component layer's rule ([handler-contract.md](handler-contract.md) §2).

A projector is client logic that projects events to read models, or publishes
them outside. Client logic does not care about sync: the coordinator decides.

## 1. What Project is handed

Project is handed one event of one stream, upcast, with every part of it when
an upcast split it, and the projector's entry for that stream if it keeps one
(§4). Its answer is the projection, its entry for a projector that keeps one.

## 2. Per-stream projection: no cross-stream order

A projector may follow several aggregates. It receives each stream
independently, in any order across streams: there is NO cross-stream order.
Within one stream the events are in sequence order.

## 3. Editions

A projector keys its read model by edition (Cover.edition; the edition is
part of stream identity, [edition-meta-events.md](edition-meta-events.md)
§6), as by stream. Its entries are apart for each edition. Of a fork it is
handed the fork's own events; its entry there is first made from the parent's
events below the fork (HANDLER-FORK-001).

An edition's CloudEvents publish to the configured sinks like main's (decision
14.107); whether they should is the projector's to judge from the cover.

## 4. The read model, and who keeps it

- **An entry**: one for each stream, kept by angzarr, handed over with each
  event and replaced by the answer. The host chooses whether entries are
  transient (in memory) or durable (in the store); the logic is the same. A
  transient one is lost at a restart, or dropped for want of room, and is made
  again by handing the stream from where it began, in the stream's own turn,
  passing over an event a person had it skip. The position stays until this
  passes it. A durable entry that no longer decodes or upcasts to the declared
  type is made again too.
- **Storage of its own**, a database say, for a model that lists, searches or
  joins streams. angzarr keeps no entry then, and hands none. The projector
  saves each event's sequence in the commit that writes its rows, so an event
  handed again changes nothing.
- **Nothing**, for one that publishes ([cloudevents.md](cloudevents.md)). One
  that keeps an entry and answers CloudEvents has a bug: its answer is not of
  its entry's type.

The coordinator records the position ONLY after the projector's affirmative
answer (decision 14.97); it alone keeps it. An event whose rows were written
and whose position was not is handed again.

A replay of a projector's letter whose event is below its position is
handed to it only when it declares accepts_resequenced
(ProjectorDecl, options.proto): that event, with
ProjectRequest.resequenced set, the position untouched. Its answer may
carry ProjectResponse.preview, its own account of the change, kept in the
replay's record for the operator and opaque to angzarr. A projector that
does not declare it has the replay recorded FAILED
ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE (decision 14.168;
[event-receivers.md](event-receivers.md) §4.1).

## 5. Reading

**A lookup** names a projector, or an alias, and a stream's cover, and is
answered the entry and the sequence it reaches. It is one service, the same for
every application. A projector with storage of its own answers its own readers.

**A caller that waits** is answered what the projector made of its events: core's
Projection, built by the coordinator from the answer: cover the stream's,
projector the component's registered name, next_sequence the event's
sequence + 1 (io.angzarr.transport.distributed.v1.CommandSyncResult.projections;
BUS-CALL-001).

**An alias** is one saved record: a name, and the projector it stands for. It
counts for lookups and for callers that wait. A person moves it, with one
management call that first says on how many streams the new projector is behind
the one the alias stands for. Aliases are for projectors only: a handler that
sends, under a new name, would send everything again under new ids.

## 6. Failures

A projector never refuses (decision 14.41): it records what happened,
`ProjectorService` declares no refusals, and the events it is handed are
committed. An event it cannot fold is its own bug, never a business answer.

Its failure is classed by its status alone, as every framework retry
loop's is ([command-handling.md](command-handling.md) §3; decision 14.37,
as 14.41 applies it to a projector):

```text
  Retryable   UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED and every
              status outside the other classes.
  Fatal       INTERNAL, UNKNOWN, DATA_LOSS, and a status of the caller's
              class (FAILED_PRECONDITION and the others), which from a
              projector is its bug. A projector's own INVALID_ARGUMENT or
              ABORTED is remapped by the runtime to INTERNAL
              ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, the status kept as
              the cause arg `status` (decision 14.163;
              command-handling.md §3).
```

What follows is every handler's (BUS-STUCK-001 and -002). The letter's payload
is the event (rejected_events), its reason the failure's key as last answered,
its source_component the projector ([dead-letters.md](dead-letters.md) §2 and
§4). A replay re-delivers it to this projector alone.

A projector a caller waits for that fails is reported to it beside the other
handlers' results (BUS-CALL-002), as ANGZARR_REASON_SYNC_PROJECTION_FAILED,
which is never a dead letter's reason (decision 14.105;
[command-handling.md](command-handling.md) §1).
