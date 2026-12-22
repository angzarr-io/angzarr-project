# The bus interface: subscriptions served from a stream store

**Status:** the owner's design; §15 and §16 record the owner's decisions on the transport layer; §2.3 is decision 14.159 (the owner's ruling, 2026-12-14), its admin service decision 14.162; §6's failure setting, and §6.1's suspension, are decision 14.163; §2.1's rejoin of a dead serve, §2.3's surface beside the runtime's readiness and §6.1's operational state are decision 14.164; §6's halt that clears itself and is held in the runtime's memory, and §2.3's inline hold in memory, are decision 14.165; the catch-up on an arriving event (§16.4), no catch-up at a start, and §2.3 without BEHIND are decision 14.166; §16.4's restart cursor is the owner's amendment of it (2026-12-16); §8's one hub under two drivers, served and driven, is decision 14.171; §6.1's RPCs and §16.10's republish RPC are decision 14.167 ([admin.md](admin.md)). §3's park mark, §6's PARK held in the position store and its dropped events, and the relayed path's park are decision 14.168 ([event-receivers.md](event-receivers.md), the coordinator every event receiver shares). The trait is `angzarr_bus::Bus` in angzarr core's `crates/angzarr-bus`, its conformance suite `angzarr_bus::contract` (feature `contract`); the first implementation is angzarr-embedded's `Bus`. The distributed coordinator's implementation is §9's sketch, not built. The handler contracts it serves are unchanged: `ProjectorService.Project` (docs/design/projectors.md) and `PolicyService.React`/`ReactToRefusal` (docs/design/policies.md).

A bus serves **subscriptions**: each is a named handler, the streams it
reads, and how much of them it may have in flight. The bus reads every
owed event from the store, hands it to one of the subscription's
instances, and records the subscription's position once the instance
answers. There is ONE interface, so the in-process bus over the event
store and the distributed bus stand in for each other: an application
written against the trait runs on either.

What this document fixes, for every implementation: the two handler
kinds (§1), the subscription (§2) and its readiness (§2.3), positions (§3), delivery (§4), the
atomic commit of a policy's outputs (§5), failures (§6), purged streams
(§7), and angzarr-embedded's one hub under its two drivers (§8).

## 1. Two handler kinds

- **A projector subscription** serves a sink. Its answer is "handled" or
  a failure, nothing else: the bus routes nothing. Its instances may have
  side effects, recording through a runtime (angzarr-embedded's
  `Kernel::handle`) among them, each with its own identity: a runner that
  records one fact per run of a work item, each fact's external id
  derived from its cause, so a redelivery records nothing twice. The bus
  neither sees nor routes what a sink records.
- **A policy subscription** serves a policy (`PolicyService`: React, and
  ReactToRefusal for its refused commands). Its answer is outputs, commands or
  facts addressed to target streams, and the bus routes them: it
  addresses, stamps and checks each one, derives its command id, delivers
  it, and commits the policy's position with them (§5). Routing is done in
  one place per transport: angzarr-embedded's kernel in process (its
  `check_outputs` and `ids::policy_command_id`, the one copy), the
  policy coordinator distributed, sending through the destination's
  `Handle` or `Record` (docs/design/distributed-transport.md §2).

Policies move work across aggregates; anything that does work and reports
what it found is a projector that records facts. A policy is never a
worker pool.

