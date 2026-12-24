# Cross-process delivery in embedded

**Status:** normative (decisions 14.128, 14.134 and 14.135 for the brokers;
decision 14.171 for the bus that feeds everything and its typed port; decision
14.198 for the one way of running and its two configurations; decisions 14.158
and 14.199 for publishing; decision 14.166 for the catch-up; decision 14.202
for a subscription, live only). How committed events reach event handlers
(policies, process managers, projectors, reactors) in angzarr-embedded, in one
process or across several, and how a client outside the application reads them
live.

## 1. The bus feeds everything; the in-process bus and NATS

Every event receiver of angzarr-embedded (a policy, a process manager, a
projector, a reactor) is fed by the bus; there is no other dispatch path
(decision 14.171; [bus-interface.md](bus-interface.md) §8). There is one way
of running it, each component on tasks of its own which the host supplies
(decision 14.198), and an application runs in one of two configurations:

- **in process**: the store's own commits tell the bus. It needs no
  broker.
- **over a broker**: NATS (JetStream), in one process or across several
  (decisions 14.134 and 14.135).

They differ by one host configuration call, the transport it names. Handlers,
their registration and what they may assume are the same in both: a call
returns with its own events stored, its reactions still to run, and what is
tried again and what leaves a letter is the bus's. So switching between them is
as easy as the host can make it, and the in-process bus and NATS are its
demonstration.

A component in another process is attached to either: over gRPC, by
`EventStreamService.Subscribe`, to the in-process bus of the process that
owns the store (§5), or to the broker.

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

- **Typed, never bytes** (decision 14.171). In process, events and outputs go
  from the commit to the handlers as typed messages: nothing is encoded and
  decoded back to deliver them. Bytes exist only at the store (what it writes
  and what it reads back) and inside a byte transport: NATS encodes and
  decodes inside its port, and bytes never cross the port, which hands and is
  handed typed messages.
- **One codec per application.** What turns a payload's type URL into its
  typed message is a codec generated per application from its protos.
  It sits just outside the byte transports and is shared by NATS,
  RabbitMQ and the store's read-back. A payload it does not know does
  not decode: `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, a bug (decision
  14.160).
- **wasm32.** angzarr-embedded's core stays wasm-clean behind the port; the
  wasm gate keeps proving it compiles.

## 3. Publishing: after the commit, through a seam

The coordinator publishes a write's events to the bus AFTER the write
commits. Its publisher is a handler of the store's streams: it keeps a
position per stream, the last event it has sent, and publishes each stream
in order ([bus-interface.md](bus-interface.md) §8). It reads the store's
streams, never a list of changes kept beside them.

- **While the broker is away** the commits stand, and the publisher waits and
  goes on in order when it is back ([bus-interface.md](bus-interface.md) §8 and
  §15.6).
- **What a crash leaves.** Events committed and not yet published are
  published with their stream's next event, or reach a handler at a catch-up
  an operator asks for; or at the next start, where the host has the unfinished
  list kept at every write ([bus-interface.md](bus-interface.md) §8).
- **No gap sweep.** Nothing reads the store on a timer for what was not
  published ([bus-interface.md](bus-interface.md) §15.6).

## 4. Catch-up, on an arriving event

An event receiver (a policy, a process manager, a projector, a reactor)
catches a stream up when an event of that stream arrives for it (decision
14.166): it first reads the stream from its position up to the event (the
bus's fill, [bus-interface.md](bus-interface.md) §16.4; `Recover`, over
`GetEvents` or the store directly in process), hands those events in order,
then hands the event. A receiver with no position in the stream, one added
over existing history, reads it from sequence 0, or from the start time its
host gives ([event-receivers.md](event-receivers.md) §1 and §1.1). This is the
one catch-up, the same in every configuration, embedded and distributed.

- **A start looks for nothing** (BUS-RUN-001): it goes on with the streams the
  last orderly stop saved, so it costs the same whatever the store holds.
- **What a crash leaves** is behind, with no letter. It is handled when an
  event of its stream arrives. On a stream never written again, a purged or an
  ended one always, it waits for an operator: the coordinator that keeps the
  receiver's positions answers, when asked, which streams are behind and by how
  much, and catches them up on request
  ([readiness-admin.md](readiness-admin.md) §5 and §6).
- **Without gap or duplicate.** The arriving event waits while the
  stream's events below it are read and handed; anything below the
  stream's position is dropped. Positions are per (handler, stream), so
  the dedupe is a comparison, made by the coordinator, never the handler
  ([event-receivers.md](event-receivers.md) §2 and §4).
- **A failed event** is part of what is read: the position is before it, so the
  stream's next event has it handed first (BUS-STUCK-002).
- **The standard mechanisms.** Delivery is at least once; a position is
  moved only after the handler answers success (decision 14.123); there is
  no order across streams and no store-wide position.
- **Invisible to business code.** Caught-up and arriving events are the
  same `EventBook`s through the same call; a handler cannot tell them
  apart.
- Scenarios: `features/coordinator-contract/catch_up.feature`.

## 5. Subscribe: the broker-free path and the browser's

`EventStreamService.Subscribe` (decisions 14.128, 14.134 and 14.202) follows
one stream, one correlation, or one aggregate, live only: what commits from
the moment it is open, with no history, no listing and no place to start from.
It is how a client with no broker reads live events, and the only way a
browser does.

- **Minimal.** Events only: no presence, no credit protocol beyond the
  transport's own flow control (HTTP/2's). A subscriber that stops reading
  is dropped, `DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW`.
- **What was committed while nobody was connected** is sent to nobody. A
  stream whose last event was one of those waits for its next event, or for
  management's backfill (§4). A client that needs history reads GetEvents, and
  joins the two without a gap by subscribing first and reading after
  ([queries-and-subscriptions.md](queries-and-subscriptions.md) §5).
- **Not a second live protocol.** There is no Follow and no push from a
  writer to remote projectors. `angzarr-store-remote` is the broker-free
  Subscribe client (licence group B).
- **The runtime reconnects** a handler in another process whose connection
  drops, on its host's backoff, and stops on a refused credential; its
  readiness shows DISCONNECTED meanwhile (decision 14.203;
  [bus-interface.md](bus-interface.md) §16.10).
- **A remote event handler is fed by its own hub** (decision 14.186), over the
  broker or, with none, over this stream ([bus-interface.md](bus-interface.md)
  §16.10): the hub keeps the positions, sends none of them, and reads the
  coordinator only for gaps. The handler's process owns it, and its outputs go
  back as facts and commands. A process manager is refused on a remote source.

## 6. Presence is not core

Presence (which subjects are held live, by whom) is not an event and not
core (decision 14.134): a presence is true only while a call lives, has no
reliable writer for its end, and would be replayed as false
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
