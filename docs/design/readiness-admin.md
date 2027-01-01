# Readiness administration

**Status:** normative (decision 14.162, the owner's ruling, 2026-12-14; amends decision 14.159); §4, the runtime's own readiness, is decision 14.164 (the owner's ruling, 2026-12-15); §5, the triggered catch-up, is decision 14.166 (the owner's rulings, 2026-12-16); who calls the service, and how, is decision 14.167 ([admin.md](admin.md)). The service is `io.angzarr.transport.distributed.v1.ReadinessAdminService`; its requests and responses are `transport/distributed/v1/readiness_admin.proto`'s, and the readiness it answers is core's `ComponentReadiness` (`io/angzarr/v1/types.proto`; [bus-interface.md](bus-interface.md) §2.3).

The readiness admin answers how each component stands, beside grpc.health.v1:
whether it is suspended, and where, and whether it is disconnected ([bus-interface.md](bus-interface.md) §2.3; rule
MANAGE-SEE-001). None of these makes a component, or its process, "not ready".
What a handler failed on is on the DLQ, which the bus lists and puts back
([dead-letters.md](dead-letters.md)). Suspending a scope and resuming it are admin
operations of their own, `SuspensionAdminService`'s
([bus-interface.md](bus-interface.md) §6.1; [admin.md](admin.md) §4). The
service lists how all components stand, and gets one, so an
operations console reads the same answer in every runtime. It also gets
the runtime's own readiness, `RuntimeReadiness`, the conditions of the
process and its stores ([health.md](health.md) §3; decision 14.164), beside its
components'. And, only when asked, it catches an event receiver up (§5)
(decision 14.166). Nothing says that a component is behind: a stream that no new
event will catch up is caught up by asking for it. Looking changes
nothing and starts nothing, however often it is done (rule MANAGE-SEE-002). Like
every method here, they are the component's own admin RPCs, part of its admin
surface ([admin.md](admin.md) §1): an operator calls them through the admin
application, which forwards them to the receiver's coordinator, in a distributed
deployment, and the host calls them in process in angzarr-embedded.

## 1. The service and its failures

ReadinessAdminService is defined in the distributed transport's package,
beside the other admin services (decision 14.64: admin
RPCs live in the transport package, and core holds the messages). Every
runtime that reports readiness provides it, angzarr-embedded included: a distributed coordinator serves it on its admin address, for
the admin application to forward to (decision 14.167; [admin.md](admin.md)
§2.7), and angzarr-embedded provides it as its internal admin API, which
its host calls in process (§3 there). Its failure keys are core's for
that reason.

A runtime answers for the components it runs: a distributed coordinator
for its component, angzarr-embedded for every component of its
application. Each component is named by its registered name
(`ComponentReadiness.component`). An aggregate is answered as any
component is: nothing suspended, nothing disconnected (decision 14.159).

Every method returns its plain result (decision 14.106); a failure is a
gRPC status with a google.rpc.ErrorInfo key (decision 14.37):

```text
  NOT_FOUND          ANGZARR_REASON_COMPONENT_NOT_FOUND
                     a component the runtime does not run
                     (GetComponentReadiness, CatchUp)
  INVALID_ARGUMENT   ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID
                     a page token that does not parse
                     (ListComponentReadiness)
  FAILED_PRECONDITION ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER
                     a component that receives no events: an
                     aggregate (CatchUp)
  FAILED_PRECONDITION ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD
                     an aggregate the receiver does not read
                     (CatchUp)
  INVALID_ARGUMENT   ANGZARR_REASON_CATCH_UP_REQUEST_INVALID
                     a field missing or malformed (CatchUp)
  UNAVAILABLE        ANGZARR_REASON_STORE_UNAVAILABLE
                     the read service or the store did not answer
                     (CatchUp)
```

(io/angzarr/v1/reasons.proto; [reason-keys.md](reason-keys.md) §10.9, §10.60,
§10.61 and §10.66 to §10.68.) None of these keys is ever a dead letter's reason.
angzarr does not check who asks: that is the host's ([admin.md](admin.md) §2.6).

The HTTP paths (google.api.http) sit under `/v1/admin/`, as every admin
service's do: `GET /v1/admin/readiness` lists, and `GET
/v1/admin/readiness/{component}` gets. An
HTTP gateway may map gRPC statuses to `application/problem+json`
(RFC 9457) at the edge; that is the gateway's concern.

## 2. Listing and getting

ListComponentReadiness answers the readiness of every component the
runtime runs, ordered by component name. Pagination is AIP-158:
`page_size = 0` means the server picks the default; values above the
server cap are clamped, with no error; `next_page_token` is empty on the
last page. A page token that does not parse is INVALID_ARGUMENT
ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID. There is no filter.

GetComponentReadiness answers one component's ComponentReadiness, by its
registered name (AIP-131: the resource itself). A name the runtime does
not run is NOT_FOUND ANGZARR_REASON_COMPONENT_NOT_FOUND, its `component`
the name asked for.

Each answer is the readiness at the moment it is read, the value the
runtime hands its host "now" (bus-interface.md §2.3).

There is no list of streams here: which events a handler failed on is the
DLQ's to say, by pages ([dead-letters.md](dead-letters.md) §6), and which streams it
is behind on, no call says. The accepted cost: nobody sees that a quiet stream is
behind but by having it caught up (§5).

## 3. No watching

No call watches a readiness: an operator asks again.

## 4. The runtime's own readiness

GetRuntimeReadiness answers the runtime's `RuntimeReadiness`
([health.md](health.md) §3): the set of its `RuntimeCondition`s,
and for each condition a failure set, that failure.
It takes nothing: a runtime has one readiness. Its HTTP path is `GET
/v1/admin/runtime-readiness`.

`RuntimeReadiness` is the detail behind the runtime's readiness status,
grpc.health service `angzarr-readiness`: [health.md](health.md) §3 says which
conditions take it down. How a component stands never appears in it: a dead letter, a
suspension or a lost connection never drains the runtime.

## 5. Catch-up, when asked

The catch-up is per stream, on an event: when an event of a stream arrives for
a receiver, the receiver first reads the stream from its position, then
handles the event ([cross-process-delivery.md](cross-process-delivery.md) §4;
[bus-interface.md](bus-interface.md) §16.4). CatchUp is for a stream with no
new event: one that failed and stays quiet; one that got an event just before a
crash, a delete or the end of a stream above all, since nothing comes
after either ([bus-interface.md](bus-interface.md) §7); a receiver added over
history. It is not a second normal path, and
it runs only when asked, never on its own.

CatchUp names the receiver and a scope: one stream (`stream`, a cover of an
aggregate it reads), or every stream behind (`behind`, of one source aggregate
or of every one). For that the coordinator that keeps the receiver's positions
compares them, when the call starts, with the heads of each source aggregate's
streams (`EventQueryService.ListStreams`;
[queries-and-subscriptions.md](queries-and-subscriptions.md) §1), and with the
marks that deletes leave, which that listing leaves out. Its cost grows with the
number of streams, never with their events. It never runs by itself: not at a
start, a serve, a rejoin or a resume. What a crash cut off needs none
([bus-interface.md](bus-interface.md) §2.4); it is for a receiver that was added later, or that another program feeds with no broker between, for whoever will
not wait for a start after a resume, and once for every receiver after the update that brought the outbox. A catch-up that a stop cuts off is not gone on with: ask again. A policy or a reactor with a start time is handed
nothing of a stream whose events are all older. Each
stream is read from the receiver's position, from sequence 0 where it holds none
(a policy or a reactor from its start time, where one is given), to the head read at the stream's
start, and its events are handed in order, as an arriving event's catch-up hands
them: the same call, the same positions, one try of each event. One `StreamCatchUp`
is streamed as each stream's catch-up ends: its cover, the receiver's position
before and after, its outcome, the dead letters it wrote, and the progress, `done` of
`total`, the streams found behind at the start (1 of 1 for a named stream).
Progress and failures are reported here, never through readiness.

```text
  CAUGHT_UP   every event to the head read was handed; the position is
              at that head or past it.
  LEVEL       nothing was owed (a named stream the receiver was level
              with).
  FAILED      an event failed: its dead letter is written,
              and the position stays before it. The next stream is caught
              up.
  SUSPENDED   the receiver is suspended there (bus-interface.md §6.1):
              nothing was handed. The next stream is caught up.
  AWAY        something that only some events need is away, such as the
              target of a message (bus-interface.md §2.2): the position
              stays before the event, and no dead letter is written. The
              answer's `reason` says what is away, as a key and args; no
              other outcome has one. The next stream is caught up.
```

**A failure partway** is an event's failure as anywhere
([bus-interface.md](bus-interface.md) §6): a bug at once, and as many crashes as the platform sets,
leaves a dead letter, alerted and counted in `dead_lettered`. After what can pass, a crash before that among it, the event waits, and
is tried again by itself; the stream's outcome is AWAY. A
stream that had a dead letter already has its failed event tried first. The other
streams go on.

**What cannot be handled at all** (the handler's store or its business
logic is away, or it is disconnected) is no event's failure and leaves no
dead letter: the call fails UNAVAILABLE and what is done stays done.
No other stream could go on either. What only one stream waits for is that stream's
outcome, AWAY, also for a named stream, and each stream is tried once in the call (C-2482).

**While events arrive.** A stream may be caught up while events of it
arrive for the receiver: each event is handed once, in sequence order,
whichever of the two reached it first, and none is handed twice.

**No time limit.** angzarr sets none on a catch-up, however much there is to do.

**Cancelling.** A caller that cancels the call ends it after the event
in hand: every event handed so far keeps its position, and the rest
waits for the stream's next event or another catch-up, and what has an entry in the outbox also for the next start, or for the look of a copy that stands ([bus-interface.md](bus-interface.md) §2.4).

Its HTTP path is `POST /v1/admin/readiness/{component}:catch-up`.

## 6. What waits and what has failed, as measures

All measures in one table: [measures.md](measures.md).

Two pairs of gauges for each handler (rulings 725 and 726), beside `angzarr.handler.suspended`. The attribute is `angzarr.handler.name`; no stream, id or
word of a message is in one.

| Name | Unit | What it says |
|---|---|---|
| `angzarr.outbox.entries` | `{entry}` | how many events wait for the handler in the outbox: work still to be done, which happens by itself |
| `angzarr.outbox.oldest_age` | `s` | how long ago the oldest of them was recorded; 0 if none waits |
| `angzarr.dead_letters.entries` | `{entry}` | how many dead letters the handler has: what has failed and needs someone |
| `angzarr.dead_letters.oldest_age` | `s` | how long ago the oldest of them was written; 0 if there is none |

- **Two pairs, never one sum**, and never one measure with an attribute that tells them apart. An event is in one of them only: the write
  that makes the dead letter also takes away the event's entry in the outbox (STORE-KEEP-002). What waits behind it stays in the
  outbox. A dead letter whose event is given again is one no more: its event counts as waiting, in the first pair, until it is handled or a dead letter anew: that pair
  reads the marked rows beside the outbox ([dead-letters.md](dead-letters.md) §5) `[proposed]`.
- **How they are looked up.** A collection is given what was read last, and has the next read made, on a task of the host's executor. It
  never waits for the store, so one that does not answer holds up no other measure (C-2485). There is no timer and no setting, and where nobody
  collects nothing is read (C-2486). The number is one collection old; the first one after a start gives nothing, never a false 0.
- **The age** is worked out at the collection, by the host's clock, and is never less than 0. So it grows on while the store is away. An event
  that is given again after its dead letter counts from when that was marked, for nothing keeps when it was recorded beside it `[proposed]`. An event
  without a time counts, and has no age. After a delete only the delete event waits, with its own time. An imported entry is as old as its event.
- **Several copies** over one store each report the whole: take the highest, not the sum (C-2487). Several stores in one program are added
  up, with the oldest age of all `[proposed]`.
- **A broker** that events go to is reported as a handler is, for the outbox; it has no dead letters here.
- **Not counted:** a handler that is no longer in the program; and what was recorded before a handler was added, which has no entry (§5).
- **Telling causes apart:** old entries of a handler that is suspended, or that has dead letters, wait for an operator. Neither, and something is away or
  the handler is slow: the alerts say which.

### 6.1 Events that came twice

`angzarr.event.duplicates`, a counter in `{event}` (ruling 729; rule MANAGE-MEASURE-004). Its attributes are `angzarr.handler.name` and `angzarr.outcome`:

| `angzarr.outcome` | What happened | Where it is known |
|---|---|---|
| `skipped` | an event was brought to the handler, by a broker or from another program, though the handler was past it, or while the same event waited here already. The logic did not run for it | in the hub, as a turn reads the position: a message for an event below it counts; of several for one event of the turn, all but one |
| `discarded` | the logic ran, and the result was thrown away: another copy had saved the event first | where the write is refused since the position moved, and the position is now past the event |

- **One message counts once.** After a `discarded` the message is answered "done" in the next turn, below the position. That is not a `skipped` as well.
- **Not counted:** what the hub joins of its own program's commits, which are notices and no messages; a catch-up or a replay; a try of an event that failed or
  whose target was away; an event before the start time; a message that is told "again later"; events that a delete event stands in for; and a write refused though the position is not past
  the event, after which it is handled again.
- **How to read it.** A sender's repeat shows once for each handler that follows the aggregate, in the program of the handler. A broker's own repeats are among them, after an answer
  that was lost for one, and so is an event that the handler had read from its source before it was brought. So the figure is the most that senders can have repeated and that reached a
  handler. NATS drops a repeat within its window before it comes here; RabbitMQ does not, and shows them all.
- Unlike the gauges above it is counted as it happens. So over copies it is added up, not the highest taken.
