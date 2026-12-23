# Queries and subscriptions

**Status:** normative (decisions 13.3, 14.39, 14.51, 14.64; as amended by decisions 14.105, 14.106 and 14.166). Moved from the comments of `proto/io/angzarr/transport/distributed/v1/query.proto` and `stream.proto` (decision 14.109). The services are `io.angzarr.transport.distributed.v1.EventQueryService` and `EventStreamService`; the messages are `query.proto`'s (`Query`, `TemporalQuery`, `CorrelationQuery`, `SequenceRange`, `SequenceSet`) and `stream.proto`'s (`SubscribeRequest`, `StreamFrom`, `CorrelationFrom`, `StreamCursor`).

How events are read back: EventQueryService for queries, and
EventStreamService for live events with catch-up. Use GetEvents for bulk
reads and EventStreamService.Subscribe for live events, with catch-up
from a resume point.

## 1. EventQueryService

EventQueryService is a separate, read-only interface, independent of
CommandHandlerCoordinatorService. An aggregate (or process manager)
coordinator serves it for its own component's aggregate. It may also run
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

Editions. A Query or CorrelationQuery naming an unknown edition (no fork
event of it exists: never created with EditionAdminService.ForkStream;
[edition-meta-events.md](edition-meta-events.md) §2 and §5) is refused
NOT_FOUND.

Permission. A caller not allowed a query or a listing is refused
PERMISSION_DENIED, as every denied call is (decision 14.143): ListStreams
never answers a denied caller with an empty list.

The RPCs:

```text
  GetEventBook         A single EventBook (unary): for explicit queries
                       with gRPC tooling.
  GetEvents            The EventBooks matching a Query, streamed: for
                       bulk retrieval (SSE).
  GetCorrelatedEvents  Every event of one correlation, across all
                       aggregates (§4).
  ListStreams          Every stream, or with ListStreamsRequest.aggregate
                       one aggregate's (SSE; decision 14.128): one
                       StreamHead per stream, its Cover (aggregate,
                       edition, root) and its head (next_sequence), in
                       the store's order (decision 14.166).
```

ListStreams is answered without reading events: its cost is per stream,
never per event; how a store does that is the store's. Each head is the
stream's next_sequence, as a GetEventBook of the stream would answer it,
a purged stream's one past its purge event, though it holds one event, at
sequence 0 ([bus-interface.md](bus-interface.md) §7). It is what a coordinator compares with its
receiver's positions to answer which streams are behind
([readiness-admin.md](readiness-admin.md) §5), only when asked: no
receiver lists streams at its start (decision 14.166).

## 2. Selecting events: Query

A Query selects events within one aggregate. cover.aggregate is required, and
cover.edition picks the timeline (unset = main; a set name must be a
known edition, [edition-meta-events.md](edition-meta-events.md) §2, and
each stream is read by its fork:
its parent's timeline below its fork sequence, then the edition's own
events, so its ancestors' history up to each fork point, walked back to
main; a stream not yet forked reads as main). For every event of one correlation across
all aggregates, use EventQueryService.GetCorrelatedEvents (CorrelationQuery,
§4).

```text
  By stream:       cover { aggregate, root }
  By correlation:  cover { aggregate } + correlation_id; every stream of the
                   aggregate is searched, one EventBook per matching stream
  Both:            cover { aggregate, root } + correlation_id; that stream only
```

The selection (a SequenceRange, a SequenceSet or a TemporalQuery), when
set, applies within each selected stream. A SequenceRange with no upper
queries to the latest.

The correlation selector (Query.correlation_id): when set, only pages
whose EventMeta.correlation_id equals it (the same 16 bytes) are
returned; a set value that is not 16 bytes is INVALID_ARGUMENT.
Correlation is recorded per page only (covers carry none); all pages of
one write share one correlation. It never crosses cover.aggregate
(CorrelationQuery does).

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

## 4. Correlated events and forward causation

GetCorrelatedEvents answers every event of one correlation, across all
aggregates: the whole workflow a request or a fact started. It answers one
EventBook per stream (aggregate, edition, root) holding that stream's pages
with the correlation, in sequence order. The order of books is
unspecified. A Query's correlation selector stays within one aggregate;
this RPC does not. An unset correlation_id, or one that is not 16 bytes,
is INVALID_ARGUMENT; a correlation with no events is an empty stream, not
NOT_FOUND. REST: the path segment is the UUID's bytes, so transcoding
takes base64 (URL-safe), not canonical UUID text
([identity-and-streams.md](identity-and-streams.md) §2).

CorrelationQuery.edition is the timeline, as Cover.edition: unset = main;
a set name must be non-empty (a set "" is refused INVALID_ARGUMENT) and
must be a known edition ([edition-meta-events.md](edition-meta-events.md)
§2), and each stream is read as the
edition reads it (its parent's timeline below that stream's fork
sequence, then its own; a stream not yet forked reads as main).

Forward causation, from the result alone. Every input an event handler
sends carries its trigger's correlation
([identity-and-streams.md](identity-and-streams.md) §6.2), so everything
event E led to is in the result, and every edge is in the store
(decision 14.127): each event's causation carries its input's id and
provenance, or, for a process manager's own event, the event that
triggered it, and a produced provenance names the event that caused the
input (E, part included). So the chain E -> the inputs a handler sent for
it -> their events is read from the events alone. Refused commands leave
no events, so they do not appear.

## 5. EventStreamService.Subscribe: catch-up, then live

