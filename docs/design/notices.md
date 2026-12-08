# Notices: transient presence, packed into event books

**Status:** the owner's design (decision 14.117). Not yet built, and not
yet in `proto/`: the messages below are the shape the proto change will
take. Follow's wire and credit are [follow-credit.md](follow-credit.md)
(decision 14.116).

Whether a process holding a stream is up or down is an angzarr **notice**,
not an event. The remote projector keeps a heartbeat with each holder and
pushes up and down notices to every subscriber entitled to the stream.
Notices are never persisted. They travel inside event books, just as
events do.

## 1. What a notice is

A notice is a statement by the transport about the present. It says what is
true now and nothing about history. A notice is:

- **Never persisted.** No store, outbox, dead letter, position or
  CloudEvents sink holds one.
- **Unsequenced.** It has no stream sequence, and no one deduplicates it,
  acknowledges it, retries it or dead-letters it.
- **Live only.** It reaches the subscribers connected when it is made. A
  subscriber that was away is not sent what it missed. On joining it is
  sent the present state instead, the **roster** (§6).
- **The transport's.** No component handler returns one, and none is handed
  one through the component contract. The transport emits notices from what
  it observes. Applications read them, and an application that draws a
  business conclusion from a notice records that conclusion as a fact.

**Presence** is the first kind of notice:

- A **subject** is one stream, named by its `Cover`.
- A subject is **present** while at least one live call **holds** it.
- A **holder** is typically the process that owns the stream, such as a
  per-session runner holding its session's stream.

## 2. Messages

`Notice` lives in core's `types.proto`, beside `EventBook`, which carries
it. A separate file would have to import `types.proto` for `Cover` and
`UUID`, while `types.proto` would have to import it for `EventBook`, which
is a cycle. Meta-events were placed beside `EventPage` for the same reason
(14.106). Every message here is new and `EventBook` gains a field, so the
change is additive in the released core `v1` (14.113). `EventBook` is not
in the stored set (wire-versioning.md §1), so no stamp changes.

```proto
message EventBook {
  Cover cover = 1;
  Snapshot snapshot = 2;
  repeated EventPage pages = 3;
  uint64 next_sequence = 4;
  repeated Notice notices = 5;   // only in a notice book (§3); never stored
}

message Notice {
  oneof kind {
    PresenceRoster roster = 1;
    PresenceUp up = 2;
    PresenceDown down = 3;
  }
}

// Every subject present now, of the book's cover, that the receiver may see.
message PresenceRoster {
  UUID incarnation = 1;              // the presence board's; new at each start of the writer
  repeated PresenceUp present = 2;
  RosterState state = 3;
}

enum RosterState {
  ROSTER_STATE_UNSPECIFIED = 0;
  ROSTER_STATE_SETTLED = 1;          // absence means down
  ROSTER_STATE_SETTLING = 2;         // the writer started less than one grace ago: absence means unknown
}

message PresenceUp {
  Cover subject = 1;
  UUID presence_id = 2;              // this unbroken presence; its Down names it
  string holder = 3;                 // the holding call's name (FollowRequest.name, or the in-process holder's)
  google.protobuf.Timestamp since = 4;
}

message PresenceDown {
  Cover subject = 1;
  UUID presence_id = 2;
  string holder = 3;                 // the holder whose hold ended last
  PresenceEnd end = 4;
}

enum PresenceEnd {
  PRESENCE_END_UNSPECIFIED = 0;
  PRESENCE_END_ENDED = 1;            // the holding call ended, or its upstream was closed
  PRESENCE_END_LAPSED = 2;           // no heartbeat within the interval plus the timeout
  PRESENCE_END_DROPPED = 3;          // the writer dropped the holder as too slow (follow-credit.md §2)
  PRESENCE_END_REVOKED = 4;          // the holder's credential was revoked
  PRESENCE_END_RELEASED = 5;         // an in-process holder released it (§9)
}
```

The kinds are a oneof and the causes an enum, not flags (14.91). A later
kind is a new arm, which is additive, and a reader ignores an arm it does
not know.

## 3. Notice books, and the four rules

A **notice book** is an `EventBook` that carries `notices` and has no
pages and no snapshot. Its cover names the stream the notices are about.
A book carries either pages or notices, never both.

A roster is not about one stream: it is about every present subject of a
domain. So a roster's book has a cover that names the domain alone, with
no root (§6). `next_sequence` is unset (0) in every notice book, and a
reader never takes it as a head.

Four rules keep notices out of everything keyed on page sequences:

