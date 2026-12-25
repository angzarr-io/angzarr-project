# Projectors: delivery, entries and reading

**Status:** normative (decisions 14.37, 14.41, 14.68, 14.96, 14.97, 14.105, 14.107, 14.118, 14.163, 14.165, 14.168, 14.174). The rules are HANDLER-READ-001, HANDLER-READ-002, HANDLER-NAME-001, HANDLER-ENTRY-001 and HANDLER-ENTRY-002 (`projector_delivery.feature`, `reactor_delivery.feature`). The service is `io.angzarr.component.v1.ProjectorService`, its messages (`ProjectRequest`, `ProjectResponse`) beside it, under the component layer's rule ([handler-contract.md](handler-contract.md) §2).

A projector is client logic that projects events to read models, or publishes
them outside. Client logic does not care about sync: the coordinator decides.

## 1. What Project is handed

Project is handed one event of one stream, upcast, and the projector's entry for
that stream if it keeps one (`ProjectRequest.state`; §4). It answers its new
entry (`ProjectResponse.state`), or what it publishes (`publish`), never both, or
neither where it keeps a model of its own. One that declares an entry and answers
none has a bug: INTERNAL `ANGZARR_REASON_REACTOR_STATE_UNSET`, its key shared with
reactors, and its answer is refused.

## 2. Per-stream projection: no cross-stream order

A projector may follow several aggregates. It receives each stream
independently, in any order across streams: there is NO cross-stream order.
Within one stream the events are in sequence order.

## 3. Publishing

One that publishes ([cloudevents.md](cloudevents.md)) keeps nothing. One that
keeps an entry and publishes has a bug: its whole answer is refused,
`ANGZARR_REASON_UNDECLARED_OUTPUT`.

## 4. The read model, and who keeps it

- **An entry**: one for each stream, kept by angzarr, handed over with each
  event and replaced by the answer. The host chooses whether entries are
  transient (in memory) or durable (in the store); the logic is the same. A
  transient one is lost at a restart, or dropped for want of room, and is made
  again by handing the stream from where it began, in the stream's own turn. The position stays until this
  passes it. If it fails on the way, nothing of the load is kept. A
  lookup that asked for it gets the error, with an alert. An event that needed
  it has failed (BUS-STUCK-002): its dead letter's cause names the event the load
  failed on. The next event, replay or lookup begins the load again (C-1711). A durable entry that no longer decodes or upcasts
  to the declared type is made again too.
- **Storage of its own**, a database say, for a model that lists, searches or
  joins streams. It may stand in the event store's own database or file, always as
  tables of its own; an export leaves them out (C-2267). angzarr keeps no entry
  then, and hands none. The projector
  saves each event's sequence in the commit that writes its rows, so an event
  handed again changes nothing.

The coordinator records the position ONLY after the projector's affirmative
answer (decision 14.97); it alone keeps it. An event whose rows were written
and whose position was not is handed again.

## 5. Reading

**A lookup** (`EntryService.LookUp`) names a projector, or an alias, and a
stream's cover. It is answered which projector answered, and the entry with the
sequence it reaches; or that there is no such stream, said only after the event
store was asked; that the stream was deleted; that it is older than the
projector's start time; or why it cannot be loaded. It is one service, the same
for every application. A projector with storage of its own answers its own
readers.

**A caller that waits** is answered what the projector made of its events, as a
`HandlerResult`: the entry, if the projector keeps one, and else only that it is
done (BUS-CALL-001).

**An alias** is one saved record: a name, and the projector it stands for. It
counts for lookups and for callers that wait. A person moves it, with one
management call (`AliasService.MoveAlias`, which answers what the alias stood for
before, and makes an alias that is not there yet), having first had the new
projector caught up and been told how each stream ended
([readiness-admin.md](readiness-admin.md) §5). Aliases are for projectors only: a handler that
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

What follows is every handler's (BUS-STUCK-001 and -002). The dead letter's payload
is the event (rejected_events), its reason the failure's key, and its handler
the projector ([dead-letters.md](dead-letters.md) §2 and
§4). A replay puts its stream back on the bus for this projector alone.

A projector a caller waits for that fails is reported to it beside the other
handlers' results (BUS-CALL-002), as ANGZARR_REASON_SYNC_HANDLER_FAILED,
which is never a dead letter's reason (decision 14.105;
[command-handling.md](command-handling.md) §1).
