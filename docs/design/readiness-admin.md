# Readiness administration

**Status:** normative (decision 14.162, the owner's ruling, 2026-12-14; amends decision 14.159); §4, the runtime's own readiness, is decision 14.164 (the owner's ruling, 2026-12-15); §5 and §6, the behind streams and the triggered catch-up, are decision 14.166 (the owner's rulings, 2026-12-16); who calls the service, and how, is decision 14.167 ([admin.md](admin.md)). The service is `io.angzarr.transport.distributed.v1.ReadinessAdminService`; its requests and responses are `transport/distributed/v1/readiness_admin.proto`'s, and the readiness it answers is core's `ComponentReadiness` (`io/angzarr/v1/types.proto`; [bus-interface.md](bus-interface.md) §2.3).

The readiness admin answers how each component stands, beside grpc.health.v1:
how many of its letters are not processed, what an operator suspended, and
whether it is disconnected ([bus-interface.md](bus-interface.md) §2.3; rule
MANAGE-SEE-001). None of these makes a component, or its process, "not ready".
The letters themselves are the dead-letter admin's
([dlq-admin.md](dlq-admin.md)). Suspending a scope and resuming it are admin
operations of their own, `SuspensionAdminService`'s
([bus-interface.md](bus-interface.md) §6.1; [admin.md](admin.md) §4). The
service lists how all components stand, gets one, and watches them, so an
operations console reads the same answer in every runtime. It also gets and
watches the runtime's own readiness, `RuntimeReadiness`, the conditions of the
process and its stores ([health.md](health.md) §3; decision 14.164), beside its
components'. And, only when asked, it answers which streams of an event
receiver's sources are behind its positions (§5), and catches a receiver up (§6)
(decision 14.166): how a component stands never says that it is behind, so these
are how a stream no new event will catch up is found and mended. Looking changes
nothing and starts nothing, however often it is done (rule MANAGE-SEE-002). Like
every method here, they are the component's own admin RPCs, part of its admin
surface ([admin.md](admin.md) §1): an operator calls them through the admin
application, which forwards them to the receiver's coordinator, in a distributed
deployment, and the host calls them in process in angzarr-embedded.

## 1. The service and its failures

ReadinessAdminService is defined in the distributed transport's package,
beside DlqAdminService and StreamAdminService (decision 14.64: admin
RPCs live in the transport package, and core holds the messages). Every
runtime that reports readiness provides it, angzarr-embedded included, as
every runtime that keeps dead letters provides the DLQ admin (decision
14.132): a distributed coordinator serves it on its admin address, for
the admin application to forward to (decision 14.167; [admin.md](admin.md)
§2.7), and angzarr-embedded provides it as its internal admin API, which
its host calls in process (§3 there). Its failure keys are core's for
that reason.

A runtime answers for the components it runs: a distributed coordinator
for its component, angzarr-embedded for every component of its
application. Each component is named by its registered name
(`ComponentReadiness.component`). An aggregate is answered as any
component is: no letter, nothing suspended (decision 14.159).

Every method returns its plain result (decision 14.106); a failure is a
gRPC status with a google.rpc.ErrorInfo key (decision 14.37):

```text
  NOT_FOUND          ANGZARR_REASON_COMPONENT_NOT_FOUND
                     a component the runtime does not run
                     (GetComponentReadiness, WatchComponentReadiness)
  INVALID_ARGUMENT   ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID
                     a page token that does not parse
                     (ListComponentReadiness)
  NOT_FOUND          ANGZARR_REASON_COMPONENT_NOT_FOUND
                     (ListBehindStreams, CatchUp), as above
  FAILED_PRECONDITION ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER
                     a component that receives no events: an
                     aggregate (ListBehindStreams, CatchUp)
  FAILED_PRECONDITION ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD
                     an aggregate the receiver does not read
                     (ListBehindStreams, CatchUp)
  INVALID_ARGUMENT   ANGZARR_REASON_CATCH_UP_REQUEST_INVALID
                     a field missing or malformed (ListBehindStreams,
                     CatchUp)
  UNAVAILABLE        ANGZARR_REASON_STORE_UNAVAILABLE
                     the read service or the store did not answer
                     (ListBehindStreams, CatchUp)
```

(io/angzarr/v1/reasons.proto; [reason-keys.md](reason-keys.md) §10.9, §10.60,
§10.61 and §10.66 to §10.68.) None of these keys is ever a dead letter's reason.
angzarr does not check who asks: that is the host's ([admin.md](admin.md) §2.6).

The HTTP paths (google.api.http) sit under `/v1/admin/`, as every admin
service's do: `GET /v1/admin/readiness` lists, `GET
/v1/admin/readiness/{component}` gets, and `GET
/v1/admin/readiness:watch` watches, its component a query parameter. An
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
letters' list, by pages ([dlq-admin.md](dlq-admin.md) §3), and which streams it
is behind on, with a letter or without, is asked (§5).

## 3. Watching

WatchComponentReadiness has grpc.health.v1.Health/Watch's semantics: the
stream first sends the current readiness, then sends the readiness again
each time it changes, until the caller cancels it or the server stops.

- **One component, or every one.** A named component is watched alone;
  one the runtime does not run fails the call NOT_FOUND
  ANGZARR_REASON_COMPONENT_NOT_FOUND before anything is sent (not
  Health/Watch's SERVICE_UNKNOWN, which has no readiness counterpart: the
  components a runtime runs are fixed when it starts). An empty
  component watches every component the runtime runs: the stream first
  sends each one's current readiness, once each, then each one's
  readiness at each of its changes. Each message is one component's
  whole ComponentReadiness, its `component` saying whose.
- **What a change is.** Any difference in a component's
  ComponentReadiness: the count of letters moved, a suspension was made
  or ended, its connection dropped or came back.
- **The latest, never a backlog.** As Health/Watch does, the server may
  coalesce changes a slow reader has not taken: it may skip an
  intermediate value, never the latest, so a watcher always ends on the
  component's current readiness and never holds the server's memory.
  The watch is never dropped for reading slowly.

## 4. The runtime's own readiness

GetRuntimeReadiness answers the runtime's `RuntimeReadiness`
([health.md](health.md) §3): the set of its `RuntimeCondition`s,
and for each condition a failure set, that failure.
WatchRuntimeReadiness has Health/Watch's semantics, as
WatchComponentReadiness has (§3): its current readiness first, then its
readiness at each change, the latest never skipped. Both take nothing:
a runtime has one readiness. Their HTTP paths are `GET
/v1/admin/runtime-readiness` and `GET /v1/admin/runtime-readiness:watch`.

`RuntimeReadiness` is the detail behind the runtime's readiness status,
grpc.health service `angzarr-readiness`: [health.md](health.md) §3 says which
conditions take it down. How a component stands never appears in it: a letter, a
suspension or a lost connection never drains the runtime.

## 5. Behind streams: a diagnostic, when asked

ListBehindStreams answers, for one event receiver (a projector, a policy, a
process manager, a reactor, by its registered name), each stream of its sources
whose head is past the receiver's position in it, and how far (decision 14.166).
The coordinator that keeps the receiver's positions (angzarr-embedded for every
receiver of its application) lists each source aggregate's streams with their
heads (`EventQueryService.ListStreams`, each a `StreamHead`;
[queries-and-subscriptions.md](queries-and-subscriptions.md) §1; in process, the
store's same listing), compares each head with its own position, and streams a
`BehindStream` for each stream behind: its cover, the receiver's position (unset
where it holds none, owed from sequence 0;
[event-receivers.md](event-receivers.md) §1), the stream's `next_sequence` and
`behind`, the events between them. A receiver given a start time
([event-receivers.md](event-receivers.md) §1.1) is owed none recorded before it;
the listing reads no event, so it counts them all. A stream the receiver is
level with is not answered. Reading any of this changes nothing: no look starts
a catch-up (rule MANAGE-SEE-002). A purged stream is behind for a receiver not
yet past its purge event, which is all it is owed. `behind` counts places in the
stream, those of erased events included ([bus-interface.md](bus-interface.md)
§7). `aggregate`, when set, names one source aggregate to compare; unset, every
one the receiver reads.

- **With a letter or without.** A stream whose failed event left a letter is
  behind like any other. This is the only look that finds one that has none,
  such as after a crash, of which a start warns (BUS-RUN-004).
- **Only when asked.** It never runs at a start, a serve or a rejoin,
  and never for readiness or a probe: a probe stays constant-cost and
  never consults the read service.
- **Per stream, never per event.** The listing is answered without
  reading events, so the diagnostic's cost grows with the number of
  streams, never with their events.
- **A moment's answer.** Each head is the one listed; events arriving
  meanwhile may make a stream level, or another behind, before the
  answer ends.
- Its HTTP path is `GET /v1/admin/readiness/{component}/behind`.

## 6. Catch-up, when asked

The catch-up is per stream, on an event: when an event of a stream arrives for
a receiver, the receiver first reads the stream from its position, then
handles the event ([cross-process-delivery.md](cross-process-delivery.md) §4;
[bus-interface.md](bus-interface.md) §16.4). CatchUp is for a stream with no
new event: one that failed and stays quiet; one that got an event just before a
crash, a purge or the end of a stream above all, since nothing comes
after either ([bus-interface.md](bus-interface.md) §7); a receiver added over
history; a projection held in memory, which its host asks for at each start
(bus-interface.md §17; decision 14.201). It is not a second normal path, and
it runs only when asked, never on its own.

CatchUp names the receiver and a scope: one stream (`stream`, a cover of an
aggregate it reads), or every stream behind (`behind`, of one source aggregate
or of every one: what ListBehindStreams would answer when the call starts). Each
stream is read from the receiver's position, from sequence 0 where it holds none
(from the start time, where one is given), to the head read at the stream's
start, and its events are handed in order, as an arriving event's catch-up hands
them: the same call, the same positions, the same few tries. One `StreamCatchUp`
is streamed as each stream's catch-up ends: its cover, the receiver's position
before and after, its outcome, the letters it wrote, and the progress, `done` of
`total`, the streams found behind at the start (1 of 1 for a named stream).
Progress and failures are reported here, never through readiness.

```text
  CAUGHT_UP   every event to the head read was handed; the position is
              at that head or past it.
  LEVEL       nothing was owed (a named stream the receiver was level
              with).
  FAILED      an event failed: its letter is written, or counted once more,
              and the position stays before it. The next stream is caught
              up.
  SUSPENDED   an operator suspended the receiver at the stream
              (bus-interface.md §6.1): nothing was handed. The next
              stream is caught up.
```

**A failure partway** is an event's failure as anywhere
([bus-interface.md](bus-interface.md) §6): a bug at once, and what can pass
after a few tries, leaves a letter, alerted and counted in `dead_lettered`. A
stream that had a letter already has its failed event tried first. The other
streams go on.

**What cannot be handled at all** (the handler's store, key store or business
logic is away, or it is disconnected) is no event's failure and leaves no
letter: the call fails UNAVAILABLE and what is done stays done `[proposed]`.

**While events arrive.** A stream may be caught up while events of it
arrive for the receiver: each event is handed once, in sequence order,
whichever of the two reached it first, and none is handed twice.

**Cancelling.** A caller that cancels the call ends it after the event
in hand: every event handed so far keeps its position, and the rest
waits for the stream's next event or another catch-up.

Its HTTP path is `POST /v1/admin/readiness/{component}:catch-up`.