EventStreamService streams events to subscribers, catch-up then live
(decision 14.105).

Subscribe subscribes to one target (SubscribeRequest.target): one stream,
every stream of one correlation, or every stream of one aggregate (decision
14.128). Each answer is an EventBook of one stream's pages. The server first
delivers every page the target holds from the subscriber's resume point,
inclusive (catch-up; decision 14.106), then every page committed after, as it
commits (live), with no gap and no duplicate between the two, so a subscriber
that queried first loses nothing to the race between its query and its
subscription.

**A purged stream** is told at the place its purge has in it (decision
14.191). What is left of it is one StreamClosed, stored at sequence 0; to a
subscriber whose resume point in the stream is at or below the sequence of the
purge event it records (`StreamClosed.purge_event`), it is delivered as the
page at that sequence, the events between being erased and no gap. So a
receiver that was away for the purge is still handed it. A resume point past
it is owed nothing. This is a stream's or an aggregate's subscriber: a purge
carries its own correlation, so one subscribed to another correlation is not
told of it.

Order is per stream only: a stream's pages arrive in sequence order; pages of
different streams arrive in no defined order. There is no cross-stream order
and no store-wide position: a resume point is one sequence per stream, the
next one to deliver, inclusive, as SequenceRange.lower
(StreamFrom.from_sequence, CorrelationFrom.seen, AggregateFrom.seen; decision
14.106).

Subscribe is the broker-free path to live events, and the browser's
(decision 14.134; [cross-process-delivery.md](cross-process-delivery.md)).
It carries events only: no presence, and no credit protocol beyond the
transport's own flow control (HTTP/2's). The server holds a bounded number
of books unsent for each subscriber and never waits for one: a subscriber
that stops reading until that bound fills is dropped, the call ending
RESOURCE_EXHAUSTED `DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW`, and it
subscribes again from its own cursors, losing nothing.

Refusals: a target that is unset, a cover with no aggregate or a root that
is not 16 bytes, a correlation_id unset or not 16 bytes, or an aggregate
target naming no aggregate, is INVALID_ARGUMENT; an unknown edition is NOT_FOUND (as
EventQueryService).

REST: Server-Sent Events (SSE). A stream subscription is GET
/v1/stream/{aggregate}/{root}, with from_sequence and cover.edition as
query parameters. A correlation subscription is POST
/v1/stream/correlations/{correlation_id}, the request its body, since
its resume point (seen) is a list of messages, which a query string
cannot carry; an aggregate subscription likewise is POST
/v1/stream/aggregates/{aggregate}. A browser's EventSource opens GET only, so a browser
subscribes to a correlation with a fetch-based SSE reader (decision
14.106: accepted). Path segments that are UUIDs take the UUID's
bytes field, so HTTP transcoding takes them as base64 (URL-safe), not as
canonical UUID text (the accepted cost of UUID-typed ids;
[identity-and-streams.md](identity-and-streams.md) §2).

## 6. Resume points

One stream (StreamFrom): every page of the stream with a sequence at or
above from_sequence, then live. The stream's timeline is cover.edition,
read as EventQueryService reads it. A subscriber that reconnects sets
from_sequence to the last sequence it received + 1. from_sequence is the
first sequence to deliver, inclusive, as SequenceRange.lower: 0 is the
stream's start.

One correlation (CorrelationFrom): every page whose
EventMeta.correlation_id is correlation_id, in every aggregate, from each
listed stream's cursor (inclusive), and from the start of any stream not
listed; then live. correlation_id is required. CorrelationFrom.edition is
the timeline, as CorrelationQuery.edition: unset = main; a set name must
be non-empty and a known edition, and each stream is read as the edition
reads it.

One aggregate (AggregateFrom), every edition (no `edition` set;
decision 14.142): every page of the aggregate's streams in main and in
every named edition, including editions forked after the subscription
opened, from each listed stream's cursor and from the start of any
stream not listed; then live. Each book's cover names its edition. A
main stream delivers its pages; an edition's stream delivers its own
pages only, from its EditionCreated (its fork point) on, since the pages
below the fork point are its parent's, delivered under the parent's
cover. The coordinator starts delivering an edition's stream when it
records or sees that stream's EditionCreated: catch-up of the new stream
from its fork point, then live, with no gap. aggregate is required, and
each cursor's cover is of that aggregate, in any edition (else
INVALID_ARGUMENT).

One aggregate, one edition (AggregateFrom.edition set): every page of the
aggregate's streams on that edition's timeline (OneEdition.name; unset is
main, a set name must be non-empty and a known edition), from each listed
stream's cursor and from the start of any stream not listed; then live.
In a named edition only the streams forked into it are delivered, each
read as the edition reads it: from the start, the subscription reads the
stream's EditionCreated for its fork point and parent, walks back through
its ancestor editions, and delivers each ancestor's pages up to the next
fork point, then the edition's own; every book's cover names the
subscribed edition. Each cursor's cover is of that aggregate and that
edition (else INVALID_ARGUMENT).

Building seen: for each EventBook received, the subscriber keeps its cover and its last page's sequence + 1, the highest per cover. On
reconnect, seen is one StreamCursor per stream it kept. A stream it has
never received from is simply not listed. seen holds at most one cursor
per stream (two of one stream is INVALID_ARGUMENT); each cover's edition
is the subscription's, but for an every-edition aggregate subscription,
whose cursors may be of any edition. A
StreamCursor's next_sequence is the next sequence to deliver of that
stream, inclusive: the last sequence the subscriber received + 1.