1. **Never stored.** The store port takes pages (`Write.events`, an
   `Append` of one stream's pages), never a book, so a notice cannot reach
   a store through it. Every path that turns a book into a write refuses a
   book that carries notices. The store-transfer importer is one such
   path, and so is any relay that writes. A load never fills `notices`.
   The conformance suite every store runs (in `angzarr-ports`) checks that
   loaded books carry no notices, and each book-to-write path has its own
   check.
2. **Never placed.** The bus, positions, settlement, the outbox and dead
   letters are all keyed on page sequences. The receiving edge (the
   follower's transport, a Subscribe reader in angzarr) splits notice books
   off before the bus and hands their notices to `Registry::notices` (§9).
   Hub, projector and policy dispatch never see a notice book.
3. **Never replayed or forked.** Notices are never stored, so no replay,
   rebuild or edition can contain one.
4. **Relays strip them.** Anything that forwards books into a store
   (`angzarr-store-transfer`, a remote relay) drops notice books. If it
   does not, rule 1 refuses the write.

**The cost.** The type no longer separates stored books from wire-only
ones. Rules 1 and 4 are held by tests and the conformance suite, not by
the compiler. A reader that ignores `notices` sees, in a notice book, a
cover with no pages. A reader that derives a resume point from "the last
page's sequence + 1" (queries-and-subscriptions.md §6) must skip a book
with no pages. That section gains this rule when notices are built.

**Not an envelope message, because** the owner ruled that every notice is
packed into an event book, as events are. That is how Follow and
`EventStreamService.Subscribe` both carry notices with no change to an
RPC's response type: a response type change would break Subscribe, which
is released.

## 4. Scope, and who may hold

**Per stream.** The subject is one stream. A follower is sent a notice
about it when both of these hold, which are the same two conditions that
decide whether it is sent that stream's books:

1. one of its `domains` is the subject's domain; and
2. the gate lets its identity read the subject
   (`authorize_streams(ReadOp::Follow, [subject])`, `Gate::owns`).

A roster is filtered the same way. A Subscribe reader is sent notices of
the stream it subscribed to (§8).

**Not per domain, per subscription, or every subscriber unfiltered,
because** of what each would show:

- a domain-wide "something is up" names nothing a reader can act on;
- a subscription's own presence would be keyed by a name that readers do
  not otherwise know;
- unfiltered fan-out would show streams a reader may not read.

**Holding.** `FollowRequest.present` lists the covers a Follow call holds
present for as long as it lives (follow-credit.md §1). Each cover must be
owned by the identity, and the identity must have the gate operation
`Present` (`ReadOp::Present`). Being allowed to follow a stream does not
imply being allowed to claim that it is alive. A cover the identity may
not hold refuses the call `PERMISSION_DENIED`, as an unowned stream
already does.

**Not a lease RPC renewed with a TTL**, because the holder already keeps
Follow open, so the call and its heartbeats are the lease with no extra
RPC.

**Not implicit presence for every owned stream**, because that would make
every reader look like a holder.

**Counted per subject, and named.**

- The first hold of a subject makes it Up, with that hold's `holder`.
- The end of its last hold makes it Down, after the grace (§5), naming
  that holder and its `end`.
- A second, concurrent holder of a subject already present changes nothing
  that a subscriber sees.

**Every reader permitted to read the subject's stream sees the holder's
name** in Up, Down and the roster. The name is the holding call's
`FollowRequest.name`, the remote projector's durable identity.

## 5. Heartbeat and liveness

**Through proxies, so at the application level.** Presence must work
through HTTP/2-terminating proxies, and such a proxy answers HTTP/2 PING
itself. A holder therefore proves it is alive with `Heartbeat` messages
on Follow's upstream (follow-credit.md §1). The listener's HTTP/2 keepalive
(`Listener::keepalive`) still closes dead connections. It is not the
presence keepalive.

**Defaults, all configurable:**

- **Heartbeat interval: 5 s.** A holding call sends a `Heartbeat` at
  least this often.
- **Timeout: 5 s.** A hold **lapses** when no heartbeat has arrived within
  the interval plus the timeout (10 s). A lapse ends the call's holds
  (`LAPSED`) and ends the call `UNAVAILABLE`, so the follower knows to
  rejoin.
- **Grace (`down_after`): 15 s.** When a subject's last hold ends, Down is
  published only if no new hold of it begins within the grace. A hold that
  begins inside the grace continues the presence under the same
  `presence_id`, and nothing is published.

A holder that dies is reported down about 25 s after its last heartbeat
(10 s to the lapse, then the 15 s grace). The grace absorbs rejoins that
are not deaths:

- the hourly `max_connection_age` close;
- a drop for slowness;
- a brief reconnect;
- a quick restart.

**How a hold ends:**

- the call ends, or its upstream is half-closed (`ENDED`);
- no heartbeat arrives in time (`LAPSED`);
- the writer drops the call as too slow (`DROPPED`);
- its credential is revoked as the hub revalidates (`REVOKED`).

A slow follower that still sends heartbeats keeps its presence until it is
dropped (follow-credit.md §3).

**Liveness, not progress.** A heartbeat proves that the holder's process
sends heartbeats, not that its work progresses. Detecting progress is the
application's concern, from its facts.

## 6. What a subscriber sees, given nothing is persisted

1. **Every join starts with rosters.** Before any committed book, a Follow
   sends one roster book per followed domain. Its cover names the domain
   alone, and its one notice is a `PresenceRoster` listing every subject of
   that domain present now that the follower may see (§4), with the
   board's `incarnation`. A roster may list no one.
2. **Then changes.** `PresenceUp` and `PresenceDown` follow, each in a
   notice book whose cover is its subject, in the order the board made them
   for each subject. They have no order relative to committed books, as
   books have none across streams. A reader must not conclude that a Down
   came "after event N".
3. **Losing the call means unknown, not down.** When a follower's call
   ends for any reason, it knows nothing about presence until its next
   roster. A Down is only what a `PresenceDown`, or a settled roster's
   absence, says.
4. **The roster replaces, it does not merge.** At a rejoin, for each
   subject:
   - same `incarnation` and same `presence_id`: the presence continued
     unbroken;
   - same `incarnation` and a different `presence_id`: the subject went
     down and came back while the follower was away; what it missed is not
     replayed, but it can tell that it happened;
   - absent from a `SETTLED` roster: down;
   - a new `incarnation`: the writer restarted and every earlier presence
     is void.
5. **After a writer restart, the roster settles.** For one grace after the
   writer starts, rosters are `SETTLING`: holders are still rejoining, so
   absence means unknown, and Ups arrive as holders return. When the grace
   has passed, every follower is sent a fresh roster per domain, marked
   `SETTLED`, and absence from it means down.

   **Not rosters as they stand, because** every restart would report every
   live holder down. **Not a persisted roster, because** notices are never
   persisted.
6. **A stale Down is ignored.** A Down whose `presence_id` is not the
   subscriber's current presence of that subject is from an older presence.
7. **Notices take credit.** Each notice book, roster books included, takes
   one place in the follower's unsent channel (follow-credit.md §2). A
   follower dropped as too slow loses the notices queued for it. Item 3
   makes everything unknown, and item 4 restores the present at the
   rejoin.

## 7. The writer's side: one board, every edge

The presence state lives in one place per writer process: a **presence
board** in angzarr-bus. It is runtime-agnostic, so it builds for `wasm32`.

```rust
// angzarr-bus: a sketch, not an API commitment
impl Board {
    /// Hold `subject` present for `holder` until the Hold is dropped with its end.
    pub fn hold(&self, subject: Cover, holder: &str) -> Hold;
    /// The roster now, then every change, for the subjects `sees` admits.
    pub fn watch(&self, sees: impl Fn(&Cover) -> bool) -> (Vec<PresenceRoster>, Changes);
}
```

- **Follow** (`TailHub`). A call with `present` takes a `Hold` per cover
  and keeps its heartbeat timer. Every call watches the board, filtered as
  §4 says, and sends roster books first, then change books, through the
  same unsent channel as its committed books. Fan-out uses `try_send`, as
  `publish` does: a full channel drops the follower and never waits.
- **Subscribe** watches the same board (§8).
- **The embedded kernel** takes the same board (§9). So presence held
  in-process is seen by remote followers, and presence held remotely is
  seen by in-process handlers.

**One board per writer process.** That is a stated limit. Holders and
followers of a domain meet at one writer. A follower of another process
does not see presence held on this one.

**Not a relay between writers now, because** the distributed runtime is
retired. A relay belongs to its return.

## 8. EventStreamService.Subscribe

Subscribe carries notice books as they are: its response type is still
`EventBook`, so nothing in it breaks. For a stream subscription
(`StreamFrom`), the reader is sent:

- after its catch-up, one roster book whose cover is the subscribed stream,
  listing that stream's presence, or no one;
- then that stream's `PresenceUp` and `PresenceDown` books.

A reader unaware of the field sees a book with a cover and no pages.
Subscribe has no upstream, so a Subscribe reader can watch presence but
cannot hold it. A Subscribe with an envelope, or other changes to it,
belong to the next package, which may be built sooner than planned.

Still to settle when this is built:

- **The SSE/JSON binding.** A notice book must transcode to JSON with its
  `notices` field and no `pages`, and SSE readers must receive it as one
  event. This needs to be verified against the HTTP gateway.
- **Correlation subscriptions** (`CorrelationFrom`). A correlation spans
  streams that are not known in advance, so it has no fixed subjects. No
  notices are sent on a correlation subscription until a rule for its
  subjects is ruled.

## 9. How embedded mirrors it

- **Holding in-process.** `App::present(cover, holder) -> Hold`. Dropping
  the `Hold` ends the hold (`RELEASED`), and Down follows after the grace,
  timed by the bus's `Timer`. In-process there is no heartbeat and no lapse:
  an in-process holder that hangs stays present, because its liveness is
  its guard's lifetime. This divergence is a tag, with that reason, on
  every scenario that needs a lapse.
- **Watching.** `Registry::notices(domains, impl NoticeHandler)` is a
  registration of its own. It is not a projector: it has no positions,
  settlement, credit, dead letters or retries.
  - It is handed the roster per domain when the app starts, then the
    changes of its domains, at most once each.
  - A slow handler is not waited for. Its notices are dropped, and it is
    handed fresh rosters.
  - The same registration receives the notices that the receiving edge
    splits off a Follow or Subscribe stream (§3 rule 2).
- **Not an optional method on projector sinks, because** a projector's
  contract (positions, settlement, dead letters) does not apply to a
  notice, and joining the two would invite treating a notice as a
  delivery.
- **Unchanged.** No store, migration or port changes. `angzarr-embedded`
  and `angzarr-router` still build for `wasm32`.

## 10. Why a notice, and not an event

1. **An event stays true; a presence does not.** An event is a fact about
   the past, true for good. "Up" is true only while a call lives.
2. **A Down has no reliable writer.** The holder that goes down cannot
   write its own Down. If the writer process dies first, a stored Up
   outlives everything, and fixing that needs a sweeper at every start,
   which can crash too. The roster has no such gap: it is rebuilt from
   live calls, so it is right by construction.
3. **Transport noise would become history.** Every connect, hourly close,
   drop and flap would run the pipeline: dedup, the expected-sequence
   check (contending with the stream's business commands), policies,
   projectors and sinks. It would then be stored, upcast and retained
   forever.
4. **The layers forbid it.** The remote projector is a projector, and
   projectors never write. Events come from aggregates deciding commands
   or facts.
5. **Replays and forks would lie.** A rebuilt read model or a forked
   edition would re-project false liveness.
6. **Liveness is one process's observation; a stream is global.** One
   stream's events are one truth for every reader. Presence is what one
   writer process observes (§7).

What is recorded instead is the business consequence an application
decides from a notice, such as a supervisor that sees a Down, judges a run
crashed, and records that fact.

**Not presence as a persisted lease** (Kubernetes `Lease` objects, keys
with a TTL), because:

- every renewal is a write;
- a dead holder is seen only when the TTL runs out;
- the stored record has problems 2 and 5.

**Prior art** (from knowledge, not re-verified):

- ZooKeeper's ephemeral znodes are bound to the session, end after a
  timeout, and are watched. On reconnect the client re-reads the present
  state.
- Phoenix Presence sends `presence_state` on join, then `presence_diff`.

This design is that pair, rosters then changes, bound to a call with a
heartbeat and a grace.

## 11. Scenarios to write

Coordinator-contract scenarios, generic, with IDs assigned when they are
written (`features/README.md`). In embedded, each is either bound, or
tagged with its reason (the lapse cases).

- A follower that joins is told, first, every stream present in its
  domains that it may read.
- A stream whose holder leaves is reported down, after the grace, with
  its holder and why, and only to readers entitled to the stream.
- A holder that rejoins within the grace is not reported down.
- A holder that stops sending heartbeats is reported down as lapsed
  (tagged in embedded: no lapse in-process).
- A holder behind a proxy that answers pings itself is still reported
  down when its heartbeats stop.
- A follower that was away is told the present state, not what it missed,
  and can tell that a presence was replaced.
- After the writer restarts, presence is reported unsettled until holders
  have had one grace to return, then settled.
- A holder may not hold a stream it does not own, or without the right to
  hold presence.
- A notice is never stored: a read of the stream, a rebuilt projection
  and an exported store show no trace of presence.
- A book carrying notices is refused by every path that writes books to a
  store.
- A stream subscriber is told its stream's presence after its catch-up,
  then its changes.
- A notice reaches an in-process notice handler and never a projector or a
  policy.
