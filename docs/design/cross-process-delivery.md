# Cross-process delivery in embedded

**Status:** normative (decisions 14.128, 14.134 and 14.135, ruled
2026-12-09, as amended by decision 14.171, ruled 2026-12-16, for the bus
that feeds everything, its two drivers and its typed port; the position-tracker rulings of the same day for the publish
seam; decision 14.158 for a publish that fails; decision 14.166, ruled 2026-12-16, for the catch-up; decision 14.168 for a parked stream's events). How committed events reach event handlers (policies, process
managers, projectors) in angzarr-embedded, in one process or across
several, and how a client outside the application reads them live.

## 1. The bus feeds everything; the in-process bus and NATS

Every event receiver of angzarr-embedded (a policy, a process manager, a
projector) is fed by the bus; there is no other dispatch path (decision
14.171; [bus-interface.md](bus-interface.md) §8). The bus's hub is served
(a task runs it) or driven (the caller's call runs it until it is quiet),
and an application runs in one of three configurations:

- **sync inline**: driven, over the in-process transport, with no task:
  every reaction has run when a call returns. It needs no broker and no
  task, so a wasm application runs its receivers this way.
- **async in-process**: served, over the in-process transport: the
  configuration that behaves as a distributed coordinator does.
- **NATS** (JetStream): served, over NATS, in one process or across
  several (decisions 14.134 and 14.135).

Async in-process and NATS differ by one host configuration call, the
transport it names; sync and async by the driver. Handlers and their
registration are the same in all three: switching between inline and
distributed is as easy as the host can make it, and the in-process bus
and NATS are its demonstration.

- **One adapter crate per broker.** The NATS adapter (for example
  `angzarr-bus-nats`) implements angzarr-bus's transport port and passes
  its contract suites. It is native-only; the application wires it in.
  Its licence group is B, and its `licences.tsv` row comes before its
  code.

## 2. The port stays broker-neutral and typed

angzarr-bus's transport port must keep fitting NATS, an in-process bus,
Kafka, RabbitMQ and the like, so another adapter can be added without
changing the port (decision 14.135). Nothing broker-specific (subjects,
streams, consumers, KV) appears in the port, in core, or on the wire.

- **Typed, never bytes** (decision 14.171). In process, events and
  outputs go from the commit to the handlers as typed messages: nothing
  is encoded and decoded back to deliver them. Bytes exist only at the
  store (what it writes, the outbox included, and what it reads back)
  and inside a byte transport: NATS encodes and decodes inside its port,
  and bytes never cross the port, which hands and is handed typed
  messages.
- **One codec per application.** What turns a payload's type URL into its
  typed message is a codec generated per application from its protos.
  It sits just outside the byte transports and is shared by NATS,
  RabbitMQ and the store's read-back. A payload it does not know does
  not decode: `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, never retried
  (decision 14.160).
- **wasm32.** angzarr-embedded's core stays wasm-clean behind the port;
  the wasm gate keeps proving it compiles. A wasm application runs sync
  inline (§1).

## 3. Publishing: after the commit, through a seam

The coordinator publishes a write's events to the bus AFTER the write
commits (position-tracker ruling Q4). The publish side is a SEAM: the
coordinator publishes through it today, and a database write log (a change
feed) can drive it later without changing what is published or who
consumes it. It is not powered by a database now.

- **A failed publish is retried, then reported** (decision 14.158). The
  commit stands whatever the publish answers. A publish that fails is
  tried again a bounded number of times, each after the host's backoff,
  waited out on the host's `Wait`; one that still fails is reported once:
  an error log, and the metric `angzarr.publish_failed` with the
  attributes `aggregate` and `reason`. It is never dead-lettered.
- **Accepted consequence.** A publish given up, or a crash between the
  commit and the publish, leaves those events off the live feed. Nothing
  is lost: a stream's last unpublished event is published with that
  stream's next event, whose arrival catches each handler up on the
  stream from the store (§4), or reaches it at a catch-up an operator
  triggers, or at the receiver's next start, served or driven, which reads
  what changed since its saved change-feed cursor
  ([bus-interface.md](bus-interface.md) §16.4).
- **No gap sweep.** Nothing reads the store on a timer for what was not
  published ([bus-interface.md](bus-interface.md) §15.6).

## 4. Catch-up, on an arriving event

An event receiver (a policy, a process manager, a projector) catches a
stream up when an event of that stream arrives for it (decision 14.166):
it first reads the stream from its position up to the event (the bus's
fill, [bus-interface.md](bus-interface.md) §16.4; `Recover`, over
`GetEvents` or the store directly in process), hands those events in
order, then hands the event. A receiver with no position in the stream,
one added over existing history, reads it from sequence 0, an edition's
stream from its fork point, or from the start time its host gives
([event-receivers.md](event-receivers.md) §1 and §1.1).
This is the
one catch-up, the same inline and served, embedded and distributed.

- **Only what changed since the cursor at a start.** At its start, a
  serve, a rejoin or a reconnect, a receiver lists no stream: a start
  costs the same whatever the store holds. It sends the outbox entries a
  crash left unsent ([policies.md](policies.md) §5), reading those
  entries alone, and a receiver, served or driven (decision 14.171),
  reads what changed since its
  saved change-feed cursor, catching up each stream of its scope past
  its position (the restart cursor, [bus-interface.md](bus-interface.md)
  §16.4): its cost is what was pending and the commits since the
  cursor, never the history.
- **A stream with no new event.** Work owed on a stream that is never
  written again (a lost publish, a crash's owed work, a sync call's
  failure) is handed at the receiver's next start, served or driven, if
  it was committed since its cursor or holds the cursor back; otherwise
  (a receiver added over history, a cursor the feed no longer keeps) it
  waits until an event of it arrives. The coordinator that
  keeps the receiver's positions answers, when asked, which streams are
  behind and by how much, and catches them up on request
  ([readiness-admin.md](readiness-admin.md) §5 and §6); never at a start
  and never for readiness.
- **Without gap or duplicate.** The arriving event waits while the
  stream's events below it are read and handed; anything below the
  stream's position is dropped. Positions are per (handler, stream), so
  the dedupe is a comparison, made by the coordinator, never the handler
  ([event-receivers.md](event-receivers.md) §2 and §4).
- **A parked stream.** An event of a stream its receiver has parked is
  dropped, not queued. When the stream is released (its letter's replay
  lands or the letter is deleted) the coordinator catches it up at once
  from its position, that one stream, so the dropped events are read
  again from the store (decision 14.168;
  [event-receivers.md](event-receivers.md) §5).
- **The standard mechanisms.** Delivery is at least once; a position is
  marked only after the handler answers success (decision 14.123); there is
  no order across streams and no store-wide position.
- **Invisible to business code.** Caught-up and arriving events are the
  same `EventBook`s through the same call; a handler cannot tell them
  apart.
- Scenarios: `features/coordinator-contract/catch_up.feature`.

## 5. Subscribe: the broker-free path and the browser's

`EventStreamService.Subscribe` stays (decisions 14.128, 14.134): one
stream, one correlation, or one aggregate, catch-up from a resume point, then
live. It is how a client with no broker reads live events, and the only
way a browser does.

- **Minimal.** Events only: no presence, no credit protocol beyond the
  transport's own flow control (HTTP/2's). A subscriber that stops reading
  is dropped, `DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW`, and resumes from its
  own cursors losing nothing
  ([queries-and-subscriptions.md](queries-and-subscriptions.md) §5).
- **Not a second live protocol.** There is no Follow and no push from a
  writer to remote projectors. `angzarr-store-remote` is the broker-free
  Subscribe client (licence group B).
- **A remote event handler is fed by its own hub** (decision 14.186),
  over the broker or, with none, over this stream
  ([bus-interface.md](bus-interface.md) §16.10): the hub keeps the
  positions, and reads the coordinator only for gaps. The handler's
  process owns it, and its outputs go back as facts and commands. A
  process manager is refused on a remote source.

## 6. Presence is not core

Presence (which subjects are held live, by whom) is not an event and not
core (decision 14.134): a presence is true only while a call lives, has no
reliable writer for its end, and would be replayed and forked as false
history. `EventBook` carries events only. Where NATS is used, an
application that needs presence keeps it in NATS KV with a TTL, outside
angzarr's wire.

## 7. Running nats-server

- **Applications.** The deployment runs `nats-server` with JetStream beside
  the application; a daemon's supervisor can run it (the owner confirms
  ctxloom's can).
- **Tests.** For now a fixture spawns a pinned `nats-server` binary, one per
  test process, on a random port with a temporary JetStream directory; a
  `just` recipe fetches the pin, and CI installs the same pin. This is not
  the long-term approach and stands until a better one is ruled
  (decision 14.135).
