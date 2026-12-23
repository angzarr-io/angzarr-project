# The bus interface: subscriptions served from a stream store

**Status:** the owner's design; §14 to §16 are the transport layer's; §2.3 is decision 14.159 (the owner's ruling, 2026-12-14), its admin service decision 14.162; §6's failure setting, and §6.1's suspension, are decision 14.163; §2.1's rejoin of a dead serve, §2.3's surface beside the runtime's readiness and §6.1's operational state are decision 14.164; §6's halt that clears itself is decision 14.165, the halt read from the park marks alone decision 14.176; the catch-up on an arriving event (§16.4), no catch-up at a start, and §2.3 without BEHIND are decision 14.166; §5's composition, direct or through a message outbox, is decision 14.194; no giving up by default (§2.2, §6), decision 14.195; an event waiting until it is handled (§6), decision 14.197; one way of running, the bus and its transports, and §8's attachments, decision 14.198; the waiting mark, the start and the normal stop, decision 14.199; a subscription live only (§8, §16.10), decision 14.202; §6.1's RPCs and §16.10's republish RPC are decision 14.167 ([admin.md](admin.md)). §3's park mark, §6's PARK held in the position store and its dropped events, and the park of a failure found while a message outbox sends are decision 14.168 ([event-receivers.md](event-receivers.md), the coordinator every event receiver shares). The trait is `angzarr_bus::Bus` in angzarr core's `crates/angzarr-bus`, its conformance suite `angzarr_bus::contract` (feature `contract`); the first implementation is angzarr-embedded's `Bus`. The distributed coordinator's implementation is §9's sketch, not built. The handler contracts it serves are unchanged: `ProjectorService.Project` (docs/design/projectors.md) and `PolicyService.React`/`HandleRefusal` (docs/design/policies.md).

A bus serves **subscriptions**: each is a named handler, the streams it reads,
and how much of them it may have in flight. The bus reads every owed event
from the store, hands it to one of the subscription's instances, and records
the subscription's position once the instance answers. There is ONE interface,
so the in-process bus over the event store and the distributed bus stand in
for each other: an application written against the trait runs on either, and
its host picks which, and what wraps it, by composition (§8).

What this document fixes, for every implementation: the two handler kinds
(§1), the subscription (§2) and its readiness (§2.3), positions (§3), delivery
(§4), the taking of a handler's outputs (§5), failures (§6), purged streams
(§7), and what a host attaches and wraps (§8).

## 1. Two handler kinds

- **A projector subscription** serves a sink. Its answer is "handled" or
  a failure, nothing else: the bus routes nothing. Its instances may have
  side effects, recording through a runtime (angzarr-embedded's
  `Kernel::handle`) among them, each with its own identity: a runner that
  records one fact per run of a work item, each fact's external id
  derived from its cause, so a redelivery records nothing twice. The bus
  neither sees nor routes what a sink records.
- **A policy subscription** serves a policy (`PolicyService`: React, and
  HandleRefusal for its refused commands). Its answer is outputs, commands or
  facts addressed to target streams, and the bus routes them: it addresses,
  stamps and checks each one, derives its command id, takes it, and then moves
  the policy's position (§5). Routing is done in one place per transport:
  angzarr-embedded's kernel in process (its `check_outputs` and
  `ids::policy_command_id`, the one copy), the policy coordinator distributed,
  sending through the destination's `Handle` or `Record`
  (docs/design/distributed-transport.md §2).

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
    Failed(&'a Failed),                     // // with what became of it: held, or dead-lettered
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
- **Credit: instances.** At most `instances` items of the subscription are in
  its handler at once, and **one of a stream**, always: a stream's events are
  handled one at a time, in order, for projectors and policies alike.
  Subscriptions scale by streams, not by events of one stream; work items that
  should run side by side are streams of their own (§12 says why).
- **Positions** are kept where the subscription says (§17): the hub's
  store by default, memory for an ephemeral projector.
- **Acknowledgement** is the handler's answer: the bus records the
  position only after it (projectors.md §4: "never mark as done until
  business logic responds with an affirmative").
- **Two layers.** `Bus` is the application's interface. Under it a
  `Transport` carries each subscription's deliveries and takes their
  settlements back (§14); `Hub` is the one generic bus over any transport,
  its handlers reached through a `Dispatch` (the kernel in
  angzarr-embedded, the component clients in a coordinator).
- **The bus decides; a transport moves events** (decision 14.198). The
  bus decides who wants an event, holds the positions and each stream's
  order, drops repeats, fills gaps from the store, holds, pauses and
  retries, and says how much runs at once. A transport is the bus's
  driver: it connects, reads and writes bytes (their serialization
  included), and hands the bus what it carried. It is answered one of two
  things for each event, and decides nothing:

  ```text
  done           the bus has taken the event and is responsible for it:
                 the position is past it, or its stream's waiting mark is
                 saved (event-receivers.md §1.2).
  again later    the bus could take no responsibility for it, chiefly
                 because the handler's store cannot be written: carry it
                 again after the delay given.
  ```

  An event arriving for a stream whose step is running is answered after that
  step: done if the position passed it or the waiting mark still stands, and
  otherwise once it has been handled itself. So a stream that is stuck keeps
  nothing unanswered at the transport, and blocks no other stream there. The
  bus takes an event off its transport as it comes, never letting a busy
  handler slow the transport: per handler it keeps one entry per stream with
  work, the highest sequence it has heard of, and reads the rest from the
  store.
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
2. *Settle what is in flight.* Every call in progress finishes: the handler
   answers, the hub writes the position, or the waiting mark, and only then
   answers the transport, so what a close later requeues is exactly what was
   not recorded. This is where the brokers differ and the contract is the
   strictest of them: a RabbitMQ channel closed with deliveries unacknowledged
   requeues them ([confirms](https://www.rabbitmq.com/docs/confirms)), a
   JetStream drain processes what it already holds before it closes
   ([drain](https://docs.nats.io/using-nats/developer/receiving/drain)), a
   Kafka commit is made for what was processed, an SQS message not deleted is
   visible again after its timeout ([visibility
   timeout](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-visibility-timeout.html)).
   A handler that never answers holds the drain, which is the caller's to
   bound with a deadline and then drop (a crash).
3. *Close.* `Feed::close` (a pull feed) or the end of `Transport::run` (a
   push one), by the broker's graceful path: RabbitMQ closes its channel
   after the cancel, Kafka commits and closes, JetStream completes the
   drain, SQS has nothing to release.
4. *Return the totals.*

**A normal stop of the runtime** (decision 14.199) finishes what it can.
The host gives a time, and zero is allowed. In this order:

1. No more calls from outside are taken; the event handlers' own commands
   and facts still are.
2. The event handlers go on with what is queued, and with what that causes,
   until nothing is left or the time is up. A held stream is tried again
   on its usual delay.
3. Then each step running finishes, the handlers stop, and the aggregates
   after them. Last, every stream still waiting its turn, an event
   committed meanwhile included, is given the waiting mark "unfinished"
   (event-receivers.md §1.2), before the stores close: the next start
   carries on with it. A transport is answered "done" for such an event
   only after the mark is saved.
4. The host is told what is left, and warned: each handler, each of its
   streams waiting, from which position to which head, why if it was held,
   and whether its mark could be saved. An unsaved one is lost to the
   start, and waits for the stream's next event or an operator's
   catch-up.

A crash is no stop: what was queued and had not failed has no mark. It is
handled at its stream's next event, or when an operator asks for a catch-up
(§16.4): an accepted cost, in exchange for writing nothing in normal running.
A purged or ended stream has no next event: §7 says what that asks of an
operator.

A stop fired before the serve begins delivers nothing: every transport returns
at once (a pull transport opens no feed). **Dropping the future is a crash,
not a stop**: nothing is drained or closed; the next serve is handed again
what the transport never settled, carries on with the streams left marked
(event-receivers.md §1.2), and catches any other stream up from its stored
position when an event of it arrives (§16.4). An error the bus cannot go on
after (a subscription that cannot be opened, a transport that fails) ends the
serve at once with nothing drained, the same crash. A store that fails inside
a delivery is not one: §2.2.

**A dead serve rejoins** (decision 14.164; [health.md](health.md) §6). A serve
the bus ended on a failure is started again by the runtime that started it
(angzarr-embedded's App, the distributed coordinator), on gRPC's connection
backoff (1 s initial, 1.6 multiplier, 0.2 jitter, at most 120 s; the host's to
override, waited out on the host's timer), reset once the rejoined serve
receives its first message; never by the host's code, and never by restarting
the process. Meanwhile the handlers it served report no condition for it,
unless they run in another process than their source's coordinator (§2.3,
DISCONNECTED), and the runtime's readiness stays SERVING: the broker coming
back mends it, not a drain. Each failure is reported to the host's `report`,
logged and counted (`angzarr.serve_failed`), never discarded. The rejoined
serve goes on with the streams left marked (event-receivers.md §1.2) and looks
for nothing else: any other stream is caught up from its stored position when
an event of it arrives (§16.4), as on any serve.

**No new delivery while the store is unwritable.** While the runtime's
`RUNTIME_CONDITION_UNWRITABLE` holds ([health.md](health.md) §4), every serve
takes no new delivery (step 1 above, without closing), and hands none it
holds: nothing it took could be recorded. It takes deliveries again when the
condition clears.

**Reports.** `report` is called as each delivery settles, one call at a time
from whichever task settled it, never batched and never at a quiet moment:
`Handled` once the position is recorded (so a callback that fires the
`StopHandle` leaves it durable), `Failed` with what became of it (held, or
dead-lettered: §6). The totals returned are the sum of what was reported, in
the order it was. A broker has no "batch ended" event to give a bus, so none
is invented.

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
mark is saved (the failure's code; at a stop, "unfinished"), its waiting
deliveries are answered "done", and the failure is reported: the bus goes on
trying from the store by itself. Only if the mark cannot be saved are they
answered "again later", with the retry policy's first delay: the broker would
redeliver anyway, so the attempt it counts is the one cost accepted. A
transport that declares no wait is retried until the serve is stopped. A long
gap ties up prefetch slots while it is filled; that is the accepted cost of
not nacking.

**A predecessor the authoritative store lacks is a loss**, not a delay: the
fill stops at it and the stream is held (§15.5), with no grace period. Only a
read that fails is retried in place; a read that answers "none" is the miss.

**A handler's failure is the bus's to retry, never the transport's**
(decisions 14.195 and 14.198). The transport has been answered "done": the
stream's waiting mark is saved, and the bus tries the step again itself,
from the store. The delays are one curve, the same wherever the runtime
waits for something to mend: 1 s at first, multiplied by 1.6, at most
120 s, a fifth of each taken off at random, the host's to override. There
is no limit on how long: a failure worth retrying is one something outside
may mend, and giving up is losing an event. The host may set one, in
seconds ([command-handling.md](command-handling.md) §3), past which the
failure follows the handler's failure setting (§6). An alert is raised
once, when the wait begins.

### 2.3 Degraded, undelivered, halted, suspended, disconnected

Decisions 14.159, 14.161, 14.166 and 14.203. A host needs more than "serving": a
projector with one stream stopped at a failure serves a read model that is
current but incomplete, and must not look healthy. So every event handler (a
projector, a policy, a process manager, a reactor) reports a readiness of its
own: the set of the conditions that hold for it, each independent of the
others.

```text
  DEGRADED     at least one letter it failed on as the receiver is
               unreplayed; or one of its streams is held (below); or a
               message it sent waits in a message outbox after a failed
               attempt (§5).
  UNDELIVERED  at least one letter for a command or fact it sent, which
               its destination did not take, is unreplayed.
  HALTED       the handler is halted (§6), every stream of it stopped
               while its park marks call for the halt; never alone:
               DEGRADED beside it.
  SUSPENDED    an operator suspended it at a stream or a whole aggregate
               it reads (§6.1), until that suspension's explicit resume;
               no failure, so it adds no DEGRADED, and it is reported
               beside HALTED when both hold.
  DISCONNECTED the handler runs in another process than its source's
               coordinator, and its connection is down (§16.10): it is
               handed nothing new until it is connected again.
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
reported and counted, but for a handler in another process, which reports
DISCONNECTED meanwhile.

**The same in every configuration.** Whatever carries a handler's events
to it (§8), it reports the same conditions for the same state.

**Its letters as receiver: DEGRADED.** A letter counts against the
handler that failed on it: a rejected_events or rejected_refusal letter,
by its source_component (dead-letters.md §2). It counts from the moment it
is kept, a letter written while it catches a stream up included, and
stops counting once a replay of it is recorded APPLIED or
DUPLICATE, or DeleteDeadLetter removes it (dlq-admin.md §4 and §5); a
replay PENDING or FAILED leaves it counting. Replaying or deleting every
one clears DEGRADED.

**Its letters as sender: UNDELIVERED.** A command or fact an event handler
sent that was given up at the host's time limit, or a command to a stream that
is over, is dead-lettered as rejected_command or rejected_fact, and that
letter is the sender's: it counts against `Produced.component`, the name its
page's `produced` provenance records, whatever the letter's source_component.
It counts and clears as a receiver's letter does. A client's command (`client`
provenance) counts against no component. An entry of a message outbox whose
bytes do not decode is dead-lettered as `undecodable`, and that letter is the
sender's too: it counts against `undecodable.component`, the producing
handler, until it is deleted, since its replay is refused (dead-letters.md §7
and §8; decision 14.160).

**Held streams.** A stream that carries a waiting mark with a failure's code
([event-receivers.md](event-receivers.md) §1.2) is held: a step that may yet
succeed and is being tried again (§2.2), a message its destination has not
taken (§5), a missing sequence (§16.4), a stream parked under the failure
setting's PARK (§6). **A held stream makes the handler DEGRADED**, whatever
held it. Its readiness counts them all (`held_count`) and lists a sample of
them (`held`), each with the failure's code, the aggregate it waits for, and
whether letters park it, so a host tells a handler that is stuck from one that
is busy, and an operator what waits for a person. Both are read from the
waiting marks, whatever wrote them. One that is not parked is being tried
again, or waits for its handler to go on (halted by another stream, or
suspended). A stream marked "unfinished" has work owed and nothing wrong, so
it is not held and is not named. DEGRADED's count is still its letters alone.
A stream is held while its waiting mark has a code: the first step that moves
its position without reaching the end of the stream turns the mark to
"unfinished", and it is held no longer.

- **A count and a sample, never the whole list** (decision 14.209). Nothing
  bounds how many are held: since a message is sent until it is answered (§5),
  one destination that is away can hold every stream that sends to it. So
  `held` is at most 100 of them, parked ones first, because those wait for a
  person; `held_count` says how many there are. The whole list is asked for by
  pages, ReadinessAdminService.ListHeldStreams
  ([readiness-admin.md](readiness-admin.md) §2).
- **What it waits for** (decision 14.208). A stream held because an aggregate
  has not taken the message the handler sent it names that aggregate
  (`HeldStream.target_aggregate`), so an operator sees which destination to
  mend. Unset when the failure is the handler's own.
- **OPEN:** what the list shows for a message waiting in a message outbox
  (§5). It makes the handler DEGRADED and leaves no waiting mark on a source
  stream, since the position has passed its trigger, so `held` may be empty
  beside DEGRADED.

**Halted: HALTED** (decision 14.163). A handler halted under the failure
setting's HALT, or because more of its streams are parked than its park bound
(§6), reports HALTED beside DEGRADED. The stream whose failure halted it and
every parked stream are held streams; HALTED says every other stream waits
too. A host tells a halted handler from one with parked streams by HALTED
alone. It is read from the park marks when readiness is asked, and clears once
they no longer call for it (under HALT none left, under PARK no more than the
park bound): a halt clears itself, and no operator resumes it (§6; decisions
14.165 and 14.176).

**Suspended: SUSPENDED** (decision 14.163). A handler an operator suspended
(§6.1) reports SUSPENDED, and names what is suspended in `suspended_streams`
(one Cover per stream, in its edition) and `suspended_aggregates` (an
aggregate suspended whole), never in its held streams: a suspension is
commanded, not a failure, and takes no letter. A handler both halted and
suspended reports HALTED and SUSPENDED.

**Disconnected: DISCONNECTED** (decision 14.203). A handler in another process
(§16.10) reports it from the moment its connection drops, or could not be made
at its start, until it is connected, whether the runtime is still trying or
has stopped on a refused credential. It is no failure of the handler's: it
adds no DEGRADED, holds no stream and takes no letter, and it is reported
beside any other condition that holds. It clears by connecting alone, which
says nothing of what was committed meanwhile (§16.10).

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

## 3. Positions: one per stream

A subscription's **position** on one stream: every sequence below it is
handled, the position itself is not. With one event of a stream in flight the
position moves by one as each is handled; nothing above it is recorded.

Stored as one position of the store's `PositionStore` (a `PositionKey`'s next
sequence) under the subscription's name, read back through `Processed`: the
format of the coordinator's checkpoint (decision 14.68). A policy's position is
written once its outputs are taken (§5), on condition that it is still the
position the delivery read.

Beside the position, the same record holds the stream's WAITING MARK, why the
handler is not moving on it, if it is not (decision 14.199;
[event-receivers.md](event-receivers.md) §1.2), and its PARK MARK: the dead
letters that parked the stream, empty when it is not parked (decision 14.168;
[event-receivers.md](event-receivers.md) §1 and §5). An event of a stream
whose park mark names a letter is dropped, not handed, and an event below the
position is already handled and dropped, before anything is handed: the bus
never asks a handler whether it has seen an event.

A projector that keeps its own position (decision 14.172; projectors.md §7)
has no position in the store: the bus asks it for its positions
(`ProjectorService.Positions`, in batches) wherever it would read one, keeps
no copy between serves, and writes none after it answers. Its record holds its
waiting and park marks alone; a position written under its name before it
declared keeps_position is deleted at its first start that declares it
(projectors.md §7).

## 4. Delivery

- **At least once.** The position is written after the handler answers.
  A crash between the answer and the write hands the item again; one
  before the answer, likewise. A re-served subscription is handed
  exactly what its stored position does not cover: nothing handled is
  skipped, and nothing below the position is handed again.
- **Per stream, never across streams.** Nothing orders two streams'
  events (projectors.md §2, decision 14.96).
- **Read when handed.** The bus keeps no event: it reads each from the
  store when an instance is free for it, so credit, not memory, bounds
  what is in flight.
- **Several subscriptions on one bus** each have their own positions and
  instances; one's failure or slowness holds none of the others.
- **What says there is an event.** In process: the commit itself. Every
  write that commits an event, whoever asked for it (a purge and the end of
  an edition included), tells the bus which streams it wrote and their new
  heads, and each handler reads its stream from its position to there. It
  tells where to read, not what was written, so telling too much is
  harmless, and there is no list of recent changes beside the store. A
  call that is cancelled while its commit runs tells it all the same. A
  commit another process made over the same store tells this one nothing,
  and nothing polls for it: it is handled here at its stream's next event,
  or at an operator's catch-up (readiness-admin.md §6), an accepted cost
  (decision 14.206). So one process owns a store's handlers, and the others
  send it their commands. Over a broker: the message (§9).
- **An edition's fork** (`EditionCreated`) is never handed; its sequence
  counts as handled. Every meta-event on the list is handed to every
  handler of its stream (event-receivers.md §2.2).

## 5. A handler's outputs: taken by the bus

Decision 14.194. An event handler that sends chooses the aggregate and root
of each message, and hands the messages to the bus. Its business ends when
the bus has TAKEN them; its position passes the event only then
([policies.md](policies.md) §5). It tracks no delivery. The bus has two
forms, the host's to compose, and everything else in the step is the same:

```text
  direct           the default. The bus delivers each message, in order, to
                   its destination's coordinator (Handle or Record),
                   whether that aggregate is in this process or another,
                   and has taken it when the destination has answered.
                   Nothing is saved for sending. A refusal is handed back
                   and answered inside the step.
  a message        wrapped around the direct one. The bus has taken a
  outbox           message when it is saved in the step's one write; it
                   sends the saved ones afterwards, through the bus it
                   wraps, until each is answered, and hands a refusal back
                   as a step of its own.
```

- **Which a host needs.** Where one process holds the whole store, direct
  loses no message a handler answers again: a crash, or a message still
  waiting, runs the handler again, and what was delivered is dropped by its
  id. A reactor is asked its verdict then, and loses what a SKIP does not
  answer again: it must answer everything the applied effect owed, or be
  composed with a message outbox ([reactors.md](reactors.md) §2). No runtime
  is required to have an outbox. A handler that runs in two processes over one
  store needs a message outbox ([process-managers.md](process-managers.md)
  §2), and so does one that may not deliver an answer it would not give again
  (policies.md §5, what may be left standing).
- **A message outbox lives in the handler's own event store**, in the same
  database, because its rows are part of the step's one write; the host
  passes it no storage. A store that keeps none is refused
  (ANGZARR_REASON_STORE_NO_OUTBOX) before anything runs.
- **What it sends.** One message at a time to a destination stream, in the
  order written; other destinations flow. A pending message whose sender
  this process does not run is left to the process that does, since only
  there is the refusal callback. A start sends what it finds pending.
- **Not to be confused with a publishing outbox** (§8), which saves which
  streams have events a broker has not been sent. An event is already in
  its store, so it needs no copy.

Either way the ids are derived from the trigger, the name and the index,
commands and facts in one index space, so a re-run, a redelivery or a
re-sent entry lands nothing twice. A refusal answer's outputs
(HandleRefusal, decision 14.140) are taken the same way, their ids derived
from the refused command.

What the bus waits for, before it has taken a message directly, is the
destination's own write, never the handlers that then read its events: so
a handler never waits for itself.

## 6. Failures

- **A projector's failure is classed by its status** (command-handling.md
  §3; decision 14.41), as every framework retry loop's is: a retryable
  bug ("UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED ...,
  UNIMPLEMENTED and every other code", command-handling.md §3) is
  retried with backoff and jitter for as long as the host lets it (§2.2),
  then dead-lettered; a fatal bug ("INTERNAL, UNKNOWN, DATA_LOSS"), or a
  status of the caller's class ("FAILED_PRECONDITION, NOT_FOUND,
  ALREADY_EXISTS, OUT_OF_RANGE, PERMISSION_DENIED"), which from a
  projector is its bug, is dead-lettered at once; its own
  INVALID_ARGUMENT or ABORTED is remapped to INTERNAL
  `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`, a fatal bug, since only the
  runtime answers those (decision 14.163). One attempt holds a short burst
  of retries, a count the host sets (3 by default, 0 for none); after it
  the event is held, its stream marked, and the step tried again on the
  curve of §2.2, the handler's other streams going on. There is no limit by
  default. Dead-lettered, its letter kept, the stream follows the
  projector's failure setting (below): the letter is the record to replay.
  A letter the store did not keep and an upcast that failed for a passing
  cause hold the event the same way. Every failure is reported in
  `Served`'s failures.
- **A policy's failure is its router's.** In process the kernel's rules
  hold unchanged (command-handling.md, policies.md §4): a policy's own
  error, a retryable failure of its own past the host's time limit, an answer
  `check_outputs` refuses, a malformed reaction, or an output its
  destination rejects as the policy's own (a status of the caller's
  class, `ANGZARR_REASON_UNKNOWN_COMMAND_TYPE`,
  `ANGZARR_REASON_NO_FACT_HANDLER`, `ANGZARR_REASON_PAYLOAD_UNDECODABLE`,
  `ANGZARR_REASON_NOT_ITS_STREAM`) is
  the policy's failure: it is dead-lettered, and the failure setting
  says what follows (below), as policies.md §4 and process-managers.md
  §6 say. A command or fact its destination has not taken for a cause that
  may pass, the destination's own bug among them, is sent again until it
  is answered (decision 14.195; command-handling.md §3): sent directly, it
  holds the event, the stream marked and the policy DEGRADED (§2.3); in a
  message outbox, it holds later messages to that destination stream. At a
  time limit the host set it is dead-lettered, the policy UNDELIVERED for
  it, and the policy goes on whatever its setting. A store failure holds
  the position. Every failure is reported in `Served`'s failures.
  Distributed: the same rules, by the policy coordinator.
- **The failure setting: PARK or HALT** (decisions 14.163 and 14.197).
  Every event handler, a projector, a policy, a process manager and a
  reactor alike, has one setting for its own failures, `on_handler_failure`
  (angzarr-embedded's `OnHandlerFailure`), configuration of the handler
  in its runtime, never a wire field. A fatal failure reaches it at once, a
  retryable one only at a time limit the host set, and never without one.
  Neither value skips: an event waits until it is handled, or until a
  person moves past it by deleting its letter, because a handler that
  moved past an event by itself would serve a gap nobody asked for.
  - *PARK*, the default: dead-letter, alert, and park that stream: the write
    that keeps the letter writes the stream's park mark (§3), naming the
    letter, at the position as the failure found it (at the failed event, or
    past the trigger when the failure was found while a message outbox's entry
    was sent). Its later events are dropped as they arrive, not queued: the
    store holds them. Every other stream of the handler keeps flowing. The
    parked event is not handed again on its own. A replay of its letter
    recorded APPLIED or DUPLICATE removes the letter from the mark, the
    position moving past the event if it was at it; so does deleting the
    letter. With the mark empty the stream is released and caught up at once
    from its position, the dropped events read again from the store, in order
    (decision 14.166's catch-up, of that one stream). A replay PENDING or
    FAILED leaves it parked. The mark is in the store, so a restart finds the
    stream parked still; parking is never inferred from a letter or its key
    (decision 14.168).
  - *HALT*: dead-letter, alert, park the failed stream as PARK does,
    and stop the whole handler: no stream of it is handed anything while
    any of its streams is parked, until every letter holding it (the one
    that halted it, and its parked streams' letters) has a replay
    recorded APPLIED or DUPLICATE or is deleted. A halt clears itself:
    there is no operator resume of it. Its streams then go on from their
    positions.
  - *The park bound*: at most `park_bound` streams of one handler parked,
    configurable, 100 by default, at least 1 (0 is refused when the
    configuration is loaded). A failure that parks one more halts the
    handler, and alerts: mass failure is systemic, a bad deploy, not bad
    data. It stays halted while more than `park_bound` of its streams are
    parked, and runs again as soon as a release brings them back to the
    bound, the streams still parked each held by its mark (decision
    14.176).
  - A replay is delivered to a parked stream and a halted handler alike:
    it is the operator acting.
  - **A halt is read from the park marks** (decisions 14.165, 14.168 and
    14.176), never stored and never kept in memory: the handler is halted
    exactly while its marks call for it, under PARK while more of its streams
    are parked than its park bound, under HALT while any is. A letter holding
    the handler is one a park mark names (not a sender's undelivered letter).
    Delivery reads the halt before each step, readiness when asked; a restart
    finds it as the running runtime had it.
  - **What a halt keeps waiting** is marked, apart from the halt (decision
    14.199). Every stream with work owed when the handler halts, queued or
    part-way through, and each that gets an event while it is halted, is given
    the waiting mark, once (event-receivers.md §1.2, which gives the order
    that lets none slip past the release). The waiting mark never calls for a
    halt; it tells the end of one which streams to go on with, and no other is
    looked at. A crash between the end of the halt and that is made good by
    the next start.
  - **A trigger that does not decode**
    (`ANGZARR_REASON_PAYLOAD_UNDECODABLE`) is a fatal failure like any
    other (decision 14.197): PARK parks its stream with its letter, HALT
    halts. The same bytes would fail again, so it is not retried by
    itself; where they came with a broker's message, the store's copy is
    read before the event is called undecodable. A build that reads them
    and a replay clear it, or a person moves past it.
  - Where a message outbox sends the outputs (§5), the position moved past
    the trigger in the write that saved them. A failure found after
    that write (an output its destination
    rejects as the sender's own, a refusal callback's failure) finds the
    position past the trigger, and PARK and HALT
    park the trigger's stream at it, so the stream's later events wait
    for the letter as they would for a failure before the write
    (decision 14.168).
- **What angzarr leaves to operations.** An alert, a letter, a held or
  halted handler is an error for the systems and people that watch the
  runtime (command-handling.md §3). angzarr's own part ends when the
  letter is kept: it never replays, deletes or passes one by itself
  ([dead-letters.md](dead-letters.md) §7; decision 14.201).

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
  events waiting in a stream's catch-up, the messages a message outbox
  holds for a trigger in the scope (they are not sent), and a
  parked stream's waiting events once its letter's replay lands.
- **A step in flight finishes, atomically.** A step already running when the
  suspension lands is not cancelled: its position and any letter land in its
  one write, or none of them does. The suspension's answer comes once no step
  of its scope is in flight, so after it nothing of the scope runs.
- **A replay into it is PENDING.** A replay of a letter whose stream is
  suspended for its source_component is taken and recorded PENDING, and
  delivered at the resume, first, ahead of the stream's waiting events
  ([dlq-admin.md](dlq-admin.md) §4). A delete is done at once and
  releases a parked stream, whose events still wait for the resume.
- **No letter, no alert.** The events wait in the store, each stream with work
  owed when the suspension lands, or that gets an event under it, marked
  "unfinished", once (event-receivers.md §1.2); the aggregate itself is not
  suspended, and its commands and facts are still handled and their events
  written.
- **Durable.** A restart keeps the suspension; clearing letters and a
  replay never lift it.


**ResumeSuspension** lifts exactly the suspension it names (the same component
or every handler, and the stream or the whole aggregate), and nothing else: a
stream another suspension covers stays suspended. Everything that waited then
runs in order from each stream's position, pending replays first: the streams
are those the waiting marks name, and no other is looked at. One not in place:
NOT_FOUND `ANGZARR_REASON_SUSPENSION_NOT_FOUND` (`component`, `aggregate`,
`stream`, each empty where the suspension names none).

**Operational state, never an aggregate's.** A suspension and its
resume, and a replay's record, are the runtime's operational state
(decisions 14.164 and 14.165). The runtime keeps them durably in its
operational store, beside its positions and its dead letters, never as
events in any aggregate's stream: no aggregate decided them, no handler
folds them, and an operator's act on a handler is no business fact. An
export of the store carries them with the positions and the letters, and
an import restores them, so a store moved keeps what suspended it. A
halt is not among them: it is read from the park marks (§6), which an
import carries, so an imported store halts what its marks call for.
- **Dead letters** are the router's: the kernel keeps each in the store in
  the step's one write.

## 7. Purged streams

A purge ends a stream's life and erases it, in ONE write, and waits for
nothing (decisions 14.68, 14.174 and 14.191). It is unconditional: no
handler, message, suspension, park or halt holds it, there is no
unfinished purge, no repeat that finishes one, and nothing of it to do at
a start. An operator who wants to know first what is still undelivered
asks ([admin.md](admin.md) §6); whether to go on is then the operator's,
and asking them to confirm is their tool's.

**The write.** It erases:

- every event of the stream, its snapshots, its state in any cache, and its
  command ids;
- every message its events caused that waits unsent in a message outbox
  ("outbox/pending items are removed as part of purge"), a suspended
  handler's included; a handler that sends directly has none;
- every handler's part for the stream that is kept in the same store: its
  position, its park marks, and a reactor's kept state with its counter
  (decisions 14.181 and 14.201). A stream that carried a waiting mark
  keeps it, "unfinished", since its handler is still owed the purge event:
  the mark holds no content of an event (event-receivers.md §1.2);
- the dead letters about its events (`rejected_events`,
  `rejected_refusal`, `undecodable`), and those addressed TO it (a
  `rejected_command` or `rejected_fact` whose stream it is). They hold what
  the purge erases, or could only be refused. Erasing a letter releases
  what it held, as deleting one does.

It leaves one `io.angzarr.v1.StreamClosed` at sequence 0, the stream's
only record. That is all or nothing: a purge that fails has erased
nothing. The cost, accepted: a message a handler decided to send, a
reactor's report that it cleaned up among them, is not sent if the purge
comes first.

**The purge event.** The purge has a place in the stream: the next sequence
it had. `StreamClosed.purge_event` records that EventRef, and the
StreamClosed holds the purge write's EventMeta (its causation, correlation
and recorded_at). Everywhere else the purge event is that EventRef, never
sequence 0: it is what handlers are handed, what their outputs name as
their cause and derive their ids from, and what a refusal of one of those
outputs has for its trigger. It is terminal and on the meta-event list
([event-receivers.md](event-receivers.md) §2.2), and is published and
handed as any event.

**Every handler of the stream is handed the purge event**, and nothing else
of it. A handler is owed it until its position is past the purge event,
wherever it was before: up to date, lagging, or never on the stream. The
events it had not reached are gone, and their absence is not a gap or a
miss (§16.4, item 6).

- **How it is found.** By the paths that catch any stream up from the
  handler's position (event-receivers.md §2, step 5): an arriving event (the
  purge is one), the waiting marks at a start, a suspension's resume, a park's
  release, a halt's end, and a catch-up an operator asks. A read that finds no
  event at or past the position reads sequence 0, and the StreamClosed there
  is handed as the purge event, at the EventRef it records.
- **What a crash near a purge leaves.** A crash after the purge's write and
  before a handler first tried the purge event leaves that handler no waiting
  mark, and a purged stream has no next event to bring it back. The handler
  then keeps what it holds of the stream, an erased person's rows in a
  projector's own database among them, until an operator asks for a catch-up
  ([readiness-admin.md](readiness-admin.md) §6). An `EditionEnded` is left the
  same way. So operators ask for one after a crash near a purge or the end of
  an edition; the diagnostic of behind streams names what is owed. The
  accepted cost of looking for nothing at a start (decision 14.199).
- **A suspended handler** is handed it at its resume. The purge has erased
  its pending messages and its position on the stream all the same.
- **A parked stream** is released, its letters erased; **a halt** the park
  marks left no longer call for ends, as at any release (§6). A replay
  held or pending for one of them is gone with it.
- **The stream's head stays one past its purge event**, so the diagnostic
  of behind streams and `ListStreams` compare a purged
  stream truthfully: a handler that has not handled the purge event is
  behind by it, one that has is level
  ([queries-and-subscriptions.md](queries-and-subscriptions.md) §1).
- **A late copy** of an erased event, by value or by reference, is never
  handed: the handler is handed the purge event if it is still owed it, and
  nothing otherwise. Nothing is dead-lettered.

**A step in flight when the purge lands.** Its write is conditional on the
position it read, and a reactor's on the kept state as well
(event-receivers.md §4; [reactors.md](reactors.md) §6). The purge erased both,
so the write lands nothing; the handler reads again and is handed the purge
event. What it sent directly before that stands, as anything sent earlier
does. An effect a reactor already ran outside is not undone; the purge event
is its occasion to clean up. A handler on its first step of the stream had no
position to lose, so its write can land after the purge: what it left is
erased when the purge event reaches it, by the next rule, and a process
manager's is found by the write-time check
([process-managers.md](process-managers.md) §1).

**What a handler still keeps when the purge event reaches it** is erased
then, before it is handed the event: its unsent messages the stream's
events caused, a reactor's kept state, and its letters about the stream.
That is the whole of the erasure for a handler with a store of its own (a
distributed coordinator's, a remote runner's), whose part the purge's
write cannot reach. It is done when the event reaches its coordinator,
suspended, parked or halted or not: a suspension holds the handing, never
the erasure. Doing it again changes nothing.

**What the purge event itself causes is sent as any message** (a policy's
answer to it, a process manager's, a reactor's report). None of it is an
event of the erased stream's, so the purge erases none of it. A refusal of
one reaches its sender's refusal callback with the purge event as its
trigger. A reactor is handed the purge event with no kept state, that
being erased, and a state it returns for it is not kept: the stream is
over.

**A message already sent** when the purge lands is its destination's. Its
answer finds nothing pending and is dropped: a refusal of it is recorded
nowhere, and no refusal callback is called.

**A letter addressed to another stream** (a `rejected_command` or
`rejected_fact` the stream's events caused) is that stream's
([dead-letters.md](dead-letters.md) §1), and is kept. A
`rejected_command` replayed after the purge and refused has the refusal
recorded as the replay's outcome, and its sender's refusal callback is not
called ([dlq-admin.md](dlq-admin.md) §4).

**Main, while editions forked from it exist, is not purged** (decision
14.192). The purge of a stream that any edition's stream was forked from is
refused FAILED_PRECONDITION, loudly, naming each such edition and the sequence
it forks at, and erases nothing: below its fork point an edition's stream IS
its parent's timeline ([edition-meta-events.md](edition-meta-events.md) §1),
so the purge would erase history the edition still reads. Where the editions'
streams are kept in the stream's own store the check is part of the purge's
write, so a fork made at the same moment is either named or itself refused.
Where an edition's stream may be kept in another store
([edition-meta-events.md](edition-meta-events.md) §9) one write cannot cover
both: the purge asks that store before it writes, and a fork made there
between the answer and the write is neither named nor refused. A race known
and accepted, not closed: such an edition is left holding a fork of a purged
stream, its history below the fork gone, and the operator purges it too. An
ended edition still exists, its events kept, and counts; one whose stream was
itself purged holds no fork of it, and does not. So the operator purges each
named edition's stream first. A purge an event handler sent (§7.1) is refused
the same, and is its sender's error. The refusal's key is
`ANGZARR_REASON_PURGE_EDITIONS_EXIST` (`stream`, `editions`;
[reason-keys.md](reason-keys.md) §10.83).

**The root is spent.** The root is the stream's incarnation, and from the
purge's write on every input to a purged root but another purge is refused
FAILED_PRECONDITION `ANGZARR_REASON_STREAM_PURGED` at load, before business
code and before the expected sequence is judged, so an input with an
expected sequence and one without (sequence-finding) are refused alike, the
sequence playing no part ([pipeline.md](pipeline.md) §3). Not a sequence
conflict, because the client learns the true reason at once, and does not
retry as ABORTED would invite it to. An edition cannot be forked from it
either, the same refusal. A new life is a new root; a derived root
(`compute_root`, [identity-and-streams.md](identity-and-streams.md) §3.1)
of a purged stream names the spent root and is never usable again, the
accepted cost. A purge of a spent root writes nothing and tells no one
again. Sequences never restart under a root, so an EventRef, an output id
derived from it, a position and a stored causation each name one event for
ever.

- **the scope is the stream's own data.** Other streams' business data
  is not erased: a process manager's root events, a destination's events
  or a projection that the stream's events caused are cleared by the
  meta-event handlers' business code, or by crypto-shredding, specified
  apart.
- **in a named edition** the purge takes the edition's stream, its fork
  included, and leaves the StreamClosed at sequence 0 in that edition; the
  root is spent in that edition, and main's stream is untouched.
- **the same in every runtime**: angzarr-embedded and the distributed
  system differ in which handlers share the stream's store, and so in what
  the one write reaches, never in what is erased.

### 7.1 A purge an event handler requests: cascading erasure

A policy, a process manager or a reactor may answer an event by sending
the purge META-EVENT, `io.angzarr.v1.StreamClosed`, to another stream, a
reactor or a process manager to its trigger's own as well (decisions
14.184 and 14.191)
(the owner's rulings, decision 14.174: "purge is a meta-event and its
processing is disabled in the non purge builds"). No new output kind:
it goes by the output path every command takes. Its causation names the
triggering event as any output's does, so the downstream purge event,
which the `StreamClosed` it leaves stands for, carries the upstream event (a
purge event, in a cascade) as their cause, and what a purge reached is
read down the chain ([admin.md](admin.md) §1; served by the admin
application, §6, decision 14.182). A projector sends
nothing; the ingester is on hold (decision 14.173). Accepted costs, the
owner's choice: business code can trigger the destruction of history,
with no declaration gating it and no check of who may (below); a faulty
reactor or process manager can destroy the stream that woke it; and a purge
storm when a handler misfires, with no storm guard (below).

What is settled: the purge meta-event is checked, addressed, stamped and sent
as any output ([policies.md](policies.md) §5), its id the reaction id of its
cause, the component and its index, counted with the answer's other outputs
([identity-and-streams.md](identity-and-streams.md) §3.2); it takes its
trigger's edition and correlation, so an erasure request's id follows the
chain (decision 14.174 Q-H). A purge that reaches an already purged root
writes nothing (§7). The code that processes it compiles only with the `purge`
feature: in the plain build its processing is disabled, and the TARGET refuses
it FAILED_PRECONDITION `ANGZARR_REASON_PURGE_NOT_ENABLED`, removing nothing:
the sender's error, never retried. The sender's coordinator takes that answer
as a destination rejecting an output as the sender's own (policies.md §4): the
trigger is dead-lettered at the sender and alerted, and the sender's failure
setting applies at its position (on_handler_failure), so the letter can be
replayed once the application is built with purge.

How it travels and is run (the owner's ruling, decision 14.174):

- **The carrier.** A handler's purge request is an ordinary Output whose
  payload, in the existing `command` arm, is an `Any` of
  `io.angzarr.v1.StreamClosed` (reason "purged"), addressed by the output's
  Cover: StreamClosed's type is declared by no aggregate, so the Cover's
  aggregate, the component's, names the target's aggregate, and its root the
  target's root, the coordinator stamping the trigger's edition over the
  Cover's as for every output (decision 14.179; policies.md §2); its cause the
  trigger; sent as any command, its command_id the reaction id. Command, not
  fact, because the sender must hear a refusal.
- **The target.** Its coordinator recognises the framework meta-event
  by its full type name and handles it itself, never dispatching it to
  business code: the same rule as an aggregate's EditionEnded (decision
  14.177; edition-meta-events.md §4.1). It deduplicates on the
  command_id as any input; finds a spent root done, writing nothing; in
  the plain build refuses `ANGZARR_REASON_PURGE_NOT_ENABLED`, as above;
  otherwise runs the purge (§7), one write whose StreamClosed holds the input's
  meta (its CommandCause, whose produced provenance names the trigger).
  That write answers the request, so a purge of the sender's own trigger's
  stream leaves no request behind it. The host's own call
  (angzarr-embedded's `App::purge`) runs the same purge, a client's cause
  in its meta.

**No declaration gates it** (the owner's ruling, decision 14.174). The
purge meta-event goes by the ordinary output path with no extra gate:
no component option names the aggregates a component may purge, and no
key refuses an undeclared purge. Not a declaration, because it is
complexity the owner has rejected repeatedly. StreamClosed is listed in
no `sends` and is not refused `ANGZARR_REASON_UNDECLARED_OUTPUT` (the
owner's ruling), as an `EditionEnded` is listed in
no emits (edition-meta-events.md §4.1): it is the spec's meta-event,
not a type of the destination's.

**No check of who may** (decision 14.191): the target purges for any
sender whose message reaches it, the output's provenance recorded and not
judged. Cost, accepted: a misaddressed or a hostile purge destroys as a
rightful one does. What the target trusts is what it trusts for every
command ([authority.md](authority.md) §9).

**Where the target runs it, distributed.** It is carried as a command to
the target aggregate's coordinator, which runs the purge in its own store;
every other component erases its part when the purge event reaches it
(§7).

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

## 8. One bus: how it runs, and what a host attaches to it

Decision 14.198. One bus feeds every event receiver (a policy, a process
manager, a projector, a reactor), through the one coordinator
([event-receivers.md](event-receivers.md)), and there is one way of
running it: each component runs on tasks of its own, which the host
supplies, and the bus hands it work and receives its answers. An aggregate
is a component like any other. A call into the runtime (a command, a fact)
returns with its own events stored and its reactions unfinished, in every
configuration, so an application behaves in one process as it does
distributed. A caller that needs to know what followed waits for it by
name: HandleSync's projections (command-handling.md §1), the correlation's
events, or the read model.

Not a second way of running, the reactions inside the caller's call,
because it needs failure rules of its own (no retry, no failure setting)
and an application written against it breaks when it is distributed.

**The component interface names no transport.** What is generated for each
kind of component is the component's service as `io.angzarr.component.v1`
states it, its requests and answers, with nothing of gRPC in it. A
component in the coordinator's process is called through it; one in
another process, through a gRPC client of the same service. Neither the
component nor its coordinator can tell which.

**What a host attaches.** The same component, registered once, is attached
to its bus in one of three ways; nothing of the handler, its request or
its answer depends on which (§16.8):

```text
  in process      the store's own commits tell the bus (§4).
  the in-process  EventStreamService.Subscribe
  bus over gRPC   (queries-and-subscriptions.md §5): a component in
                  another process follows the bus of the process that owns
                  the store. It keeps its positions in a store of its own
                  and names none of them: from the moment it is attached
                  it is sent what commits, live only, and reads what it
                  is missing of a stream when that stream's event arrives
                  (§16.10). The serving side keeps nothing for it.
  NATS            a broker between them (§14). A durable consumer per
                  component, named by its host, so what was published
                  while it was away is delivered when it returns.
```

So there are two configurations of a runtime: in process, and over a
broker. There is no other path for a component in another process: a
remote one is a component attached over gRPC or over NATS (§16.10), its
commands and facts sent to the coordinators that own their aggregates.

**A NATS consumer's life** is the host's (decision 14.198): it names the
consumer (the component and its instance), removes it when it will not return,
and the broker removes one that has been idle for the time the host set.
Messages are kept by limits of age and size, never until every consumer has
them, because one consumer that never returned would fill the stream and stop
its publisher for everyone. There is no redelivery limit, and the number of
messages outstanding is a plain window, 1,000 by default. Older gaps are
filled from the store, as any (§16.4). Two instances under one name would each
be handed part of a stream: one at a time is the host's to ensure. A message
outbox does not change that. What it makes safe where two processes do overlap
is a policy's or a process manager's record, kept in one write with its
messages (§5); a stream's messages are still split between the two, and a
reactor's effect may still run twice.

**What a host wraps** is composition too, each wrapper passing on what it
does not add (decision 14.194):

- *messages through an outbox* (§5): commands and facts saved in the step's
  write;
- *publishing through an outbox*: around a broker, below.

**Publishing to a broker** (decision 14.199). The publisher is a handler of
the store's streams. It keeps a position per stream, the last event it has
sent, publishes each stream in order, and never gives up: while the broker is
away it holds the stream, tries again on the curve of §2.2, and resumes at
that position. An alert is raised once, when it begins to wait. What it tried
and could not send is marked (event-receivers.md §1.2), so once each stream
has been tried, a stop or a crash during an outage loses nothing of it. Bare,
one case is left: a crash between a commit and the first attempt to publish
it, which waits for the stream's next event or an operator's request. Wrapping
it in an outbox closes that case: before a write, the outbox saves which
stream is about to be written, and after a crash the publisher sends whatever
that stream has past its position. It saves no event, so its storage is the
host's to give, on these terms:

- There is an entry for each write, not one for each stream, and it is removed
  only once that write's outcome is known and what the stream has past the
  position is published. Removed sooner, or shared by two writes, it could go
  while the second is still running, and a crash then would lose its event.
- An outbox storage is used by one process at a time: another's recovery could
  remove an entry while the write it guards is still running.
- A store whose commit can finish after the client that asked for it has died,
  as a database server's can, keeps the entry in its own transaction, since a
  recovery could otherwise remove the entry before the commit lands.
- If the storage fails, the write it guards is not made.

**Moving a component between configurations keeps its place**: its
positions, marks, letters and suspensions are kept under its name in its
operational store, so it is handed only what it has yet to handle, and the
derived ids deduplicate anything in between.

**Typed in process.** Events and outputs go from the commit to the
handlers as typed messages, never encoded and decoded to be delivered.
Bytes exist at the store and inside a transport alone; NATS encodes
and decodes inside its transport, whose surface is typed
([cross-process-delivery.md](cross-process-delivery.md) §2).

## 9. The distributed implementation

The coordinator implements the same trait:

- **Projector subscriptions**: the coordinator follows each scope's
  aggregates through its transport (the bus envelope, or a broker: §14,
  §16) as its wake source, catches a stream up from its position when an
  event of it arrives (§16.4), hands each owed event to one of the
  subscription's instances
  (`ProjectorService.Project`) within its credit, and records the position in
  its `PositionStore` after the affirmative answer. The position is the
  coordinator's, never the client's cursor. It is the `Hub`'s role, with
  the component clients as its `Dispatch`: credit and positions are the
  coordinator's, never the client's. A hub may be fed by another
  coordinator's `EventStreamService.Subscribe` (§16.10).
- **Policy subscriptions**: `PolicyService.React` per owed trigger, the
  outputs checked, addressed and stamped (the same rules and ids as
  angzarr-embedded's kernel), taken as its host composed (§5): sent directly
  through `Handle` or `Record`, or saved in a message outbox in the
  checkpoint's transaction and sent after; HandleRefusal on a refusal
  (policies.md §3-5).
- **Purged streams** are their tombstone events as in §7, read from the
  store like any event; dead letters go to its `DeadLetterStore`.

One copy of the output rules: `check_outputs` and the stamping are
angzarr-embedded's today; for the coordinator to share them they move to
angzarr-router (beside `PolicyComponent`), a change of its own.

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
| Positions | the distributed design | a checkpoint per (handler, stream) in `Processed` (decision 14.68), as evented did per root; one number, with no set of what is handled above it (§12) |
| A policy's commit | the distributed design | evented's mark-before-route lost outputs. The bus moves the position only once it has taken every output (§5): answered, or saved in the position's own write |
| Retry and dead letters | the distributed design | status classes: a fatal bug is dead-lettered and its stream parked, a passing failure is retried with a growing delay, said once and shown while it lasts (command-handling.md §3, §6); evented retried without bound and without saying so |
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
  the wire: `ProjectorService.Project` and `PolicyService.React`/`HandleRefusal`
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

- **The position moves with the outputs, never before them** (§5): evented
  marked a saga's position before routing its outputs and dropped a failed
  route, so a crash or a refusal lost them. Here the position waits for every
  output to be taken (§5).
- **Ids are derived** (`policy_command_id`), so a redelivery lands
  nothing twice; evented's facts had none, and a requeue recorded them
  again.
- **Acknowledge only after the answer, and show what waits**: evented's
  auto-ack lost failed messages and its unbounded backoff stalled a stream on
  a bug in silence; the bus writes the position after the answer, parks a bug
  with its letter, and alerts, marks and reports what it is still trying
  (§2.2, §6).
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

1. **What says there is an event**: the store's own commits in process, the
   transport distributed (§4). Necessary: it is the transport.
2. **What a call hands.** Every event handler declares one event or a
   book per call (per_call, decision 14.174; event-receivers.md §2.1),
   honoured by every coordinator. angzarr-embedded's bus may hand books of
   one to a handler declaring a book: a book of one is a book, so a
   handler written for either runtime is correct on both.

Both compose the same bus (§5, §8): sending directly, or through a message
outbox, is a host's choice in either.

**No per-stream credit above one.** `Credit` is instances, with one event of a
stream in flight: a projector cannot ask for several events of one stream to
finish out of order, its position beside a set of what is handled above it.
Why: every broker's ordering (a Kafka partition, a JetStream subject at
`max_ack_pending` 1, an SQS message group) and the hub's one fill per stream
(§16.4) assume one in flight per stream; a second position per stream would
cost the coordinator a write per event; and work items that should run side by
side are streams of their own (Cherenkov's runner: one stream per mutant, n
instances).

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
- a policy's position moves only once every output of it is taken, in
  either composition (§5): directly, one its destination has not answered
  leaves the event to be handed again; through a message outbox, a failed
  write lands neither the outputs nor the position;
- one handler's messages reach a destination stream in the order of the
  source stream that caused them, in either composition;
- a handler's retryable failure is handed again for as long as it takes,
  past any count, its other streams going on, and said once; with a time
  limit set, it reaches the failure setting there;
- a handler's bug is dead-lettered and its stream parked, or the handler
  halted; nothing passes the event but a replay or a delete;
- the waiting mark (event-receivers.md §1.2): written once, at the first
  failed attempt; still there after a step that did not reach the end of
  the stream, gone after one that did; a new bus over the same state goes
  on with a marked stream and with no other; nothing is written for a
  handler that keeps up;
- a normal stop finishes what is queued within its time, marks what is
  left, and names it;
- every meta-event on the list (event-receivers.md §2.2) is handed to
  every handler of its stream, a projector and a policy alike, whether or
  not its code names it, then what follows, each position moving past each
  (decision 14.174; a bus that skips any meta-event on the list for any
  kind fails);
- a commit wakes the bus with no poll;
- over the suite's scripted transport: out-of-order deliveries handed in
  stream order from the store, the late originals not handled twice; a
  policy's triggers likewise; seventy delivered last first handled in
  order; a missing predecessor held and never skipped; an undecodable
  carried event handled from the store's copy; a long gap recovered with
  other streams going on;
- a transport is answered done for an event of a stuck stream once its mark
  is saved, and again later where the mark cannot be;
- the bus's own problems stay in the bus (§2.2): a gap fill that fails is
  retried in place, and the handler is not called again for a position that
  could not be written; a delay is never nothing;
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

- **redelivers**: a delivery answered done comes again, as when a broker's ack
  is lost (RabbitMQ requeues unacknowledged deliveries after a channel closes,
  [confirms](https://www.rabbitmq.com/docs/confirms); Kafka reads from the
  last commit; SQS standard queues deliver at least once, [standard
  queues](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/standard-queues.html)),
  and the bus must answer it done without its handler;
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




## 14. Transports and brokers

A transport moves events between a store and the bus of another process,
and is answered, for each, "done" or "again later" (§2; decision 14.198).
The interface maps onto real brokers (Kafka, RabbitMQ, JetStream and the
like) using only the data a delivery carries. A broker may carry the event
or only a reference to it, resolved against the event store.

What the bus does above a transport is the same for every one:

- **positions** are its own, one per (subscription, stream), written
  after the answer: a transport's cursor (an offset, an ack floor) is only
  its own;
- **repeats** are dropped by the position: a delivery below it (a redelivery, a
  late original) is answered done, and its handler is not called;
- **order comes from the store**: whatever order a transport delivers in,
  the bus hands each stream from its position, reading from the store what did
  not arrive (§16.4). A transport's order never decides correctness;
- **retries, holds and letters** are the bus's (§2.2, §6). A transport is
  answered done for a stream that is stuck, its waiting mark saved, so no
  broker's redelivery count, delay or dead-letter mechanism takes part;
- **references** are resolved by reading the event store at the delivery's
  stream and sequence.

**What a delivery must carry:**

| Field | Why |
|---|---|
| the broker's own handle | what it is answered by (Kafka: topic, partition, offset; AMQP: channel and delivery tag; JetStream: the message's reply subject; SQS: the receipt handle), with the epoch of the serve it belongs to: an answer to an earlier serve's delivery does nothing |
| the stream: aggregate, root, edition | the position's key, the dead letter's place, the ordering key |
| the sequence | the position; repeats, by (stream, sequence) |
| the ordering key | derived from the stream, never chosen by the producer: the partition (Kafka), the consistent-hash routing key (AMQP), the subject token (JetStream), the message group (SQS FIFO) |
| the body: the event, or a reference | a reference is (stream, sequence), the claim check's case (`BusEnvelope.claim_checks`), resolved by reading the event store at it |

**The mappings.**

| | Kafka | RabbitMQ (AMQP 0-9-1) | NATS JetStream | SQS |
|---|---|---|---|---|
| subscription | a consumer group | a queue, bound to the aggregate's exchange | a durable consumer, named by the host (§8) | a queue |
| done | commit the partition's offset up to the lowest one unanswered | `basic.ack` | `ack` | `DeleteMessage` |
| again later | publish to a retry topic of its delay, then commit the source | `basic.nack` with requeue, or a delay exchange | `nak` with the delay | `ChangeMessageVisibility` |
| the window | `max.poll.records`, pause and resume per partition | `basic.qos` prefetch | `MaxAckPending`, 1,000 by default | the receive batch |
| a delivery limit | none | none set | none set (`MaxDeliver` unlimited) | above any count a store outage can reach |

- **"Again later" is rare**: the handler's own store could not be written,
  so not even the waiting mark could be saved. The transport carries the
  event again no earlier than the delay asked (a broker that counts in
  whole seconds rounds up), and order is not kept across it.
- **Kafka commits are cumulative per partition**: an offset commit says
  every record below it is done. Its transport keeps the answered offsets
  above the first unanswered one, commits the contiguous prefix, and on
  revocation commits it and forgets the rest; what is read again is below
  the bus's positions.
- **AMQP orders nothing across consumers.** No subscription is refused for
  it, since order comes from the store. Single-active-consumer, or a
  consistent-hash exchange on the ordering key, is still advised: it saves
  reads.
- **A carried event and a reference are the same delivery** to a handler. A
  carried event that does not decode is read from the store before it is
  called undecodable (§6).

**The conformance suite** checks a transport for: a delivery carries its
stream, sequence and ordering key, and an event equal to the store's or a
reference the store resolves; an unanswered delivery is delivered again
after reopening, one answered done is not; one answered again later comes
again no earlier than its delay; a purged stream delivers its purge event,
and nothing else of it; a transport with nothing to deliver ends only when
it is stopped; a stop takes nothing new and waits for the answers owed. It
runs again broker-like (§13.1), where a duplicate of what was answered done
is allowed.

## 15. Gaps, misses, and a publish that fails

### 15.1 The invariant

Events missing or out of order are recovered from the store and **applied
in stream order**; when the transport's own copies of them arrive later,
they are **dropped as repeats**, never handed again. A sequence is never
skipped: what cannot be read holds its stream (§15.5).

### 15.4 Attempts

The bus counts a stream's failed attempts in memory, for the delay's curve
(§2.2) and a host's time limit, whatever carried the event. A restart
starts the count and the clock again, so it errs towards waiting. Not
stored, because the waiting mark already says what a restart needs: that
the stream is stuck, and why.

### 15.5 A miss holds the stream

A predecessor the store does not return (fewer events than asked, or one
missing in the range), or a reference it does not resolve, is a miss, not a
delay: per-stream sequences are dense, assigned under the store's
optimistic append, so what is missing was lost. It is never skipped. The
stream is held at it with its waiting mark (`predecessor-missing`),
reported and alerted once, and the read is tried again on the curve of
§2.2, since a store may be restored. At a time limit the host set, the
event that waits on it is dead-lettered, its letter naming the missing
sequence, and the stream stays held for an operator.

A read that FAILS (`UNAVAILABLE`, a dropped connection) is no miss: it is
retried in place (§2.2).

### 15.6 A publish that fails, and no sweep

The bus takes every event published after its commit
([cross-process-delivery.md](cross-process-delivery.md) §3); nothing reads
the store on a timer for what no transport delivered (decision 14.158). In
process nothing is published: the commit itself is the word (§4).

- **A publish that fails is tried again until it succeeds** (decision
  14.199; §8), its stream's later events waiting behind it. When it begins
  to wait it is reported once: an error log, an alert, and the metric
  `angzarr.publish_failed` with the attributes `aggregate` and `reason`.
  The commit stands; nothing is dead-lettered.
- **Nothing is lost.** The events are in the store. An event a crash left
  unpublished before its first attempt is published with its stream's next
  event, whose arrival ahead of the position has the bus read what precedes it
  (§16.4), or handed at a catch-up an operator triggers
  ([readiness-admin.md](readiness-admin.md) §6), the diagnostic showing the
  stream behind until then (§5 there).
- Not a periodic sweep, because it would end-run a slow or backed-up bus.

### 15.7 Recovery holds little in memory

A long gap is read lazily, a page at a time, as each event is handed, so what
is in memory is what is in flight, and the other streams go on in the other
instances. After each book the stream goes to the back of the line, so one
long gap does not keep the others out. A synchronous call goes before every
stream in that line ([command-handling.md](command-handling.md) §10; decision
14.205). An error part-way holds the stream, and the read starts again from
the position, never from where the gap began: nothing handed is handed twice.

### 15.10 What each broker does natively

| Transport | Re-sending a gap | Per-stream order |
|---|---|---|
| **in process** | the store's read | the bus's |
| **Kafka** | borrowed: the store's read (no offset index is kept for a seek) | per partition; the bus's from the store |
| **RabbitMQ (AMQP 0-9-1)** | borrowed: it has no replay | the bus's from the store |
| **NATS JetStream** | what the stream still holds; older, the store's read | per subject; the bus's from the store |
| **SQS** | borrowed: it has no replay | per message group (FIFO); the bus's from the store |
| **the distributed coordinator** | `EventQueryService.GetEvents`, a range | the bus's from the store |

## 16. One fill, the hub's stores, and remote components

### 16.4 One fill for catch-up and recovery

Catch-up and recovery are one thing: from the handler's position, one ordered
series of calls, each sequence read from the store or taken from a delivery
that carried it, without duplicates.

1. **An event is heard of** at sequence `k` of a stream, from a commit, a
   transport, a waiting mark, or an operator's catch-up. Below the position it
   is a repeat. Otherwise the stream has work to `k`: the bus keeps one entry
   per stream, the highest sequence heard of, however many events said so.
2. **One reader.** A stream already being handled is not started twice; what
   arrives meanwhile raises its entry.
3. **The reader walks from the position**, reading a range at a time, and hands
   each book the same way, one call (§2). An event a delivery carried is
   used only where the store is not being read anyway: it is a hint, never
   data the bus depends on.
4. **After each book** the position moves, and is written.
5. **At the end of the stream** the waiting mark, if there is one, is
   removed in that same write (event-receivers.md §1.2).
6. **A miss** (the source has no sequence `s`, and no purge event stands in
   for it, §7) stops the walk at `s`, never skipped, the stream held
   (§15.5).
7. **A failed call** holds the stream at its event (§2.2, §6).
8. **The catch-up is this walk** (decision 14.166): a stream first heard of
   ahead of its position is walked from there; one with no position from
   sequence 0 (an edition's from its fork point, and from the start time
   where one is given, event-receivers.md §1 and §1.1).
9. **A start** (a serve, a rejoin, a restart) lists no stream and looks for no
   unhandled event. It reads its handlers' waiting marks, and walks those
   streams (decision 14.199; event-receivers.md §1.2). What a crash left with
   no mark, an event committed and never yet attempted, waits for its stream's
   next event, or for an operator who asks what is behind and has it caught up
   ([readiness-admin.md](readiness-admin.md) §5 and §6). The cost, accepted:
   on a stream nothing else writes to, it waits for a person. Not a saved list
   of recent changes read at each start, because that is a second record of
   what the store already holds, written on every commit to serve a crash; and
   the person has the diagnostic. The one exception is a projection held in
   memory, which its host may ask to have built from the beginning at a start
   (§17).

### 16.7 The hub's stores, by role, local or remote

The hub never assumes a local store. What it needs is split by role, each
injected, each local or remote on its own:

| Role | What it is | Local | Remote |
|---|---|---|---|
| **event reads** | a stream's range in bounded batches, and the event at a sequence, for references | the event store | `EventQueryService` (`GetEvents` with a `SequenceRange`; `GetEventBook` with a `SequenceSet`) |
| **positions** | each subscription's record per stream: read and written, a message outbox's rows written with it | the store | wherever the coordinator keeps its checkpoints: its own store |
| **listing and heads** | for the diagnostic of behind streams and a triggered catch-up, on request only (decision 14.166) | the store | `EventQueryService.ListStreams`, each stream with its head (`StreamHead`), answered without reading events |
| **what says there is an event** | §4 | the commit | the transport: a broker, or another coordinator's event stream (§16.10) |

Valid combinations: **embedded**, all local; **the distributed
coordinator**, reads over gRPC, positions in its own store, a broker as its
word; **a broker beside a local store** (a coordinator co-located with its
event store). Not valid: a message outbox anywhere but in the store that
holds the positions, since its rows and the position are one write (§5).

The remote reads' statuses:

| `GetEvents` / `GetEventBook` answer | Means | The hub |
|---|---|---|
| `OK`, every sequence asked | recovered | handed in order |
| `OK`, fewer than asked, or a sequence absent inside the range | a miss at the first absent sequence | held (§15.5) |
| `NOT_FOUND` (an unknown edition, a stream that does not exist) | a definite miss | as above |
| `UNAVAILABLE`, `DEADLINE_EXCEEDED`, `RESOURCE_EXHAUSTED`, a dropped stream or connection | not known | tried again (§2.2); never counted as a miss, never a skip |
| `INVALID_ARGUMENT`, `PERMISSION_DENIED`, any other | the deployment's or the client's bug | held, reported and alerted |

### 16.8 The rule: business logic sees a stream of events

All of this is hidden from business logic, which gets a stream of
events. Business handlers see only their events, in stream order, through
angzarr's component contracts (`ProjectRequest { events }`, `ReactRequest {
events }`, `RefusedCommand`). They never see transports or their answers;
recovery or fill, or whether an event was pushed, pulled or recovered;
positions, marks, credit, attempts or retry delays; any store, or its
client; whether their messages are sent directly or saved first; or what
attaches them to the bus (§8). The handler's answer (handled, or an error
classed retryable or a bug, by its status) is the only thing that flows
back.

### 16.9 Big events

`GetEvents` chunks its books (at most 1000 pages and 3 MiB a book, under a
transport's 4 MiB message; a page larger than that travels alone, in a book
of its own). A single page over the gRPC message limit is the claim check's
([distributed-transport.md](distributed-transport.md) §4): the read yields
either the page or a reference to it. Nothing is chunked below a page.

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
  positions and marks, its dead letters, a reactor's kept state, and a message
  outbox if its host composed one (§5), in the runner's own store. It gets
  events from the bus as any other component does, and sends its outputs back
  to the source's coordinator, or any other destination's, as facts and
  commands through Record and Handle.
- **The stream is a wake with its event, not a settlement.** Subscribe has no
  acknowledgement: what the runner handled is its own position's to say.
- **The runtime reconnects** (decision 14.203). When the connection of a
  handler in another process drops, or cannot be made, over this stream or a
  broker, the handler's own runtime makes it again, never its host's code: on
  the backoff its host configured, §2.1's by default, for as long as it takes.
  It stops on one answer, a refused credential (UNAUTHENTICATED,
  PERMISSION_DENIED): asking again with it would be refused again. That is
  reported and alerted, and the handler connects at its next start. Its
  readiness shows DISCONNECTED meanwhile (§2.3).
- **Connecting asks for nothing** (decision 14.202). Subscribe is live only
  ([queries-and-subscriptions.md](queries-and-subscriptions.md) §5): opened
  the first time or again, it is told no position and lists no stream, and the
  hub reads no stream because it connected. A stream whose last event was
  committed while the runner was away waits for its next event, or for
  management's backfill ([readiness-admin.md](readiness-admin.md) §6;
  [admin.md](admin.md) §5). Why: asking for every stream at each connection is
  a full replay's load when everything reconnects at once.
- **Gaps only.** The hub reads the other coordinator (`GetEvents`, §16.7) only
  for the events between its position and one that arrived. An arrived event
  that continues the position is handed as it came, with no read.
- **An event the other coordinator cannot upcast** arrives as a book with the
  stream's cover and `next_sequence` and no pages (decision 14.202). The hub
  takes it as word of an event: it reads the stream from its position to
  there, that read fails, and that one stream is held by the read's status
  (§16.7). The connection and every other stream go on.
- **No process manager.** A process manager's subscription of a remote
  source is refused at registration, ANGZARR_REASON_REMOTE_SOURCE, as is
  any handler's whose host gives it no stream from the coordinator that
  holds its source ([reason-keys.md](reason-keys.md) §9.5).
- Not a feed of its own for remote handlers, because the two would drift:
  each guarantee above would have to be built and proved twice.

What client-facing use of `Subscribe` keeps is a Backlog question,
answered from what uses it.

**1. Direct send (a send the source starts).** For a source to push to a hub
that did not ask (an operator's repair, a coordinator sending a late consumer
what it missed), the consumer's coordinator would need an intake that takes a
stream of events for a named subscription and answers each one;
`ProjectorCoordinatorService.HandleAsync` and
`PolicyCoordinatorService.Execute` take books but answer none. Its pages would
enter the hub as arrived deliveries of a push transport, so the fill applies
them in order, drops what is below the position, recovers what lies before them,
and holds on a miss. Spec; its proto is Backlog.

**2. Republish from a point, to all consumers: decided (a), on the
aggregate's coordinator.** An operation of the aggregate's coordinator
(the aggregate's owner), generalising its post-persist publish (what it
publishes after each append) to a range: re-publish stream X (a set of
streams, or an aggregate, an edition) from sequence `s` (to `t`, or the head)
onto the bus, so every subscription receives those events again as
ordinary deliveries. Safe by construction: each hub settles what is below
its position without its handler and fills what it was missing. For an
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
([admin.md](admin.md) §3 and §5), telling each subscription of the stored
events again from `from`; in process it is a no-op unless a position was lost
or rewound. Not built.

## 17. Positions are a subscription's choice: durable, or ephemeral

A subscription's **position** (the record of what its handler has handled:
one position per stream, every sequence below it handled; the receipt the bus
keeps for each handled event) lives where the subscription says. The hub
asks a tracker for three things: a stream's position on its first delivery
(`load`), the position after a handler answers (`record`), and whether the
position can be committed in the same write as a policy's outputs
(`atomic_with_outputs`).

```rust
pub trait Positions: MaybeSend + MaybeSync {
    fn atomic_with_outputs(&self) -> bool;  // a policy may be served only if true
    fn resumes(&self) -> bool;              // outlives the serve, in the store the transport reads
    fn begin(&self) {}                      // a serve begins: a tracker that does not outlive it empties
    fn load<'a>(&'a self, name: &'a str, stream: &'a Cover) -> BoxFuture<'a, Result<u64, StoreError>>;
    fn record<'a>(&'a self, name: &'a str, stream: &'a Cover, position: u64) -> BoxFuture<'a, Result<(), StoreError>>;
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
- **Durable** (`DurablePositions`): the event store's position records, under
  the subscription's name, outliving the process; `resumes` and
  `atomic_with_outputs` are true. The coordinator's `Processed` is the same
  record (decision 14.68): its tracker is `DurablePositions` over the
  coordinator's store.
- **Ephemeral** (`MemoryPositions`): in the process, empty at the start of
  every serve. Nothing is written to any store (no `Write::positions`, no row
  under the name), and the transport is told not to resume (`Opening::resume`
  false). A stream is handed from sequence 0 when an event of it is first
  heard of, even if rows exist under the name; as at any start, no stream is
  listed or looked for (§16.4, item 9). Everything else is a durable
  projector's: one position per stream, the fill, dedup, credit, retry and
  dead letters; its waiting marks are in memory beside its positions.
- **Built from the beginning when its host asks** (decision 14.201). A
  projection held in memory is empty when its process starts, so its host may
  have it catch up every stream it reads before it is used: a catch-up of what
  is behind ([readiness-admin.md](readiness-admin.md) §6), which for a
  projector with no positions is everything. Without it, a stream with no new
  event is missing from the view. It is the one exception to a start that
  looks for nothing (§16.4, item 9), and it is a subscription like any other:
  nothing beside the bus feeds an in-memory view.
- **Projectors only.** A policy's position must commit atomically with what
  its step saves (§5), which a position in memory cannot: `subscribe` refuses a
  policy whose tracker is not `atomic_with_outputs`
  (`Dispatch::non_atomic_policy`), under
  `ANGZARR_REASON_POSITIONS_NOT_ATOMIC` (decision 14.157), the runtime not
  started with it.
- **Delivery is at least once, and each stream's whole history again after a
  restart**, so an ephemeral projector's handler must be idempotent. Its use:
  a read model rebuilt in memory by every process (ctxloom's `PendingModel`),
  which a shared durable name would starve (a second process marks an event
  handled before the first sees it) and a per-process durable name would
  litter (`PositionStore` has no delete).
- **From a stream's start, not its head.** An ephemeral subscription is handed
  each stream from sequence 0, which is what a rebuilt read model needs;
  starting at the head (only what is committed from now on) is a different
  subscription (Kafka `auto.offset.reset=latest`, JetStream `DeliverNew`),
  recommended only for a handler that wants no history, and not built here.

**Distributed parity.** The semantics are a broker's own, so this is not an
embedded-only feature:

| Broker | An ephemeral subscription is |
|---|---|
| Kafka | a consumer with no committed offsets (`enable.auto.commit=false`, `auto.offset.reset=earliest`), a group id per instance; the hub's position is the only position |
| NATS JetStream | an ephemeral consumer (no durable name), `DeliverAll`, removed by the server when its subscriber goes |
| AMQP | an exclusive auto-delete queue, declared per serve, replaying from the store (the hub's recovery fills it from the start) |
| the coordinator | `MemoryPositions` in the coordinator, a projector subscribed ephemeral |

A transport whose broker holds the cursor (Kafka offsets, a JetStream
durable) reads it only when the tracker `resumes`; an ephemeral
subscription's `Opening::resume` is false, so it starts at the beginning
whatever the broker holds.

**A projector's own** (decision 14.172; projectors.md §7). A projector
declaring `keeps_position` is its own tracker: `load` asks it
(`ProjectorService.Positions`), its positions are its `ListPositions`, and
`record` writes nothing, the projector having committed its position
with its view; not atomic with outputs, so projectors only. The hub
carries a stream's walk within a serve from the answer it was given and
asks again at the next serve: the walk is the serve's memory, never
written, and a projector that clears itself does so at a deployment, so
a restart, whose serve asks.

**Conformance.** `contract::positions` (`positions_contract!`) holds any
tracker to: a stream starts at 0 and holds what is recorded; positions are per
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
- **The gRPC `EventRead` adapter** over `EventQueryServiceClient` (16.7) and
  **the broker adapters** (Kafka, AMQP, JetStream, SQS, Pub/Sub: §14, §15.10).
