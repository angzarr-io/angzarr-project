# Queries and subscriptions

**Status:** normative (decisions 13.3, 14.39, 14.51, 14.64; as amended by decisions 14.105, 14.106, 14.166 and 14.202, a subscription live only). Moved from the comments of `proto/io/angzarr/transport/distributed/v1/query.proto` and `stream.proto` (decision 14.109). The services are `io.angzarr.transport.distributed.v1.EventQueryService` and `EventStreamService`; the messages are `query.proto`'s (`Query`, `TemporalQuery`, `SequenceRange`, `SequenceSet`) and `stream.proto`'s (`SubscribeRequest`, `StreamFrom`, `AggregateFrom`, `SubscribeResponse`, `Connected`).

How events are read back: EventQueryService for what is stored, and
EventStreamService for what commits from now on. History is GetEvents';
EventStreamService.Subscribe sends none of it (§4).

## 1. EventQueryService

EventQueryService is a separate, read-only interface, independent of
CommandHandlerCoordinatorService. An aggregate's coordinator serves it for its own component's aggregate. Not built now: it may also run
standalone, as a read-only query server for downstream readers with no
component behind it; such a server serves no command RPCs: a command or
fact sent to it is answered UNIMPLEMENTED
DISTRIBUTED_REASON_COMMANDS_NOT_SERVED (arg aggregate; decision 14.51).

Snapshots. A coordinator judges a snapshot against its own registration
([snapshots.md](snapshots.md) §3 and §5). A standalone query server
holds no registration, so it never returns a snapshot: every result
carries every page from sequence 0 (up to the query's point).

Upcasting. A coordinator upcasts every event it returns through its
component's upcaster sidecar (see docs/design/upcasting.md; decision
14.39).

Permission. A caller not allowed a query or a listing is refused
PERMISSION_DENIED, as every denied call is (decision 14.143): ListStreams
never answers a denied caller with an empty list.

The RPCs:

```text
  GetEventBook         A single EventBook (unary): for explicit queries
                       with gRPC tooling.
  GetEvents            The EventBooks matching a Query, streamed: for
                       bulk retrieval (SSE).
  ListStreams          Every stream, or with ListStreamsRequest.aggregate
                       one aggregate's (SSE; decision 14.128): one
                       StreamHead per stream, its Cover (aggregate,
                       root) and its last_sequence, in
                       the store's order (decision 14.166).
```

ListStreams is answered without reading events: its cost is per stream,
never per event; how a store does that is the store's. An ended stream is
listed, its last event its end; a deleted one is not. The listing is what a coordinator compares with its
receiver's positions to answer which streams are behind
([readiness-admin.md](readiness-admin.md) §5), only when asked: no
receiver lists streams at its start (decision 14.166).

## 2. Selecting events: Query

A Query selects events of one stream: cover.aggregate and cover.root are
required. The selection (a SequenceRange, a SequenceSet, a TemporalQuery or a `from_time`),
when set, says which of its events; a SequenceSet is not built now. A SequenceRange with no upper queries to
the latest, and `from_time` gives the events recorded at that time or later.

No query selects by correlation, neither within an aggregate nor across them.
The correlation stands on each event (EventMeta.correlation_id) and in the log,
and an application that wants to read a whole workflow at once keeps a
projection of it.

## 3. Temporal queries

A TemporalQuery retrieves aggregate state at a point in history. The
returned EventBook may start from a snapshot instead of sequence 0, but
only from one that cannot contain state from after the point:

```text
  - as_of_sequence N: a snapshot with sequence <= N, followed by pages
    snapshot.sequence+1 .. N.
  - as_of_time T: the stream's prefix up to and including the last event
    whose EventMeta.recorded_at <= T. recorded_at is non-decreasing per
    stream ([identity-and-streams.md](identity-and-streams.md) §5.4), so
    this is a prefix: no later event can have an
    earlier recorded_at. The book may start from a snapshot whose last
    folded event (the page at snapshot.sequence) lies in that prefix.
```