The handler types are the implementation's (the trait's associated types
`Projector` and `Policy`): angzarr core cannot name angzarr-router's
`ProjectorHandler` and `PolicyComponent`, which depend on it.
angzarr-embedded serves exactly those (a projector boxed as
`DynProjectorHandler`; a policy as a `BusPolicy`, its `PolicyComponent`),
and so does a coordinator, whose components are those traits
over gRPC (the host's remote projector and policy). An application is
generic over a bus whose handler types are those.

## 2. The subscription

```rust
pub struct Subscription<P, Q> { /* name, scope, credit, handler */ }
pub enum Handler<P, Q> { Projector { scope: Scope, projector: P }, Policy(Q) }
pub struct Scope   { /* one or more aggregates */ }
pub struct Credit  { /* instances */ }

pub trait Bus {
    type Projector;
    type Policy;
    type Refused: Diagnostic;
    type Error: Diagnostic;

    fn subscribe(
        &mut self,
        subscription: Subscription<Self::Projector, Self::Policy>,
    ) -> Result<(), Self::Refused>;

    /// Serve every subscription until `stop` fires, then drain: take no new
    /// delivery, settle what is in flight (each position recorded before
    /// its delivery is settled), close the transports, and return the
    /// totals of what was reported. Dropping the future is a crash.
    fn serve(
        &mut self,
        stop: Stop,
        report: impl FnMut(&Report<'_>) + MaybeSend,
    ) -> impl Future<Output = Result<Served, Self::Error>> + MaybeSend;
}

pub fn stop() -> (StopHandle, Stop);        // StopHandle::fire(); cloneable, any task
pub enum Report<'a> {                       // made as each delivery settles
    Handled { subscription: &'a str, stream: &'a Cover, sequence: u64 },
    Failed(&'a Failed),                     // with what became of it: Held | Passed | DeadLettered
}
pub struct Served { /* the totals: handled, and every Failed, in the order reported */ }

/// A `Stop` fired once every subscription has handled up to the stream
/// heads read at the start ("serve what is there, then stop"), and the
/// report callback that watches for it.
pub async fn drain_to_heads<S: EventRead + Processed>(
    store: &S, subscriptions: &[(&str, &Scope)],
) -> Result<(Stop, impl FnMut(&Report<'_>) + MaybeSend), StoreError>;
```

- **The name** keys the positions and, for a policy, derives every
  command id. Two subscriptions on one bus never share a name; a policy's
  name is its `PolicyDescriptor` name.
- **Scope: every stream of a set of aggregates**, at least one, every
  edition's streams as main's. A stream that appears later is served from
  its start. A policy's scope is its one input aggregate.
- **Credit: instances.** At most `instances` items of the subscription
  are in its handler at once, and **one of a stream**, always: a stream's
  events are handled one at a time, in order, for projectors and policies
  alike (a policy's position is committed with its outputs, §5, so it
  moves in order). Subscriptions scale by streams, not by events of one
  stream; work items that should run side by side are streams of their
  own. (A per-stream credit above one, with a handled set above the mark,
  was removed by the owner: §12.)
- **Positions** are kept where the subscription says (§17): the hub's
  store by default, memory for an ephemeral projector.
- **Acknowledgement** is the handler's answer: the bus records the
  position only after it (projectors.md §4: "never mark as done until
  business logic responds with an affirmative").
- **Two layers.** `Bus` is the application's interface. Under it a
  `Transport` carries each subscription's deliveries and takes their
  settlements back (§14); `Hub` is the one generic bus over any transport,
  its handlers reached through a `Dispatch` (the kernel in
  angzarr-embedded, the component clients in a coordinator):

  ```rust
  pub trait Transport {                       // push: the one contract (§16.2)
      type Error;
      fn run<'a, K: Sink>(&'a self, opening: Opening<'a>, sink: &'a K, stop: Stop)
          -> impl Future<Output = Result<(), Self::Error>>;                   // until `stop`, then drain (§2.1)
  }
  pub trait Sink {                            // the hub, one subscription
      fn deliver(&self, delivery: Delivery) -> impl Future<Output = Settle>;  // the answer is the ack
  }
  pub trait PullTransport {                   // pull-shaped sources, served through Pumped<P>
      type Token; type Error; type Feed<'t>: Feed<Token = Self::Token, Error = Self::Error>;
      fn open(&self, opening: Opening<'_>) -> impl Future<Output = Result<Self::Feed<'_>, Self::Error>>;
  }
  pub trait Feed {
      fn next(&self) -> impl Future<Output = Result<(Self::Token, Box<Delivery>), Self::Error>>;  // waits; cancel-safe
      fn settle(&self, token: Self::Token, settle: Settle) -> impl Future<Output = Result<(), Self::Error>>;
      fn close(self) -> impl Future<Output = Result<(), Self::Error>>;       // the graceful end of a drained feed
  }
  pub struct Delivery { stream: Cover, sequence: u64, attempt: Option<u32>, key: OrderingKey, body: Body }
  pub enum Body { Event(Box<EventPage>), Reference }       // a purge is an event: its tombstone (§7)
  pub enum Settle { Handled, Held { after: Option<Duration> }, DeadLettered }
  pub struct Hub<'h, T: Transport, P /* positions */, D: Dispatch, R: Recover = StoreRead<'h, P>>;  // impl Bus
  ```
- **Serving** has one end: the caller's `stop` (or an error the bus cannot
  go on after: a subscription that cannot be opened, a transport that
  fails), and nothing else, in particular no "idle" moment. §2.1 states what
  that rests on. A store that fails inside a delivery is not such an error
  (§2.2).

### 2.1 Serving: stop, drain, report

**The rule.** The bus contract may assume only what RabbitMQ (queues and
streams), Kafka, NATS JetStream and SQS (standard and FIFO) all honour,
and no implementation, the in-process one included, may give its hosts a
stronger guarantee: a host that leans on one would break on a broker.
`angzarr_bus::contract` enforces it (§13.1).

**What every one of them honours, and the contract assumes:**

| Assumed | RabbitMQ | Kafka | JetStream | SQS |
|---|---|---|---|---|
| At-least-once delivery: duplicates come, consumers must be idempotent | [confirms](https://www.rabbitmq.com/docs/confirms): unacknowledged deliveries are requeued and redelivered | [consumer](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html): a consumer restarted before its commit reads again from the committed offset | [acks](https://docs.nats.io/learn/jetstream/acknowledgment): a message not acked within `AckWait` is redelivered | [standard queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/standard-queues.html): at-least-once, and a message may be delivered more than once |
| A positive settle: the ack, the commit, the delete | `basic.ack` | `commit` | `ack` | `DeleteMessage` |
| A bound on what is in flight | prefetch ([consumers](https://www.rabbitmq.com/docs/consumers)) | `max.poll.records`, `pause` | `MaxAckPending` | the receive batch, the visibility timeout ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)) |
| A way to stop consuming and leave | `basic.cancel`, then close the channel ([consumers](https://www.rabbitmq.com/docs/consumers)) | commit, then `close()` | `drain` ([drain](https://docs.nats.io/using-nats/developer/receiving/drain)) | stop polling; what was not deleted returns after the visibility timeout |
| Order within one key, one consumer of a key at a time | single active consumer, a consistent-hash exchange | a partition | a subject mapping with `partition()` | `MessageGroupId` (FIFO) |

**What is not common, and so never assumed:** an exact or synchronous
"caught up" signal; nack-with-requeue (Kafka consumer groups and RabbitMQ
streams have none); a delayed retry (Kafka has none, SQS caps it at 15
minutes); broker dead-lettering (Kafka, RabbitMQ streams and JetStream
have none); replay from a position (RabbitMQ queues and SQS cannot);
order kept across a retry; a cancel that requeues what is in flight (on
RabbitMQ it does not: the channel's close does); exactly-once.

**No idle.** A transport never says it is caught up, and the bus never
waits for it to. RabbitMQ pushes to a consumer and gives it no empty
signal ([consumers](https://www.rabbitmq.com/docs/consumers)); a Kafka
`poll` returns no records and says no more than that
([KafkaConsumer](https://kafka.apache.org/44/javadoc/org/apache/kafka/clients/consumer/KafkaConsumer.html));
SQS's queue counts are eventually consistent
([GetQueueAttributes](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/APIReference/API_GetQueueAttributes.html)).
A caller who needs "what is there now, then stop" waits against the
positions the event store owns, as event-sourcing systems on a broker do,
never against the broker: `drain_to_heads` reads each stream's head once, at
the start, and fires its `Stop` when every subscription has reported
handling up to it. A transport that needs a caught-up moment of its own
(the store transport's wake) keeps it inside itself: it is never in
`Transport`, `Sink` or `Feed`.

**Stop and drain.** `serve` ends when its `Stop` fires, in this order:

1. *Take no new delivery.* RabbitMQ: `basic.cancel` stops the broker
   sending more ([consumers](https://www.rabbitmq.com/docs/consumers)).
   Kafka: stop calling `poll`. JetStream:
   a drain stops the subscription taking new messages
   ([drain](https://docs.nats.io/using-nats/developer/receiving/drain)).
   SQS: stop calling `ReceiveMessage`. For a pull feed this is the pump
   dropping its pending `Feed::next`, which a feed must allow (cancel-safe):
   a delivery it was about to return is delivered again by the next feed.
2. *Settle what is in flight.* Every call in progress finishes: the
   handler answers, the hub writes the position (a policy's with its
   outputs) and only then the call returns the `Settle`, so what a close
   later requeues is exactly what was not recorded. This is where the
   brokers differ and the contract is the strictest of them: a RabbitMQ
   channel closed with deliveries unacknowledged requeues them
   ([confirms](https://www.rabbitmq.com/docs/confirms)), a JetStream drain
   processes what it already holds before it closes
   ([drain](https://docs.nats.io/using-nats/developer/receiving/drain)), a
   Kafka commit is made for what was processed, an SQS message not deleted
   is visible again after its timeout
   ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)).
   A handler that never answers holds the drain, which is the caller's to
   bound with a deadline and then drop (a crash).
3. *Close.* `Feed::close` (a pull feed) or the end of `Transport::run` (a
   push one), by the broker's graceful path: RabbitMQ closes its channel
   after the cancel, Kafka commits and closes, JetStream completes the
   drain, SQS has nothing to release.
4. *Return the totals.*

A stop fired before the serve begins delivers nothing: every transport
returns at once (a pull transport opens no feed). **Dropping the future is
a crash, not a stop**: nothing is drained or closed; the next serve is
handed again what the transport never settled, and each stream is caught
up from its stored position when an event of it arrives (§16.4). An error the bus
cannot go on after (a subscription that cannot be opened, a transport that
fails) ends the serve at once with nothing drained, the same crash. A store
that fails inside a delivery is not one: §2.2.

**A dead serve rejoins** (decision 14.164; [health.md](health.md) §6).
A serve the bus ended on a failure is started again by the runtime that
started it (angzarr-embedded's App, the distributed coordinator), on
gRPC's connection backoff (1 s initial, 1.6 multiplier, 0.2 jitter, at
most 120 s; the host's to override, waited out on the host's timer),
reset once the rejoined serve receives its first message; never by the
host's code, and never by restarting the process. Meanwhile the
handlers it served report no condition for it (§2.3) and the runtime's
readiness stays SERVING: the broker coming back mends it, not a drain.
Each failure is reported to the host's `report`, logged and counted
(`angzarr.serve_failed`), never discarded. The rejoined serve catches
nothing up at its start: each stream is caught up from its stored
position when an event of it arrives (§16.4), as on any serve.

**No new delivery while the store is unwritable.** While the runtime's
`RUNTIME_CONDITION_UNWRITABLE` holds ([health.md](health.md) §4), every
serve takes no new delivery (step 1 above, without closing): nothing it
took could be recorded. It takes deliveries again when the condition
clears.

**Reports.** `report` is called as each delivery settles, one call at a time
from whichever task settled it, never batched and never at a quiet moment:
`Handled` once the position is recorded (so a callback that fires the
`StopHandle` leaves it durable), `Failed` with what became of it
(`Held`, `Passed`, `DeadLettered`: §6). The totals returned are the sum of
what was reported, in the order it was. A broker has no "batch ended"
event to give a bus, so none is invented.

### 2.2 Retries: the broker's, and the bus's own

**The bus never turns its own problems into broker redeliveries.** A read of
the authoritative store that fails (the gap fill, a recovery: in a remote
setup the `GetEvents` call; a reference's resolution; a position read or
written; a letter kept) is not the handler's failure, and a broker that
redelivers for it counts an attempt against a delivery limit
(`MaxDeliver`, `delivery-limit`, `maxReceiveCount`) for an event no handler
failed. So the hub retries it in place with a backoff (`Patience`: 100 ms,
doubling to 5 s), the delivery staying unsettled, and a recovery that failed
starts again from the sequence it failed at. Deliveries waiting for their
stream's turn stay unsettled too, as many as the transport's credit lets
arrive (prefetch, `MaxAckPending`, `max.poll.records`, the receive batch);
none is handed back to make room.

**The bound.** What the hub may wait is what the broker allows an
unsettled delivery, which the transport declares (`Transport::ack_wait`):

| Broker | The bound | Default |
|---|---|---|
| JetStream | `AckWait`: a message not acked within it is redelivered ([acknowledgment](https://docs.nats.io/learn/jetstream/acknowledgment)) | 30 s |
| SQS | the visibility timeout: the message is visible to others again after it ([visibility timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)) | 30 s, at most 12 h |
| RabbitMQ | the consumer's delivery acknowledgement timeout: the channel is closed past it ([consumers](https://www.rabbitmq.com/docs/consumers)) | 30 min |
| Kafka | none per message: the consumer's `max.poll.interval.ms` between polls | `None` here |
| in-process store | none | `None` |

The hub's retries of a stream add up to at most half the declared wait
(`Patience::share`, the other half left for the handler and the settlement
that follow the fill). Past it, or on the serve's stop, the stream's waiting
deliveries are let go, answered `Held` for the retry policy's first delay,
and the failure is reported (`Failed`, outcome `Held`): the broker would
redeliver anyway, so the attempt it counts is the one cost accepted. A
transport that declares no wait is retried until the serve is stopped. A long
gap ties up prefetch slots while it is filled; that is the accepted cost of
not nacking.

**A predecessor the authoritative store lacks is a loss**, not a delay: the
fill stops at it, held and dead-lettered at the cap as before (§15.5), with
no grace period. Only a read that fails is retried in place; a read that
answers "none" is the miss.

**Retries and dead letters of a handler's failure are the transport's.** The
hub reports only "failed: hold it for the retry policy's delay"
(`Settle::Held { after }`, always `Some`, never under
`RetryPolicy::MIN_DELAY`, 1 ms, so a hold is never a busy loop) or
"poison: dead-letter it" (`Settle::DeadLettered`, at the cap, kept as a
letter first). The transport maps them onto its broker's native mechanism
(§14, the table of settlements); the transport contract pins what it must
do (`Settle`'s documentation): redeliver no earlier than `after`, raise the
attempt by exactly one, and on `DeadLettered` dequeue and never redeliver.
The default `RetryPolicy` is no retry cap, a first delay of 1 s, doubling to
60 s, a fifth of each delay taken off at random: a failure worth retrying is
one something outside the handler may mend, which takes seconds, and a hold
that comes back at once is a loop at the broker's speed (JetStream redelivers
a `nak` with no delay immediately).

### 2.3 Degraded, undelivered, halted, suspended

Decisions 14.159, 14.161 and 14.166. A host needs more than "serving": a
projector whose event was dead-lettered and passed serves a read model
that is current but incomplete, and must not look healthy. So every event
handler (a projector, a policy, a process manager) reports a readiness of
its own: the set of the conditions that hold for it, each independent of
the others.

```text
  DEGRADED     at least one letter it failed on as the receiver is
               unreplayed; or one of its streams is held (below).
  UNDELIVERED  at least one letter for a command or fact it sent, which
               its destination could not take, is unreplayed.
  HALTED       the handler is halted (§6), every stream of it stopped
               until every letter holding it is cleared; never alone:
               DEGRADED beside it.
  SUSPENDED    an operator suspended it at a stream or a whole aggregate
               it reads (§6.1), until that suspension's explicit resume;
               no failure, so it adds no DEGRADED, and it is reported
               beside HALTED when both hold.
```

**An empty set is no condition**: nothing held, no unreplayed letter.
No condition hides another: a handler holding a stream and a letter it
failed on reports DEGRADED once, with both. **No condition says a
handler is caught up** (decision 14.166). Whether a stream of its
sources has events past its position is known only by asking the store,
and a readiness is read by probes that must stay constant-cost and never
consult the read service; the coordinator answers it when asked
([readiness-admin.md](readiness-admin.md) §5), and a host that wants
the guarantee runs that diagnostic, or a triggered catch-up (§6 there),
itself. A dead serve's rejoin (§2.1) adds no condition either: it is
reported and counted.

**The same in every mode.** A handler served by a subscription and one
run inline (§8) report the same conditions for the same state: a held
stream is DEGRADED, named in its held streams, in either. One run inline
ignores its failure setting while sync (decision 14.171), so it is never
HALTED.

**Its letters as receiver: DEGRADED.** A letter counts against the
handler that failed on it: a rejected_events or rejected_refusal letter,
by its source_component (dead-letters.md §2). It counts from the moment it
is kept, a letter written while it catches a stream up included, and
stops counting once a replay of it is recorded APPLIED or
DUPLICATE, or DeleteDeadLetter removes it (dlq-admin.md §4 and §5); a
replay PENDING or FAILED leaves it counting. Replaying or deleting every
one clears DEGRADED.

**Its letters as sender: UNDELIVERED.** A command or fact a policy or
process manager sent that its destination could not take is
dead-lettered as rejected_command or rejected_fact, and that letter is the
sender's: it counts against `Produced.component`, the name its page's
`produced` provenance records, whatever the letter's source_component.
It counts and clears as a receiver's letter does. A client's command
(`client` provenance) counts against no component. An outbox entry
whose bytes do not decode is dead-lettered as `undecodable`, and that
letter is the sender's too: it counts against `undecodable.component`,
the producing handler, until it is deleted, since its replay is refused
(dead-letters.md §7 and §8; decision 14.160).

**Held streams.** A stream whose position stays at a failure is held: a
retryable failure under a retry policy with no cap (§6), a stream parked
under the failure setting's PARK (§6), a missing sequence at the retry
cap (§16.4). **A held stream makes the handler DEGRADED**, served or
inline, whatever held its position (a trigger parked under PARK, a
message an aggregate rejected as the handler's own output included; a
failure of a handler run inline, whose work stays owed;
a store failure; §6), and its readiness names the stream
in its held streams, so a host tells a handler that is stuck from one
that is busy. DEGRADED's count is
still its letters alone: a held inline stream adds to the held streams,
never to the count. The stream stops being held when its position moves.
A handler run inline is not retried within a call, and its retryable
failure writes no letter, since a transient failure is never
dead-lettered: the hold is kept in the runtime's memory, its readiness
DEGRADED with the stream named and 0 letters, and the stream is work
owed, run when an event of it next arrives or at the next start, by the
restart cursor (§16.4, item 9), or at a catch-up an operator triggers
(decisions 14.165, 14.166 and 14.171).

**Halted: HALTED** (decision 14.163). A handler halted under the failure
setting's HALT, or by a failure past its park bound (§6), reports
HALTED beside DEGRADED; a handler run inline ignores the setting while
sync (decision 14.171). Its held streams name the stream whose
failure halted it and every parked stream; HALTED says every other
stream waits too, so the list stays bounded by the park bound. A host
tells a halted handler from one with parked streams by HALTED alone. It
clears when every letter holding the handler is replayed or deleted: a
halt clears itself, and no operator resumes it (§6; decision 14.165).

**Suspended: SUSPENDED** (decision 14.163). A handler an operator
suspended (§6.1) reports SUSPENDED, in either mode, and names what is
suspended in `suspended_streams` (one Cover per stream, in its edition) and
`suspended_aggregates` (an aggregate suspended whole), never in its held
streams: a suspension is commanded, not a failure, and takes no letter.
A handler both halted and suspended reports HALTED and SUSPENDED.

**Aggregates.** An aggregate reports no condition: a refusal is an
answer, and a command's bug fails its caller, or, sent by an event
handler, is that handler's undelivered letter. Its set is empty and its
counts zero, whatever letters name it.

**The surface.** grpc.health.v1 says whether to restart the runtime
(liveness, `angzarr-liveness`) and whether to send it calls (readiness,
`angzarr-readiness`, the runtime's own conditions, and the overall
status `""`, NOT_SERVING when either is;
[health.md](health.md); decision 14.164). No condition of a component
touches either: a component that is serving reports SERVING
(component-registration.md §8, child-protocol.md §2), whatever its
conditions, HALTED included, so one halted handler never
stops the runtime's commands. A halted handler is alerted, and kept as
the gauge `angzarr.handler_halted` while it lasts ([health.md](health.md)
§7), since no probe shows it. Beside it, each component has a second
status of angzarr's own, core's `ComponentReadiness`
(`io/angzarr/v1/types.proto`): its name and kind, its conditions
(`repeated ReadinessCondition`), the count of its unreplayed letters as
receiver, the count of its undelivered outputs as sender, and its held
streams. The counts travel whatever the conditions. The runtime hands its
host each component's `ComponentReadiness` the two ways a health service
answers, now and woken at a change, as the hub's caught-up signal does
(angzarr core's `angzarr_bus::CaughtUp`). Every runtime that reports
readiness also provides ReadinessAdminService, which lists, gets and
watches it, for the host to serve on a listener of its own
([readiness-admin.md](readiness-admin.md); decision 14.162).

## 3. Positions: one mark per stream

A subscription's position on one stream is its **mark**: every sequence
below it is handled, the mark is not. With one event of a stream in
flight the mark moves by one as each is handled; nothing above it is
recorded.

Stored as one position of the store's `PositionStore` (a `PositionKey`'s
next sequence) under the subscription's name, read back through
`Processed`: the format of an inline policy's (§8) and of the
coordinator's checkpoint (decision 14.68). A policy's mark is written in
the write that holds its outputs (§5), on condition that it is still the
mark the delivery read.

Beside the mark, the same record holds the stream's PARK MARK: the dead
letters that parked the stream, empty when it is not parked (decision
14.168; [event-receivers.md](event-receivers.md) §1 and §5). An event of
a stream whose park mark names a letter is dropped, not handed, and an
event below the mark is already handled and dropped, before anything is
handed: the bus never asks a handler whether it has seen an event.

A projector that keeps its own position (decision 14.172; projectors.md
§7) has no mark in the store: the bus asks it for its positions
(`ProjectorService.Positions`, in batches) wherever it would read one,
keeps no copy between serves, and writes none after it answers. Its
record holds its park mark alone; a position written under its name
before it declared keeps_position is deleted at its first start that
declares it (projectors.md §7).

## 4. Delivery

- **At least once.** The position is written after the handler answers.
  A crash between the answer and the write hands the item again; one
  before the answer, likewise. A re-served subscription is handed
  exactly what its stored position does not cover: nothing handled is
  skipped, and nothing below the mark is handed again.
- **Per stream, never across streams.** Nothing orders two streams'
  events (projectors.md §2, decision 14.96).
- **Read when handed.** The bus keeps no event: it reads each from the
  store when an instance is free for it, so credit, not memory, bounds
  what is in flight.
- **Several subscriptions on one bus** each have their own positions and
  instances; one's failure or slowness holds none of the others.
- **Wake source.** The implementation's. In process: the store's
  `CommitNotify`, armed before each read, so no commit after the arming
  is missed, with the `Watch` change token polled on the caller's timer
  as the fallback (another process's commits). Distributed: the stream
  subscription the coordinator follows (§9).
- **An edition's fork** (`EditionCreated`) is never handed; its sequence
  counts as handled. Every meta-event on the list is handed to every
  handler of its stream (event-receivers.md §2.2).

## 5. A policy's outputs, committed with its position

The position never moves past a trigger unless every output of it is
durable, and an output is never delivered twice:

- **Through the outbox, in both** (policies.md §5): the stamped outputs
  are written to the transactional outbox in the same write as the
  policy's position past the trigger, then delivered (distributed,
  the destination's `Handle` or `Record`; angzarr-embedded, each a step of its own in its target,
  through the target's five steps) and cleared; the receiver
  deduplicates by the command id. A crash after the write leaves the
  entries pending: they are relayed when the policy is next served
  (angzarr-embedded: before its first delivery, `Dispatch::opened`), and
  the policy is not run again for that trigger. A failed write lands
  neither the outputs nor the position.
- **A relayed step's failure** is the kernel's or coordinator's, as for any
  reaction: a refusal goes to ReactToRefusal, a bug or a cap is dead-lettered,
  and the entry is cleared; a failure that would be run again (a store's,
  a retryable one with retries off) leaves it pending.

Either way the ids are `ids::policy_command_id(trigger, name, index)`,
commands and facts in one index space, so a re-run, a redelivery or a
re-sent outbox entry lands nothing twice. A refusal answer's outputs
(ReactToRefusal, answered as React's, decision 14.140) are committed the
same way, with ids derived from their cause: outbox entries of their own,
written in the same write that clears the refused command's entry (`Write::cleared`, cleared before the write's own entries
are added), and then relayed as any entry is. A crash after that write
re-sends the fact, never the command. This is the coordinator's design
too; angzarr-embedded's earlier in-memory hand-off of the fact was the
last divergence of its policy path, closed by the owner.

## 6. Failures

- **A projector's failure is classed by its status** (command-handling.md
  §3; decision 14.41), as every framework retry loop's is: a retryable
  bug ("UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED ...,
  UNIMPLEMENTED and every other code", command-handling.md §3) is
  retried with backoff and jitter up to the retry cap, then
  dead-lettered; a fatal bug ("INTERNAL, UNKNOWN, DATA_LOSS"), or a
  status of the caller's class ("FAILED_PRECONDITION, NOT_FOUND,
  ALREADY_EXISTS, OUT_OF_RANGE, PERMISSION_DENIED"), which from a
  projector is its bug, is dead-lettered at once; its own
  INVALID_ARGUMENT or ABORTED is remapped to INTERNAL
  `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`, a fatal bug, since only the
  runtime answers those (decision 14.163). A `RetryPolicy` with no cap never dead-letters a
  retryable failure: it holds its stream, handed again after each delay,
  until it is mended. `RetryPolicy::default()` has no cap (§2.2);
  angzarr-embedded's bus, given no retry policy by its host
  (`Host::retrying`), takes its cap from the kernel's
  `OnRetryable.max_retries` (3 by default; 0 gives no cap).
  Dead-lettered, its letter kept, the position follows the projector's
  failure setting (below): the letter is the record to replay. A failure not yet
  dead-lettered (a retryable one before its cap, a letter the store did
  not keep, an upcast that failed) holds its event, handed again after
  its delay; a stream with one item in flight is held there, the others
  go on. A projector run inline (a driven hub, decision 14.171) is not
  retried within the call: its failure is not the caller's, its position
  stays, and the book is handed again when the stream's next event
  arrives, at the next start, or at a catch-up an operator triggers;
  until then the projector reports DEGRADED, the stream held (§2.3).
  Every failure is reported in `Served`'s failures.
- **A policy's failure is its router's.** In process the kernel's rules
  hold unchanged (command-handling.md, policies.md §4): a policy's own
  error, a retryable failure of its own past its cap, an answer
  `check_outputs` refuses, a malformed reaction, or an output its
  destination rejects as the policy's own (a status of the caller's
  class, `ANGZARR_REASON_UNKNOWN_COMMAND_TYPE`,
  `ANGZARR_REASON_NO_FACT_HANDLER`, `ANGZARR_REASON_NOT_ITS_STREAM`) is
  the policy's failure: it is dead-lettered, and the failure setting
  says what follows (below), as policies.md §4 and process-managers.md
  §6 say. A command its destination fails as its own bug, at the retry
  cap or at the race re-run cap is the destination's: dead-lettered,
  the policy UNDELIVERED for it, and the position moves past the
  trigger whatever the setting (decision 14.163). A store failure holds
  the position. A policy or
  process manager whose position stays, inline or served, reports
  DEGRADED, the stream held (§2.3). The bus reads where the
  position ended: moved past, the trigger is done; held by a store
  failure, it is handed again at the next poll;
  parked, it waits for its letter. Every one is reported in `Served`'s
  failures. Distributed: the same rules, by the policy coordinator.
- **The failure setting: SKIP, PARK or HALT** (decision 14.163). Every
  served event handler, a projector, a policy and a process manager
  alike, has one setting for its own failures, `on_handler_failure`
  (angzarr-embedded's `OnHandlerFailure`), configuration of the handler
  in its runtime, never a wire field. A handler run inline (§8) ignores
  it while sync, and it applies once the handler is served: a permanent
  failure is dead-lettered and its work left owed (decision 14.171). It applies
  after the retry policy:
  a retryable failure reaches it only at the cap, a fatal one at once,
  and a retry policy with no cap retries for ever and never reaches it.
  - *SKIP*: dead-letter, alert, and move the position past the failed
    event; the stream goes on.
  - *PARK*, the default: dead-letter, alert, and park that stream: the
    write that keeps the letter writes the stream's park mark (§3),
    naming the letter, at the position as the failure found it (at the
    failed event, or past the trigger when the failure was found after
    an outbox write). Its later events are dropped as they arrive, not
    queued: the store holds them. Every other stream of the handler
    keeps flowing. The parked event is not handed again on its own. A
    replay of its letter recorded APPLIED or DUPLICATE removes the
    letter from the mark, the position moving past the event if it was
    at it; so does deleting the letter. With the mark empty the stream
    is released and caught up at once from its position, the dropped
    events read again from the store, in order (decision 14.166's
    catch-up, of that one stream). A replay PENDING or FAILED leaves it
    parked. The mark is in the store, so a restart finds the stream
    parked still; parking is never inferred from a letter or its key
    (decision 14.168).
  - *HALT*: dead-letter, alert, park the failed stream as PARK does,
    and stop the whole handler: no stream of it is handed anything until
    every letter holding it (the one that halted it, and its parked
    streams' letters) has a replay recorded APPLIED or DUPLICATE or is
    deleted. A halt clears itself: there is
    no operator resume of it. Its streams then go on from their
    positions.
  - *The park bound*: at most `park_bound` streams of one handler parked,
    configurable, 100 by default, at least 1 (0 is refused when the
    configuration is loaded). A failure that would park one more halts
    the handler instead, and alerts: mass failure is systemic, a bad
    deploy, not bad data.
  - A replay is delivered to a parked stream and a halted handler alike:
    it is the operator acting.
  - **A halt is held in the runtime's memory** (decision 14.165), never
    stored. A letter holding the handler is one a park mark names (not
    one whose position moved past it: SKIP's, bad parsing's, or a
    sender's undelivered letter). After a restart the runtime re-derives
    the halt from the park marks (decision 14.168): under PARK the
    handler is halted again if more of its streams are parked than its
    park bound; under HALT, if any is. So a restart while 1 to
    `park_bound` streams are still parked for a handler that PARK's
    bound halted lifts the halt early, each of those streams still
    parked by its mark. That is accepted: the bound measures failures at
    once, and what remains is within it.
  - **Bad parsing always moves past.** A trigger that does not decode
    (`ANGZARR_REASON_PAYLOAD_UNDECODABLE`) is dead-lettered and the
    position moves past it under every mode: it parks nothing and halts
    nothing, since a held trigger would be handed again and fail again
    for ever.
  - Where outputs go through the outbox (§5), the position moved past
    the trigger in the write that stored them. A failure found after
    that write (while the entry is relayed: an output its destination
    rejects as the sender's own, a refusal callback's failure) finds the
    position past the trigger: SKIP leaves it there, and PARK and HALT
    park the trigger's stream at it, so the stream's later events wait
    for the letter as they would for a failure before the write
    (decision 14.168).

### 6.1 Suspension: the operator's commands

Decision 14.163. Three admin operations every runtime that runs an
event handler provides. Their semantics, permissions and keys are
normative here; the RPCs that carry them are `SuspensionAdminService`'s
(`SuspendStream`, `SuspendAggregate`, `ResumeSuspension`; decision
14.167, [admin.md](admin.md) §4), called through the admin application
in a distributed deployment and in process by angzarr-embedded's host.
A caller not allowed one is answered PERMISSION_DENIED, the status alone
(decision 14.162, A3); a component the runtime does not run, NOT_FOUND
`ANGZARR_REASON_COMPONENT_NOT_FOUND`; a malformed request,
INVALID_ARGUMENT `ANGZARR_REASON_SUSPENSION_REQUEST_INVALID`.

```text
  SuspendStream(component?, stream)      permission suspend-stream
  SuspendAggregate(component?, aggregate) permission suspend-aggregate
  ResumeSuspension(component?, aggregate | stream)
                                          permission resume-suspension
```

**SuspendStream and SuspendAggregate** put a suspension in place: one
stream, named by its Cover, exactly that stream in its edition (unset:
main; decision 14.180), or a whole aggregate, a filter (every stream of
the domain), for one event handler, named, or, with no
component, for every event handler that reads it (in a distributed
coordinator, which runs one, its own). A handler is
suspended on a stream while any suspension covers it. A suspension
already in place is answered success, unchanged. An aggregate the
handler (or, with no component, any event handler) does not read:
FAILED_PRECONDITION `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD`
(`component`, `aggregate`).

- **At once, on everything not yet handled.** Nothing of the scope is
  handed to the handler from the moment the suspension is in place:
  events already queued, events read ahead (prefetched or buffered),
  events waiting in a stream's catch-up, the handler's outbox entries
  written for a trigger in the scope (they are not relayed), and a
  parked stream's waiting events once its letter's replay lands.
- **A step in flight finishes, atomically.** A step already running when
  the suspension lands is not cancelled: its outputs, its position and
  any letter land in its one write, or none of them does. The
  suspension's answer comes once no step of its scope is in flight, so
  after it nothing of the scope runs.
- **A replay into it is PENDING.** A replay of a letter whose stream is
  suspended for its source_component is taken and recorded PENDING, and
  delivered at the resume, first, ahead of the stream's waiting events
  ([dlq-admin.md](dlq-admin.md) §4). A delete is done at once and
  releases a parked stream, whose events still wait for the resume.
- **No letter, no alert.** The events wait in the store, the queue or
  the outbox; the aggregate itself is not suspended, and its commands
  and facts are still handled and their events written.
- **Durable.** A restart keeps the suspension; clearing letters and a
  replay never lift it.
- **Inline.** A handler run inline suspended on a stream is not handed
  its events by the driven hub; what it owes there is run at the resume,
  each stream caught up from its position.

**ResumeSuspension** lifts exactly the suspension it names (the same
component or every handler, and the stream or the whole aggregate),
and nothing else: a stream another suspension covers stays suspended.
Everything that waited then runs in order from each stream's position,
pending replays first. One not in place: NOT_FOUND
`ANGZARR_REASON_SUSPENSION_NOT_FOUND` (`component`, `aggregate`, `stream`,
each empty where the suspension names none).

**Operational state, never an aggregate's.** A suspension and its
resume, and a replay's record, are the runtime's operational state
(decisions 14.164 and 14.165). The runtime keeps them durably in its
operational store, beside its positions and its dead letters, never as
events in any aggregate's stream: no aggregate decided them, no handler
folds them, and an operator's act on a handler is no business fact. An
export of the store carries them with the positions and the letters, and
an import restores them, so a store moved keeps what suspended it. A
halt is not among them: it is held in the runtime's memory and
re-derived from the letters (§6), so an import re-derives it as a
restart does.
- **Dead letters** are the router's: the kernel keeps each in the store
  with the write that moves the position past it, under either driver.

## 7. Purged streams

A purge ends a stream's life and erases it, in two steps (decision 14.68
as amended by 14.174).

1. **The purge event.** The purge appends one `io.angzarr.v1.StreamClosed`
   at the stream's next sequence, with the meta of the purge's write. It
   is on the meta-event list ([event-receivers.md](event-receivers.md)
   §2.2), and terminal: it is propagated as any event, every event handler
   (a projector, a policy, a process manager on each of its roots by the
   store lookup, a reactor) handed it at its sequence, its position
   moving past it once its step lands. What a deleted stream means is
   business code's, the generator's default arm answering nothing.
   There is no special delivery for it, and no `Body::Gone`: a `Body` is
   an event or a reference to one.
2. **The wipe.** Once the purge event is propagated, and every output
   the stream's events caused is settled (below), the stream's data is
   removed: every event, the purge event and any earlier tombstone,
   its snapshots, each reactor's kept state for it (decision 14.181) and
   its state in any cache, its command ids, the dead
   letters about its events, and every handler's position on it. It
   deletes no outbox entry. The entries the purge event itself caused (a
   handler's answer to it) are its propagation: they are relayed as any
   entry, and the wipe does not wait for them. One `StreamClosed` is then left at sequence 0,
   the stream's only record: terminal, and never handed to a handler as
   a trigger of its own, since the purge event it stands for was sent
   along before the wipe. It keeps the purge event's EventMeta (its
   causation, correlation and recorded_at), and records the purge
   event's EventRef in `StreamClosed.purge_event`; where it is handed
   (a process manager's write-time check, process-managers.md §1) it is
   handed as the purge event, at that EventRef. A cascade reads back
   from downstream to upstream: a purge meta-event an event handler sent
   (§7.1) carries, in its meta's causation, the triggering event (in a
   cascade, the upstream purge event) as its produced provenance's
   causation (decision 14.174).

**The wipe waits for unsent outputs** (decision 14.185). Every outbox
entry an event of the stream below the purge event caused is relayed as
any entry, and the wipe waits until each is cleared: its destination
answered it (a refusal, once the refusal callback's own outputs, entries
the same event caused, are cleared too), or it was dead-lettered at its
retry limit ([policies.md](policies.md) §5;
[command-handling.md](command-handling.md) §3). So nothing a handler
decided to send vanishes, a reactor's report that it cleaned up included.
Cost, accepted: an unreachable destination delays the erasure up to the
retry limit: for a fact, 24 hours by default; for a command, the retry
cap, in angzarr-embedded `OnRetryable.max_retries` (3 by default). A
host that removes the cap (`max_retries` 0, or a `RetryPolicy` with none;
§6) removes the bound. So does a driven hub (§8), which retries nothing in
a call and so reaches no retry limit: an entry whose send failed for a
passing cause stays pending until the runtime's next start sends it again
(§5), and the wipe waits with it.

- **An output that gave up is kept past the wipe.** Its letter
  (`rejected_command`, `rejected_fact`) concerns its destination's
  stream ([dead-letters.md](dead-letters.md) §1), so it is not about the
  purged stream's events and the wipe leaves it. A `rejected_command`
  replayed after the wipe and refused has the refusal recorded as the
  replay's outcome, and its sender's refusal callback is not called
  ([dlq-admin.md](dlq-admin.md) §4).
- **The letters about its own events are deleted**: `rejected_events`,
  `rejected_refusal`, and the `undecodable` of an entry they caused. They
  hold the data the purge erases, and the handler has moved on. Not
  holding the wipe for them, because one ignored letter would block an
  erasure for good; not keeping them, because the erased events would live
  on. Cost, accepted: an operator who had not looked loses the record of
  that failure.
- **A suspension holds the wipe** until its resume, with no time limit:
  it keeps the handler's entries from being relayed (§6.1). PARK and HALT
  hold events back, not the relay (§6); a halted handler holds the wipe
  until its halt is cleared, as it must confirm the purge event, and a
  refusal it is owed waits likewise.
- **A purge its own stream's event asked for** (§7.1: a reactor purging
  its trigger's stream) is such an entry. It is answered once the purge
  event is written, since the root is spent from then and a repeat of the
  request finds the purge done, so the wipe never waits for itself.

**OPEN, to settle when the distributed runtime resumes** (decision
14.185): how the wipe learns that the entries are cleared, each being in
its handler's own coordinator's store, which the purged stream's
coordinator does not read. Either way no unsent entry is deleted. The
options: (a) the purged stream's coordinator wipes at the next hop's
acceptance, as below, and each handler's coordinator removes what it
keeps of the stream once its own entries are cleared; (b) the purged
stream's coordinator waits to be told by every handler's, a new message,
and a wait for every handler.

**Propagated means handed to the next hop** (the owner's ruling,
decision 14.174), in the distributed system. The purge wipes as soon as
it has ensured its purge event is sent along to whatever is next in the
chain, and that hop has durably accepted it: a hop-by-hop handoff, never
a wait for every handler to be past it. The next hop, and the
acknowledgement that is its acceptance:

```text
  the broker         the broker's durable queue or topic, the bus
  (RabbitMQ;         envelope carrying the event by value, published
  paused, specced)   after the commit through the publish seam
                     (cross-process-delivery.md §3): accepted by its
                     publish confirmation (AMQP publisher confirms;
                     JetStream's publish acknowledgement; Kafka's
                     acknowledged produce). A publish that fails is
                     retried, then reported (decision 14.158), and is not
                     an acceptance: the stream is not wiped.
  the outbox relay   the destination's coordinator, for an output the
                     purge event caused: accepted when the destination
                     answers it (applied, DUPLICATE or refused) and the
                     entry is cleared (policies.md §5). It is a hop of
                     the purge's propagation onward, never a condition of
                     the wipe.
  a process          the process manager's coordinator: accepted when its
  manager's lookup   position moves past the purge event, in the write of
                     its last root delivery, or with no call when the
                     lookup finds no root (process-managers.md §1). Its
                     roots are found in its own store, which the wipe
                     does not touch, so the write-time check still hands
                     a late root the purge (process-managers.md §1).
```

**angzarr-embedded waits for every handler instead** (the owner's
ruling, decision 14.174; a divergence, §12 item 9). Its bus is in
process: every subscription's position is the hub's, in its operational
store (§8), so it can tell when each has the purge event. It wipes only
once every event handler registered for the stream (each projector,
policy and reactor, and each process manager through its lookup) has
CONFIRMED the purge event: handled it, its position written past it; and
only once no outbox entry the stream's earlier events caused is pending
(above), which the same store tells it. A
parked or halted subscription holds the wipe until its letter is
released and it is caught up through the purge event; a delivery a
driven hub leaves owed holds it until it is handed again, at the next
start by the restart cursor (§16.4) if no event of the stream comes. The
root is spent from the purge's write, so every input meanwhile is
refused. This holds in all three of its configurations, NATS included:
a purge event whose publish is given up is handed at the next start, as
any unpublished event (cross-process-delivery.md §3), and the wipe waits
for it. Whatever drives the hub runs the wipe, in the step after the
last confirmation or the last entry cleared; angzarr starts no thread for it.

**OPEN, to settle when the distributed runtime resumes** (decision
14.174): what the hop handoff leaves a handler that has not handled the
purge event when the wipe runs (down, parked, halted or behind). A
delivery carries the event by value (`Body::Event`: the distributed bus
envelope, a broker's durable consumer) unless its transport carries
references (`Body::Reference`, resolved against the store); every hub
repairs a gap from the store, filling the sequences between the
subscription's position and the delivery (§14, §16.4). The wipe deletes
the handler's position with the stream, so a by-value purge event
reaching a handler that was down, after the wipe, sits past a gap from
sequence 0; gap repair reads that gap from the wiped store, finds only
the residual `StreamClosed`, and the delivery is dropped (C-1344). The
broker accepts before any consumer handles the event, so the wipe can
run before every handler is handed it. The options:

- **(a) The residual is handed at a catch-up.** A handler catching up
  on a purged root with no position is handed the residual
  `StreamClosed` once, presented as the purge event at the sequence it
  had, so its outputs take the ids a timely handler's would and are
  answered DUPLICATE where one was already sent. It reads that EventRef
  from the residual (`StreamClosed.purge_event`): handed as sequence 0,
  its outputs' ids would be those of the wiped event 0's outputs
  (identity-and-streams.md §3.2), answered DUPLICATE and dropped.
  It changes C-1344 (the late copy is then the occasion of this
  handing), and a handler that handled the purge before the wipe is
  handed it again, its position being wiped.
- **(b) A by-value purge event is handed without gap repair.** A
  delivery carrying the purge event's body, to a handler with no
  position on a spent root, is handed as delivered, no gap repaired
  below it. It covers by-value transports (the bus envelope, a broker's
  durable consumers), not the in-process transport nor one carrying
  references, whose reference resolves against the wiped store.
- **(c) Accepted cost.** A handler not past the purge event at the wipe
  never learns of it; what it derived is left to crypto-shredding,
  specified apart, or an operator.

Also OPEN, distributed only, to settle when the distributed runtime
resumes: a purge whose publish is given up, which leaves the stream
spent but unwiped, since a spent root has no next event to carry the
publish again: the purge's publish retried until accepted, a repeat
purge of a spent unwiped root publishing it again, or the operator's
remedy.

The root is the stream's incarnation, and a purged root is SPENT. From
the purge's write on, before and after the wipe, every input to it but
another purge (below) is refused FAILED_PRECONDITION `ANGZARR_REASON_STREAM_PURGED` at load,
before business code and before the expected sequence is judged, so an
input with an expected sequence and one without (sequence-finding) are
refused alike, the sequence playing no part ([pipeline.md](pipeline.md)
§3). Not a sequence conflict, because the client learns the true reason at once, and does not retry as ABORTED would invite it to. A new
life is a new root; a derived
root (`compute_root`, [identity-and-streams.md](identity-and-streams.md)
§3.1) of a purged stream names the spent root and is never usable again,
the accepted cost. A purge of a spent root writes nothing. Sequences
never restart under a root, so an EventRef, an output id derived from
it, a position and a stored causation each name one event for ever.

- **a delivery of a spent stream's event** (a late copy of an event or
  of the purge event, by value or by reference, reaching a handler whose
  position the wipe deleted) is dropped: it sits past a gap from
  sequence 0, gap repair reads the gap from the store and finds only the
  residual `StreamClosed`, and nothing is handed; no miss, nothing
  dead-lettered, no position written.
- **a wiped stream owes no handler anything**: its head counts the
  residual, which is never handed, and no handler has a position on it,
  yet it is never behind. The restart read and the cursor's advance
  (§16.4, item 9) and the behind-streams diagnostic
  ([readiness-admin.md](readiness-admin.md) §5) count it level (what the
  distributed wipe leaves a handler not yet past the purge event is OPEN,
  above).
- **the scope is the stream's own data.** Other streams' business data
  is not wiped: a process manager's root events, a destination's events
  or a projection that the stream's events caused are cleared by the
  meta-event handlers' business code, or by crypto-shredding, specified
  apart.
- **in a named edition** the wipe takes the edition's stream, its fork
  included, and leaves the residual at sequence 0 in that edition; the
  root is spent in that edition, and main's stream is untouched.

### 7.1 A purge an event handler requests: cascading erasure

A policy, a process manager or a reactor may answer an event by sending
the purge META-EVENT, `io.angzarr.v1.StreamClosed`, to another stream, a
reactor to its trigger's own as well (decision 14.184)
(the owner's rulings, decision 14.174: "purge is a meta-event and its
processing is disabled in the non purge builds"). No new output kind:
it goes by the output path every command takes. Its causation names the
triggering event as any output's does, so the downstream purge event,
and the `StreamClosed` its wipe leaves, carry the upstream event (a
purge event, in a cascade) as their cause, and what a purge reached is
read down the chain ([admin.md](admin.md) §1; served by the admin
application, §6, decision 14.182). A projector sends
nothing; the ingester is on hold (decision 14.173). Accepted costs, the
owner's choice: business code can trigger the destruction of history,
with no declaration gating it; a faulty reactor can destroy the stream
that woke it, with its own kept state and position there; and a purge
storm when a handler misfires, with no storm guard (below).

What is settled: the purge meta-event is checked, addressed, stamped and
sent as any output, through the transactional outbox
([policies.md](policies.md) §5), its id the reaction id of its cause,
the component and its index, counted with the answer's other outputs
([identity-and-streams.md](identity-and-streams.md) §3.2); it takes its
trigger's edition and correlation, so an erasure request's id follows
the chain (decision 14.174 Q-H). A purge that reaches an already purged
root writes nothing (§7). The code that processes it compiles only with
the `purge` feature: in the plain build its processing is disabled, and
the TARGET refuses it UNIMPLEMENTED `ANGZARR_REASON_PURGE_NOT_ENABLED`,
removing nothing. The sender's coordinator takes that answer as a
destination rejecting an output as the sender's own (policies.md §5):
the entry is dead-lettered at the sender and alerted, and the sender's
failure setting applies at its position (on_handler_failure), so the
letter can be replayed once the application is built with purge.

How it travels and is run (the owner's ruling, decision 14.174):

- **The carrier.** A handler's purge request is an ordinary Output whose
  payload, in the existing `command` arm, is an `Any` of
  `io.angzarr.v1.StreamClosed` (reason "purged"), addressed by the
  output's Cover: StreamClosed's type is declared by no aggregate, so the
  Cover's aggregate, the component's, names the target's aggregate, and
  its root the target's root, the coordinator stamping the trigger's
  edition over the Cover's as for every output (decision 14.179;
  policies.md §2); its cause the trigger; relayed as any
  command, its command_id the reaction id. Command, not fact, because
  the sender must hear a refusal.
- **The target.** Its coordinator recognises the framework meta-event
  by its full type name and handles it itself, never dispatching it to
  business code: the same rule as an aggregate's EditionEnded (decision
  14.177; edition-meta-events.md §4.1). It deduplicates on the
  command_id as any input; finds a spent root done, writing nothing; in
  the plain build refuses `ANGZARR_REASON_PURGE_NOT_ENABLED`, as above;
  otherwise runs the purge (§7): it appends the StreamClosed at the next
  sequence with the input's meta (its CommandCause, whose produced
  provenance names the trigger), propagates it and wipes. Through the
  host's own call (angzarr-embedded's `App::purge`) the same
  StreamClosed is appended, a client's cause in its meta.

**No declaration gates it** (the owner's ruling, decision 14.174). The
purge meta-event goes by the ordinary output path with no extra gate:
no component option names the aggregates a component may purge, and no
key refuses an undeclared purge. Not a declaration, because it is
complexity the owner has rejected repeatedly. StreamClosed is listed in
no `sends` and is not refused `ANGZARR_REASON_UNDECLARED_OUTPUT` (the
owner's ruling), as an `EditionEnded` is listed in
no emits (edition-meta-events.md §4.1): it is the spec's meta-event,
not a type of the destination's.

**Where the target runs it, distributed.** A distributed relay carries
it as a command to the target aggregate's coordinator, whose purge
processing is OPEN with the rest of the distributed purge, to settle
when the distributed runtime resumes.

**No storm guard** (decision 14.174): the owner chose the purge output
with a purge storm when a handler misfires stated as its cost, and no
guard is added. Nothing limits how many purges a handler
sends: a runaway shows as the causation depth metric, never capped
(decision 14.126; identity-and-streams.md §6.3), and the generator warns
on a cycle in the component graph (component-options.md §10). The
remedies are the existing ones: the operator suspends the misfiring
handler (SuspensionAdminService, §6.1), or its failure setting halts it.
Not a limiter of its own, because it would be one more mechanism for what
those already remedy.

## 8. One hub, two drivers

Decision 14.171. angzarr-embedded has one way to feed an event receiver
(a policy, a process manager, a projector): its bus. There is no inline
dispatch path beside it: a command's or a fact's call commits its events
and hands them to the bus, and the hub delivers them through the one
coordinator ([event-receivers.md](event-receivers.md)). The hub is one;
who runs its loop is the DRIVER:

- **served**: a task the host gives runs the serve loop (§2.1), and the
  hub delivers as its transport hands events;
- **driven**: there is no task. The call that committed (a command, a
  fact, the runtime's start) drives the hub until it is quiet, nothing it
  owes deliverable now, and then returns.

Three configurations, each a host choice made apart from the components:

```text
  sync inline        driven   the in-process transport   no task
  async in-process   served   the in-process transport
  NATS               served   the NATS transport
```

Async in-process and NATS differ by the transport the host names, one
configuration call; sync and async by the driver. There is no driven hub
over a broker, whose deliveries no caller's call can wait out. A
distributed coordinator is served (§9), so async in-process is the
configuration that behaves as distributed does. A handler "run inline"
is one a driven hub feeds; one "served", a served hub's.

**Handlers and registration are identical in every configuration.** An
application registers each component once; nothing of a handler, its
request or its answer depends on the driver or the transport (§16.8).
**Moving a handler between configurations keeps its place**: its
positions, park marks, restart cursor, letters and suspensions are the
hub's, kept under its name in the operational store, so it is handed
only what it has yet to handle, and the derived ids deduplicate anything
in between.

**Sync inline.** Every reaction runs before the call returns,
transitively: what a reaction sends is decided by its target and the
reactions to that run in turn, until the hub is quiet. The call's answer
is its mode's (command-handling.md §1): Handle answers its own decision,
HandleSync adds its named projectors' projections and fails
`ANGZARR_REASON_SYNC_PROJECTION_FAILED` when one of them fails or cannot
be handed the call's events (command-handling.md §10). Any
other failure downstream is not the caller's error: the call answers its
decision and the work stays owed, the receiver's position staying at the
event it failed on, run again at the stream's next event, which catches
the stream up from the position (§16.4), or at the next start, by the
restart cursor (§16.4, item 9), which a driven hub keeps as a served one
does: the start drives it through the restart read before it returns.
Nothing in a call retries, backs off or holds a delivery: the retry
policy's backoff and the failure setting (§6) are the served drivers'
alone: a setting configured for a handler run inline is ignored while
it is sync (never refused at start) and applies once it is served, so a
handler run inline writes no park mark and is never halted. A permanent
failure is dead-lettered and alerted AND its work stays owed, the
position at the failed event: a replay of the letter and the stream's
next event can each run it again, and the position decides once. A
transient one writes no letter. A stream it owes is held (§2.3):
DEGRADED, the stream named. No call
mode waits for reactions (decision 2.1): sync runs them first because its
driver is the caller's call, and answers as an asynchronous runtime does.

**Callbacks and observers** are the same under both drivers: a refusal
goes back to its source (ReactToRefusal, a process manager's
RecordRefusal, the refusal fact), in sync before the call returns, and
letters, alerts, metrics and readiness are reported alike.

**Typed in process.** Events and outputs go from the commit to the
handlers as typed messages, never encoded and decoded to be delivered.
Bytes exist at the store and inside a byte transport alone; NATS encodes
and decodes inside its port, whose surface is typed
([cross-process-delivery.md](cross-process-delivery.md) §2).

**An inline handler reports as a served one does** (§2.3): DEGRADED,
UNDELIVERED and SUSPENDED; HALTED never, its failure setting ignored while
sync.

## 9. The distributed implementation

The coordinator implements the same trait:

- **Projector subscriptions**: the coordinator follows each scope's
  aggregates through its transport (the bus envelope, or a broker: §14,
  §16) as its wake source, catches a stream up from its mark when an
  event of it arrives (§16.4), hands each owed event to one of the
  subscription's instances
  (`ProjectorService.Project`) within its credit, and records the mark in
  its `PositionStore` after the affirmative answer. The mark is the
  coordinator's, never the client's cursor. It is the `Hub`'s role, with
  the component clients as its `Dispatch`: credit and positions are the
  coordinator's, never the client's. A hub may be fed by another
  coordinator's `EventStreamService.Subscribe` (§16.10).
- **Policy subscriptions**: `PolicyService.React` per owed trigger, the
  outputs checked, addressed and stamped (the same rules and ids as
  angzarr-embedded's kernel), written to the outbox with the checkpoint in
  one transaction, relayed through `Handle` or `Record`, ReactToRefusal on a refusal
  (policies.md §3-5).
- **Purged streams** are their tombstone events as in §7, read from the
  store like any event; dead letters go to its `DeadLetterStore`.

One copy of the output rules: `check_outputs` and the stamping are
angzarr-embedded's today; for the coordinator to share them they move to
angzarr-router (beside `PolicyComponent`), a change of its own.

## 10. angzarr-embedded's earlier bus, audited against the distributed design

angzarr-embedded's first `Bus` (projectors only, before this interface)
was designed in process first. Each of its points against the
distributed design, and what became of it; the trait (§2) is the
definition, and the bus was reworked to it:

| Point | The earlier bus | Verdict | Now |
|---|---|---|---|
| Positions | a mark under the name and the handled set under `name+handled`, two `PositionStore` positions in one write, read back through `Processed` | compatible | the mark kept, the format of the coordinator's checkpoint (its `Processed` is the same record, decision 14.68); the handled set removed with per-stream credit above one (§12) |
| A policy's outputs | none: projectors only | needed change | policy subscriptions, committed through the outbox as the coordinator's are (§5) |
| Ack and credit | the handler's `Ok`, written after; instances and per stream | compatible | the ack kept: projectors.md §4's "never mark as done until business logic responds"; credit is instances, one event of a stream in flight (§2) |
| Ordering | per stream, never across | compatible | kept (decision 14.96, queries-and-subscriptions.md §5) |
| At least once, dedup | re-handed until written; a projector skips by (stream, sequence) | compatible | kept; a policy's dedup is its derived ids (§5) |
| Failure | every error held and re-handed at each poll, forever: no status class, no retry cap, no dead letter, so one bug stalled its stream | needed change | classed by status, retried to the cap, dead-lettered and passed (§6), the kernel's inline-projector loop reused |
| Purged streams | handed once as gone, forgotten | needed change | the tombstone is an event delivered at its sequence, to every handler kind, on the meta-event list (§7) |
| Wake | `CommitNotify`, the `Watch` poll | unavoidable divergence | the transport's (§12, 5) |
| Naming and identity | the projector's name keyed its positions; a name was refused twice on one bus, not against the registry | needed change | the name is the component's registered name (the coordinator's projector and policy names); a policy is refused if the registry runs it inline, and a process manager's subscription of a remote source is refused (§16.10) |
| API | its own `Subscription`, `Served` and `follow`/`follow_commits`, served with a catalog and no kernel | needed change | removed: `Bus::new(Host)` implements the trait and has nothing beside it, so an application written to it is written to the trait |

## 11. The Go predecessor (evented)

angzarr's Go predecessor (github.com/benjaminabbitt/evented) ran sagas
and projectors over a transport. What it was, read from its source:

- **Interfaces.** Async delivery was one method,
  `EventTransporter.Handle(ctx, *EventBook) error`
  (transport/async/eventTransporter.go:8-10); synchronous delivery one
  per kind, `SyncSagaTransporter.HandleSync(ctx, *EventBook)
  (*SynchronousProcessingResponse, error)`
  (transport/sync/saga/syncSagaTransporter.go:9-11) and
  `SyncProjectorTransporter.HandleSync(ctx, *EventBook) (*Projection,
  error)` (transport/sync/projector/syncProjectionTransporter.go:9-11).
  The command handler held them in a `transport.Holder`: Go channels of
  books for the async sinks, and the sync clients
  (applications/command/command-handler/framework/transport/transportHolder.go:9-16).
  The services were `Saga`/`SagaCoordinator` and
  `Projector`/`ProjectorCoordinator`, each `Handle` and `HandleSync`
  (proto/evented/evented.proto:81-93, 119-130).
- **Delivery: pushed by the writer.** After its write the command
  handler called every sync projector and saga with the pages marked
  `synchronous` (framework/server.go:74-106, 108-144; the retries at :58, :112, :132), then sent the book
  down every async channel to an AMQP fanout exchange
  (transport/async/amqp/sender/amqp.go:23-40). A saga's or projector's
  coordinator received from its queue
  (transport/async/amqp/receiver/amqp.go:30-58,
  applications/event/saga/amqp/amqp.go:30-46).
- **A saga's outputs** were books its business logic answered
  (`SynchronousProcessingResponse.books`), which the coordinator sent to
  the other aggregate's `BusinessCoordinator.Record`
  (support/coordinator/sagaCoordinator.go:41-47): facts recorded at the
  target, the first configured target only
  (applications/event/saga/grpc/coordinator.go:24), with no derived id.
- **Acknowledgement and retry.** The receiver acked on success and nacked
  to requeue on failure (applications/event/saga/amqp/amqp.go:33-44),
  but consumed with auto-ack on (receiver/amqp.go:117-125), so the
  broker had already dropped the message. Every gRPC call retried with
  an unbounded exponential backoff (transport/sync/saga/grpcSagaClient.go:15-21,
  framework/server.go:58-61); there was no dead letter.
- **Positions.** `Processed` kept the last sequence received per root,
  one collection per deployed coordinator
  (repository/processed/processed.go:22-57). On a delivery whose sequence
  was past the last + 1, the coordinator read the gap from
  `EventQuery.GetEvents` and handed it first (`RepairSequencing`,
  support/coordinator/coordinatorBase.go:18-48), then marked the book
  processed (:50-58). A saga's position was marked before its outputs
  were routed (sagaCoordinator.go:34 then :41), and a routing error was
  logged and dropped (:43-45).
- **In-memory and networked transports were interchangeable** by the
  narrow interface: a channel, a no-op sender
  (transport/async/amqp/sender/noop.go) and AMQP behind
  `EventTransporter`; a gRPC client behind each `Sync*Transporter`.

Point by point, which side has the better idea (evented, angzarr-embedded's
earlier `Bus`, or the distributed design as written), and why:

| Point | Better | Why |
|---|---|---|
| A request/response handler contract | the earlier `Bus`, with the distributed design | evented had one: `Handle(EventBook) -> Empty` and `HandleSync(EventBook) -> SynchronousProcessingResponse`/`Projection` on every `Saga` and `Projector` (proto/evented/evented.proto:88-93, 126-130), and its AMQP coordinator acked on `Handle`'s answer (applications/event/saga/amqp/amqp.go:33-44). But the answer acknowledged nothing durable: auto-ack had already dropped the message, and the position was marked before a saga's outputs were routed. The earlier `Bus` makes the per-event answer the ack (the position written after it, nothing before), which is projectors.md §4's rule; keep it |
| Credit | the earlier `Bus` | instances bound what is in flight per subscription, one event of a stream at a time; evented had none (a channel, a queue's prefetch), and the distributed design names none. Proposal 1 below |
| The event source | the earlier `Bus` | nothing is stored twice: each event is read from the store at the position when an instance is free for it, the bus holding only slots and positions, woken by `CommitNotify` with the `Watch` token as the fallback. evented carried whole books through channels and AMQP; the distributed design carries books in a `BusEnvelope`, with a claim check for large payloads (distributed-transport.md §4), a second copy of every event and a second failure path (`PAYLOAD_UNAVAILABLE`). Proposal 2 below |
| Gaps and redelivery | the earlier `Bus` | evented repaired a gap by reading the store when a pushed book arrived past its position (`RepairSequencing`); reading from the store always makes a gap impossible rather than repaired |
| Positions | the distributed design | a checkpoint per (handler, stream) in `Processed` (decision 14.68), as evented did per root; the earlier `Bus`'s handled set above the mark is removed (§12) |
| A policy's commit | the distributed design | the outbox written with the checkpoint (policies.md §5) is stronger than angzarr-embedded's last-step write: it needs no re-derivation. evented's mark-before-route lost outputs. angzarr-embedded now commits through the outbox too (§5) |
| Retry and dead letters | the distributed design | status classes, a capped backoff, then a dead letter (command-handling.md §3); evented retried without bound, and the earlier `Bus` held a bug forever. The bus now does the distributed design's (§6) |
| Interchangeable transports | evented and the distributed design alike | one narrow interface per handler kind, its in-process and gRPC implementations behind it; the trait keeps that (§1) |

The owner's rulings on the two proposals:

1. **Credit in the distributed design: approved, made.** The projector and
   policy coordinators serve each subscription at a credit of instances,
   one event of a stream at a time
   (projectors.md §4, distributed-transport.md §2 and §3).
2. **Notifications, not events, on the distributed message bus: not
   approved.** The bus envelope keeps carrying events, with claim checks
   for large payloads (distributed-transport.md §4); a transport may still
   carry references (§14), and every transport falls back to the store for
   missing predecessors.

What we keep:

- **One narrow interface per handler kind**, the same in process and over
  the wire: `ProjectorService.Project` and `PolicyService.React`/`ReactToRefusal`
  are the Go `Projector`/`Saga` services' successors, and the trait's
  associated handler types are them (§1).
- **The store is the truth, a delivery a hint.** `RepairSequencing` read
  the gap from the store whenever a pushed book arrived past the
  position; the bus goes further and reads every event from the store
  when it is handed (§4), so a lost or reordered push loses nothing.
- **A position per (handler, stream), the next sequence**, as `Processed`
  kept it; ours names the handler (one store holds every subscription's).
- **A saga answering facts for its target**: angzarr's policy fact arm
  (policies.md §2).

What we do differently, and why:

- **The position moves with the outputs, never before them** (§5):
  evented marked a saga's position before routing its outputs and
  dropped a failed route, so a crash or a refusal lost them. This answers
  the outbox: the outputs are durable with the checkpoint, written in
  one transaction, in angzarr-embedded as in the coordinator; evented's
  loss is the case against anything weaker.
- **Ids are derived** (`policy_command_id`), so a redelivery lands
  nothing twice; evented's facts had none, and a requeue recorded them
  again.
- **Acknowledge only after the answer, and bound the retries**: evented's
  auto-ack lost failed messages and its unbounded backoff stalled a
  stream on a bug forever; the bus writes the position after the answer
  and dead-letters at the cap (§6).
- **One event of a stream at a time for a policy** (§2): evented's
  coordinators handled a root's books in sequence (the gap repair
  assumed it), which a saga's outputs need; the bus keeps that order for
  every subscription.
- **The writer does not call its subscribers** (evented's command
  handler called every sync saga and projector and waited): a transport
  pushes into the bus (§16), the store its canonical source and the
  commit its doorbell in process, and SIMPLE's synchronous projection is
  the command coordinator's (`HandleSync`), not the bus's.
- **Every output goes to the aggregate its type declares**, stamped by
  the kernel or coordinator (decision 14.179; its Cover's, where this
  process has no declaration of the type, decision 14.187); evented sent every saga book to its first
  configured target.

## 12. Divergences of angzarr-embedded from the distributed design

(Ephemeral subscriptions, §17, are not a divergence: the same trait, the
same semantics, and a broker mapping for each, on both.)

The rule: angzarr-embedded and the distributed system diverge only where
they must, so an application prototyped on angzarr-embedded moves to the
distributed system unchanged. The distributed design (§9,
distributed-transport.md, policies.md, queries-and-subscriptions.md,
process-managers.md) is the reference, not angzarr-embedded's existing
behaviour. The trait and the conformance suite (§13) are written to it:
every check holds of both. Where angzarr-embedded's `Bus` differs today:

1. **(closed)** A refusal's fact is its own outbox entry, written in the
   write that clears its refused command's (policies.md §4), in both (§5;
   `Write::cleared` in angzarr-ports).
2. **(closed)** A policy's outputs and position commit through the
   outbox in both (§5).
3. **(closed)** No served step settles an inline chain: there is no
   chain, every receiver being fed by the bus (§8; decision 14.171).
4. **(closed)** No catch-up of a written stream beside the bus's: the
   hub, under either driver, catches up by its fill (§16.4).
5. **The wake source**: the store's `CommitNotify` and `Watch` in process,
   the coordinator's stream subscription distributed. Necessary: it is the
   transport.
6. **(closed)** A held failure is settled `Held { after }` with the bus's
   retry policy's delay (§15.8), in both; the store transport waits it
   out. What remains is where the attempts are counted: angzarr-embedded's
   store transport keeps no count, so the hub counts in memory and a
   restart resets the count (Choice B); a broker that counts is
   authoritative.
7. **What a call hands.** Every event handler declares one event or a
   book per call (per_call, decision 14.174; event-receivers.md §2.1),
   honoured by every coordinator. angzarr-embedded's bus may hand books of
   one to a handler declaring a book: a book of one is a book, so a
   handler written for either runtime is correct on both.
8. **The driven hub** (sync inline, §8): every reaction runs before the
   call returns, with no retry or backoff, its failure setting ignored. Distributed
   has no counterpart; its answers are the same (decision 2.1), and an
   application moves to async in-process, which behaves as distributed
   does, by the driver alone.

9. **When a purge wipes** (decision 14.174; §7). Distributed, once
   the next hop has durably accepted the purge event; angzarr-embedded,
   only once every event handler has confirmed it, a parked or halted
   one included, and every output the stream's events caused is settled
   (decision 14.185; how the distributed wipe waits for those is OPEN). Necessary: the hop-by-hop handoff leaves a handler not
   yet past the purge event without it (OPEN until the distributed
   runtime resumes), and angzarr-embedded's hub holds every
   subscription's position in process, so it can wait for each. The
   embedded runtime tags the distributed scenarios C-1345 and C-1346 and
   is bound to C-0772 and C-1347.

**Removed by the owner: per-stream credit above one.** The earlier bus
let a projector of independent work items ask for up to 64 events of one
stream in flight, finishing out of order, its position a mark and a
handled set above it (`Window`, a second position under `name+handled`).
Removed entirely: no handled set, no `MAX_PER_STREAM`, no per-stream
credit; `Credit` is instances, one event of a stream in flight, and the
`CreditGate` admits one per key. Why: every broker's ordering (a Kafka
partition, a JetStream subject at `max_ack_pending` 1, an SQS message
group) and the hub's one fill per stream (§16.4) assume one in flight per
stream; a second position per stream cost the coordinator a write per
event; and work items that should run side by side are streams of their
own (Cherenkov's runner: one stream per mutant, n instances).

## 13. Conformance

`angzarr_bus::contract` is a test kit any implementation runs: a
`Harness` gives the suite a bus over durable state it can drop and
rebuild, a store to append to and purge, and adapters from the suite's
scripted sink and policy to the implementation's handler types; each
check is a `pub async fn` over a harness, `bus_contract!` stamps a test
per check. The checks below are the bus's own; the positions' and the
ephemeral subscription's are §17's. The checks:

- a crash hands again exactly what the stored position does not cover,
  skipping nothing;
- a re-served policy delivers nothing twice: its outputs' ids are
  `policy_command_id`'s, deduplicated at their targets;
- several subscriptions on one bus are each served all their scope's
  events, and only those;
- a stream's events are handed one at a time, in order; credit bounds
  what is in flight, instances in all and one of a stream;
- a policy's position moves only with its outputs (a failed commit lands
  neither);
- a projector's retryable failure is handed again, and its bug
  dead-lettered and passed, its stream going on;
- a policy's bug is dead-lettered (the position past it, not run again)
  or held (run again);
- every meta-event on the list (event-receivers.md §2.2) is handed to
  every handler of its stream, a projector and a policy alike, whether or
  not its code names it, then what follows, each position moving past each
  (decision 14.174; a bus that skips any meta-event on the list for any
  kind fails);
- a commit wakes the bus with no poll;
- over the suite's scripted transport: out-of-order deliveries served in
  stream order from the store, the late originals not handled twice; a
  policy's triggers likewise; a held delivery settled held and delivered
  again, one attempt more; seventy delivered last first handled in order;
  a missing predecessor held and never skipped, dead-lettered at the cap
  naming the sequence it waits on; a poison event recovered from the
  store dead-lettered at the cap (attempts counted across sources); a
  long gap recovered within credit; a held delivery carrying its retry
  delay;
- the bus's own problems stay in the bus (§2.2): a gap fill that fails is
  retried in place and the transport sees one settlement, handled; a store
  failure inside a delivery (a position that cannot be written) likewise,
  the handler not called again; deliveries waiting ahead of the mark stay
  unsettled and none is nacked for room; the one hold the transport sees is
  a handler's failure, its attempt one more; a hold is never immediate (a
  delay of at least a millisecond);
- stopping (§2.1): a serve with nothing to serve ends only when it is
  stopped; a stop fired while a delivery is in its handler takes nothing
  new, waits for that delivery and records its position, then returns; a
  stop fired before the serve delivers nothing; each delivery is reported
  as it settles (the handler has answered and the next has not), the totals
  the serve returns being the reports; a stopped serve leaves every
  position it handled recorded, and served again hands exactly the rest.

The invariant every check keeps: events missing or out of order are
recovered and applied in stream order; the transport's own copies,
arriving later, are dropped as duplicates, never handed again.

The transport's own checks are §14's.

### 13.1 Broker-like mode

The bus contract may assume only what every broker honours (§2.1), so the
suite is run a second time under that assumption and no check ends on a
quiet moment. `bus_contract!` stamps every check twice, exact and in a
`broker_like` module beside it, under `Carry::Broker`: its
buses' transports are carried by `Brokerish::new(transport, Carry::Broker)`
(the harness builds each bus over a `Brokerish`; `Carry::Exact` passes the
transport through unchanged), which

- **redelivers**: a delivery settled handled comes again, as when a broker's
  ack is lost (RabbitMQ requeues unacknowledged deliveries after a channel
  closes, [confirms](https://www.rabbitmq.com/docs/confirms); Kafka reads
  from the last commit; SQS standard queues deliver at least once,
  [standard queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/standard-queues.html)),
  and the bus must answer it handled without its handler;
- **never says idle**: there is nothing in the contract to say it with;
- **has no global order**: each stream's deliveries lag by their own
  amount, so streams interleave as partitions do and only a stream's own
  order holds;
- **is slow**: the consumer holds a delivery before it takes it and again
  before it settles, so what is in flight stays in flight.

Every check ends by firing a `Stop` when what it waits for was handled (or
a probe, or a transport's own record, says so), or fails at the harness's
deadline; none counts idles. `drain_to_heads` is the helper for "everything
that was there when I started". The embedded bus passes the suite in both
modes, and a host may not rely on anything the broker-like mode withholds.

**The kit is itself tested.** Every check of `angzarr_bus::contract` and
`contract::transport` is run, in angzarr core's `tests/contract/flawed.rs`,
against an implementation broken on purpose: a handler called twice,
an event skipped or swapped, a failure swallowed, no dead letter kept, a
credit exceeded or undershot, a delay dropped or made nothing, a delivery
nacked to make room or a read handed back that the bus should have retried,
a commit that does not wake,
a recovery that invents or misnumbers an event, a transport that mislabels
a delivery, forgets what was unsettled or the positions, ignores a delay,
drops a purged stream, ends on its own, ignores its stop or ends the moment
it is stopped with a delivery unsettled, or a bus that reports at the end of
the serve. Each check must fail its
flawed implementation (naming why) and pass the same wrapper with no flaw,
so no check is green by accident; a test lists every check by name and fails
if one has no flaw. The ports' outbox clearing check has the same
(`angzarr-ports/tests/meta.rs`). A check that waits does so within one
deadline (three seconds in the reference run), so a bus that never answers
fails quickly instead of spinning.

**Accepted mutation survivors** (cargo-mutants over the branch's diff; core
85% and embedded 90% of what is not unviable are the bars). Mutants killed by
a test hanging until the run's timeout count as kills: they are busy loops in
the hub or the store feed under a broken step (a delivery's slot never
settled, a fill that returns without progress), which no deadline can
interrupt on one thread. What survives, and why it cannot be told from the
original by anything observable:

| Where (angzarr core, at the branch tip) | Mutation | Why equivalent |
|---|---|---|
| `pump.rs` `pump`, the burst bound `taken > BURST` | `>` to `==`, `>=` | The bound is a fairness constant: yielding after 32 or after 33 steps differs only in when the runtime runs its other work; the starvation test passes with any bound that yields at all. |

Three survivors in angzarr-embedded are not equivalents but gaps, left for a
store that can be made to fail at a chosen step of a relay: `served.rs`
`relay_pending`'s arm that stops the bus on a store failure while it keeps
the letters of a relayed entry; `step_relayed`'s test that a handler's fault
writes its command's letter only if the step raised none (`==`), and its
`retried || given_up` (`||`). The toy store's faults count writes, not steps,
and could not place a failure there.


## 14. Brokers: handled or failed, and what a delivery must carry

Every delivery is acknowledged, handled (dequeued) or failed, with no
fire-and-forget path, and the interface maps onto real brokers (Kafka,
RabbitMQ, JetStream and the like) using only the data it carries; a
broker may carry the event or only a reference to it, resolved against
the event store.

**The transport layer** (the owner's decision; its push shape §16).
Under `Bus` (§2) a `Transport` runs one subscription (its name, scope and
credit: the consumer group, queue or durable consumer) into a `Sink`, the
hub: each `Sink::deliver` call is one `Delivery`, and the `Settle` it
answers is the acknowledgement, once, after its handler answered:
`Handled` (dequeue: Kafka commit, AMQP `basic.ack`, JetStream `ack`),
`Held { after }` (redeliver after the delay, its attempt one more: the
retry topic of its delay band, `basic.nack` or the delay exchange, `nak`
with the delay) or `DeadLettered` (dequeue after the bus kept the
letter). A pull-shaped source implements `PullTransport` and its `Feed`
(`next`, then `settle(token, ..)`, and `close` at the end), served through
`Pumped`. A transport runs until its `Stop` fires and then drains (§2.1); it
never says it is caught up. `Hub` is the
one generic bus over any transport; what it does above it is the same
for every transport:

- **positions** are its own, one mark per (subscription, stream) in its
  `PositionStore`, written after the answer: a transport's cursor (an
  offset, an ack floor) is only its own;
- **dedup by the mark**: a delivery below it (a redelivery, a late
  original) is settled handled without its handler;
- **order from the store**: a delivery past its stream's mark waits in
  the stream's lane, unsettled (the transport's credit bounds how many; none
  is answered held to make room, §2.2), and one fill drives the stream from the mark, each sequence from an
  arrived delivery or, where none arrived, from the `Recover` stream (the
  event store's canonical copy), in order; the late originals, when they
  come, are below the mark and settled without their handler. So a transport's order never decides correctness: the store is
  the source of order, whatever the broker delivers;
- **references resolved** by reading the event store at the delivery's
  stream and sequence: the event store is part of the bus's context (the
  `Hub`'s store; a coordinator's `EventQueryService`), not an
  implementation detail;
- **credit**: at most a subscription's instances in its handler at once,
  as its transport honours the same credit.

angzarr-embedded's bus is the `Hub` over `Pumped<StoreTransport>`, the
event store as a pull transport, pumped: each owed event delivered as a reference at the
subscription's stored position, nothing carried or kept twice, woken by
the store's `CommitNotify` with its `Watch` token polled as the fallback.
A Kafka or AMQP adapter is another `Transport` under the same `Hub`; none
is built yet, and the requirements on them are below.

**What a delivery must carry**, for any broker to ack, nack or redeliver
it with nothing else:

| Field | Why |
|---|---|
| a delivery handle, the transport's own, kept beside the call (a pull feed's token) | the broker's handle (Kafka: topic, partition, offset; AMQP: channel and delivery tag; JetStream: the message's reply subject; SQS: the receipt handle; Pub/Sub: the ack id; in process: the claim's slot), with the epoch of the serve it belongs to |
| the stream: aggregate, root, edition | the position's key, the dead letter's place, the ordering key |
| the sequence | the position; dedup by (stream, sequence) |
| the attempt, where the broker counts | authoritative where it has one (JetStream's delivery count, SQS's `ApproximateReceiveCount`); `None` elsewhere, and the hub counts in memory (Choice B) |
| the ordering key | derived from the stream (aggregate, root, edition), never chosen by the producer: the partition (Kafka), the consistent-hash routing key or single-active-consumer queue (AMQP), the subject token (JetStream), the message group (SQS FIFO), the ordering key (Pub/Sub) |
| the body: the event, or a reference | a reference is (stream, sequence), the claim check's case (`BusEnvelope.claim_checks`), resolved by reading the event store at it |

**The mappings.**

| | Kafka | RabbitMQ (AMQP 0-9-1) | NATS JetStream | in-process store-backed bus | distributed coordinator |
|---|---|---|---|---|---|
| subscription | consumer group, named by the subscription | a queue per subscription, bound to the aggregate's exchange | a durable consumer per subscription | a pool, by name | a subscription, by the component's name |
| handled (dequeue) | commit the partition's offset up to the lowest unhandled message | `basic.ack` of the delivery tag | `ack` | the position written after the answer | the checkpoint written after the answer |
| failed, held (a handler's failure only, §2.2) | no per-message nack: publish to the retry topic of its delay band, then commit the source | `basic.nack` with requeue (quorum queue, `delivery-limit` the limit), or the delay exchange | `nak` with the delay (`MaxDeliver` the limit) | held, its delay waited out | the relay re-delivers after the delay |
| redelivery | from the committed offset after a crash or rebalance | requeued; `redelivered` set | after `AckWait` | from the stored mark | from the checkpoint |
| dead letter | a dead-letter topic, then commit | a dead-letter exchange (`x-dead-letter-exchange`, [DLX](https://www.rabbitmq.com/docs/dlx)), or ack after writing the letter | `term`, after writing the letter; `MaxDeliver` set above the retry cap | the letter kept in the store, the position past it | `DeadLetterStore`, the position past it |
| credit (instances) | `max.poll.records`, pause/resume per partition | `basic.qos` prefetch per consumer | `max_ack_pending` | instances | instances |
| per-stream order | per partition, the stream its key: holds, but a partition holds many streams | not across consumers, unless single-active-consumer or a consistent-hash exchange on the stream key | per subject, with `max_ack_pending` per subject 1 or ordered consumers | per stream | per stream |
| position | the offset per partition, contiguous: committed up to the lowest unsettled record (§15.9) | none in the broker: the checkpoint is the consumer's | the consumer's ack floor | a mark per stream, stored | a mark per stream, in `Processed` |
| a reference body | the record holds (stream, sequence) | the message holds (stream, sequence) | likewise | always: the event is read at the position | the claim check |

(SQS and Pub/Sub fit as JetStream does: delete or ack as handled,
`ChangeMessageVisibility` to the delay (rounded up to whole seconds) or
`modifyAckDeadline` as a hold, the visibility timeout or ack deadline as
redelivery, a redrive policy (`maxReceiveCount`, set above the retry cap,
[dead-letter queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-dead-letter-queues.html))
or dead-letter topic for what the broker gives up on, `DeleteMessage` after
the letter for `DeadLettered`, FIFO message groups or ordering keys for
per-stream order.)

**What every transport does with a settlement** (the transport contract,
`Settle`'s documentation):

- `Handled`: dequeue.
- `Held { after }`: the handler failed. Redeliver **no earlier than `after`**
  (a broker that counts in whole seconds rounds up, never down), its attempt
  **one more, exactly**, order across the retry not kept (the bus orders from
  the store). A broker with no per-message nack or delay (Kafka, RabbitMQ
  Streams) gets a retry topic or stream per delay band, the source committed
  or acked once the record is there, consumed again once due, the attempt
  carried in it. The bus, not the broker, decides the last attempt, so a
  broker-side delivery limit sits above the retry policy's cap.
- `DeadLettered`: the letter is kept; dequeue and never redeliver. A broker's
  own dead-letter mechanism may carry the dequeue (a DLX reject, a
  dead-letter topic); the bus's letter is the record.
- A `Held` or `DeadLettered` is a handler's failure or a loss. The only
  exception is a spent patience (§2.2), reported as a failure.

**What brokers cannot express, and the design around it:**

1. **Kafka has no per-message nack, and its offset is per partition.**
   *Required of a Kafka transport:* a **retry topic**. A delivery settled
   held is published to the subscription's retry topic, keyed by its
   stream's ordering key, and its source offset committed, so the
   partition goes on; the retry topic is consumed by the same feed, its
   attempt counted in the record. Per-stream order is kept by routing
   (every record of a stream, retried or not, keyed by its stream) and,
   whatever arrives first, by the bus's order from the store: a later
   event of a stream whose earlier one is retrying is past the stream's
   mark, so it waits in the stream's lane while the hub reads and hands
   the earlier one from the store (or waits for it in flight). The source offset is committed up to
   the lowest unsettled record; a dead-lettered record is committed after
   the bus keeps its letter (a dead-letter topic is optional, the store's
   letter the record). Credit is `max.poll.records` with pause and resume
   per partition.
2. **AMQP orders nothing across consumers.** No subscription is refused
   for it: the bus's order from the store makes the broker's order
   irrelevant to correctness (above). Single-active-consumer or a
   consistent-hash exchange keyed by the ordering key is still advised,
   as it saves the predecessor reads and the late originals' redundant
   deliveries. `basic.qos` prefetch is the credit; `basic.nack` with
   requeue is held; a dead-letter exchange is optional, the store's
   letter the record.
3. **Brokers count attempts loosely.** The attempt is carried in the
   delivery where the broker counts (JetStream's delivery count, SQS's
   receive count), and is then authoritative; elsewhere the hub counts in
   memory (Choice B), so the retry cap (§6) holds on every broker, across
   restarts only where the broker counts. Only a handler's failure raises it
   (§2.2): the hub's own retries never hand a delivery back, so a broker's
   delivery limit is never spent on a store that was down.
4. **A broker that carries the event** (the distributed `BusEnvelope`,
   its claim checks resolved before the bus sees the book) delivers
   `Body::Event`; one that carries only (stream, sequence) delivers
   `Body::Reference`, and the bus reads the event at it. Both are the
   same interface. (The proposal to carry notifications only on the
   distributed message bus was not approved: its envelopes still carry
   events, and any transport still falls back to the store for missing
   predecessors.)

**The conformance suite** checks both layers:

- *the transport* (`angzarr_bus::contract::transport`,
  `transport_contract!`, for any broker adapter): a delivery carries its
  stream, sequence, attempt, ordering key, and an event equal to the
  store's or a reference the store resolves; an unsettled delivery is
  delivered again after reopening; a handled delivery whose position is
  recorded is not; a held one is delivered again, its attempt one more
  where the transport counts, and waits out its delay; credit bounds what
  is unsettled, instances in all and one of a stream; a purged stream
  delivers its purge event, and nothing of it after the wipe; a transport with nothing to
  deliver ends only when it is stopped; a stop fired with a delivery
  unsettled takes nothing new, waits for the settlement and ends cleanly; a
  stop fired before the run delivers nothing. A transport is driven as the
  bus drives it, `Transport::run` into the suite's sink (a pull transport
  pumped), so a push transport runs the same suite; and every check runs
  again broker-like (§13.1), where a duplicate of what was settled handled
  is allowed and answered, not a failure;
- *the bus* (`bus_contract!`, §13), over the implementation's own
  transport, and over the suite's scripted transport, which delivers in a
  scripted order whatever the credit: out-of-order deliveries served in
  stream order, their predecessors read from the store, the late
  originals settled handled without their handler; a policy's triggers
  likewise; every delivery settled, a held one delivered again one
  attempt more; recovery (§13's last checks); and every earlier check.

angzarr core runs both against the generic bus over its in-memory store
(a reference dispatch), and angzarr-embedded runs the bus checks against
its own.

## 15. Composable transports and recovery

**Decided by the owner**, each choice below recorded with its ruling.
Built for the embedded store's assembly only (§15.10: angzarr core's
`angzarr-bus`, used by angzarr-embedded); every other transport is the
specification here. The push shape and the fill (§16) supersede this
section's first recovery flow (parking and batched re-sends, §15.3); what
they replace is said where it stood.

### 15.1 The invariant

Events missing or out of order are recovered and **applied in stream
order**; when the transport's own copies of them arrive later, they are
**dropped as duplicates**: settled handled, never handed again. Every
recovery source keeps it. A sequence is never skipped: what cannot be
recovered holds its stream (§15.5).

### 15.2 The components

A transport is assembled from these, each a type or trait in
`angzarr-bus`; a broker adapter implements what its broker does natively
and borrows the rest. The `Hub` (the generic bus) owns positions,
attempts, parking and the order; the components below serve it.

1. **Recovery** (re-send): a stream's sequences `from..to`, as a stream
   (§16.9).

   ```rust
   pub struct Recovered { pub sequence: u64, pub body: Body }   // Event or Reference

   pub trait Pages: MaybeSend {
       type Error;
       /// The next recovered event, read when asked for; `None` at the end.
       fn next(&mut self) -> impl Future<Output = Option<Result<Recovered, Self::Error>>> + MaybeSend;
   }
   pub trait Recover: MaybeSend + MaybeSync {
       type Error: MaybeSend;
       type Pages<'a>: Pages<Error = Self::Error> + 'a where Self: 'a;
       /// `stream`'s events from `from` on, before `to`, in sequence order,
       /// lazily. Ending early, or skipping a sequence, is a miss (§15.5),
       /// never an error.
       fn recover<'a>(&'a self, stream: &'a Cover, from: u64, to: u64) -> Self::Pages<'a>;
   }
   ```

   Implementations: `StoreRead<S: EventRead>` (the event store's read,
   paged inside the stream; code); a broker's re-send (a JetStream
   replay consumer, the coordinator's `GetEvents`), each spec only.

2. **Reference resolution**: a `Body::Reference` (or a claim check) to
   the event.

   ```rust
   pub trait Resolve: MaybeSend + MaybeSync {
       type Error;
       /// The event at `sequence` of `stream`; `None` is a miss (§15.5).
       fn resolve(&self, stream: &Cover, sequence: u64)
           -> impl Future<Output = Result<Option<EventPage>, Self::Error>> + MaybeSend;
   }
   ```

   `StoreRead<S>` resolves too, reading the store (code); a claim-check
   resolver reads the payload store (`PayloadReference`, spec).

3. **The credit gate**: a concrete type, shared, for any transport whose
   broker cannot bound in-flight per stream (code).

   ```rust
   pub struct CreditGate { /* credit; the keys unsettled; total */ }
   impl CreditGate {
       pub fn new(credit: Credit) -> CreditGate;
       pub fn admits(&self, key: &OrderingKey) -> bool;   // total < instances && key not unsettled
       pub fn take(&mut self, key: &OrderingKey);
       pub fn release(&mut self, key: &OrderingKey);
       pub fn full(&self) -> bool;                        // a broker adapter pauses its fetch
   }
   ```

4. **The contiguous prefix** (spec): positions are one mark per stream
   (§3); for brokers whose commit is cumulative (Kafka offsets per
   partition), a prefix tracker over transport positions:

   ```rust
   pub struct Prefix { /* next uncommitted position; set settled above it */ }
   impl Prefix {
       pub fn at(next: u64) -> Prefix;
       pub fn settled(&mut self, position: u64) -> Option<u64>;  // the new committable next, if it moved
       pub fn committable(&self) -> u64;
   }
   ```

   **Choice A (the prefix's bound), decided: unbounded** (a `BTreeSet`
   above the committable offset, any `max.poll.records`), spec. A bound
   of 64 would cap a whole partition, which carries many streams, not one
   stream; and the 64-bit `Window` it would have reused is removed (§12).

5. **Retry scheduling** (code): the bus's retry policy (the kernel's
   `OnRetryable` shape, in core) gives each held delivery its delay, and
   a shared delay queue serves a transport without broker-side delay.

   ```rust
   pub struct RetryPolicy { pub cap: Option<u32>, pub initial: Duration, pub multiplier: f64,
                            pub max: Duration, pub jitter: f64 }   // cap None: never given up
   impl RetryPolicy {
       pub fn last(&self, attempt: u32) -> bool;                   // at the cap: dead-letter
       pub fn after(&self, attempt: u32, draw: f64) -> Duration;   // the delay before the next
   }
   pub struct Delayed<'t, K> { /* keys due once their timer fires */ }
   impl<'t, K> Delayed<'t, K> {
       pub fn hold<W: Timer + ?Sized>(&mut self, key: K, after: Duration, timer: &'t W);
       pub fn due(&mut self, cx: &mut Context<'_>) -> Vec<K>;
   }
   ```

   `Settle::Held` is `Settle::Held { after: Option<Duration> }` (§15.8).
   `RetryPolicy::default()` is no cap, 1 s doubling to 60 s, jitter 0.2;
   `RetryPolicy::after` is never below `RetryPolicy::MIN_DELAY` (1 ms), so no
   hold is immediate (§2.2). The hub's own retries are `Patience { initial:
   100 ms, multiplier: 2.0, max: 5 s, share: 0.5 }`, bounded by a share of
   `Transport::ack_wait()` (`Option<Duration>`, `None` by default; on
   `PullTransport` too).

### 15.3 The recovery flow

*Superseded by the fill (§16.4).* The first draft parked an ahead
delivery, re-sent its predecessors in batches of the per-stream credit as
deliveries of the hub's own, and unparked it. Built instead: one fill per
stream, driven by one delivery's call, which walks the stream from its
mark, each sequence from an arrived delivery or from the `Recover`
stream, handing each the same way; the late duplicates are below the mark
and settled `Handled` without their handler.

### 15.4 Attempts across sources

The hub keeps the attempt count per (subscription, stream, sequence),
whatever delivered it (the transport, a recovery, a redelivery after a
crash): a held event's next delivery, from any source, carries the
count, so a poison event recovered from the store reaches the cap and is
dead-lettered as any other.

**Choice B (where attempts live), decided: the broker's count where it has
one, else the hub's in memory, not persisted.** A delivery's `attempt` is
`Some` where the broker counts (JetStream's, SQS's
`ApproximateReceiveCount`) and is then authoritative; `None` elsewhere, and
the hub counts per (subscription, stream) in memory. The embedded store
transport keeps no count, so **a restart resets the count there**: a
poison event gets a fresh cap after each crash of the process. Persisting
it (a position key `name+attempts`) was not chosen.

### 15.5 Holding on a miss, and ahead overflow

- **A miss holds**: a predecessor `recover` does not return (fewer than
  asked, or one missing in the range), or a reference `resolve` answers
  `None` for, is never skipped. The stream holds at it: the parked `d` is
  settled `Held { after }` per the retry policy, recovery stops at the
  miss, the miss is reported (`Served::failures`, its sequence and
  stream), and its attempt counts.
- **Choice C (a miss at the cap), decided: dead-letter the waiting
  delivery, its letter naming the missing sequence, and hold the
  stream; never skip.** The letter is the record an operator replays
  (angzarr-embedded: `predecessor-missing`, "event k of stream s waits on
  event m, which no source has"). Holding for ever was not chosen; skipping
  violates the invariant and was never offered.
- **Ahead deliveries wait unsettled** (revised: there was an `AHEAD` bound,
  4, one more answered `Held { after: None }` at once, the broker its
  buffer): every delivery ahead of the mark stays in its stream's lane,
  bounded by the transport's credit (a broker's prefetch), because a hold
  handed back is a redelivery the broker counts against its delivery limit
  with no handler having failed (§2.2). Conformance: ten events delivered
  last first at a credit of ten are all handled in order, none held.

### 15.6 A lost publish, and no gap sweep

**Choice D, decided: there is no gap sweep** (decision 14.158). The bus
takes every event published after its commit
([cross-process-delivery.md](cross-process-delivery.md) §3); nothing
reads the store on a timer for what no transport delivered. The store
transport publishes nothing: its scan reads the store, woken by the
commit.

- **A failed publish is retried, then reported.** A publish of committed
  events that fails is tried again a bounded number of times, each after
  the host's backoff, waited out on the host's `Wait`. One that still
  fails at its last attempt is given up and reported once: an error log,
  and the metric `angzarr.publish_failed` with the attributes `aggregate`
  and `reason`. The commit stands; nothing is dead-lettered.
- **Nothing is lost.** The events are in the store. A stream's last
  unpublished event is published with that stream's next event, whose
  delivery arrives ahead of the mark, so the fill reads what precedes it
  from the store (§16.4); or it is handed at a catch-up an operator
  triggers ([readiness-admin.md](readiness-admin.md) §6), the
  coordinator's diagnostic showing the stream behind until then (§5
  there). A served receiver's next start hands it too: it reads what
  changed since its saved change-feed cursor (§16.4, the restart
  cursor). Until one of them it waits.
- Not a periodic sweep, because it would end-run a slow or backed-up bus.

### 15.7 Recovery within credit

Recovery of a long gap runs in the fill (§16.4), in the slot of the call
that drives it, never as deliveries of its own: the `Recover` stream is
read lazily (`StoreRead` a page of 64 at a time), each event handed in
turn, so at most what is in flight is in memory, and the other streams
go on in the other slots. **Choice E, decided: a waiting (ahead) delivery
does not count against the subscription's instances**; its transport's
credit bounds it, which a broker's prefetch is. Conformance: a gap of
150 events recovered within a credit of two.

### 15.8 `Held { after }`

```rust
pub enum Settle { Handled, Held { after: Option<Duration> }, DeadLettered }
```

The hub sets `after` from the retry policy and the attempt
(`RetryPolicy::after`), always `Some` and never under
`RetryPolicy::MIN_DELAY`; a transport honours `None` as its own pace, but the
hub never sends it. Each
transport honours it natively or with `Delayed` (§15.2.5): JetStream `nak`
with delay, SQS `ChangeMessageVisibility`, Pub/Sub `modifyAckDeadline`,
AMQP a delayed-message exchange or a per-delay TTL queue dead-lettering
back, Kafka retry-topic tiers (one topic per delay band, the record
routed to the band at or above `after`), the store transport `Delayed`
on its timer.

### 15.9 Kafka's contiguous commit

Kafka commits are cumulative per partition: an offset commit says every
record below it is done. A Kafka transport keeps a `Prefix` per assigned
partition: each record's settlement (handled, dead-lettered, or held and
moved to its retry topic) marks its offset; the committable offset is the
prefix's; it commits that (asynchronously, on an interval or every n).
On revocation it commits the prefix and drops the partition's state; on
assignment it starts at the committed offset, and the records re-read
above it are below the hub's marks, settled without their handler.

### 15.10 The assemblies

| Transport | Delivery and settle | Credit | Held, delay | Recovery | Resolution | Gaps |
|---|---|---|---|---|---|---|
| **embedded store** (code) | a pull feed, pumped (§16.11, 1): its scan delivers owed sequences at the stored position as references, woken by the commit; settle `Handled` is the hub's position | `CreditGate`, one of a stream | `Delayed` on its timer | `StoreRead` (rarely used: it delivers in order) | `StoreRead` | none |
| **Kafka** | consumer group per subscription; settle marks the `Prefix`, commit cumulative | `max.poll.records`, pause/resume driven by `CreditGate`, one of a key | native: retry-topic tiers | borrowed: the store's read (**Choice F, decided: borrow**; no offset index is kept for a native seek), spec | `Body::Event`; claim checks by `Resolve` | no per-message nack (retry topic); offsets per partition (`Prefix`, Choice A) |
| **RabbitMQ (AMQP 0-9-1)** | `basic.ack`; held `basic.nack` with requeue or the delay route | `basic.qos` prefetch; `CreditGate`, one of a key | delayed-message exchange or TTL queues | borrowed: the store's read (no replay) | as Kafka | no order across consumers (the hub's order from the store; single-active-consumer advised); no native delay |
| **NATS JetStream** | durable consumer; `ack`, `nak`, `term` | `max_ack_pending`; `CreditGate`, one of a key | native: `nak` with delay | native if subjects are per stream and the sequence is a header (a filtered replay consumer from a start sequence); else borrowed | as Kafka | JetStream's sequence is the stream's, not angzarr's: a native re-send needs the subject per stream |
| **SQS** (FIFO) | delete as handled; message group = ordering key | `MaxNumberOfMessages` and in-flight; `CreditGate`, one of a key | native: visibility timeout | borrowed (no replay) | as Kafka | visibility at most 12 h; in-flight limits per queue; a redrive policy unused (the bus dead-letters) |
| **Google Pub/Sub** | ack; held `modifyAckDeadline` | flow control; `CreditGate`, one of a key | native: ack deadline | borrowed (seek is to a time or snapshot, coarse) | as Kafka | ordering keys pause a key on nack until acked or redelivered |
| **distributed coordinator** (the `Hub`'s role) | the bus envelope; settle is its checkpoint | native, per projectors.md §4 | its relay's schedule | `EventQueryService.GetEvents` range, through `EventRead` over its client (§16.7) | claim checks | none beyond the transport's |

Every transport shares the hub's order, dedup, attempts and positions;
what differs is only what it implements natively.

**Built** (the embedded store's assembly only): in `angzarr-bus`,
`Recover` and `Pages`, `Resolve`, `StoreRead`, `CreditGate`,
`RetryPolicy`, `Delayed`, `Settle::Held { after }`; in `Hub`, one fill
per stream through `Recover`, the miss hold and its dead letter at the
cap, attempts (Choice B), and `Held { after }` from the retry policy;
`StoreTransport` a pull feed over `CreditGate` and `Delayed`, pumped.
`Prefix` is specified, not built (no transport here needs it). The
conformance cases built: a missing predecessor held and never skipped,
dead-lettered at the cap; a poison event recovered from the store
dead-lettered at the cap; a long gap recovered within credit; late
duplicates after recovery dropped; seventy delivered last first; a held
delay honoured.

## 16. A push-shaped transport, and one fill for catch-up and recovery

**Decided by the owner: (b)**, one push contract with pull-shaped sources
pumped (16.5), as amended by the prior art (16.11, amendments 1 to 9).
Built in angzarr core's `angzarr-bus` and used by angzarr-embedded: the
push `Transport` and `Sink`, `Pumped`, the hub's lanes (a mark and a
fill), the stream-shaped `Recover`, the hub's stores split by role, local
implementations only. The remote implementations (16.7's gRPC reads,
16.10's protos) are specification. The owner had asked whether the
pull-shaped `Feed` fits the existing and planned buses, which are
push-shaped; this section reads core's earlier bus layer, compares the
two shapes, and records the one chosen, with the fill the owner asked
for.

### 16.1 Core's earlier bus layer (removed at 1075b467)

`src/bus/traits.rs`: `EventBus { publish(Arc<EventBook>) ->
PublishResult, subscribe(Box<dyn EventHandler>), start_consuming(),
create_subscriber(name, domain_filter) }`, and `EventHandler::handle(
Arc<EventBook>) -> BoxFuture<Result<(), BusError>>`: **push-shaped**, the
bus calling its handlers. `dispatch.rs` calls every handler in turn and
answers whether all succeeded (`DispatchResult::should_ack`: success or
an undecodable payload).

| Adapter | Consumed by | Acked | Checkpoint |
|---|---|---|---|
| AMQP (`amqp/mod.rs`) | `basic_consume` stream (`while let Some(delivery) = consumer.next()`), one at a time; no `basic_qos`, so prefetch unbounded | `delivery.ack()` after dispatch **whatever the handlers answered**; `reject` (no requeue) for an undecodable payload | none (the broker's) |
| Kafka (`kafka/bus.rs`) | rdkafka `StreamConsumer::stream()` (a poll loop as a stream), one at a time | `commit_message(.., Async)` after dispatch **whatever the handlers answered**, and for an undecodable payload | the group's offsets |
| NATS JetStream (`nats/consumer.rs`) | `consumer.messages()` stream, one at a time | `msg.ack()` after dispatch, whatever the answer; ack for undecodable | the consumer's ack floor |
| IPC (`ipc/client.rs`, `checkpoint/`) | a pipe reader, one book at a time, blocking | none | a file of the last sequence per (routing key, root), skipping what it covers (dedup), updated after dispatch and flushed on an interval and at EOF: the hub's mark, kept by the transport |
| channel, mock | in-process broadcast | none | none |

What it shows: every adapter was a **push consumer** (a stream the
adapter drives, calling the handler), handled one delivery at a time,
and acknowledged after the call. None honoured the handler's answer, none
bounded prefetch, none recovered a gap (IPC only skipped what its
checkpoint covered), and none ordered across partitions or consumers.
The shape is right; what it did with the answer is what the bus fixes.

### 16.2 The push-shaped transport

```rust
/// A transport runs one subscription's deliveries into a sink.
pub trait Transport: MaybeSend + MaybeSync {
    type Error;
    /// Deliver `opening`'s events into `sink` until `stop` fires or an
    /// error: at most `opening.credit.instances()` calls of `sink.deliver`
    /// at once, and one of a stream. Each call's answer IS the
    /// acknowledgement, applied before the slot is reused. When `stop`
    /// fires, drain (§2.1): take no new delivery, let each call finish and
    /// settle, close by the broker's graceful path, return `Ok`.
    fn run<'a, K: Sink + 'a>(&'a self, opening: Opening<'a>, sink: &'a K, stop: Stop)
        -> impl Future<Output = Result<(), Self::Error>> + MaybeSend + 'a;
}

/// What a transport delivers into: the hub, one per subscription.
pub trait Sink: MaybeSend + MaybeSync {
    /// One delivery: its settlement, once its turn in its stream has been
    /// handled. It may wait (the delivery stays unsettled, counting
    /// against the transport's credit, until it returns).
    fn deliver(&self, delivery: Delivery) -> impl Future<Output = Settle> + MaybeSend + '_;
}

/// A delivery carries no token: the transport keeps its own handle beside
/// the call, and applies the settlement the call answers.
pub struct Delivery { stream: Cover, sequence: u64, attempt: Option<u32>,
                      key: OrderingKey, body: Body }
pub enum Settle { Handled, Held { after: Option<Duration> }, DeadLettered }
```

How each fits:

- **AMQP** `basic_qos(prefetch = instances)`, `basic_consume`: each
  delivery is a `deliver` call (at most prefetch at once); `Handled`:
  `basic.ack`; `Held`: `basic.nack(requeue)` or the delay exchange;
  `DeadLettered`: `basic.ack` (the bus kept the letter). One of a stream:
  consistent-hash exchange or single-active-consumer advised; without
  them the hub's fill orders (16.4).
- **NATS JetStream** push or pull consumer, `max_ack_pending =
  instances`: each message a call; `ack`, `nak(delay)`, `term`.
- **Kafka**: the poll loop pushes each record as a call, up to the credit,
  pausing the partitions while the credit is full (`pause`/`resume`) and
  serialising each ordering key; the answers mark a `Prefix` per
  partition, committed at its contiguous prefix; `Held` routes to the
  retry topic of its delay band.
- **SQS / Pub/Sub**: the receive loop pushes each message; delete or ack,
  `ChangeMessageVisibility` or `modifyAckDeadline`.
- **The old `EventBus.subscribe(handler)`**: the same shape, the handler
  now answering a settlement instead of a bare result.
- **The store transport**: a pull feed, pumped (16.11, 1): its scan
  hands each owed sequence (a reference) within the credit gate, one of a
  stream; it applies nothing on `Handled` (the hub wrote the position),
  holds on `Held` (`Delayed` on its timer), and waits, when nothing is
  owed, on the commit, its doorbell. It says nothing when it waits: any
  caught-up moment it keeps (its scan, its poll) stays inside it.

### 16.3 Push against pull

| | Pull (`Feed::next` + `settle`) | Push (`Transport::run` into a `Sink`) |
|---|---|---|
| **Buffering** | the hub queues deliveries it has taken (an event-carrying queue in front of the handlers, which the owner's rule forbids) | none: each unsettled delivery is held only by its own call; at most the credit in flight |
| **Backpressure** | the transport bounds what `next` hands out; the hub's queue can still grow while instances are busy | the transport cannot start a call past its credit: native prefetch, pause, `max_ack_pending`, flow control |
| **Cancellation** | dropping the serve drops the queue and the feed (a crash); unsettled tokens are redelivered | dropping `run` drops the in-flight calls (a crash); unsettled deliveries are redelivered (no ack was sent). A stop is not a drop: it drains (§2.1) |
| **Parking and recovery** | the hub must keep each parked delivery's token and settle it later through a separate handle | a parked delivery's call simply has not returned: no separate settle handle; its slot stays counted |
| **Request/response** | split across two calls | one call: the answer is the ack (what the owner values) |

**Can a push sink answer "park"?** Yes, by not returning yet: the
delivery stays unsettled, its slot counted, until its turn is handled
(16.4). No separate settle handle is needed. The one cost: a parked call
holds a transport slot, so a stream with many ahead-deliveries can fill
the credit while its fill runs; the fill itself runs in the first
parked call's slot (16.4), so the credit bounds the work, and the other
streams go on in the remaining slots.

### 16.4 One fill for catch-up and recovery

The owner's requirement: catch-up and recovery take the arrived
ahead-deliveries and the stream's mark, and present one ordered series
of handle calls: `mark..k` filled from the recovery source, then the
arrived items, merged in sequence order, without duplicates.

```rust
/// One stream's fill: the arrived deliveries ahead of its mark, waiting,
/// and the source of what lies between.
struct Fill {
    mark: u64,
    /// Arrived ahead of the mark, by sequence: each its body and the
    /// waiter its `deliver` call awaits (its settlement).
    waiting: BTreeMap<u64, Vec<(Body, Waiter<Settle>)>>,
    /// A call is driving the fill.
    driving: bool,
}

/// The ordered series to hand: from `mark`, each sequence's body from a
/// waiting delivery if one arrived, else from `recover` in batches of at
/// most `batch`, lazily; ends at the last waiting sequence, or at a miss.
fn fill<'a, R: Recover>(stream: &'a Cover, mark: u64, waiting: &'a Mutex<Fill>,
                        recover: &'a R, batch: usize)
    -> impl Stream<Item = Result<Next, R::Error>> + 'a;

enum Next { Hand { sequence: u64, body: Body, from: Source },  // Source::Arrived | Source::Recovered
            Missing { sequence: u64 } }
```

Step by step, in the push shape:

1. **A delivery arrives** for `(stream, k)`: its `deliver` call enters
   the stream's lane. `k < mark`: answered `Handled` at once (a
   duplicate). Otherwise it joins `waiting` at `k`.
2. **One driver.** If no call is driving the lane's fill, this call drives
   it; any other delivery of the stream arriving meanwhile only joins
   `waiting` and awaits its waiter: never a second fill. The lane owns its
   fill, which fits one in flight per stream.
3. **The driver walks the series** (`fill`): at each sequence from the
   mark, an arrived body if one waits there (the transport's copy, and
   any duplicates of it, settled together), else the next batch from
   `Recover` (`recover(stream, s, min(next waiting, s + batch), batch)`),
   held in memory one batch at a time. Each item is handed the same way,
   one handle call, its attempt the transport's count for an arrived
   item, else the hub's.
4. **After each item** the mark moves (its position written). The
   arrived deliveries at that sequence are settled through their waiters
   (`Handled`, or `DeadLettered`), and their calls return, freeing their
   slots.
5. **When the driver's own sequence is handled**, its call returns its
   settlement; if deliveries still wait ahead, the lowest waiting call
   becomes the driver.
6. **A miss** (the source has no sequence `s`): the series stops at `s`.
   The stream holds, `s` is never skipped. Every waiting call is answered
   `Held { after }` (its delivery redelivered later; the fill starts again
   then), its attempt counted; at the cap each is answered `DeadLettered`,
   its letter naming `s`, and the stream stays held.
7. **A held item** (its handler answered held): as a miss, from that
   sequence.
8. **The catch-up is this call** (decision 14.166): a subscription at its
   mark whose first delivery of a stream is ahead fills `mark..k` first,
      a stream with no position from sequence 0 (an edition's from its fork
   point, and from the start time where one is given,
   event-receivers.md §1 and §1.1). A start (a serve, a
   rejoin, a restart) lists no stream: the store transport, woken by a
   commit, delivers that stream from its mark; a broker's gap at the
   tail is filled when the stream's next event arrives, or at a catch-up
   an operator triggers (§15.6), or at the next start, by the restart
   cursor (item 9).
9. **The restart cursor** (the owner's amendment of decision 14.166,
   2026-12-16). Once a subscription's transport is attached, the bus
   reads the change-feed cursor saved for it, asks the store which
   streams changed since (its change feed, `Changes::changed_through`),
   and asks a catch-up (item 8, as a triggered one is placed) of each
   stream of its scope whose head is past its mark. An event committed
   before a crash and never handed is so handed at the next start, on a
   stream nothing else writes to (an alarm, an idle-close timer). The
   cursor is saved per subscription, in the operational store beside
   positions (a table of its own), and advanced only once nothing up to
   it is owed: every stream of its scope that changed since it is at or
   past its head in the subscription's marks, or was wiped by a purge and
   owes nothing (§7), checked at a quiet point
   of the serve and at a clean stop. A second crash reads a longer
   window; the marks deduplicate what it hands again. A subscription
   with no cursor (its first serve) saves the feed's position and
   catches nothing up. A cursor the feed no longer keeps (an overflow)
   is reported, never answered by listing every stream: the cursor moves
   to the feed's position, and the operator runs the diagnostic and a
   triggered catch-up ([readiness-admin.md](readiness-admin.md) §5 and
   §6). Its cost is the commits since the cursor; it is the bus's, for
   every transport (the store's own, a broker's) and either driver (§8;
   decision 14.171): a driven hub's start is the runtime's start call,
   which drives the restart read before it returns, and its quiet point
   is the end of each drive. It reads only what the store's change feed
   answers. For a projector that keeps its own position (decision
   14.172), the marks the restart read compares are its answers, the
   streams the feed names asked in one batch; the cursor stays the
   bus's, and what it hands again the projector ignores.

In the pull shape the same `Fill` runs inside the hub, but each waiting
entry holds a transport token instead of a waiter, the hub's queue holds
the deliveries `next` handed it, and each settlement is a separate
`settle(token, ..)` call. It works, but it holds events in a hub queue in
front of the handlers, and it splits each request from its answer.

### 16.5 Supporting both push and pull

The owner: push is likely the better shape, and pull must be supported
too. Four ways to have both; in every one the bound on buffering is the
credit (at most `instances` deliveries in memory, of one stream one), and
nothing is ever a second copy of the store: recovered events are read a
batch at a time as the fill walks, never accumulated.

**(a) Two transport traits, push and pull, both served by the hub.**
`PushTransport::run(opening, sink)` and `PullTransport::open -> Feed`.
- Buffering: none for push; for pull, the hub's taken-but-unhandled
  deliveries, at most the credit.
- Backpressure: push, the transport's; pull, `next` not called past the
  credit.
- Cancellation: dropping the serve; unsettled deliveries redelivered in
  both.
- Fill and parking: two code paths in the hub (a waiter per parked call
  for push, a token per parked delivery for pull), one `Fill`.
- Cost: every hub feature twice; the conformance suite twice.

**(b) One push trait; a pull transport adapted by a pump.** A
`Pumped<F: Feed>` is a `Transport` whose `run` loops: while fewer than
`credit` calls are in flight, `feed.next()`, then call `sink.deliver`
in a future of its own, and on its answer `feed.settle(token, answer)`.
- Buffering: the pump holds only the in-flight calls' tokens, at most the
  credit; `next` is not called past it. No queue.
- Backpressure: the pump's credit check before each `next`: a broker's pull
  API (JetStream pull `fetch(n)`, SQS `ReceiveMessage(max)`, Kafka `poll`)
  is asked for at most the free slots.
- Cancellation: dropping `run` drops the in-flight calls; the tokens are
  never settled, so the broker redelivers.
- Fill and parking: one path, the push one (a parked call has not
  returned; its token waits in the pump's frame).
- Cost: one adapter, written once in core, for every pull-shaped broker.

**(c) One pull trait; a push transport adapted through a bounded buffer.**
A push consumer's callbacks enqueue into a buffer of at most `credit`
entries that `next` drains; the callback waits (or the consumer pauses)
when it is full.
- Buffering: the buffer, at most the credit, plus the hub's taken
  deliveries, at most the credit again: twice the credit in memory.
- Backpressure: a full buffer pausing the push consumer; brokers whose
  push cannot pause (AMQP without prefetch, core NATS) overflow into it
  unless prefetch is set equal to the buffer.
- Cancellation: the buffer's deliveries are lost on drop and redelivered by
  the broker; a callback blocked on a full buffer must be cancelled too.
- Fill and parking: the pull path (tokens and separate settles).
- Cost: an event-carrying queue in front of the handlers, which the
  owner's earlier rule forbids, and the request split from its answer.

**(d) Demand-signalled (Reactive Streams `request(n)`).** The sink grants
the transport `n` more deliveries; the transport pushes at most that many
until granted more.
- Buffering: none beyond the granted `n`, which is the free credit.
- Backpressure: explicit demand, the sink's.
- Cancellation: `cancel()`; unsettled deliveries redelivered.
- Fill and parking: as push; demand is withheld for a slot a parked call
  holds.
- Cost: a protocol (`request`, `cancel`, `on_next`, `on_complete`) where
  (b)'s credit already is the demand: in (b) the free slots are exactly
  `request(free)`, implicit in the pump.

**Recommendation: (b).** One push-shaped `Transport` (16.2) is the hub's
only interface, and pull-shaped brokers are adapted to it once, in core, by
`Pumped<F: Feed>`, whose `Feed` is the pull shape of §14 (`next` within
credit, `settle(token, ..)`). Push brokers (AMQP `basic_consume`, a NATS push
consumer, the old `EventBus.subscribe`) implement `Transport` directly;
pull brokers (JetStream pull, SQS, Kafka's `poll`, Pub/Sub pull)
implement `PullTransport` and its `Feed`, and are pumped. The store
transport is a pull feed, pumped (16.11, 1). Buffering stays bounded by
the credit in both, the fill is one code path, and (d)'s demand is the
pump's free-slot count. **The owner chose (b).**

### 16.6 Recommendation (the shape)

**Push**: `Transport::run(opening, sink)`, `Sink::deliver(delivery) ->
Settle` (the answer is the ack), `stop` ending the run by a drain, the token gone
from `Delivery`, and the fill of 16.4 in the hub's lanes; pull-shaped
brokers supported through the pump of 16.5 (b), `Pumped<F: Feed>`. It matches every
bus angzarr had and plans, it needs no event-carrying queue in front of
the handlers, its backpressure is the transport's own, and parking is a
call that has not returned yet.

Built:

- **transport.rs**: `Transport::run` (taking the `Stop`) and `Sink`; `Delivery`
  without its token (`attempt: Option<u32>`); `PullTransport` and `Feed`
  (`next`, `settle`, `close`) as the pull shape, served only through `Pumped<P>` (a
  `Transport`). `Settle` (with `Held { after }`), `Body`, `OrderingKey`,
  `Timer` stay.
- **pump.rs**: `Pumped<P: PullTransport>`, a runtime-agnostic loop that
  asks its feed for a delivery only while a slot is free, calls the sink
  in a future of its own, and settles each by the call's answer; on the
  stop it asks for nothing more, lets the calls finish and closes the feed; a feed
  is opened per serve, so a token of an earlier serve (its epoch) is
  never settled through a later one.
- **hub.rs**: a `Sink` per subscription; each lane a mark and its fill
  (16.4) in place of the queue and parked list, the deliveries ahead of the
  mark waiting unsettled (no bound of its own: the transport's credit, §2.2);
  `serve` runs each
  subscription's `transport.run(opening, sink, stop)` until the stop fires
  and every run has drained, and reports each settlement as it comes (§2.1);
  positions (marks), attempts (Choice B), the miss hold and
  its dead letter at the cap (`Dispatch::missing`), the retry policy
  (`Hub::retrying`), `Dispatch` as before.
- **store.rs**: the existing `Feed`-shaped store transport (one in
  flight per stream, its credit gate, `Delayed` for held), its scan woken
  by the commit, wrapped by `Pumped` (16.11, 1); no push-shaped store loop
  was written.

The old adapters port as push transports: AMQP's `basic_consume` loop
(adding `basic_qos`, concurrent calls up to the credit, and acking by the
answer), Kafka's `StreamConsumer` loop (adding pause/resume, per-key
serialisation and the `Prefix` commit), NATS's `messages()` loop (adding
`max_ack_pending` and `nak`/`term`), SQS, Pub/Sub likewise; IPC's pipe
reader without its checkpoint file (the hub's marks replace it); the
channel bus as an in-process push transport for tests.

### 16.7 The hub's stores, by role, local or remote

The hub never assumes a local store. Its one `&S` today is split by role,
each injected, each local or remote on its own:

| Role | What it is | Local (code) | Remote (spec) |
|---|---|---|---|
| **event reads** | `Recover` (a stream's `from..to`, in bounded batches) and `Resolve` (the event at a sequence, for references) | `StoreRead` over the store's `EventRead` | `StoreRead` over `QueryClient: EventRead`, the `EventQueryService` client (below) |
| **positions** | each subscription's mark per stream: read (`PositionStore`, `Processed` at open) and written (`Write::positions`); a policy's outbox written with it | the store's `PositionStore` and `Outbox` | wherever the coordinator keeps its checkpoints: its own store |
| **listing and heads** | the scope's streams and each one's head: the store transport's scan of a committed stream, and the coordinator's diagnostic of behind streams on request (never a start) | `ReadStore` (`covers`, `head`) | `EventQueryService.ListStreams`, each stream with its head (`StreamHead`) |
| **wake** | what tells the bus something was committed | `CommitNotify`, `Watch` | none: the transport (a broker, the bus envelope, another coordinator's event stream, §16.10) is the wake |

```rust
pub struct Hub<'h, T: Transport, P /* positions */, D: Dispatch, R /* reads */ = StoreRead<'h, P>> { .. }
impl<'h, T, P, D, R: Recover + Resolve> Hub<'h, T, P, D, R> {
    pub fn new(transport: T, store: &'h P, dispatch: D) -> Hub<'h, T, P, D>;   // reads from the same store
    pub fn reading(transport: T, positions: &'h P, dispatch: D, reads: R) -> Self;
}
```

Valid combinations: **embedded**, all local (the one store holds events,
positions and the outbox; the store transport scans it and its commits
wake it); **the distributed coordinator**, reads remote over gRPC
(`QueryClient`), positions and its outbox in its own store, a broker
transport as the wake; **a broker transport beside a local store** (a
coordinator co-located with its event store), reads local, positions
local, wake from the broker. Not valid: a store transport over a remote
store (it needs the local commit wake and a one-moment read unit), and
positions anywhere the policy's outbox cannot be written in the same
transaction (§5).

**The remote reads reuse the read store's gRPC** (spec; code later), no
new protocol: `EventQueryService` (angzarr-project's
`proto/io/angzarr/transport/distributed/v1/query.proto`), served in core
by `angzarr-coordinator-grpc` (`edge.rs`, `query.rs`), its tonic client
`event_query_service_client::EventQueryServiceClient` generated in
`angzarr-proto-transport-distributed` (used only by tests so far). The
adapters are thin:

- **Recover** `from..to`: `GetEvents(Query { cover, selection: range:
  SequenceRange { lower: from, upper: Some(min(to, from + batch)) } })`,
  its stream of books read as it comes.
- **Resolve** `s`: `GetEventBook(Query { cover, selection: sequences:
  SequenceSet { values: [s] } })`.
- **Listing and heads** (the diagnostic of behind streams and a
  triggered catch-up, on request only; decision 14.166):
  `ListStreams(ListStreamsRequest { aggregate })` per source aggregate,
  each `StreamHead` the stream's cover and `next_sequence`, answered
  without reading events.

**The seam: `EventRead` over the client, recommended.** angzarr-ports'
`EventRead` (`read(stream, from, to)`, `head(stream)`, `covers(aggregate)`)
is exactly those three calls, and `StoreRead<S: EventRead>` already makes
`Recover` and `Resolve` of any `EventRead`. So one `QueryClient:
EventRead` adapter serves event reads, listing and heads at once, and the
hub needs no second recovery type. Not a `ReadStore`: its read unit
promises every read sees one moment, which a sequence of RPCs cannot;
the store transport needs that, the hub does not. Not `PositionStore` or
`Outbox`: positions are the coordinator's, in its own store.

Its gRPC statuses map to the hold and miss rules:

| `GetEvents` / `GetEventBook` answer | Means | The hub |
|---|---|---|
| `OK`, every sequence asked | recovered | handed in order |
| `OK`, fewer than asked, or a sequence absent inside the range | a miss at the first absent sequence | held; at the cap dead-lettered, naming it (§15.5) |
| `NOT_FOUND` (an unknown edition, a stream that does not exist) | a definite miss | as above |
| `UNAVAILABLE`, `DEADLINE_EXCEEDED`, `RESOURCE_EXHAUSTED`, a dropped stream or connection | not known | held with its delay; never counted as a miss, never a skip |
| `INVALID_ARGUMENT`, `PERMISSION_DENIED`, any other | the deployment's or the client's bug | held and reported; past the cap the subscription stops with the error (an alert, not a dead letter) |

The conformance kit runs with a recovery source separate from the
position store: its `Harness` gives the bus's reads and its positions
apart (the reference run puts the events in one in-memory store and the
positions in another, and recovers through a `Recover` over the first),
so a hub that reads positions where it should recover, or the reverse,
fails the ordering checks.

### 16.8 The rule: business logic sees a stream of events

All of this is hidden from business logic, which gets a stream of
events. Business handlers (projectors, policies, Cherenkov's runner) see
only their events, in stream order, through angzarr's component contracts
(angzarr-router's `ProjectorHandler` and `PolicyComponent`, and the
generated interfaces: `ProjectRequest { events }`, `ReactRequest {
trigger }`, `RefusedCommand`). They never see transports, tokens or
settlement; recovery or fill, or whether an event was pushed, pulled or
recovered; positions, marks, credit, attempts or retry delays; the gRPC
store client, or any store; or which driver runs the hub and which
transport feeds it (§8). The handler's answer (handled, or an error
classed retryable or a bug, by its status, as today) is the only thing
that flows back; the hub and the dispatch turn it into a settlement.

Checked against the code (core 099ef5ae, angzarr-embedded 8698576):

- `Item { stream, sequence, attempt, last, page }` is the hub-to-dispatch
  type, framework side. The embedded dispatch builds the business request
  from `stream` and `page` alone (`project_request` gives
  `ProjectRequest { events }`, the same book an inline projector gets;
  `react_served` gives `ReactRequest { trigger }`, as an inline policy's
  step does). `attempt` and `last` reach the dispatch only, where the
  retry policy uses them (`last`: dead-letter instead of holding); they
  are never in a request. Nothing of transport origin leaks.
- A coordinator's gRPC dispatch would call `ProjectorService.Project` and
  `PolicyService.React` with the same messages: a handler cannot tell
  whether it runs inline, on the in-process bus, or under a distributed
  coordinator. `Item.attempt` and `Item.last` stay framework-only.
- A compile-and-run check exists: angzarr-embedded's bus tests run one
  `Policy` type (`Bookkeeping`) inline in one test and on the bus in
  another, and one `ProjectorHandler` (`Worker`) registered inline and
  subscribed on the bus, unchanged
  (`a_policy_moved_from_inline_to_the_bus_keeps_its_place`,
  `a_policy_on_the_bus_steps_as_an_inline_one_and_resume_leaves_it_alone`).
  Proposed for the conformance suite: a check that the request a sink is
  handed carries only the event (the suite's `Sink` gets a `Delivery`
  of stream and sequence today; it would get the business request shape,
  and assert no field beyond it).

### 16.9 Recovery is a stream

Recovery is stream-shaped end to end, not batches: a gap of a million
events holds only what is in flight.

```rust
pub trait Recover: MaybeSend + MaybeSync {
    type Error: MaybeSend;
    type Pages<'a>: Pages<Error = Self::Error> + 'a where Self: 'a;
    /// `stream`'s events from `from` on, before `to`, in sequence order,
    /// read lazily: the next one is read when it is asked for
    /// (`Pages::next`, a stream without a `Stream` dependency).
    fn recover<'a>(&'a self, stream: &'a Cover, from: u64, to: u64) -> Self::Pages<'a>;
}
```

- **The fill pulls** the next recovered item only when it is ready to hand
  it (16.4, step 3): one item in memory, the one in its handler; the
  `limit` and the hub's recovery batch go from the trait.
- **Backpressure is the stream's own**: HTTP/2 flow control on
  `GetEvents` (server streaming, a `SequenceRange { lower: from, upper:
  Some(to) }`); a cursor or paged read for the local store
  (`StoreRead` reads a page of `EventRead::read(stream, s, Some(min(to, s +
  page)))` at a time, its page size an implementation detail).
- **Gaps inside the stream**: a stream that ends before `to`, or skips a
  sequence, is a miss at the first absent sequence (the hold rule, §15.5).
  An error mid-stream (`UNAVAILABLE`, a dropped connection) is a hold with
  its delay; the fill resumes by reopening the range **from the mark**,
  never from the original `from`, so what was handed is not handed again.
- **Cancellation**: dropping the stream cancels the call (tonic cancels the
  RPC when its response stream is dropped; the local read holds nothing
  between pages), so a fill stopped by shutdown or by its subscription
  going away leaks nothing.
- **Big events**: `GetEvents` already chunks its books (angzarr-reads'
  `Limits`: at most 1000 pages and 3 MiB a book, under a transport's 4 MiB
  message; a page larger than that travels alone, in a book of its own).
  A single page over the gRPC message limit is the claim check's: the
  distributed design carries an oversized payload as a `ClaimCheck`
  resolved before anything sees the book (distributed-transport.md §4),
  so the recovery stream yields either the page or a reference the
  hub's `Resolve` turns into it (through the payload store). Nothing else
  is chunked below a page.
- **`Resolve`** stays a single call (one event).
- **The store transport's scan** reads no ranges (it lists streams and
  heads, and delivers references), so it is unchanged; the hub's reads of
  each referenced event are single reads. Its initial catch-up of a long
  backlog is the store transport delivering from the mark, one event of a
  stream at a time, which already holds only what is in flight.

**Built** (amending §15's): `Recover::recover` returns its `Pages`;
`StoreRead` pages its reads inside them (64 a page); the hub's fill
consumes them lazily, and an error mid-way holds the stream's waiting
deliveries with their delay, the fill reopening from the mark when they
come again, so nothing is handed twice; the conformance suite recovers a
gap of 150 events within a credit of two.

### 16.10 Direct send, and republishing from a point

Two more ways for missing events to reach a hub. Both are specification;
the direct send's proto is in the Backlog (below), the republish's is
`stream_admin.proto` (decision 14.167).

**A hub may be fed by another coordinator's stream** (decision 14.186).
There is one feed path for every handler, local or remote: a handler
whose source aggregates a coordinator elsewhere holds is run by a hub in
its own process, whose transport is that coordinator's
`EventStreamService.Subscribe`. Everything else is the hub's as for any
transport: the delivery path of [event-receivers.md](event-receivers.md)
§2, positions, failures, dead letters, the start time.

- **Whose what.** The runner's process owns the handler: its hub, its
  positions, its outputs not yet delivered, its dead letters, in the
  runner's own store. It gets events from the bus as any other component
  does, and sends its outputs back to the source's coordinator, or any
  other destination's, as facts and commands through Record and Handle.
- **The stream is a wake with its event, not a settlement.** Subscribe
  has no acknowledgement (§16.11, 6): what the runner handled is its own
  position's to say. A dropped stream is opened again from the runner's
  positions.
- **Gaps only.** The hub reads the other coordinator (`Recover`, over
  `GetEvents`, §16.7) only for the events between its position and one
  that arrived. An arrived event that continues the position is handed
  as it came, with no read.
- **No process manager.** A process manager's subscription of a remote
  source is refused at registration, ANGZARR_REASON_REMOTE_SOURCE, as is
  any handler's whose host gives it no stream from the coordinator that
  holds its source ([reason-keys.md](reason-keys.md) §9.5).
- Not a feed of its own for remote handlers, because the two would drift:
  each guarantee above would have to be built and proved twice.

What client-facing use of `Subscribe` keeps is a Backlog question,
answered from what uses it.

**1. Direct send (a send the source starts).** For a source to push to a
hub that did not ask (an operator's repair, a coordinator sending a late
consumer what it missed), the consumer's coordinator would need an
intake that takes a stream of events for a named subscription and
answers each one's settlement; `ProjectorCoordinatorService.HandleAsync`
and `PolicyCoordinatorService.Execute` take books but answer none. Its
pages would enter the hub as arrived deliveries of a push transport, so
the fill applies them in order, drops what is below the mark, recovers
what lies before them, and holds on a miss. Spec; its proto is Backlog.

**2. Republish from a point, to all consumers: decided (a), on the
aggregate's coordinator.** An operation of the aggregate's coordinator
(the aggregate's owner), generalising its post-persist publish (what it
publishes after each append) to a range: re-publish stream X (a set of
streams, or an aggregate, an edition) from sequence `s` (to `t`, or the head)
onto the bus, so every subscription receives those events again as
ordinary deliveries. Safe by construction: each hub settles what is below
its mark without its handler and fills what it was missing. For an
operator's repair after a broker lost messages, a consumer joining late on
a broker with short retention, or a restored store. Streamed a stream at a
time through the reads engine, within the bus's publish credit, its
progress reported per stream so a cancelled republish resumes; operator
or framework identity only, audited. Its RPC is
`StreamAdminService.Republish` (decision 14.167; [admin.md](admin.md)
§5), served by the aggregate's coordinator on its admin address beside
the other admin services, never on `CommandHandlerCoordinatorService`'s
address beside commands.

**angzarr-embedded's twin** is its internal admin API's republish
([admin.md](admin.md) §3 and §5), having each subscription's store
transport deliver its scope's streams again from `from`; in process it
is a no-op unless a position was lost or rewound. Not built (it is not
trivial: the store transport delivers from the stored mark, so a
republish would need a transport cursor below it).

**Prior art: core's `GapFiller`** (removed at 9193c819,
`src/services/gap_fill/filler.rs`): handler-relative completion of a
pushed `EventBook` against the handler's checkpoint per (aggregate, root),
reading what it lacked from an `EventSource`, either `LocalEventSource`
(the event book repository) or `RemoteEventSource` (the query service
over gRPC). It is `Recover` and its two placements (16.7's local and
remote reads) in an earlier form: the hub's fill completes from the mark
as `fill_if_needed` did, and `update_checkpoint` is the hub's mark.

### 16.11 Prior art, and what it changes

A survey of how others solved push and pull behind one consumer
(Axon, EventStoreDB/KurrentDB, Reactive Streams and Alpakka, the Rust
broker crates, Watermill, Benthos, NATS JetStream, Marten, Ecotone,
Eventuous, Elixir EventStore, Propulsion, Kafka Streams, Pub/Sub; its
findings marked verified, inferred or from memory) was made for this
decision; its findings are folded in here. What
it confirms:

- **(b) is the common shape.** Watermill's Router is a generic pump turning
  pull-ish subscriber channels into push calls whose return is the
  settlement; Pub/Sub's client is push to the user over pull on the wire;
  Propulsion is push into handlers with per-stream positions and hold on a
  gap. Pull is the canonical primitive for anything with a position (Axon
  streaming, ESDB catch-up, NATS pull, rdkafka, SQS, Benthos), and push
  sources become demand-driven through a bounded window (AMQP prefetch,
  NATS `MaxAckPending`, Reactive Streams `request(n)`). A pump is a
  semaphore of permits, not a Reactive Streams implementation.
- **The settlement verbs converge** on ack, redeliver after a delay, and
  terminal (NATS `Nak(d)`/`Term`, SQS visibility, ESDB `Retry`/`Park`), our
  `Handled`, `Held { after }`, `DeadLettered`.
- **Holding on a gap is safe here and not for others.** Axon and Marten
  give gaps up by timeout because a global sequence has dead numbers;
  angzarr's per-stream sequences are dense (assigned under optimistic
  concurrency), so a gap is always a missing delivery, never a missing
  event, and one store read resolves it. No gap timeout enters the hub;
  the only skip is an explicit dead letter.

What it changes in this note:

1. **The store transport is pull plus a doorbell** (Axon's
   `setOnAvailableCallback`): a `Feed` that reads from its position and is
   woken by `CommitNotify`, served through the pump like any pull broker.
   So the store's transport is the existing `Feed`-shaped one, pumped, and
   no push-shaped store loop is written (16.6 amended below).
2. **Ahead deliveries are hints and settlement obligations, never data the
   hub depends on** (Propulsion, Elixir EventStore). The fill reads the
   store's canonical copy where it reads a range anyway, and uses an
   arrived body only where no read is under way; the arrived delivery is
   then only settled.
3. **Bound the ahead deliveries, and overflow to the broker.** *Revised
   (stage 2): the credit bounds them and none overflows.* At most `K` ahead
   deliveries held per stream; one beyond that was answered `Held { after
   }` at once, leaving the broker as the buffer. Dropped: a hold handed back
   is a redelivery the broker counts, with no handler having failed (§2.2),
   so the deliveries ahead stay unsettled under the transport's credit (a
   broker's prefetch), and a long gap ties up prefetch slots.
4. **Never acknowledge an ahead delivery before its sequence is at or below
   the durable mark**: acked early and then crashed, the broker forgets it,
   and nothing wakes the stream (a lost wakeup). The fill's rule (settle
   once the mark passes) already keeps this; it is stated as a rule.
5. **A hold's delay stays below the broker's delivery limit**
   (`MaxDeliver`, `maxReceiveCount`, ESDB `maxRetryCount`), so a stream
   merely blocked is not dead-lettered by the broker's policy instead of
   the hub's.
6. **gRPC `Subscribe` has no in-band ack**: an ESDB-style catch-up, it
   cannot settle a delivery. A hub fed by it (16.10) is woken and
   handed events by it, and keeps by its own positions what is handled.
7. **Settle handles carry their subscription's epoch** (Eventuous's
   resubscribe race): a settlement from an earlier serve is a no-op.
8. **The pump's permits set the broker's window**: NATS `MaxAckPending`,
   AMQP prefetch at least the permit count, or deliveries stall on the
   broker.
9. **Push transports start only when attached to a live sink** (NATS push
   consumers deliver to nobody otherwise).

**16.6 amended, and decided.** (b), with the store transport a `Feed`
(pull plus its commit doorbell) and pumped, the ahead deliveries bounded by
the credit alone (revised, §2.2: no `AHEAD`, no overflow nack), the canonical
store copy preferred in a fill, and the epoch on settle handles (a feed
per serve). Amendments 1 to 4 and 7 are built; 5, 8 and 9 are rules for
the broker adapters (spec).

## 17. Positions are a subscription's choice: durable, or ephemeral

A subscription's **position** (the record of what its handler has handled:
one mark per stream, every sequence below it handled; the receipt the bus
keeps for each handled event) lives where the subscription says. The hub
asks a tracker for three things: a stream's mark on its first delivery
(`load`), the mark after a handler answers (`record`), and whether the
mark can be committed in the same write as a policy's outputs
(`atomic_with_outputs`).

```rust
pub trait Positions: MaybeSend + MaybeSync {
    fn atomic_with_outputs(&self) -> bool;  // a policy may be served only if true
    fn resumes(&self) -> bool;              // outlives the serve, in the store the transport reads
    fn begin(&self) {}                      // a serve begins: a tracker that does not outlive it empties
    fn load<'a>(&'a self, name: &'a str, stream: &'a Cover) -> BoxFuture<'a, Result<u64, StoreError>>;
    fn record<'a>(&'a self, name: &'a str, stream: &'a Cover, mark: u64) -> BoxFuture<'a, Result<(), StoreError>>;
}

impl<P> Subscription<P, Q> {
    pub fn positions(self, tracker: Arc<dyn Positions>) -> Self;  // its own tracker
    pub fn ephemeral(self) -> Self;                               // MemoryPositions
}
```

- **Chosen per subscription, at run time.** A subscription with no tracker
  of its own uses the hub's store (`DurablePositions`, the store's
  `PositionStore`/`Processed`: today's behaviour); `Subscription::ephemeral()`
  gives it `MemoryPositions`. One `Bus` serves both side by side.
- **Dispatch: a trait object** (`Arc<dyn Positions>`), not a type parameter
  of the hub (which would fix one kind for the whole bus) and not an enum
  of known kinds (which would need the hub changed for each new one). Its
  futures are boxed: one allocation per first delivery of a stream and per
  handled event, beside the store read each already makes. A coordinator-
  held durable tracker, a remote one, or a broker's committed offsets
  implement the trait and change nothing in the hub.
- **Durable** (`DurablePositions`): the event store's position records,
  under the subscription's name, outliving the process; `resumes` and
  `atomic_with_outputs` are true. The coordinator's `Processed` is the same
  record (decision 14.68): its tracker is `DurablePositions` over the
  coordinator's store, and its outbox (§5) is what makes a policy's
  position atomic with its outputs; the two are one implementation, not two.
- **Ephemeral** (`MemoryPositions`): in the process, empty at the start of
  every serve. Nothing is written to any store (no `Write::positions`, no row
  under the name), and the transport is told not to resume
  (`Opening::resume` false), so it starts every stream at sequence 0 even
  if rows exist under the name. Everything else is a durable projector's:
  one mark per stream, the fill, dedup, credit, retry and dead letters.
- **Projectors only.** A policy's position must commit atomically with its
  outputs (§5), which a position in memory cannot: `subscribe` refuses a
  policy whose tracker is not `atomic_with_outputs`
  (`Dispatch::non_atomic_policy`), under
  `ANGZARR_REASON_POSITIONS_NOT_ATOMIC` (decision 14.157), the runtime not
  started with it.
- **Delivery is at least once, and the whole history again after a
  restart**, so an ephemeral projector's handler must be idempotent. Its
  use: a read model rebuilt in memory by every process (ctxloom's
  `PendingModel`), which a shared durable name would starve (a second
  process marks an event handled before the first sees it) and a per-process
  durable name would litter (`PositionStore` has no delete).
- **From the start, not the head.** An ephemeral subscription replays from
  sequence 0, which is what a rebuilt read model needs; starting at the
  head (only what is committed from now on) is a different subscription
  (Kafka `auto.offset.reset=latest`, JetStream `DeliverNew`), recommended
  only for a handler that wants no history, and not built here.

**Distributed parity.** The semantics are a broker's own, so this is not an
embedded-only feature:

| Broker | An ephemeral subscription is |
|---|---|
| Kafka | a consumer with no committed offsets (`enable.auto.commit=false`, `auto.offset.reset=earliest`), a group id per instance; the hub's mark is the only position |
| NATS JetStream | an ephemeral consumer (no durable name), `DeliverAll`, removed by the server when its subscriber goes |
| AMQP | an exclusive auto-delete queue, declared per serve, replaying from the store (the hub's recovery fills it from the start) |
| the coordinator | `MemoryPositions` in the coordinator, a projector subscribed ephemeral |

A transport whose broker holds the cursor (Kafka offsets, a JetStream
durable) reads it only when the tracker `resumes`; an ephemeral
subscription's `Opening::resume` is false, so it starts at the beginning
whatever the broker holds.

**A projector's own** (decision 14.172; projectors.md §7). A projector
declaring `keeps_position` is its own tracker: `load` asks it
(`ProjectorService.Positions`), its marks are its `ListPositions`, and
`record` writes nothing, the projector having committed its position
with its view; not atomic with outputs, so projectors only. The hub
carries a stream's walk within a serve from the answer it was given and
asks again at the next serve: the walk is the serve's memory, never
written, and a projector that clears itself does so at a deployment, so
a restart, whose serve asks.

**Conformance.** `contract::positions` (`positions_contract!`) holds any
tracker to: a stream starts at 0 and holds what is recorded; marks are per
subscription and per stream; 0 forgets; a restart resumes where `resumes`
says and starts over where it does not; `begin` empties a tracker that does
not outlive the serve; only a tracker in the store is atomic with outputs.
The bus suite adds, for an ephemeral projector: it starts at 0 each serve
and stores no row (and a new bus is handed the history again), an ephemeral
policy is refused, out-of-order deliveries are recovered, failures are held
and dead-lettered as a durable one's, and one bus serves a durable and an
ephemeral projector side by side. The existing checks run unchanged against
the durable path.

## Backlog (distributed)

Parked by the owner; no further design here.

- **`EventStreamService.Subscribe`'s client-facing use: keep or narrow**
  (a hub may be fed by it, 16.10); decided from what uses it.
- **Client-facing and internal gRPC, split**: the existing inventory
  stands as is, not extended.
- **`HandleAsync`'s wording**, as a nudge (enqueue and return), not a
  delivery with a settlement.
- **The direct-send intake's proto** (16.10, 1).
- **The gRPC `EventRead` adapter** over `EventQueryServiceClient` (16.7)
  and **the broker adapters** (Kafka, AMQP, JetStream, SQS, Pub/Sub: §14,
  §15.10, 16.11's rules 5, 8, 9).
