# Follow credit: refilling a remote projector's push without rejoining

**Status:** PROPOSED, for the owner's ruling (decision 14.116, proposed, not
ruled). Nothing in `proto/` or in angzarr's code is changed by it. It
amends the remote projector's design, which lives in angzarr's workspace
(`docs/design/remote-tail.md`) with its wire (`tail.proto`, crate
`angzarr-proto-transport-tail`), until `tail.proto` joins this spec under
`proto/io/angzarr/transport/distributed/v1/`. The companion proposal is
[notices.md](notices.md) (14.117, proposed), which puts a second kind of
item on the same stream; §6 states what each needs of the other.

A remote projector's subscriber (a process folding another process's
committed books, such as a per-session runner following its own streams)
receives books through `RemoteProjectorService.Follow`. Today it is dropped
after a fixed number of books however fast it reads, and must rejoin. This
proposal lets a follower go on receiving for as long as it keeps up, with
no rejoin, and compares four ways to do it.

## 1. What Follow does

The writer's half is `TailHub` (angzarr, `crates/angzarr-coordinator-grpc/
src/tail.rs`, cargo feature `tail`). The subscriber's half is
`RemoteProjectorTransport` (`crates/angzarr-store-remote/src/transport.rs`).

```proto
service RemoteProjectorService {
  rpc Follow(FollowRequest) returns (stream io.angzarr.v1.EventBook);
  rpc ListStreams(ListStreamsRequest) returns (stream io.angzarr.v1.Cover);
}
message FollowRequest {
  string name = 1;              // the remote projector's durable identity
  repeated string domains = 2;  // at least one
  uint32 credit = 3;            // "how many books the writer may hold unsent
                                //  for this subscriber"; 0 = the default (64),
                                //  capped by the hub's maximum
}
```

On a join the hub sets up two bounds for the subscriber, and they are
different things:

1. **An unsent bound.** The subscriber's books wait in a channel of
   `credit` places. `publish`, the kernel's projector step, offers each book
   with `try_send` and never waits; a full channel means the subscriber is
   not reading, and it is dropped. This is what keeps the writer from ever
   blocking or holding unbounded memory for a slow reader, and it is what
   the field's comment describes.
2. **A per-join lease.** A counter `left`, set to `credit` at the join, goes
   down by one for every book pushed and is never raised. At zero the
   subscriber is dropped, however fast it reads. Its stream ends
   `RESOURCE_EXHAUSTED` (`tail-credit-exhausted`).

The lease exists because "a server stream carries no acknowledgement", so
the writer cannot learn what the subscriber has consumed. A healthy
follower is therefore dropped every `credit` books, and that is the steady
state, not the exception. On each drop the subscriber's transport:

- calls `Follow` again (the gate identifies, revalidates and authorises
  again);
- calls `ListStreams` for every followed domain, plus one head read for
  each stream it owns;
- announces again, stream by stream, the sequences from its marks to the
  new heads. What was pushed between the drop and the rejoin is read back
  through `GetEvents`, one `Body::Reference` fill at a time.

Nothing is lost, because the subscriber's marks are its own and the
catch-up starts from them. The cost is in work and latency: each refill
costs a constant number of calls plus one head read for every stream in
scope. A follower that owns many streams pays that every `credit` books,
and each refill shows up as an error status in the logs and metrics.

## 2. What a refill must keep

- **The writer never waits and never fails a commit** for a subscriber
  (remote-tail.md §5). A subscriber the writer cannot hold is dropped,
  never waited for.
- **The writer's memory per subscriber stays bounded** by `credit` books.
- **Positions are the subscriber's.** The writer holds no position, and
  recovery is the subscriber's catch-up from its own marks. So an
  acknowledgement carries no recovery information to the writer. The only
  thing the writer can learn from one is "you may send more".
- **The bus's credit model** (`angzarr-bus` `Credit`, `CreditGate`;
  [bus-interface.md](bus-interface.md) §16.2 to §16.5). A subscription's
  credit is a window of deliveries in its handler: at most `instances` at
  once and one of a stream, each released by its settlement, so the window
  refills on the handler's answer. The pump (`Pumped`) asks its feed for a
  delivery only while a slot is free. The owner chose this shape (§16.5
  (b)) over explicit demand signalling (§16.5 (d), Reactive Streams'
  `request(n)`), because the pump's free slots already are the demand.
  Inside the subscriber, then, credit already refills. What is missing is
  that the writer cannot see the subscriber keeping up.
- **Every transport implements the same bus.** AMQP's prefetch refills on
  `basic.ack`, JetStream's `max_ack_pending` on `ack`, and Kafka's client
  pauses and resumes its own fetch. A remote projector is a push transport
  like these, so its refill should look like theirs.

## 3. The options

### (a) A bidirectional Follow: the client streams grants

```proto
rpc Follow(stream FollowUp) returns (stream FollowDown);
message FollowUp {
  oneof item {
    FollowRequest join = 1;   // first, once
    Grant grant = 2;          // then any number
  }
}
message Grant { uint32 books = 1; }  // this many more may be sent
```

The subscriber grants `n` more books each time it settles `n`. The writer
adds the grant to `left` and drops the subscriber only when it falls
behind its grant.

- **Wire versioning.** `tail.proto` is not in this spec yet, so if this is
  the shape it enters with, it is additive (a new file, service and
  messages in `io.angzarr.transport.distributed.v1`). Once Follow is
  released as a server stream, making it bidirectional is a break:
  `buf breaking --use WIRE_JSON` reports `RPC "Follow" ... changed from
  client unary to client streaming` (checked against buf 1.65). Under
  decision 14.113 a break needs a new package, or a new RPC name beside
  Follow, which is additive.
- **The credit model.** It is the bus's window, carried over the wire: a
  settlement releases a slot locally and also tells the writer. Of the
  four options it is the most literal fit, and it is §16.5 (d)'s explicit
  demand, which the owner set aside inside the hub. Across a network it is
  not redundant, though, because nothing else carries the demand back.
- **Other systems.** KurrentDB's persistent subscriptions (`Read(stream
  ReadReq)`: acks and nacks up the same call) and Google Pub/Sub's
  `StreamingPull` (acks and deadline changes up the call) work this way.
  Both are systems in which the server keeps the subscriber's position, so
  the acks carry real information.
- **Costs.** The grants carry only "send more", because positions are the
  subscriber's (§2), so the client stream does a job that flow control
  already does (option (d)). Client-streaming calls cannot cross gRPC-Web
  or HTTP/JSON transcoding (`google.api.http` cannot bind them), so no
  browser or SSE follower is possible. Every language's client must handle
  half-close and cancellation on both halves. A grant made on a settlement
  ties the remote window to the handler's speed, which is right, but the
  writer still has to drop a subscriber that runs out of grant while
  commits go on, so (a) bounds the same thing as (d), in book units.
- **What it buys beyond refill.** An upstream channel that the
  application controls. A heartbeat sent on it crosses an HTTP/2-
  terminating proxy, where an HTTP/2 PING does not (notices.md §4).

### (b) A separate Grant RPC, keyed by a subscription id

```proto
rpc Follow(FollowRequest) returns (stream FollowResponse);  // first item: the subscription id
rpc Grant(GrantRequest) returns (GrantResponse);
message GrantRequest { io.angzarr.v1.UUID subscription = 1; uint32 books = 2; }
```

- **Wire versioning.** Additive: a new RPC and new messages. Follow still
  has to say which subscription a grant refers to, and that needs an item
  that is not an `EventBook` (a response envelope, a break once Follow is
  released) or a response header (additive, but not visible to a
  `google.api.http`/SSE client).
- **The credit model.** The same window as (a), carried on a second call.
- **Other systems.** NATS JetStream pull consumers (`fetch(n)` requests
  sent on another subject) and AMQP's `basic.qos` work this way. In both,
  the broker's own session ties the two calls together.
- **Costs.** The id becomes a capability. The gate must check that the
  caller of `Grant` is the principal that follows, or a third party could
  grant a follower into overload. A grant must reach the process that
  holds the stream, so behind any balancer the deployment needs stickiness
  (affinity by id). Every refill is a round trip, which can fail and must
  be retried. A grant can race the stream's end, and ids need expiry. It is
  the only option that works over gRPC-Web, and that matters only if a
  browser ever follows.

### (c) Reconnect to refill: no change

The protocol stays as it is: the lease is the window, and a rejoin is the
refill.

- **Wire versioning.** Nothing changes.
- **The credit model.** The writer's bound is satisfied. The window
  refills only by the subscriber leaving and coming back.
- **Other systems.** KurrentDB's catch-up subscriptions resubscribe from a
  checkpoint, but only after a failure, never as the steady state.
- **Costs.** Those of §1, paid every `credit` books: a Follow (gate
  identify, revalidate, authorise), a `ListStreams` for each domain, a head
  read for each stream in scope, and a `GetEvents` fill for each sequence
  pushed while it was away. Raising `credit` makes the refills rarer but
  also raises the writer's per-subscriber memory, so the two are traded
  against each other. Each refill logs as a `RESOURCE_EXHAUSTED`. If the
  follower also holds a presence (notices.md), every refill is a Down that
  the grace has to absorb.

### (d) Refill by flow control: the lease is dropped, the unsent bound stays

There is no wire change. `credit` means exactly what `FollowRequest.credit`'s
comment already says: how many books the writer may hold unsent for this
subscriber. The per-join counter `left` is deleted. A book leaves the
writer's channel when the stream's pump takes it, and that frees its
place. The connection's own flow control (HTTP/2's per-stream window) does
the acknowledging: a subscriber that stops reading closes the window, the
pump stops taking, the channel fills, and the next `publish` drops the
subscriber as it does today. A subscriber that keeps up is never dropped.

On the subscriber, two things are needed:

- **It reads only when it has room.** `Pushes::next` reads the stream only
  when nothing it holds is ready. With one hot stream and a delivery of
  that stream out, it keeps reading, and its queue grows without bound.
  The rule becomes: do not read the stream while the queue holds `credit`
  books; wait on a settlement instead. The HTTP/2 window then closes, and
  the writer's bound takes over.
- **A drop remains possible and lossless**, as today. It is now the signal
  of a subscriber that is too slow, not the routine refill.

- **Wire versioning.** Nothing changes. The meaning of a field is
  narrowed to what its comment already says, and remote-tail.md §5 is
  restated.
- **The credit model.** The subscriber's window is the bus's own, refilled
  on settlement, and its reading of the stream is gated by it. The
  writer's bound is the unsent channel. Nothing goes upstream, because
  nothing upstream is needed (§2: the writer keeps no position).
- **Other systems.** KurrentDB's catch-up subscriptions over gRPC (a
  server stream, HTTP/2 flow control, the client keeping its own
  checkpoint) and Kafka's fetch (the consumer keeps its offsets and the
  broker sends what is asked for) work this way. The pattern is that acks
  travel upstream when the server keeps the position, and flow control is
  enough when the client keeps it. angzarr's remote projector is the
  second kind.
- **Costs.** The bound past the writer is counted in bytes, not books:
  the HTTP/2 stream window (tonic's default, or the `initial_stream_window_
  size` the deployment sets) plus the transport's buffers. So "how far
  behind a subscriber may fall before it is dropped" is `credit` books
  plus a window of bytes. It is bounded, but it is not one number. An
  HTTP/2-terminating proxy (Envoy, for example) has its own buffers and
  window, so behind one a slow subscriber is detected later. It is still
  bounded and still lossless. The subscriber's change is required: without
  it, (d) moves the unbounded queue into the subscriber.

## 4. Comparison

| | Wire change | Breaking if Follow is released first | Refill cost | Fits the bus's credit | Through gRPC-Web, transcoding | Upstream channel |
|---|---|---|---|---|---|---|
| (a) bidi Follow | the RPC's kind | yes (new RPC name) | one message per grant on the open call | literal (demand over the wire) | no | yes |
| (b) Grant RPC | new RPC, plus an id on Follow | the id's carrier only | one round trip per grant, sticky routing | literal, on a second call | yes | yes, per grant |
| (c) reconnect | none | no | rejoin, list, head per stream, fills, every `credit` books | writer bound only | as today | no |
| (d) flow control | none | no | none (HTTP/2 window updates) | the subscriber's window gates its reads | as today | no |

## 5. Recommendation: (d), with (a) kept for an upstream channel

Recommended: **(d)**. The writer keeps no position, so there is nothing
for an acknowledgement to tell it except "send more", and the connection
already says that. Dropping the per-join lease removes the steady-state
reconnect loop with no wire change and no new state on the writer, and it
keeps the one bound the writer needs. It is also how a store-backed push
with client-held checkpoints works elsewhere (KurrentDB catch-up, Kafka).
(c) is rejected because its cost grows with the streams in scope and is
paid continuously. (b) is rejected because it adds a capability, routing
affinity and a failure mode per refill, to deliver information the
connection already carries.

(a) is the right shape only if a follower needs an application-level
channel upstream, and the one candidate is a presence keepalive that must
cross an HTTP/2-terminating proxy (notices.md §4, open question 4 there).
If that is ruled necessary, it comes as a new RPC beside Follow, so no
release of Follow is broken by it, and grants ride it then.

What changes, when ruled:

- angzarr `tail.rs`: `Subscriber.left` and its decrement are deleted. The
  hub's channel of `credit` places is the bound. `tail-credit-exhausted`
  stays, raised by a full channel only, and its meaning becomes "too slow".
- angzarr `transport.rs` (`Pushes`): it does not read the Follow stream
  while its queue holds `credit` books. The request's `credit` is the
  subscriber's choice (today it always sends 0).
- remote-tail.md §5: "a lease on one join" is restated as the unsent
  bound, with flow control as the refill. When `tail.proto` joins this
  spec, `FollowRequest.credit`'s comment stands as it is.
- Tests (in angzarr, red first): a subscriber that keeps up receives more
  than `credit` books on one join; a subscriber that stops reading is
  dropped `RESOURCE_EXHAUSTED` and catches up with no loss or duplicate
  (this exists today and stays); the subscriber's queue never holds more
  than `credit` pushed books.

## 6. Relation to notices

Notices ([notices.md](notices.md)) ride the same Follow stream. Two things
follow from that:

- **A notice takes one place in the unsent channel**, like a book. A
  subscriber dropped because its channel is full loses the notices queued
  in it as well, and it gets them back as the roster sent at its next join
  (notices.md §5).
- **Follow's response must be an envelope**, not a bare `EventBook`, if
  notices are ruled in. Changing the response type of a released RPC is a
  break (buf reports `changed response type`), so the envelope has to be in
  `tail.proto` when it enters this spec, even if its only arm is the book
  at first. This is open question 2 below.

## 7. Open questions for the owner

1. **How is Follow's credit refilled?** Today a follower is dropped after
   `credit` books on each join, however fast it reads (the per-join
   lease), and must rejoin. Each rejoin costs a Follow, a `ListStreams` per
   domain, a head read per stream in scope and a fill of what was pushed
   meanwhile. The options are (a) a bidirectional Follow in which the
   client streams grants; (b) a separate `Grant` RPC keyed by a
   subscription id; (c) keeping reconnect-to-refill; (d) deleting the lease
   and keeping only the unsent bound, so that HTTP/2 flow control is the
   refill and a subscriber is dropped only when it stops reading, with no
   wire change. Recommendation: (d), with the subscriber not reading the
   stream while it holds `credit` unhandled books.

2. **Does Follow answer an envelope from the start?** `tail.proto` is not
   yet in the spec; Follow answers `stream EventBook`. Changing a released
   RPC's response type is a wire break (a new RPC or package under 14.113),
   so if anything other than a book is ever to ride Follow (notices, a
   roster, a subscription id), the envelope must be there when it lands.
   The options are (a) `FollowResponse { oneof item { EventBook book = 1;
   ... } }` from the first release, with a reader ignoring an item whose
   arm it does not know; (b) a bare `EventBook`, with a new RPC for
   anything added later. Recommendation: (a).

3. **What does a drop mean, and what is it called?** Under (d) a
   `RESOURCE_EXHAUSTED` ending is no longer routine. It means the
   subscriber did not read for as long as its channel and the connection's
   window took to fill. The options are (a) keep `tail-credit-exhausted`
   as the code, with its meaning restated; (b) rename it to say what it now
   means (for example `tail-subscriber-too-slow`), and give it a
   `DISTRIBUTED_REASON_` key with args (`credit`, the subscription's
   `name`) when `tail.proto` joins the spec. Recommendation: (b), since a
   code is never reused and the meaning has changed.

4. **Is a book-exact bound past the writer required?** Under (d), how far
   a subscriber may fall behind before it is dropped is `credit` books plus
   an HTTP/2 window of bytes (larger behind an HTTP/2-terminating proxy).
   The options are (a) accept that, and document the window setting as the
   deployment's knob; (b) require a book-exact bound, which only grants
   (option (a) or (b) of question 1) give. Recommendation: (a). The bound
   exists to protect the writer's memory, and the writer's part of it is
   exact.
