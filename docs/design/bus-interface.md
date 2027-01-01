# The bus interface: subscriptions served from a stream store

**Status:** the owner's design. What a handler is given and in what order,
what follows a failure, and what a stop and a start do are the rules
`@BUS-FEED`, `@BUS-ORDER`, `@BUS-STUCK`, `@BUS-RUN` and `@BUS-CALL` in
`features/coordinator-contract`; this document does not repeat them. It holds
the interface and what the rules ask of it. The trait is `angzarr_bus::Bus` in
angzarr core's `crates/angzarr-bus`, its conformance suite
`angzarr_bus::contract` (feature `contract`); the first implementation is
angzarr-embedded's `Bus`. The distributed coordinator's is §9. The handler
contracts it serves are `ProjectorService.Project`
([projectors.md](projectors.md)) and `PolicyService.React`/`HandleRefusal`
([policies.md](policies.md)).

A bus serves **subscriptions**: each is a named handler, the streams it reads,
and how much of them it may have in flight. The bus hands every owed event, as its
message brought it, to one of the subscription's instances, and records
the subscription's position once the instance answers. There is ONE interface,
so the in-process bus over the event store and the distributed bus stand in
for each other: an application written against the trait runs on either, and
its host picks which, and what wraps it, by composition (§8).

What this document fixes, for every implementation: the handler kinds
(§1), the subscription (§2) and what it reports (§2.3), positions (§3), delivery
(§4), the taking of a handler's outputs (§5), failures (§6), deleted streams
(§7), and what a host attaches and wraps (§8).

## 1. The handler kinds

- **A projector subscription** serves a sink. Its answer is "handled" or
  a failure, nothing else: it sends nothing, so the bus routes nothing.
- **A policy subscription** serves a policy (`PolicyService`: React, and
  HandleRefusal for its refused commands). Its answer is outputs, commands or
  facts addressed to target streams, and the bus routes them: it addresses,
  stamps and checks each one, derives its command id, takes it, and then moves
  the policy's position (§5). Routing is done in one place per transport:
  angzarr-embedded's kernel in process (its `check_outputs` and
  `ids::policy_command_id`, the one copy), the policy coordinator distributed,
  sending through the destination's `Handle` or `Record`
  (docs/design/distributed-transport.md §2).
- **A reactor** is subscribed as a policy is, and its outputs are taken the
  same way. Before each effect its verdict is asked
  ([reactors.md](reactors.md) §3).