Without a qualifying kept snapshot (by default only the newest is kept)
the book carries no snapshot and every page from 0 up to the point.
Either way, folding the book yields the same state as a full replay to
the point.

**An event that cannot be put in its present form** ends the read with an error
that names the event (C-2254). It is never left out in silence.

## 4. EventStreamService.Subscribe: live only

Subscribe opens a connection and does nothing else (decision 14.202). It takes
one target (SubscribeRequest.target): one stream, or every stream of one
aggregate (decision 14.128). From the moment it is open, the subscriber is sent what commits in that target and what
it may see. The first answer says that it is connected (`Connected`); each one
after it is an EventBook of one stream's pages, as they commit. In
both forms nothing committed before is sent, no stream is listed, and the
request names no place to start from: no sequence, no list of positions. Why:
sending every stream's missed events to each caller that connects is load at
the worst moment, when everything reconnects at once.

**The consequence.** A stream whose last event was committed while nobody was
connected waits: for its next event, or for management's backfill (an
operator's catch-up, [readiness-admin.md](readiness-admin.md) §5). Nothing tells a subscriber on connecting
that it missed one. The system is eventually consistent, and this is the
accepted cost.

**History is GetEvents'.** A subscriber that needs what came before joins the
two itself, and the order is what leaves no gap: it subscribes first, and
reads once it is told that it is connected. An event committed before the read ends is then in the
read, on the subscription, or in both, and each page's cover and sequence say
which it already holds. Reading first would lose what commits between the two.
A subscriber that sees a sequence past the next one it expects reads what lies
between the same way.

Order is per stream only: a stream's pages arrive in sequence order; pages of
different streams arrive in no defined order. There is no cross-stream order
and no store-wide position.

**An event that cannot be upcast** ([upcasting.md](upcasting.md) §5) costs the
connection nothing. In place of the book that would hold it, the subscriber is
sent a book of the stream's cover and `next_sequence`, one past the last event
it stands for, with no pages, and the connection stays: that one stream has
more than can be shown, and every other goes on. Every subscriber accepts such
a book. An event receiver takes it as word of the event, reads the stream from
its position, and fails on that stream alone if the read fails ([bus-interface.md](bus-interface.md) §16.10). A store that cannot be read at
all ends the call.

**A delete** is told as it commits, as any event is: a `StreamDeleted` at the
sequence it took. A subscriber away for it is not told on connecting; GetEvents
answers the StreamDeleted that is left.

Subscribe is the broker-free path to live events, and the browser's
(decision 14.134; [cross-process-delivery.md](cross-process-delivery.md)).
It carries events only: no presence, and no credit protocol beyond the
transport's own flow control (HTTP/2's). The server holds a bounded number
of books unsent for each subscriber and never waits for one: a subscriber
that stops reading until that bound fills is dropped, the call ending
RESOURCE_EXHAUSTED `DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW`. It may subscribe
again, and is sent what commits from then on; what it missed is GetEvents'.

Refusals: a target that is unset, a cover with no aggregate or a root that is
not 16 bytes, or an aggregate target naming no aggregate, is INVALID_ARGUMENT. A target naming a root the caller
may not see is PERMISSION_DENIED (decision 14.143). An aggregate
target names no root, so it is not refused for one: the streams the caller
may not see are not sent.

REST: Server-Sent Events (SSE). A stream subscription is GET
/v1/stream/{aggregate}/{root}. An aggregate subscription is POST
/v1/stream/aggregates/{aggregate}, the request its body. A
browser's EventSource opens GET only, so a browser subscribes to an aggregate with a
fetch-based SSE reader (decision 14.106: accepted). Path segments that are
UUIDs take the UUID's bytes field, so HTTP transcoding takes them as base64
(URL-safe), not as canonical UUID text (the accepted cost of UUID-typed ids;
[identity-and-streams.md](identity-and-streams.md) §2).

## 5. What each target covers

One stream (StreamFrom): what commits to it.

One aggregate (AggregateFrom): every page committed to the aggregate's
streams. aggregate is required.
