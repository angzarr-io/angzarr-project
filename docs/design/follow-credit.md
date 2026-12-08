# Follow: credit, the upstream, and what a follower is sent

**Status:** the owner's design (decision 14.116). Not yet built and not yet
in `proto/`. The remote projector's design and wire live in angzarr's
workspace (`docs/design/remote-tail.md`; `tail.proto` in the crate
`angzarr-proto-transport-tail`) until `tail.proto` joins this spec under
`proto/io/angzarr/transport/distributed/v1/`. It joins in the shape below,
which is additive there because no earlier Follow was ever released. The
notices that ride Follow are [notices.md](notices.md) (decision 14.117).

A remote projector's subscriber, the **follower**, is a process folding
another process's committed books, such as a per-session runner following
its own streams. It receives them through `RemoteProjectorService.Follow`.
This document covers three things:

- Follow's shape: a bidirectional stream with the follower's open message
  and heartbeats going up and event books coming down.
- Its credit: the writer's bound on unsent books, refilled by the
  connection's flow control. There is no per-join lease.
- What the follower must do to stay within that credit.

## 1. The wire

```proto
service RemoteProjectorService {
  rpc Follow(stream FollowUpstream) returns (stream io.angzarr.v1.EventBook);
  rpc ListStreams(ListStreamsRequest) returns (stream io.angzarr.v1.Cover);
}

// What a follower sends: `open` first and once, then heartbeats.
message FollowUpstream {
  oneof item {
    FollowRequest open = 1;
    Heartbeat heartbeat = 2;
  }
}

message FollowRequest {
  string name = 1;                         // the remote projector's durable identity
  repeated string domains = 2;             // at least one
  uint32 credit = 3;                       // books the writer may hold unsent; 0 = the default
  repeated io.angzarr.v1.Cover present = 4; // streams this call holds present (notices.md §4)
}

// "This follower is alive." Carries nothing: its arrival is the message.
message Heartbeat {}
```

**Downstream: bare event books.** Each answer is an `io.angzarr.v1.EventBook`.
It is one of two things:

- **A committed book of one stream**: its pages in sequence order, and a
  stream's books in commit order, with no order across streams. Books carry
  events only, never a snapshot.
- **A notice book**: a cover and `notices`, with no pages and no snapshot
  ([notices.md](notices.md) §3).

There is no envelope message. A notice is packed into an event book just
as events are.

**Upstream: `FollowUpstream`.** It is a oneof because the two items are two
kinds (14.91), and later kinds can be added as arms, which is additive.

- `open` comes first and only once. A call whose first item is not
  `open`, or that sends `open` twice, is refused `INVALID_ARGUMENT`.
- `Heartbeat` is empty because it states one thing, that the follower is
  alive, and the time it arrives says when. A call that holds no presence
  (empty `present`) may send no heartbeats at all.
- `FollowRequest` keeps its own message, rather than being spread into the
  oneof, so that the open is one value the gate checks once, as today.

**Why bidirectional.** Presence must work through HTTP/2-terminating
proxies, which answer HTTP/2 PING themselves. So a holder proves that it is
alive with a message the application sends upstream (notices.md §5). The
heartbeat needs an upstream, and Follow is that upstream. `tail.proto` has
never been released, so Follow is bidirectional from its first release:
nothing breaks and no second RPC is added.

**Half-close.** A follower that closes its upstream can no longer send
heartbeats. Any presence it held ends (`ENDED`), and books keep flowing
until the follower or the writer ends the call.

**Cost.** A client-streaming RPC cannot cross gRPC-Web or `google.api.http`
transcoding, so Follow has no browser or SSE binding. A browser reads
through `EventStreamService.Subscribe` (queries-and-subscriptions.md §5),
which carries notice books too (notices.md §8).

## 2. Credit: the unsent bound, refilled by flow control

`FollowRequest.credit` is how many books the writer may hold unsent for
this follower, and nothing else. Zero means the default (64). The hub caps
it at its maximum. A notice book takes one place, the same as a committed
book.

- **The writer's side** (`TailHub`). Each follower's books wait in a
  channel of `credit` places. `publish`, the kernel's projector step,
  offers each book with `try_send` and never waits. A book leaves the
  channel when the call's pump takes it, and that frees its place.
- **The refill is the connection's flow control.** A follower that reads
  keeps its HTTP/2 stream window open. The pump keeps taking books, so the
  channel never fills, and a follower that keeps up is never dropped,
  however many books it receives on one call.
- **The drop.** A follower that stops reading closes its window. The pump
  stops, the channel fills, and the next `publish` drops the follower. Its
  call ends `RESOURCE_EXHAUSTED` with the code `tail-subscriber-too-slow`
  (args `credit` and `name`; §4). A drop is lossless: the follower rejoins
  and catches up from its own marks (remote-tail.md §6).