Policies move work across aggregates; what does work outside and reports what it
found is a reactor. A policy is never a worker pool.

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
    Failed(&'a Failed),                     // with its dead letter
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
- **Scope: every stream of a set of aggregates**, at least one. A stream that
  appears later is served from its start. A policy's scope is its one input aggregate.
- **Credit: instances.** At most `instances` items of the subscription are in
  its handler at once, and **one of a stream**, always: a stream's events are
  handled one at a time, in order, for projectors and policies alike.
  Subscriptions scale by streams, not by events of one stream; work items that
  should run side by side are streams of their own (§12 says why).
- **Positions** are always saved, in the coordinator's own store (§3).
- **Acknowledgement** is the handler's answer: the bus records the
  position only after it (projectors.md §4: "never mark as done until
  business logic responds with an affirmative").
- **Two layers.** `Bus` is the application's interface. Under it a
  `Transport` carries each subscription's deliveries and takes their
  settlements back (§14); `Hub` is the one generic bus over any transport,
  its handlers reached through a `Dispatch` (the kernel in
  angzarr-embedded, the component clients in a coordinator).
- **The bus decides; a transport moves events** (decision 14.198). The bus
  decides who wants an event, holds the positions and each stream's order,
  drops repeats, reads a gap from the store, tries again, keeps its DLQ, and
  says how much runs at once. A transport is the bus's driver: it connects,
  reads and writes bytes (by the serializer it is given, [distributed-transport.md](distributed-transport.md) §4), and hands the bus what
  it carried. It is answered one of two things for each event, and decides
  nothing:

  ```text
  done           the event is handled: the position is past it. A repeat of a
                 handled one counts.
  again later    anything else: it failed, it is too damaged to read, its
                 handler is suspended there, it waits behind a failed event,
                 or the bus stops. Carry it again after the delay given.
  ```

  BUS-FEED-003 is the rule, and has no exception. An event that the handler
  fails on is a dead letter of angzarr's own, with the reason
  ([dead-letters.md](dead-letters.md)); what the broker then brings again causes no try. angzarr
  puts nothing on a broker's own DLQ ([distributed-transport.md](distributed-transport.md) §5). Where
  the failure can pass, an event that is brought again has the failed one before it read from
  the store and tried first, once for each pause (§2.2).
- **An event comes with its message** (decision 14.221), in process, over gRPC
  and over a broker. The event store is read only for a gap, when the message's
  sequence is later than the one expected next (§16.4). A repeat is answered and
  not handed on. The handler's position and suspensions are read each time, from
  the coordinator's own local store, which is not the event store.
- **What waits stays with the bus.** While a handler is busy with a stream, the
  stream's later events stay in the bus's custody. A broker keeps them itself.
  The in-process bus keeps them in memory, up to a limit. It drops what comes past
  the limit, and what waits behind an event that becomes a dead letter; these
  are later read as a gap. None of it is lost: each event has its row in the
  outbox until it is handled (§2.4).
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
   answers, the hub writes the position, or the dead letter, and only then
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

**A stop, a crash and a start** are BUS-RUN-001, -002 and -005. The bus works for
the time that its platform gives, and then what still runs is cut off, as a crash
would. No mark says how the last run ended. What was cut off is given again by
itself, at the next start, with its stream's next event, or by a copy that stands (§2.4): the outbox has an entry
for each such event since it was recorded
([event-receivers.md](event-receivers.md) §1.2). A start searches no stream.

A stop fired before the serve begins delivers nothing: every transport returns
at once (a pull transport opens no feed). **Dropping the future is a crash, not
a stop**: nothing is drained or closed; the next serve is handed again what the
transport never settled, reads the outbox (§2.4), and catches any other stream up from its stored
position when an event of it arrives (§16.4). An error the bus cannot go on
after (a subscription that cannot be opened, a transport that fails) ends the
serve at once with nothing drained, the same crash. A store that fails inside a
delivery is not one: §2.2.

**A dead serve rejoins** (decision 14.164; [health.md](health.md) §6). A serve
the bus ended on a failure is started again by the runtime that started it
(angzarr-embedded's App, the distributed coordinator), on gRPC's connection
backoff (1 s initial, 1.6 multiplier, 0.2 jitter, at most 120 s; the host's to
override, waited out on the host's timer), reset once the rejoined serve
receives its first message; never by the host's code, and never by restarting
the process. Meanwhile the handlers it served report DISCONNECTED (§2.3), and
the runtime's readiness stays SERVING: the broker coming
back mends it, not a drain. Each failure is reported to the host's `report`,
logged and counted ([measures.md](measures.md) §3), never discarded, and once the few
quick tries are spent each one raises an alert (C-1523). The rejoined serve
goes on with the events that the bus still holds (§2) and with the outbox's entries (§2.4),
and searches no stream.

**No new delivery while the store is unwritable.** While the runtime's
`RUNTIME_CONDITION_UNWRITABLE` holds ([health.md](health.md) §4), every serve
takes no new delivery (step 1 above, without closing), and hands none it
holds: nothing it took could be recorded. It takes deliveries again when the
condition clears.

**Reports.** `report` is called as each delivery settles, one call at a time
from whichever task settled it, never batched and never at a quiet moment:
`Handled` once the position is recorded (so a callback that fires the
`StopHandle` leaves it durable), `Failed` with its dead letter (§6). The totals
returned are the sum of what was reported, in the order it was. A broker has no
"batch ended" event to give a bus, so none is invented.

### 2.2 Tries: the bus's own, never the broker's

**A handler's failure is the bus's to try again** (BUS-STUCK-002, BUS-STUCK-010). A step
tries each call once. If that fails, the stream is held and its place is free at once:

| The failure, the handler's own or its message's target's | What follows |
|---|---|
| it may pass: "unavailable", no answer in time, a lost race, angzarr not let in (`UNAUTHENTICATED`) | the stream is tried again until the event is handled; no dead letter |
| a crash, or a call that broke off | tried again likewise, but counted, unless other events were open in the process that ended (BUS-STUCK-007): after 16 crashes on one event, or as many as the host sets for the application, a dead letter; with 0 never. A component in a pod of its own has its own number |
| any other, code that is not written yet among them (GEN-ANSWER-003) | a dead letter at once |

The pauses are 1 s at first, each 1.6 times the last, at most 10 minutes, up to a fifth of each taken off at random,
the host's to override. They begin anew once the event is handled. The crashes and the pause are
remembered in memory: a start begins both anew, and each copy counts for itself. An alert is raised at each
failed try from the third on, a number that nobody sets `[proposed]`, and with each dead letter. An event that is given again after its dead letter is tried as any other, and counted from nothing (BUS-STUCK-003). Logic in the
application's own process that does not answer keeps its stream until the call has ended.

A transport is told "again later" (§2). The dead letter is angzarr's own, whatever
carries the events.

**Behind a broker, one try for each pause** (BUS-FEED-006; ruling 634). A stream that
waits may have a thousand events waiting, and the broker brings each of them again. If each caused a
try, the failed event would be tried a thousand times for every pause. So for a failure that can pass a copy remembers,
in memory alone, when the stream's next try is due and the latest event that it had seen by then. What the
broker brings before that time, up to that event, is told "again later" at once, for the time that is
left: no try, no alert. A newer event causes a try at once, and if that fails too, the pause under way ends when it would have `[proposed]`: on a stream
with many new events the pauses grow no faster than on a quiet one. Two cause none: after a crash it waits for the pause, or a busy stream would use up its
16 crashes within seconds (C-2634), and after a reactor's effect that gave no answer the start holds the
stream until it has run out ([reactors.md](reactors.md) §6). Each copy remembers for itself, so several copies try as often as they are many.

The copy that has the stream on hold tries by its own clock and does not wait for the broker. The broker is there for the case that this copy is
gone. So for an event that waits for something that is away, or after a crash, it is asked to wait until after the next try: for the pause that would follow
that one, so 1.6 s at first and 10 minutes at last. If this copy is still there, and still has the stream on hold, it says "again later" once more, for the pause
of that moment. If it is gone, by a release or a crash, a copy that starts then has the event about as soon again as the target was away, and after
10 minutes at most: a release that restarts a target and its policy together costs seconds `[proposed]`. A copy that had the stream on hold itself goes on with its own pauses. Everything else that is given back, such as what
waits behind a dead letter, comes again after the longest pause. A broker with one delay for the whole queue, as RabbitMQ over AMQP 0.9.1, has it at 1 minute `[proposed]`.

**Behind a dead letter there is no next try** (BUS-STUCK-009, C-2631). What the broker brings again of itself is told
"again later", whichever copy it comes to and however often: no try, no alert, no new dead letter. An event that the stream recorded after it
stopped has the failed one given at once, and so have a start, if later events wait, and an operator.

**What every event needs is away**: the store it is read from, the handler's
own store or its business logic, or, for what sends to a broker, the broker. No
turn begins, no dead letter is written, and a transport is told "again later". Business
logic in another process is away when the event could not be sent to it. A call
that was sent and broke off is a crash, counted if nothing else was open there
([handler-contract.md](handler-contract.md) §9), but one that only reached the socket of
a program that had already ended was given to nobody, and is none; while the logic is then away, nothing
is counted. The
connection is tried again until it succeeds, with an alert at each failed try
after a few quick ones, on one curve: 1 s at first, multiplied by 1.6, at most
120 s, a fifth of each taken off at random, the host's to override. That is less than a stream's longest pause, since
every stream waits for this one connection. What
waits stays with the bus (§2), and goes on when it is back.

**What only some events need is away**: the coordinator that keeps them, the
upcaster, for an event in an old form, or the target of a message. Only those events wait, with what follows
them in their streams, and no dead letter is written (BUS-AWAY-001).

**The target of a message is away** if its logic was not given the message (ruling 690):

| What the target's side says | It is |
|---|---|
| it cannot be connected to | away |
| it is stopping (`ANGZARR_REASON_COMPONENT_STOPPED`) | away |
| it has too much to do (`ANGZARR_REASON_COMPONENT_BUSY`) | away: so peaks are evened out |
| its business logic cannot be reached (`ANGZARR_REASON_HANDLER_UNAVAILABLE` with one of the causes that say so, [reason-keys.md](reason-keys.md) §10.8), or is not described yet | away |
| its store or its upcaster is away | away |
| it was given the message, and ran out of time, lost its race to the cap, or answered with a transient of its own | not away, but the event waits just the same (BUS-STUCK-002) |
| it was given the message, and crashed or broke off | a crash, counted (BUS-STUCK-002) |
| it failed for good, or cannot read the message | a dead letter at once; only a form that this release of it does not know yet (`ANGZARR_REASON_FORMAT_UNSUPPORTED`) waits, until a newer one runs |

- **The wait** is that of any failure that may pass, with the pauses above. A transport is told "again later", and a broker brings the
  event again, as often as it takes. There is no limit of time.
  Nothing counts towards the suspension of the handler (BUS-STUCK-006).
- **Each time the event is given again, whole**: the handler is asked again, and what the other
  targets recorded before is known by its id.
- **Crashes already counted stay counted** while the target is away. Else a command that brings
  its target down would begin anew each time, and go round for ever (C-2455).
- **A failure for good wins.** If another message of the same answer failed for good, the event is a
  dead letter at once, whoever else is away (C-2456).
- **Accepted costs.** A target that is gone for good, or always too busy, shows only in the
  alerts: its streams wait until a release sends elsewhere, or until they are deleted. A handler
  that sends to two targets holds back the stream for both; two handlers do not.

**A predecessor the authoritative store lacks is damage**, not a delay
(§15.5): a read that fails is the store being away; a read that answers "none"
is the miss.

### 2.3 What a handler reports

Every event handler (a projector, a policy, a reactor) reports, the same in every configuration:

```text
  SUSPENDED     an operator suspended it at a stream or a whole aggregate, or
                angzarr the whole of it (§6.1), until that suspension's
                explicit resume. It names each, and since when
                (`suspensions`).
  DISCONNECTED  the connection its events come over, to its source's
                coordinator or to a broker, is down (§16.10), and the runtime
                is trying again. It clears by connecting alone.
```

- **None of them makes a handler, or the process, "not ready"** `[proposed]`:
  one handler's trouble never stops the runtime's commands.
- **What it failed on is on the DLQ**, not here ([dead-letters.md](dead-letters.md)):
  each dead letter alerts when it is saved and each time it fails again.
- **Nothing says that a handler is behind** (decision 14.166). That is known
  only by comparing it with the store, and readiness is read by probes that must
  stay constant-cost. An operator has it caught up
  ([readiness-admin.md](readiness-admin.md) §5).
- **An aggregate reports none.** A refusal is an answer, and a command's
  failure is its caller's, or a failure of the handler that sent it.

The message is core's `ComponentReadiness` (`io/angzarr/v1/types.proto`), beside
grpc.health.v1 and apart from it ([health.md](health.md)). The runtime hands it
to its host now and at each change, and the host may serve
ReadinessAdminService with it ([readiness-admin.md](readiness-admin.md)).

### 2.4 The outbox

The [transactional outbox](https://microservices.io/patterns/data/transactional-outbox.html), for events (rulings 694 to 716).
One entry for each event and each HEARER, keyed to the event, saved in the event's own write (STORE-KEEP-002). It says that this hearer has
not had this event yet, and nothing else: no state, no copy of the event, no time.

**The hearers:** the program's own handlers that follow the aggregate, and the bus, as one, if a broker is attached (§8). A
policy or a reactor whose start time is later than the event gets no entry. An aggregate that nobody
here follows gets none. Where a handler's logic runs, in the program or in a process of its own, makes no
difference. A handler that is fed by another program is no hearer: its broker
keeps the event for it, and without a broker it waits as any handler that was away (§16.10).

**One path:**

1. **Save** the events, with an entry for each hearer.
2. **The save answers what waits** on that stream, the events of this write included: for each hearer the lowest 64 sequences, lowest first. As many as 64 means that there may be
   more; the next page is read when the sweep gets there. It is 64 for each hearer, not for the stream: after a long outage the lowest of a stream are all the broker's, and a
   handler would not see the event just saved.
3. **Sweep** them, lowest first. The entries say which events; their content is in memory where the write has just made it, and only what is older is read.
4. **An entry goes** when its hearer has the event.

A start does steps 3 and 4 for the streams on which something waits. No hearer looks at another's state, so nothing is locked: each removes its own entries only.

**When an entry goes:**

| | The hearer's entry |
|---|---|
| a handler handled the event, or passed over it by its type | goes in the write of its position, with those of all events before it |
| a dead letter at 5; 6 and 7 behind it | 5 goes in the write of the dead letter, 6 and 7 stay. A start hands 5 first, as the stream's next event does (C-2468) |
| a dead letter with nothing behind it | goes, the handler suspended or not; neither a start nor a resume tries it again (C-1478, C-2477) |
| the handler is suspended | stays, one for each event (C-2475) |
| what it needs is away | stays |
| the broker took the event | exactly that event's goes, never those before it: the broker may have refused one (C-2479) |
| the stream is deleted | all go with their events; the delete event has one for each hearer (§7) |
| a start time was moved past the event since | the start passes over it, and removes it |

**In the store** it is plain: entries are added, removed, and read by stream, hearer and "from here on, at most so many", in the running write; and the streams on which a hearer
has entries are listed, by key, a page at a time. No cursor is held open while a handler or a broker is waited for. Who hears of an event, what a position, a dead letter or a delete
removes or adds, and what an import takes, is written once for every store.

**One store, one program** `[proposed]`. The events and the records of a program's own handlers are in one store always,
so one write covers the position and the entries. That store belongs to one program and its copies. Two different programs on one
store are not supported: the one that records an event makes entries for its own hearers, and no start tells a handler of the other. A SQLite file has one copy at a time: a second would take up at its start what the first is
at work on. Only one of them saves it (STORE-KEEP-003), but a reactor may act twice, since it records no start there. A store says of itself whether other copies
may use it (`Store::is_shared` `[proposed]`): a shared database, a server's, does, a file does not.

**When it is read** (BUS-RUN-005): when the program starts, and with a save, that stream's. A sweep that is tried again after its pause (§2.2, §8) goes on from there. The handlers
are woken by what the save answers, with the events' content from memory, and by no commit notice beside it (ruling 737). And where another copy may have left something, by the second look: for the bus (§8), and, on a store that other copies use, for each of the program's own handlers.

**The second look for a handler** (ruling 788). A copy that is gone for good starts no more, and a quiet stream has no next event. So on a shared database each copy looks every 10 seconds for what waits for each of its
handlers, by the look of §8: 256 streams at a time, each looked at twice, taken up if the lowest event that waits is the same both times. What a copy left is so handled some 20 seconds later, and 20 more for each 256 streams ahead of it. On a store that no other copy uses there is no look and no timer.

- **A dead letter that is being given again** is taken up too: the look reads the marked rows beside the entries, else one whose copy is gone for good would be tried by nobody (C-2636).
- **A dead letter that rests** is not tried by the look, nor is what waits behind it. Once an operator has thrown it out, the stream is taken up.
- **A suspended handler** has its suspension read, and its streams are not opened. After the resume they are taken up like any other (C-2597).
- **What this copy waits to try again** keeps its pauses.
- **Two copies at one event** are as two that a broker feeds: one position lands (BUS-ORDER-004), a message is recorded once by its id, a reactor records its start whether or not a broker feeds it ([reactors.md](reactors.md) §6),
  and a policy notes a compensation before it sends it ([event-receivers.md](event-receivers.md) §4.1).
- **The cost**: one read by key for each handler, copy and 10 seconds; up to three small ones for each stream that waits; a command's read of position and note before each try; twice the tries and alerts while a target is away, with two copies; and logic
  that takes longer than some 20 seconds is run by the second copy too.

**A start** (BUS-RUN-006). The handlers start and calls are taken. For each hearer the streams on which it has entries are read, by key, 256 at a time, and
taken up like any others: a stream and how far it goes, no events. No other hearer is told of them (C-2476).

- **A turn** is the hub's: one stream, one handler, what the handler is given at once, one event or at most 64. A stream with more goes behind those that wait.
- **The next 256** are read once each of the last has had one turn, however it ended. So a new event waits, for a handler, behind 256 of them at most.
- **For each handler apart**, since each has a hub of its own. So one that is slow, or whose target is away, holds up only its own next streams, and
  those no longer than its slowest turn, which has the call's limit. The cost: one read for each handler and 256 streams.
- **The bound is for a start.** After an outage in a running program, all streams that were held are tried again, each when its pause is over (§2.2).
- **A read that fails** is tried again, as whenever the store is away (BUS-AWAY-001).
- `quiet` and `caught_up` wait until the streams of the start had their turn.
- Within a stream the order is the sequence; between streams there is none. A store that is opened after the start is read as it opens
  `[proposed]`.

**What a start does not bring:** what a catch-up had still to give when it was cut off, which the operator asks for again; and what was cut off, or waited for a suspended
handler, before the release that brought this table. The table begins empty, so every handler is caught up once after that update.

**A handler that is added, or taken out.** A new one has no entries for older events, and an old stream reaches it at its next event or at a catch-up. The same holds in a release for what the
older copies recorded, for a handler that only the newer ones have. One that is taken out gets no new entries; its old ones stay until their stream is deleted, and nobody reads them. If it comes
back under its name, a start goes on with them.

**An event whose handler ends the whole program** is given again at every start, and the program ends again, until a corrected release runs
(C-1715). Nothing counts such starts. Logic that may do this belongs in a process of its own: there it is a crash, one try, and the event is a dead letter
after its tries (C-2469).

**Costs.** An entry for each event and hearer, and its removal, a handler's both in writes that are made anyway; the broker's removal is a write of its own. A handler that is suspended for long on busy
streams gathers an entry for each event, and each start reads them.

## 3. Positions: one per stream

A subscription's **position** on one stream: every sequence below it is
handled, the position itself is not. With one event of a stream in flight the
position moves by one as each is handled; nothing above it is recorded.

Stored as one position of the store's `PositionStore` (a `PositionKey`'s next
sequence) under the subscription's name, read back through `Processed`: the
format of the coordinator's checkpoint (decision 14.68). A policy's position is
written once its outputs are taken (§5), on condition that it is still the
position the delivery read.

An event below the position is already handled and dropped, before anything is
handed: the bus never asks a handler whether it has seen an event. Nothing else
is kept of a stream but its place on the DLQ: a failure leaves the position before the
failed event, and a stream is behind for no other reason than its position.

## 4. Delivery

- **At least once.** The position is written after the handler answers.
  A crash between the answer and the write hands the item again; one
  before the answer, likewise. A re-served subscription is handed
  exactly what its stored position does not cover: nothing handled is
  skipped, and nothing below the position is handed again.
- **Per stream, never across streams.** Nothing orders two streams'
  events (projectors.md §2, decision 14.96).
- **Handed as it came.** An event reaches its handler with its message, and the
  event store is read only for a gap (§2). Credit bounds what is in flight.
- **Several subscriptions on one bus** each have their own positions and
  instances; one's failure or slowness holds none of the others.
- **What says there is an event.** In process: the commit itself. Every
  write that commits an event, whoever asked for it (a delete and the end of
  a stream included), hands the bus the events it wrote. There is no list of
  recent changes beside the store. A
  call that is cancelled while its commit runs hands them over all the same. A
  commit another process made over the same store tells this one nothing,
  and nothing compares the streams for it: it is handled here at its stream's next event,
  at this program's next start or second look if its entry is still in the outbox (§2.4), or at an
  operator's catch-up (readiness-admin.md §5), an accepted cost
  (decision 14.206). So over the in-process bus one process has a store's
  handlers, and the others send it their commands; copies of a program on a shared database
  each have them, and what one saves it handles itself unless it is gone. Over a broker: the message
  (§9), which goes to one of the handler's copies.
- **Several copies of a handler compete** for its events (competing consumers;
  BUS-ORDER-004). What each saves is on condition of the position it read
  ([event-receivers.md](event-receivers.md) §4.1).
- **Every meta-event** on the list is handed to every handler of its stream
  (event-receivers.md §2.2).

## 5. A handler's outputs: taken by the bus

Decisions 14.194 and 14.217. An event handler that sends chooses the aggregate
and root of each message, and hands the messages to the bus. It tracks no
delivery. The bus sends **directly**: it delivers each message to its
destination's coordinator (Handle or Record), whether that aggregate is in this
process or another, and has taken it when the destination has accepted or
refused it. A refusal is handed back and answered inside the step. The
position passes the event only when every message is taken, or is for a stream that is over
([policies.md](policies.md) §5; BUS-ORDER-003).

**The messages of one answer have no order.** Each is sent whatever becomes of
the others, and only one that failed is tried again. What depends on something
having happened follows the event that records it. The one exception is a delete,
which goes last, when every other message is answered (§7.1). The order between
the messages of one event and those of the stream's next stands.

No message is saved for sending. A crash or a dead letter loses no
message that a handler answers again: the handler is asked again, and what was
delivered is dropped by its id. A reactor is asked its verdict then, and loses
what a SKIP does not answer again, so it must answer everything the applied
effect owed ([reactors.md](reactors.md) §2). What may be left standing is
policies.md §5's.

An event is already in its store, and is published from there (§8).

The ids are derived ([policies.md](policies.md) §2), so a re-run, a redelivery or a message sent again lands nothing twice. A refusal answer's outputs
(HandleRefusal, decision 14.140) are taken the same way, their ids derived
from the refused command.

What the bus waits for, before it has taken a message, is the
destination's own write, never the handlers that then read its events: so
a handler never waits for itself.

## 6. Failures

What follows a failure is the same for every event handler: BUS-STUCK-001 to
-003. There is no setting of what follows, only the count of tries and their
pauses (§2.2). What is classed here is whose failure it is, and which kind.

- **A handler's own.** Its status says the class (command-handling.md §3). A
  retryable one is a transient. A fatal one, or one of the caller's class,
  which from an event handler is its bug, is a bug. Its own INVALID_ARGUMENT or
  ABORTED is remapped to INTERNAL `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`,
  since only the runtime answers those (decision 14.163).
- **Of an answer.** An answer `check_outputs` refuses, a malformed reaction, or
  an output its destination rejects as the sender's own (command-handling.md
  §3) is the handler's bug: the dead letter holds the event.
- **Of a target.** A message that its destination was given and failed on fails the event
  that led to it, a transient or a bug by the status the target answered. The dead
  letter holds the event, its reason what the target answered. The position stays
  before the event (§5). So it is for a delete that could not be done.
- **Of a target whose stream is over**: a bug of the sender. The event is
  dead-lettered at once, but the position passes it when the other messages of the
  answer are taken: nothing waits behind it (BUS-STUCK-008).
- **A trigger that does not decode** (`ANGZARR_REASON_PAYLOAD_UNDECODABLE`) is
  a bug: the same bytes would fail again.
- **Of the store, business logic or a target, when it is away**: no event
  has failed (§2.2).

Every failure is reported in `Served`'s failures. What a dead letter holds is
[dead-letters.md](dead-letters.md).

**What angzarr leaves to operations.** A dead letter and its alert are for the
systems and people that watch the runtime (command-handling.md §3). angzarr never
passes an event a handler failed on, but for a message to a stream that is over, and nobody can have it skipped: a stream that
is held up goes on once the event is handled, after a replay or a corrected
release, or once it is deleted. Whoever wants crashed events tried again by the clock has a job
of his own put them back.

### 6.1 Suspension: the operator's commands

Decision 14.163. Three admin operations every runtime that runs an
event handler provides. angzarr itself also suspends one whole handler that too
many failures have stopped (BUS-STUCK-006); an operator lifts it by the same
resume, after which only streams that it is stopped on since count towards the
number. Their semantics and keys are
normative here; the RPCs that carry them are `SuspensionAdminService`'s
(`SuspendStream`, `SuspendAggregate`, `ResumeSuspension`; decision
14.167, [admin.md](admin.md) §4), called through the admin application
in a distributed deployment and in process by angzarr-embedded's host.
angzarr does not check who asks ([admin.md](admin.md) §2.6). A component the runtime does not run, NOT_FOUND
`ANGZARR_REASON_COMPONENT_NOT_FOUND`; a malformed request,
INVALID_ARGUMENT `ANGZARR_REASON_SUSPENSION_REQUEST_INVALID`.

```text
  SuspendStream(component, stream)
  SuspendAggregate(component, aggregate)
  ResumeSuspension(component, aggregate | stream | neither)
```

**SuspendStream and SuspendAggregate** are not built now. They put a suspension in place: one
stream, named by its Cover, or a whole aggregate, a filter (every stream of
the domain), for one event handler, named. A handler is
suspended on a stream while any suspension covers it. A suspension
already in place is answered success, unchanged. An aggregate the
handler does not read:
FAILED_PRECONDITION `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD`
(`component`, `aggregate`).

- **At once, on everything not yet handled.** Nothing of the scope is
  handed to the handler from the moment the suspension is in place, whatever
  brought it: a commit, a transport, a backfill or a replay.
- **A step in flight finishes, atomically.** A step already running when the
  suspension lands is not cancelled: its position and any dead letter land in its
  one write, or none of them does. The suspension's answer comes once no step
  of its scope is in flight, so after it nothing of the scope runs. That covers
  the copy of the handler that is asked: another copy finishes the step it is
  in, and starts none after, since each reads the suspension before a step.
- **A dead letter is not put back there** (C-1180): resume first, then put back.
- **No dead letter, no alert, nothing saved but the suspension.** A broker is asked
  to bring the event again (§2). The aggregate itself is not suspended: its commands and facts are
  still handled and their events written.
- **Durable.** A restart keeps the suspension; a replay never lifts it.


**ResumeSuspension** lifts exactly the suspension it names (the same component
or every handler, and the stream or the whole aggregate; a component with
neither names angzarr's suspension of that whole handler), and nothing else: a
stream another suspension covers stays suspended. A resume looks for nothing: a
stream takes up what it missed, in order, the failed event first, when it next has
an event, when the program next starts (§2.4), when an operator has it caught up, or, on a store that other copies use, at the second look. Putting its dead letter back
hands over the failed event ([dead-letters.md](dead-letters.md) §7), and a broker
brings again what it was asked to (MANAGE-RESUME-001; C-2287, C-2475). One not in place: NOT_FOUND
`ANGZARR_REASON_SUSPENSION_NOT_FOUND` (`component`, `aggregate`, `stream`, each
empty where the suspension names none).

**Operational state, never an aggregate's.** A suspension, like a dead letter, is the runtime's operational state (decisions 14.164 and
14.165). The runtime keeps it durably in its operational store, beside its
positions, never as events in any aggregate's stream: no aggregate decided it,
no handler folds it, and an operator's act on a handler is no business fact. An
export of the store carries suspensions with the positions and the dead letters, and
an import restores them, so a store moved keeps what suspended it.

## 7. Deleted streams

A delete ends a stream's life and erases it, in ONE write, and waits for
nothing (decisions 14.68, 14.174 and 14.191). It is unconditional: no
handler, message, suspension or dead letter holds it, there is no
unfinished delete, no repeat that finishes one, and nothing of it to do at
a start. An operator who wants to know first what is still undelivered
looks ([admin.md](admin.md) §5); whether to go on is then the operator's,
and asking them to confirm is their tool's.

**The write.** It erases:

- every event of the stream, its snapshots, its state in any cache, and its
  command ids;
- the dead letters that hold an event of it (STORE-DELETE-001).

Each handler's position and its suspensions stay.

It leaves one `io.angzarr.v1.StreamDeleted`, the stream's only record. That is
all or nothing: a delete that fails has erased nothing.

**A stream whose aggregate the application has given up** is deleted by the same call,
`StreamAdminService.DeleteStream`, and the handlers of the program that is asked are told in
the same way (C-2575). An aggregate counts as given up when no component here has it, none in
another process is named for it, and the store has the stream. One that another
process has is refused as unknown here, though the store may still hold its streams
(C-2576). Where the store has no such stream, the call is refused INVALID_ARGUMENT, naming the aggregate as
unknown, for it may be mistyped. Only a projector can still follow such an
aggregate: a policy or a reactor of one keeps the program from starting
(`ANGZARR_REASON_INPUT_AGGREGATE_ABSENT`). No handler has such a stream deleted: a
delete that names an aggregate which nobody has is its handler's error (§7.1). Nor can
such a stream be ended; it takes nothing new anyway.

> **Warning: ask the newest, full program.** A program cannot tell an aggregate that was
> given up from one that it lacks itself: an older copy during a release, or a build
> without the component. It deletes the stream all the same, and a handler that only
> another program has is not told: it goes on showing what was deleted. If another program
> was asked, run a catch-up of those handlers in the full one.

**The delete event.** The StreamDeleted stands at the next sequence that the
stream had, with the delete write's EventMeta (its causation, the request's id or
a handler's message, its correlation and recorded_at). It is an ordinary event at its own EventRef: that is what
handlers are handed, what their outputs name as their cause and derive their
ids from, and what a refusal of one of those outputs has for its trigger. It is
empty, since everything about it stands beside it. It is terminal and on the
meta-event list ([event-receivers.md](event-receivers.md) §2.2), and is
published and handed as any event. Whoever reads the stream is told by it that
the stream was deleted, and at which sequence.

**Every handler of the stream is handed the delete event**, and nothing else
of it. A handler is owed it until its position is past the delete event,
wherever it was before: up to date, lagging, or never on the stream. The
events it had not reached are gone, and their absence is not a gap or a
miss (§16.4, item 5).

- **How it is found.** By the paths that catch any stream up from the handler's
  position (event-receivers.md §2, step 4): an arriving event (the delete is
  one), its entry in the outbox at a start (§2.4), and a catch-up an operator asks. A read from a position before it finds the
  StreamDeleted alone.
- **After a crash** the next start, or a copy that stands, tells whoever had not heard: the delete event
  has entries in the outbox like any other (BUS-RUN-005; C-1548).
- **A suspended handler** is handed it at the first start after its resume, or at a
  catch-up (C-0772).
- **A handler that was not in the program** is handed it at a catch-up that an operator asks for, since
  the deleted stream has no next event ([readiness-admin.md](readiness-admin.md) §5).
- **A handler that had failed on the stream** is handed it like any other: the
  dead letters about its events are erased, and it goes on from the delete event.
- **The stream's head stays one past its delete event**, so a catch-up compares a
  deleted stream truthfully: a handler that has not handled the delete event is
  behind by it, one that has is level
  ([queries-and-subscriptions.md](queries-and-subscriptions.md) §1).
- **A late copy** of an erased event is never
  handed: the handler is handed the delete event if it is still owed it, and
  nothing otherwise. Nothing is dead-lettered.

**A step in flight when the delete lands.** Its answer is still sent, since the
event did happen, and what the handler answers to the delete event can undo what
that led to (C-1464; decision 14.221). A delete that the answer asks for is held
back. The step's write is refused, since the
stream it answers was deleted, and saves nothing; the handler is handed the
delete event. An effect a reactor already ran outside is not undone; the delete event
is its occasion to clean up.

**A handler's dead letters about the stream** that still stand when the delete event reaches it are erased then,
before it is handed the event. That is the whole of
the erasure for a handler with a store of its own (a distributed coordinator's,
a remote runner's), whose dead letters the delete's write cannot reach. It is done when
the event reaches its coordinator, suspended or not: a suspension holds the
handing, never the erasure. Doing it again changes nothing.

**What the delete event itself causes is sent as any message** (a policy's
answer to it, a reactor's report). None of it is an
event of the erased stream's, so the delete erases none of it. A refusal of
one reaches its sender's refusal callback with the delete event as its
trigger.

**A message already sent** when the delete lands is its destination's. A
refusal of it is told to the handler that sent it, as any refusal is, but
without the contents of the event that led to it: the handler hears that the event
was deleted (C-2298; [policies.md](policies.md) §3 and §4).

**What is handed again after the delete** is the delete event alone. A refusal that a
crash kept from being answered is not told again, since its event is not handed
again (C-2450). A dead letter that a handler in another process still holds, and that
is put back before the news arrives there, is handled as any older event: its
event is given whole, and a refusal of what it leads to as well.

**The root is spent.** The root is the stream's incarnation, and from the
delete's write on every input to a deleted root but another delete is refused
FAILED_PRECONDITION `ANGZARR_REASON_STREAM_DELETED` at load, before business
code and before the expected sequence is judged, so an input with an
expected sequence and one without (sequence-finding) are refused alike, the
sequence playing no part ([pipeline.md](pipeline.md) §3). Not a sequence
conflict, because the client learns the true reason at once, and does not
retry as ABORTED would invite it to. A new life is a new root; a derived root
(`compute_root`, [identity-and-streams.md](identity-and-streams.md) §3.1)
of a deleted stream names the spent root and is never usable again, the
accepted cost. A delete of a spent root writes nothing and tells no one
again. Sequences never restart under a root, so an EventRef, an output id
derived from it, a position and a stored causation each name one event for
ever.

- **the scope is the stream's own data.** Other streams' business data
  is not erased: what an integration aggregate recorded, a destination's
  events
  or a projection that the stream's events caused are cleared by the
  meta-event handlers' business code.
- **the same in every runtime**: angzarr-embedded and the distributed
  system differ in which handlers share the stream's store, and so in what
  the one write reaches, never in what is erased.

### 7.1 A handler has a stream deleted

A policy or a reactor may answer an event by having a stream
deleted, the one it answers included (HANDLER-DELETE-002). It declares that it
does, as it does any message it sends. A projector sends nothing. "Delete" here
is what §7 calls a delete.

- **The carrier** is an ordinary Output: the `command` arm holds an `Any` of
  `io.angzarr.v1.DeleteStreamRequest`, which the handler lists in its sends. The
  stream deleted is the one that the request names. The Output's own Cover may be
  unset; one that names another stream is the handler's error (C-0992). Its
  command_id is the reaction id
  ([identity-and-streams.md](identity-and-streams.md) §3.2), its cause the
  trigger, its correlation the trigger's. Command, not fact, because the sender
  must hear a refusal.
- **It goes last**: when everything else of the answer is taken, it is sent, as
  directly as any message. Otherwise deleting the stream it answers would take the
  rest of the answer with it. A command of the answer that is refused comes back
  first, and what the handler answers to the refusal is sent, before the delete goes
  (C-2292). The event counts as handled when it is answered too
  (BUS-ORDER-003). While its target is away, the event waits, as with any message
  (C-1726). If the target cannot delete, the event has failed: it leaves a dead letter, and
  the handler waits on that stream.
- **The target's coordinator** knows it by its full type name and deletes the
  stream (§7) itself, never asking business code. It deduplicates on the
  command_id, and finds a spent root done, writing nothing. The StreamDeleted it
  leaves holds the input's meta, and so names its cause. The host's own call
  deletes in the same way. To a target in another process the sender's coordinator
  makes that same call, with the message's id as the `request_id`, the message's
  correlation as the `correlation_id`, so what follows keeps the trigger's, and its
  provenance as `produced`. So the delete names the event as its cause there too, and
  the hops are counted on (C-2313).
- **In a build that cannot delete** a program with a handler that declares
  deletes does not start, whatever else it does: it is refused with
  `ANGZARR_REASON_HANDLER_DELETES_NOT_ENABLED`, which names the handler (HANDLER-DELETE-003,
  C-1349). So nothing is held back later. A target in another process may still be of
  such a build: its refusal is the event's failure, as above (C-1713).
- **Costs, accepted.** Business code can destroy history. The target deletes for
  any sender whose message reaches it, recorded and not judged (decision
  14.191). A chain of deletes ends at the hop limit as any other
  ([policies.md](policies.md) §2). Nothing limits how many a handler that misfires
  sends within it: an operator suspends the handler (§6.1).

## 8. One bus: how it runs, and what a host attaches to it

Decision 14.198. One bus feeds every event receiver (a policy, a
projector, a reactor), through the one coordinator
([event-receivers.md](event-receivers.md)), and there is one way of
running it: each component runs on tasks of its own, which the host
supplies, and the bus hands it work and receives its answers. An aggregate
is a component like any other. A call into the runtime (a command, a fact)
returns with its own events stored and its reactions unfinished, in every
configuration, so an application behaves in one process as it does
distributed. A caller that needs to know what followed waits for it by
name: HandleSync's named handlers (command-handling.md §1), the correlation's
events, or the read model.

Not a second way of running, the reactions inside the caller's call,
because it needs failure rules of its own (no further tries, no dead letter)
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
  bus over gRPC   (queries-and-subscriptions.md §4): a component in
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

RabbitMQ is a broker between them as NATS is (§14): a queue for each component. Commands
and facts to an aggregate in another process are
[distributed-transport.md](distributed-transport.md) §4's.

So there are two configurations of a runtime: in process, and over a
broker. There is no other path for a component in another process: a
remote one is a component attached over gRPC or over NATS (§16.10), its
commands and facts sent to the coordinators that own their aggregates.

**The host's time.** One `Time`, handed in when the runtime is built and never
defaulted, gives three things: what time it is, which follows the computer's
clock, also when that is set or the computer slept; a second reading that never
jumps, for how long something took; and a wait. What is recorded reads the first,
and whatever measures how long something took, such as the wedge bound of
[health.md](health.md) §4, reads the second. Nothing of angzarr's reads another clock.

**How long a call may take.** Business logic is given up after 30 seconds unless
the host sets another limit, for the application or for one component, or
switches it off. A coordinator elsewhere is given up after 30 seconds unless the
host sets another for it. Either is a failure that may pass (PLATFORM-FAIL-001).
The scenarios are C-2306 to C-2308.

**A NATS consumer's life** is the host's (decision 14.198): it names the
consumer, by its component alone, so all copies of the component share it, removes it when it will not return,
and the broker removes one that has been idle for the time the host set.
Messages are kept by limits of age and size, never until every consumer has
them, because one consumer that never returned would fill the stream and stop
its publisher for everyone. It brings one event again as often as it takes. A
host leaves `MaxDeliver` unset: "again later" counts towards it, so past it events would be given up that only wait. Gaps are
filled from the store, as any (§16.4). Each copy is handed part of the events, also of one
stream, and what is missing before an event is read from the store
([event-receivers.md](event-receivers.md) §4.1).

**The prefetch** (BUS-FEED-005; ruling 633). One copy of a handler holds at most 256 of a
broker's events that are not finished, or the number that its host sets: one setting,
the same for every broker's driver. The rest is there for the other copies, one that
joins later too. An event holds its place until the broker has its answer.

- **What cannot be handled now is answered at once**, never kept: an event of a stream that stopped, that waits for
  something that is away, or on which another copy of a reactor is at work. Else one such
  stream with many events would hold every place, and all others would wait for it.
- The accepted cost: while a copy's 256 all wait behind failing events, it takes nothing
  new until some of them have gone back.
- It cannot lock up: a gap is read from the event store, never waited for from the broker.

**Streams at once** (BUS-FEED-008; ruling 857). A copy of a handler works on eight streams at
once, one event of each, over every bus. Its host may set another number for it, 1 or more.

- There is no upper limit. Behind a broker a number above the prefetch does nothing more, for a
  copy holds no more unfinished events.
- **A number that cannot be is refused at the start**: 0, or one for a component that
  handles no events.
- What sends events to the broker is no handler. It works on eight streams, and that is fixed.

**An event that this copy does not read** is told "again later", never "done"
(BUS-FEED-003; ruling 461). In a rolling release the new copies may follow an aggregate that the
old ones do not know, and all share one consumer. An old copy that said "done" would lose
the event for the new ones. The old driver must not set the shared consumer back to what it reads itself,
should it connect again during the release: what the consumer is not sent, no copy is `[proposed]`.

**A broker's timer brings in no second copy.** A broker gives an event to another copy when it has had no
answer for some time. So while a copy works on an event, or holds it, its driver
keeps the broker from doing that:

- **NATS JetStream** waits 30 seconds unless told otherwise (`AckWait`). The driver sends
  [in-progress acknowledgements](https://docs.nats.io/learn/jetstream/acknowledgment),
  each of which starts that time again. When a copy is gone they stop, and the
  event goes to another.
- **RabbitMQ** cannot be told. Its
  [acknowledgement timeout](https://www.rabbitmq.com/docs/consumers), 30 minutes unless
  set, must be longer than the longest time that a copy can hold an event: its turn, tries
  and pauses included, and the turns that it waits for.

**What a RabbitMQ queue is set to** (a quorum queue, 4.3 or later) `[proposed]`,
so that what waits is not dropped
([quorum queues](https://www.rabbitmq.com/docs/quorum-queues)):

- **"Again later" is `basic.nack` with requeue**, never `basic.reject`. Such a return is not counted
  as a failed delivery.
- **Delayed retry is on** (`x-delayed-retry-type`), since otherwise a returned event
  comes back at once. The delay is the queue's, its set minimum, and not one that the bus
  asks for each time. An event that comes back too early is returned again.
- **It has no delivery limit** (`x-delivery-limit` -1), and no dead letter queue. Else an event would be moved
  away, however sound it is, once 20 connections were lost over it. The cost: an event that ends the coordinator itself each time is
  brought without end.

**What a host wraps** is composition too, each wrapper passing on what it does
not add (decision 14.194).

**Publishing to a broker** (BUS-FEED-007). To the outbox the bus is one more hearer (§2.4). What a save answers
for it is sent, lowest first, and the entry of each event that the broker took is removed, that one alone. The publisher
keeps no position: the entries say more. A caller is answered once event and entries are saved (C-2474), so commits go on while the
broker is away.

- **An event that the broker does not take** stops none after it. Its entry stays, and it is sent again: by the running program after
  its pause, else at the next start, with the stream's next event, or by another copy's second look. A handler that is brought 6 before 5 finds the gap,
  reads 5 from the source, and drops 5 when it comes (C-2479). So the broker may hold a stream out of order; a handler never sees it so.
- **The broker is away** while it cannot be reached, or gives no answer in time. One that is full, or refuses an event, is there. The adapter's error says which.
- **While it is away** a sweep ends after a page of which the broker took nothing `[proposed]`. That saves work, and has nothing to do with the order. A page that a broker refuses whole ends no sweep.
  A new event has its stream swept at once, and lengthens no pause. A start takes up no further streams than the 256 it has in hand until the broker is back.
- **While it is full**, there but with no room for an event, the stream stops at that event and nothing goes past it: it is taken once there is room. It is tried again after its pause, and with a new event. The queue
  of one handler may be full alone, so other streams go on, and so does the second look; a start stops only once 256 streams wait for room `[proposed]`.
- **After a pause** the outbox is asked again what waits. So nothing goes out from memory that another copy has sent, or deleted, meanwhile.
- **Several copies** send without a lock and without regard to each other. The copy that records an event sends it (C-2478). Two that sweep one stream at the same moment
  both send what waits there.
- **The second look** (rulings 727, 728). A copy that is gone for good starts no more, and a quiet stream has no next event. So the part that sends to the bus looks at a steady pace, as a handler on a store that other copies use does (§2.4),
  every 10 seconds of the host's clock `[proposed]`, which streams have entries for the bus. It takes up a stream only if the lowest event that waits there is the one it saw at the look before: where
  another copy is sending, it is another.
  - **Every stream has its turn**: a look reads 256 streams `[proposed]`. Two looks read the same ones, the next two those behind them, and behind the last it begins anew. So streams that cannot be sent keep it from no other.
  - **Few repeats, and no guarantee of none.** What this copy is sending, or waits to send again, is left alone. The streams are taken in random order, so that two copies do not go through them side by side. While the broker is away, nothing is taken up, and
    what was seen is forgotten: once it is back, whoever waited goes first. There is no lock; each handler skips what comes twice.
- **Sent again.** The send and the removal are two steps, and a copy that ends between them leaves the entry, so the event goes out again (C-2473).
  [NATS](https://docs.nats.io/learn/jetstream/publishing) drops a repeat within a window; RabbitMQ does not. Every handler
  skips it by its position, so nothing depends on that.
- **A broker that is new to a store** is sent what is recorded from then on. Handlers read what is older from the source.
- **The limit after a delete.** A copy that had read "6 waits" before another copy deleted the stream may send 6 after the delete event. So may the copy that deletes, if a save of that same moment is told of after the delete `[proposed]`. Handlers skip it, but the
  deleted content was on the broker.

**Moving a component between configurations keeps its place**: its
positions, dead letters and suspensions are kept under its name in its
operational store, so it is handed only what it has yet to handle, and the
derived ids deduplicate anything in between.

**Typed in process.** Events and outputs go from the commit to the
handlers as typed messages, never encoded and decoded to be delivered.
Bytes exist at the store and inside a transport alone; a broker's driver encodes
and decodes inside its transport, whose surface is typed
([cross-process-delivery.md](cross-process-delivery.md) §2).

## 9. The distributed implementation

The coordinator implements the same trait:

- **Projector subscriptions**: the coordinator follows each scope's
  aggregates through its transport (the bus envelope, or a broker: §14,
  §16), reads a gap before an arriving event (§16.4), hands each owed event to one of the
  subscription's instances
  (`ProjectorService.Project`) within its credit, and records the position in
  its `PositionStore` after the affirmative answer. The position is the
  coordinator's, never the client's cursor. It is the `Hub`'s role, with
  the component clients as its `Dispatch`: credit and positions are the
  coordinator's, never the client's. A hub may be fed by another
  coordinator's `EventStreamService.Subscribe` (§16.10).
- **Policy subscriptions**: `PolicyService.React` per owed trigger, the
  outputs checked, addressed and stamped (the same rules and ids as
  angzarr-embedded's kernel), sent directly (§5) through `Handle` or
  `Record`; HandleRefusal on a refusal
  (policies.md §3-5).
- **Deleted streams** are their StreamDeleted as in §7, handed like any event;
  dead letters are kept with the handler's records.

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
| The event source | evented and the distributed design alike | an event reaches its handler with its message (§2), so the store is not read for each event: evented carried whole books through channels and AMQP; the distributed design carries books in a `BusEnvelope`, with a claim check for large payloads (distributed-transport.md §4). Proposal 2 below |
| Gaps and redelivery | evented | it repaired a gap by reading the store when a pushed book arrived past its position (`RepairSequencing`), as the bus does (§16.4) |
| Positions | the distributed design | a checkpoint per (handler, stream) in `Processed` (decision 14.68), as evented did per root; one number, with no set of what is handled above it (§12) |
| A policy's commit | the distributed design | evented's mark-before-route lost outputs. The bus moves the position only once it has taken every output (§5): answered, or saved in the position's own write |
| Retry and dead letters | the distributed design | status classes: a bug leaves a dead letter at once, a crash after as many as the host sets, and a passing failure none; each alerts (command-handling.md §3, §6); evented retried without bound and without saying so |
| Interchangeable transports | evented and the distributed design alike | one narrow interface per handler kind, its in-process and gRPC implementations behind it; the trait keeps that (§1) |

The owner's rulings on the two proposals:

1. **Credit in the distributed design: approved, made.** The projector and
   policy coordinators serve each subscription at a credit of instances,
   one event of a stream at a time
   (projectors.md §4, distributed-transport.md §2 and §3).
2. **Notifications, not events, on the distributed message bus: not
   approved.** The bus envelope keeps carrying events, with claim checks
   for large payloads (distributed-transport.md §4), and every transport falls
   back to the store for missing predecessors.

What we keep:

- **One narrow interface per handler kind**, the same in process and over
  the wire: `ProjectorService.Project` and `PolicyService.React`/`HandleRefusal`
  are the Go `Projector`/`Saga` services' successors, and the trait's
  associated handler types are them (§1).
- **A gap is read from the store.** `RepairSequencing` read it whenever a
  pushed book arrived past the position, and so does the bus (§16.4), so a lost
  or reordered push loses nothing.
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
  a bug in silence; the bus writes the position after the answer, tries what may pass
  again with alerts, and leaves a dead letter that alerts for a bug at once, and for a crash that
  keeps coming (§2.2, §6).
- **One event of a stream at a time for a policy** (§2): evented's
  coordinators handled a root's books in sequence (the gap repair
  assumed it), which a saga's outputs need; the bus keeps that order for
  every subscription.
- **The writer does not call its subscribers** (evented's command
  handler called every sync saga and projector and waited): a transport
  pushes into the bus (§16), and SIMPLE's synchronous projection is
  the command coordinator's (`HandleSync`), not the bus's.
- **Every output goes to the aggregate its type declares**, stamped by
  the kernel or coordinator (decision 14.179; its Cover's, where this
  process has no declaration of the type, decision 14.187); evented sent every saga book to its first
  configured target.

## 12. Divergences of angzarr-embedded from the distributed design

The rule: angzarr-embedded and the distributed system diverge only where
they must, so an application prototyped on angzarr-embedded moves to the
distributed system unchanged. The distributed design (§9,
distributed-transport.md, policies.md, queries-and-subscriptions.md) is the reference, not angzarr-embedded's existing
behaviour. The trait and the conformance suite (§13) are written to it:
every check holds of both. Where angzarr-embedded's `Bus` differs today:

- **What says there is an event**: the store's own commits in process, the
  transport distributed (§4). Necessary: it is the transport.

Both compose the same bus and send directly (§5, §8).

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
rebuild, a store to append to and delete, and adapters from the suite's
scripted sink and policy to the implementation's handler types; each
check is a `pub async fn` over a harness, `bus_contract!` stamps a test
per check. The checks:

- a crash hands again exactly what the stored position does not cover,
  skipping nothing;
- a re-served policy delivers nothing twice: its outputs' ids are
  `policy_command_id`'s, deduplicated at their targets;
- several subscriptions on one bus are each served all their scope's
  events, and only those;
- a stream's events are handed one at a time, in order; credit bounds
  what is in flight, instances in all and one of a stream;
- a policy's position moves only once every output of it is taken (§5): one
  its destination has not answered leaves the event to be handed again;
- one handler's messages reach a destination stream in the order of the
  source stream that caused them;
- a handler's transient is tried until it is handled, its other streams going on, and
  leaves no dead letter; a crash leaves one once it has come as often as the host set; the
  stream's next event has the failed one handed first, then the rest in order;
- a handler's bug leaves a dead letter at once; nothing passes the event but its
  handling or the deletion of its stream;
- a dead letter is gone once its event is given again, by whatever way, and one that then fails
  for good leaves a new one; a crash between the two loses nothing;
- a replay hands over the event of its dead letter, and once that is handled the
  stream goes on to its end; below the position it hands only an event that the handler went on past;
- a stop ends within its time and writes nothing about what is left; a new bus
  over the same state hands what was left by itself, from the outbox's entries, and
  nothing else (§2.4);
- however many streams wait at a start, a new event waits behind 256 streams at most;
- nothing is written in ordinary work but positions, dead letters and the outbox's entries;
- every meta-event on the list (event-receivers.md §2.2) is handed to
  every handler of its stream, a projector and a policy alike, whether or
  not its code names it, then what follows, each position moving past each
  (decision 14.174; a bus that skips any meta-event on the list for any
  kind fails);
- a commit wakes the bus with no poll;
- over the suite's scripted transport: out-of-order deliveries handed in stream
  order, a gap read from the store, the late originals not handled twice; a policy's
  triggers likewise; seventy delivered last first handled in order; a missing
  predecessor never skipped; a long gap recovered with other streams going on;
- a transport is answered done only for an event that is handled, and again later
  for any other: one that failed, one that waits behind it, or one whose handler
  is suspended there;
- while the handler's store is away no turn begins and no dead letter is written
  (§2.2); a delay is never nothing;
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
against an implementation broken on purpose: a handler called twice, an event
skipped or swapped, a failure swallowed, no dead letter kept, a credit exceeded
or undershot, a delay dropped or made nothing, a delivery nacked to make room,
a commit that does not wake, a recovery that invents or misnumbers an event, a
transport that mislabels a delivery, forgets what was unsettled or the
positions, ignores a delay, drops a deleted stream, ends on its own, ignores its
stop or ends the moment it is stopped with a delivery unsettled, or a bus that
reports at the end of the serve. Each check must fail its flawed implementation
(naming why) and pass the same wrapper with no flaw, so no check is green by
accident; a test lists every check by name and fails if one has no flaw. A
check that waits does so within one deadline (three seconds in the reference
run), so a bus that never answers fails quickly instead of spinning.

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
like) using only the data a delivery carries.

What the bus does above a transport is the same for every one:

- **positions** are its own, one per (subscription, stream), written
  after the answer: a transport's cursor (an offset, an ack floor) is only
  its own;
- **repeats** are dropped by the position: a delivery below it (a redelivery, a
  late original) is answered done, and its handler is not called;
- **order is the bus's**: whatever order a transport delivers in,
  the bus hands each stream from its position, reading a gap from the store
  (§16.4). A transport's order never decides correctness;
- **tries and dead letters** are the bus's (§2.2, §6).

**What a delivery must carry:**

| Field | Why |
|---|---|
| the broker's own handle | what it is answered by (Kafka: topic, partition, offset; AMQP: channel and delivery tag; JetStream: the message's reply subject; SQS: the receipt handle), with the epoch of the serve it belongs to: an answer to an earlier serve's delivery does nothing |
| the stream: aggregate, root | the position's key, the dead letter's stream, the ordering key |
| the sequence | the position; repeats, by (stream, sequence) |
| the ordering key | derived from the stream, never chosen by the producer: the partition (Kafka), the consistent-hash routing key (AMQP), the subject token (JetStream), the message group (SQS FIFO) |
| the body: the event | what the handler is handed; with a header that names the format of its business message; a payload over the bus's size limit travels as a claim check ([distributed-transport.md](distributed-transport.md) §4) |

**The mappings.**

| | Kafka | RabbitMQ (AMQP 0-9-1) | NATS JetStream | SQS |
|---|---|---|---|---|
| subscription | a consumer group | a queue, bound to the aggregate's exchange | a durable consumer, named by the host (§8) | a queue |
| done | commit the partition's offset up to the lowest one unanswered | `basic.ack` | `ack` | `DeleteMessage` |
| again later | publish to a retry topic of its delay, then commit the source | `basic.nack` with requeue, the queue's delayed retry on (§8) | `nak` with the delay | `ChangeMessageVisibility` |
| the prefetch, for each copy (§8) | `max.poll.records`, pause and resume per partition | `basic.qos` prefetch | the driver's own count of what it has pulled and not answered, since `MaxAckPending` is for all copies together | the receive batch |
| the broker's own limit, set by the host (§2) | none | none, by our setting (§8) | `MaxDeliver` | the redrive policy's `maxReceiveCount` |

- **"Again later"** (§2). The transport carries the event again no earlier than the delay asked
  (a broker that counts in whole seconds rounds up; RabbitMQ has one delay for each queue, §8), and order is not kept
  across it.
- **Kafka commits are cumulative per partition**: an offset commit says
  every record below it is done. Its transport keeps the answered offsets
  above the first unanswered one, commits the contiguous prefix, and on
  revocation commits it and forgets the rest; what is read again is below
  the bus's positions.
- **AMQP orders nothing across consumers.** No subscription is refused for
  it, since order is the bus's. Single-active-consumer, or a
  consistent-hash exchange on the ordering key, is still advised: it saves
  reads.

**The conformance suite** checks a transport for: a delivery carries its
stream, sequence and ordering key, and an event equal to the store's; an unanswered delivery is delivered again after
reopening, one answered done is not; one answered again later comes again no
earlier than its delay, or than the queue's own (RabbitMQ, §8); a deleted stream delivers its delete event, and nothing
else of it; a transport with nothing to deliver ends only when it is stopped; a
stop takes nothing new and waits for the answers owed; a broker's keeps what is
unanswered through a restart of its own, for each handler (every broker
transport must be durable). It runs again broker-like (§13.1), where a
duplicate of what was answered done is allowed.

## 15. Gaps, misses, and a publish that fails

### 15.1 The invariant

Events missing or out of order are recovered from the store and **applied
in stream order**; when the transport's own copies of them arrive later,
they are **dropped as repeats**, never handed again. A sequence is never
skipped (§15.5).

### 15.4 Attempts

The bus counts a turn's tries in memory (§2.2), whatever carried the event. A
restart starts the count again. How often an event has failed in all is on its
dead letter.

### 15.5 A miss is never skipped

A predecessor the store does not return (fewer events than asked, or one
missing in the range) is a miss, not a
delay: per-stream sequences are dense, assigned under the store's
optimistic append, so what is missing was lost. That is damage to the store, and
no failure of the handler (STORE-FAIL-002): the turn ends, an alert says that a
repair is needed, no dead letter is written, and the position stays. Once the
store is repaired, the stream's next event, or a catch-up, brings the handler up
to date.

A read that FAILS (`UNAVAILABLE`, a dropped connection) is no miss: the store is
away (§2.2).

### 15.6 A publish that fails, and no sweep

The bus takes every event published after its commit
([cross-process-delivery.md](cross-process-delivery.md) §3); nothing compares
the store with what a transport delivered, on a timer or otherwise (decision 14.158). The second look (§8) reads the outbox alone. In
process nothing is published: the commit itself is the word (§4).

- **A publish that fails** leaves the event's entry in the outbox, and it is sent again after a
  pause (§8). Each failed try is an error log, an alert
  after a few quick ones; [measures.md](measures.md) §5 says why it is no measure. The commit stands.
- **Nothing is lost.** The events are in the store. One that a crash left
  unpublished has its entry in the outbox, and is published at the next start of
  any copy, with its stream's next event (§2.4), or by another copy's second look (§8).
- Not a periodic sweep of the events, because it would end-run a slow or backed-up bus.

### 15.7 Recovery holds little in memory

A long gap is read lazily, a page at a time, as each event is handed, so what
is in memory is what is in flight, and the other streams go on in the other
instances. After each book the stream goes to the back of the line, so one
long gap does not keep the others out. A synchronous call goes before every
stream in that line ([command-handling.md](command-handling.md) §10; decision
14.205). An error part-way ends the turn, and the next one reads from the
position, never from where the gap began: nothing handed is handed twice.

### 15.10 What each broker does natively

| Transport | Re-sending a gap | Per-stream order |
|---|---|---|
| **in process** | the store's read | the bus's |
| **Kafka** | borrowed: the store's read (no offset index is kept for a seek) | per partition; the bus's |
| **RabbitMQ (AMQP 0-9-1)** | borrowed: it has no replay | the bus's |
| **NATS JetStream** | what the stream still holds; older, the store's read | per subject; the bus's |
| **SQS** | borrowed: it has no replay | per message group (FIFO); the bus's |
| **the distributed coordinator** | `EventQueryService.GetEvents`, a range | the bus's |

## 16. One fill, the hub's stores, and remote components

### 16.4 One fill for catch-up and recovery

Catch-up and recovery are one thing: from the handler's position, one ordered
series of calls, each sequence read from the store or taken from a delivery
that carried it, without duplicates.

1. **An event arrives** at sequence `k` of a stream, from a commit, a
   transport or a replay. Below the position it is a repeat, answered and not
   handed on. At the position it is handed as it came, with no read of the event
   store. Above it there is a gap, from the position to `k`. An operator's
   catch-up has a gap to the stream's head.
2. **One reader** in each copy of a handler. A stream that a copy is already
   handling is not started twice there; what arrives meanwhile stays with the bus
   (§2). Another copy may be handling the same stream: the condition on the
   position decides between them, and for a reactor its start does so before it acts ([event-receivers.md](event-receivers.md) §4.1).
3. **The reader walks the gap from the position**, reading a range at a time, and
   hands each book the same way, one call (§2). Then the event that arrived is
   handed as it came.
4. **After each book** the position moves, and is written.
5. **A miss** (the source has no sequence `s`, and no delete event stands in
   for it, §7) stops the walk at `s`, never skipped (§15.5).
6. **A failed call** ends the walk, the position before its event, after a few
   tries (§2.2, §6).
7. **The catch-up is this walk** (decision 14.166): a stream first heard of
   ahead of its position is walked from there; one with no position from
   sequence 0 (a policy or a reactor from its start time, where one is given,
   event-receivers.md §1 and §1.1).
8. **A start** (a serve, a rejoin, a restart) lists no stream (BUS-RUN-001). It
   asks the outbox for the streams on which each hearer has entries, and each is walked from the
   position (§2.4, BUS-RUN-005). An entry copies nothing that the store already holds,
   so it is no second record: it says which events a handler has yet to handle, which positions alone
   do not show without comparing every stream.

### 16.7 The hub's stores, by role, local or remote

The hub never assumes a local store. What it needs is split by role, each
injected, each local or remote on its own:

| Role | What it is | Local | Remote |
|---|---|---|---|
| **event reads** | a gap: a stream's range in bounded batches | the event store | `EventQueryService` (`GetEvents` with a `SequenceRange`) |
| **positions** | each subscription's record per stream: read and written | the store | wherever the coordinator keeps its checkpoints: its own store |
| **listing and heads** | for the diagnostic of behind streams and a triggered catch-up, on request only (decision 14.166) | the store | `EventQueryService.ListStreams`, each stream with its last sequence (`StreamHead`), answered without reading events |
| **what says there is an event** | §4 | the commit | the transport: a broker, or another coordinator's event stream (§16.10) |

Valid combinations: **embedded**, all local; **the distributed
coordinator**, reads over gRPC, positions in its own store, a broker as its
word; **a broker beside a local store** (a coordinator co-located with its
event store).

The remote reads' statuses:

| `GetEvents` answer | Means | The hub |
|---|---|---|
| `OK`, every sequence asked | recovered | handed in order |
| `OK`, fewer than asked, or a sequence absent inside the range | a miss at the first absent sequence | an alert, no dead letter (§15.5) |
| `NOT_FOUND` (a stream that does not exist) | a definite miss | as above |
| `UNAVAILABLE`, `DEADLINE_EXCEEDED`, `RESOURCE_EXHAUSTED`, a dropped stream or connection | not known: the source is away | tried again (§2.2); never counted as a miss, never a skip |
| `INVALID_ARGUMENT`, `PERMISSION_DENIED`, any other | the deployment's or the client's bug | a dead letter at once |

### 16.8 The rule: business logic sees a stream of events

All of this is hidden from business logic, which gets a stream of events.
Business handlers see only their events, in stream order, through angzarr's
component contracts (`ProjectRequest`, `ReactRequest`, `ReactorTrigger`,
`RefusedCommand`). They never see transports or their answers; recovery or
fill, or whether an event was pushed, pulled or recovered; positions, credit,
attempts or pauses; any store, or its client; whether their messages are sent
directly or saved first; or what attaches them to the bus (§8). The handler's
answer (handled, or an error classed retryable or a bug, by its status) is the
only thing that flows back.

### 16.9 Big events

`GetEvents` chunks its books (at most 1000 pages and 2 MiB a book, under a
transport's 4 MiB message; a page larger than that travels alone, in a book
of its own), and a history goes to an aggregate's logic in books of the same size
([handler-contract.md](handler-contract.md) §9). angzarr's own gRPC links carry any page that the store takes, so a
page is never chunked, and a read never yields a reference. Only a broker has a
limit of its own, and there the claim check is used
([distributed-transport.md](distributed-transport.md) §4).

### 16.10 Fed by another coordinator's stream, and direct send

**A hub may be fed by another coordinator's stream** (decision 14.186).
There is one feed path for every handler, local or remote: a handler
whose source aggregates a coordinator elsewhere holds is run by a hub in
its own process, whose transport is that coordinator's
`EventStreamService.Subscribe`. Everything else is the hub's as for any
transport: the delivery path of [event-receivers.md](event-receivers.md)
§2, positions, failures, dead letters, a policy's or a reactor's start time.

- **Whose what.** The runner's process owns the handler: its hub, its
  positions and its dead letters, in the runner's own store. It gets
  events from the bus as any other component does, and sends its outputs back
  to the source's coordinator, or any other destination's, as facts and
  commands through Record and Handle.
- **The stream carries the event, not a settlement.** Subscribe has no
  acknowledgement: what the runner handled is its own position's to say.
- **The runtime reconnects** (decision 14.203). When the connection of a
  handler in another process drops, or cannot be made, over this stream or a
  broker, the handler's own runtime makes it again, never its host's code: on
  the backoff its host configured, §2.1's by default, for as long as it takes.
  A refused credential (UNAUTHENTICATED, PERMISSION_DENIED) is tried again
  like any other cause `[proposed]`. Its readiness shows DISCONNECTED meanwhile
  (§2.3).
- **Connecting asks for nothing** (decision 14.202). Subscribe is live only
  ([queries-and-subscriptions.md](queries-and-subscriptions.md) §4): opened
  the first time or again, it is told no position and lists no stream, and the
  hub reads no stream because it connected. A stream whose last event was
  committed while the runner was away waits for its next event, or for
  management's backfill ([readiness-admin.md](readiness-admin.md) §5). Why: asking for every stream at each connection is
  a full replay's load when everything reconnects at once.
- **Gaps only.** The hub reads the other coordinator (`GetEvents`, §16.7) only
  for the events between its position and one that arrived. An arrived event
  that continues the position is handed as it came, with no read.
- **An event the other coordinator cannot upcast** arrives as a page of its own
  sequence and nothing else `[proposed]` (decision 14.202). The hub
  takes it as word of an event: it reads the stream from its position to there,
  and that read fails. If the upcaster is away, that one stream waits (§2.2); if
  the upcaster failed, it has its dead letter (§16.7). The connection and every
  other stream go on.
- **A handler whose host gives it no stream** from the coordinator that
  holds its source is refused at registration, ANGZARR_REASON_REMOTE_SOURCE
  ([reason-keys.md](reason-keys.md) §9.5).
- Not a feed of its own for remote handlers, because the two would drift:
  each guarantee above would have to be built and proved twice.

What client-facing use of `Subscribe` keeps is a Backlog question,
answered from what uses it.

**Direct send (a send the source starts).** For a source to push to a hub
that did not ask (an operator's repair, a coordinator sending a late consumer
what it missed), the consumer's coordinator would need an intake that takes a
stream of events for a named subscription and answers each one. Its pages would
enter the hub as arrived deliveries of a push transport, so the fill applies
them in order, drops what is below the position, recovers what lies before them,
and stops at a miss. Spec; its proto is Backlog.

Nothing puts a stream's stored events on the bus again. A handler that missed
some is brought up to date by CatchUp ([readiness-admin.md](readiness-admin.md)
§5), and by itself at the stream's next event, or, if a crash cut it off, at the next start or by a copy that stands (§2.4).

## Backlog (distributed)

Parked by the owner; no further design here.

- **`EventStreamService.Subscribe`'s client-facing use: keep or narrow**
  (a hub may be fed by it, 16.10); decided from what uses it.
- **Client-facing and internal gRPC, split**: the existing inventory
  stands as is, not extended.
- **The direct-send intake's proto** (16.10).
- **The gRPC `EventRead` adapter** over `EventQueryServiceClient` (16.7) and
  **the broker adapters** (Kafka, AMQP, JetStream, SQS, Pub/Sub: §14, §15.10).
