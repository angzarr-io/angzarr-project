# Projectors: delivery, publishing and the read model

**Status:** normative (decisions 14.37, 14.41, 14.68, 14.96, 14.97, 14.105, 14.107, 14.118, 14.163, 14.165, 14.168, 14.174). The rule is HANDLER-READ-001 (`projector_delivery.feature`). The service is `io.angzarr.component.v1.ProjectorService`, its messages (`ProjectRequest`, `ProjectResponse`) beside it, under the component layer's rule ([handler-contract.md](handler-contract.md) §2).

A projector is client logic that projects events to read models, or publishes
them outside. Client logic does not care about sync: the coordinator decides.

## 1. What Project is handed

Project is handed the events of one delivery, upcast, one after another: those that
the projector missed on that stream, then the one that came. It answers each before it
is sent the next, with what the projector publishes (`ProjectResponse.publish`), or with nothing where it
keeps a read model. The author's function takes one event. The rules of such a call:
[handler-contract.md](handler-contract.md) §9.1.

## 2. Per-stream projection: no cross-stream order

A projector may follow several aggregates. It receives each stream
independently, in any order across streams: there is NO cross-stream order.
Within one stream the events are in sequence order.

## 3. Publishing

Planned, not built: until then a projector writes messages for others by the
author's own code, each under an id made of the event's stream and sequence.
One that publishes ([cloudevents.md](cloudevents.md)) keeps no read model. A model
made anew is made of old events, and those outside must not hear them again.

## 4. The read model

The projector keeps it, in tables or files of its own. It may stand in the event
store's own database or file, always as tables of its own; an export leaves them
out (C-2267). The projector saves each event's sequence in the commit that writes
its rows, so an event handed again changes nothing (C-1276).

**The write is conditional.** In one transaction it moves the sequence saved for
the stream to the event's, on condition that the saved one is lower, and writes
the rows only if that condition held. Where it did not, the projector writes nothing
and answers as if it had. Looking first and writing later in two transactions is
not enough: several copies of a projector may work on one stream at the same
time, and a slow one may come with event 5 when 6 is already in the rows
([event-receivers.md](event-receivers.md) §4.1).

The coordinator records the position ONLY after the projector's affirmative
answer (decision 14.97); it alone keeps it. An event whose rows were written
and whose position was not is handed again.

## 5. Reading

A projector answers its own readers.

**A caller that waits** is answered, as a `HandlerResult`, only that the projector
is done with its events (BUS-CALL-001).

**A corrected projector** gets a new name, and so begins every stream anew
([event-receivers.md](event-receivers.md) §1). A person has it caught up beside
the old one, and is told how each stream ended
([readiness-admin.md](readiness-admin.md) §5). Then the application points its
readers to it.

## 6. Failures

A projector never refuses (decision 14.41): it records what happened,
`ProjectorService` declares no refusals, and the events it is handed are
committed. An event it cannot fold is its own bug, never a business answer.

Its failure is classed by its status alone, as every framework retry
loop's is ([command-handling.md](command-handling.md) §3; decision 14.37,
as 14.41 applies it to a projector):

```text
  Retryable   UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED and every
              status outside the other classes. Tried until it passes; a
              crash is dead-lettered once it has come as often as the
              platform sets.
  Fatal       INTERNAL, UNKNOWN, DATA_LOSS, UNIMPLEMENTED, and a status of the caller's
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
§4). A replay hands the event to this projector alone.

A projector a caller waits for that fails is reported to it beside the other
handlers' results (BUS-CALL-002), as ANGZARR_REASON_SYNC_HANDLER_FAILED,
which is never a dead letter's reason (decision 14.105;
[command-handling.md](command-handling.md) §1).