- **No lease.** Nothing counts the books sent on one call.

**Not a lease that refills only on a rejoin, because** a healthy follower
would then rejoin every `credit` books. Each rejoin costs:

- a Follow;
- a `ListStreams` for every domain;
- a head read for every stream in scope;
- a fill of what was pushed in the meantime.

A follower owning many streams would pay all of that continuously.

**Not explicit grants upstream, because** the writer keeps no position. The
follower catches up from its own marks, so a grant could tell the writer
only "send more", and the connection's window already tells it that. Follow
now has an upstream, so grants could be added later as a new arm of
`FollowUpstream` without a break. Flow control is the design because it
needs no new state on the writer and no new message.

**Not a separate Grant RPC, because** it would add three things for
information the connection already carries:

- a subscription id that the gate would have to bind to the follower's
  principal;
- routing affinity, so that a grant reaches the process holding the
  stream;
- a round trip that can fail on every refill.

**Aligns with** KurrentDB's catch-up subscriptions over gRPC (a server
stream, HTTP/2 flow control, the client keeping its checkpoint) and Kafka's
fetch (the consumer keeps its offsets). In both, the client keeps its own
position and flow control is the backpressure. Acknowledgements are needed
where the server keeps the position, as in KurrentDB's persistent
subscriptions and Pub/Sub's `StreamingPull`. This is from knowledge and was
not re-verified.

## 3. The follower stays within its credit

The bus's credit model inside the follower is unchanged ([bus-interface.md](bus-interface.md)
§16.2 to §16.5):

- a subscription has at most `instances` deliveries in its handler, and
  one per stream;
- each is released by its settlement;
- the pump asks its feed for a delivery only while a slot is free.

The follower's feed (`Pushes` in `angzarr-store-remote`) adds one rule:
**it does not read the Follow stream while it holds `credit` pushed books
it has not handled**. It waits for a settlement instead. Without this rule,
a follower with one hot stream and that stream's delivery out would keep
reading and queue without bound. With it, a follower that cannot keep up
closes its window, and the writer's bound (§2) takes over.

The follower chooses its credit and sends it in `open`.

Heartbeats are independent of reading. A follower that has stopped reading
still sends them, so a slow holder keeps its presence until it is dropped.

## 4. The bound, and the deployment's knob

How far behind a follower may fall before it is dropped is:

- `credit` books in the writer's channel; plus
- the HTTP/2 stream window and the transport's buffers, in bytes; plus
- the buffers of any HTTP/2-terminating proxy on the way.

The bound is finite, but it is not one number. The writer's own part is
exact, in books, and that is the part that protects the writer's memory.
The window is the deployment's knob: the listener's
`initial_stream_window_size` (tonic's default when unset), and the proxy's
settings behind a proxy. A larger window delays the drop of a slow follower
and costs memory per call. A smaller one drops sooner.

**Refusals and endings**, as keys when `tail.proto` joins the spec:

| Status | Key | Args | When |
|---|---|---|---|
| `RESOURCE_EXHAUSTED` | `DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW` (code `tail-subscriber-too-slow` until then) | `credit`, `name` | the follower's channel was full at a publish |
| `INVALID_ARGUMENT` | (the read layer's invalid-request key) | | first item not `open`, or a second `open`; no domain |
| `UNAUTHENTICATED`, `PERMISSION_DENIED` | the gate's, as today | | a bad bearer; no `Follow` operation, or a `present` cover the identity may not hold (notices.md §4) |

The heartbeat lapse is notices.md §5.

## 5. What changes in angzarr

- `tail.rs`:
  - delete `Subscriber.left` and its decrement; the channel is the bound;
  - rename `tail-credit-exhausted` to `tail-subscriber-too-slow`, with args
    `credit` and `name`;
  - make Follow bidirectional (§1).
- `transport.rs` (`Pushes`):
  - send `open`, with a chosen credit;
  - do not read while holding `credit` unhandled pushed books;
  - send heartbeats when holding presence;
  - split notice books off before the bus (notices.md §6).
- remote-tail.md §5 is restated to match this document.

## 6. Scenarios to write

These are to be written in angzarr's remote-projector tests, and in the
coordinator contract when `tail.proto` joins the spec. They get IDs when
written.

- A follower that keeps up receives more than its credit's worth of books
  on one call, and is never dropped.
- A follower that stops reading is dropped as too slow, with its credit and
  name, and then catches up with no loss and no duplicate.
- A follower never holds more than its credit in pushed books it has not
  handled.
- A call whose first message is not its opening is refused.
- A call that opens twice is refused.
- A follower that holds no presence may send no heartbeats and keeps
  receiving books.
