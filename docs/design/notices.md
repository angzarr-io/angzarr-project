# Notices: transient presence, pushed beside the events

**Status:** PROPOSED, for the owner's ruling (decision 14.117, proposed, not
ruled). The owner's direction, which this proposal works out: whether a
process holding a stream is up or down is an angzarr NOTICE, not an event.
The remote projector keeps a keepalive with each holder and pushes up and
down notices to every subscriber, and notices are never persisted. Nothing
in `proto/` or in angzarr's code is changed by this document. The wire
sketched here is for `tail.proto`, which is still in angzarr's workspace
(see [follow-credit.md](follow-credit.md), 14.116, proposed), and for a new
core file.

## 1. What angzarr has today

angzarr has no notice concept. A search of this spec (`proto/`,
`features/`, `docs/design/`, `site/src`) and of angzarr's workspace
(`crates/`, `docs/`) for notice, presence, liveness, keepalive and heartbeat
finds no message, RPC, trait or design text for transient state. It finds
only two things:

- `Listener::keepalive` (angzarr `crates/angzarr-coordinator-grpc/src/
  server.rs`): an HTTP/2 PING every 60 s, with a connection closed when a
  ping goes unanswered for 20 s. It ends dead connections and tells no one.
- `Listener::max_connection_age` (1 h, plus a 30 s grace): every
  connection, Follow included, is closed hourly, and the subscriber
  rejoins.

Everything that reaches a subscriber today is a committed `EventBook`:
persisted, sequenced, replayable, deduplicated by (stream, sequence).

## 2. What a notice is

A **notice** is a statement by the transport about the present: what is
true now, and nothing about history. It is:

- **Never persisted.** No store, outbox, dead letter, position or
  CloudEvents sink holds one.
- **Unsequenced.** It has no stream sequence. Nobody deduplicates it,
  acknowledges it, retries it or dead-letters it.
- **Live only.** It reaches the subscribers connected when it is made. A
  subscriber that was away is not sent the notices it missed. When it joins
  it is sent the present state, the **roster** (§5).
- **The transport's.** No component handler returns a notice, and none is
  handed one through the component contract. The transport emits it, from
  what the transport itself observes. Applications read notices, and when
  a notice leads to a business conclusion, they record that conclusion as
  a fact.

**Presence** is the one kind proposed. A *subject*, one stream named by its
`Cover`, is **present** while at least one live call holds it. A holder is
typically the process that owns the stream, such as a per-session runner
holding its session's stream. The notices are:

- **Up**: the subject became present. It names a fresh `presence_id`.
- **Down**: the subject stopped being present. It names the `presence_id`
  that ended.
- **Roster**: on joining, the subscriber is sent every subject present now
  that it may see.

## 3. Shape

### 3.1 Core messages (a new file, `io/angzarr/v1/notice.proto`)

`Notice` is core because both transports and the embedded runtime carry
it. It is not in the stored set (wire-versioning.md §1), so it needs no
stamp, and new messages in the released core `v1` are additive (14.113).

```proto
// A statement by the transport about the present. Never persisted.
message Notice {
  oneof kind {
    PresenceRoster roster = 1;
    PresenceUp up = 2;
    PresenceDown down = 3;
  }
}

// Every subject present now that the receiver may see. Always the first
// item of a join.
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
  UUID presence_id = 2;              // this unbroken presence; a Down names it
  google.protobuf.Timestamp since = 3;
}

message PresenceDown {
  Cover subject = 1;
  UUID presence_id = 2;
  PresenceEnd end = 3;               // informational: what the transport saw
}

enum PresenceEnd {
  PRESENCE_END_UNSPECIFIED = 0;
  PRESENCE_END_ENDED = 1;            // the holding call ended: closed, cancelled, connection lost or keepalive lapsed (one case to the server)
  PRESENCE_END_DROPPED = 2;          // the writer dropped the holder for not reading (follow-credit.md)
  PRESENCE_END_REVOKED = 3;          // the holder's credential was revoked
  PRESENCE_END_RELEASED = 4;         // an in-process holder released it (embedded, §7)
}
```

The kinds are a oneof and an enum, not flags (14.91). Later kinds are new
arms, which is additive. A reader ignores a notice whose arm it does not
know.

### 3.2 On the Follow stream (`tail.proto`, before it enters the spec)

```proto
rpc Follow(FollowRequest) returns (stream FollowResponse);

message FollowRequest {
  string name = 1;
  repeated string domains = 2;
  uint32 credit = 3;
  // Streams this call holds present while it lives. Each must be owned by
  // the identity, and the identity must have the Present operation.
  repeated io.angzarr.v1.Cover present = 4;
}

message FollowResponse {
  oneof item {
    io.angzarr.v1.EventBook book = 1;
    io.angzarr.v1.Notice notice = 2;
  }
}
```

The envelope must be in place before `tail.proto` is released. Changing a
released RPC's response type is a break (buf 1.65, `WIRE_JSON`:
`changed response type`), and that would mean a new RPC or package
(follow-credit.md, open question 2). `present` is a new field, so it is
additive at any time.

### 3.3 Scope: per stream, filtered as books are

The subject is one stream. A notice about it goes to a follower when two
conditions hold, both the same ones that decide whether the follower is
sent that stream's books:

1. one of the follower's `domains` is the subject's domain; and
2. the gate lets the follower's identity read the subject
   (`authorize_streams(ReadOp::Follow, [subject])`, `Gate::owns`).

A roster is filtered the same way. "Every subscriber" therefore means
every subscriber entitled to see the subject's stream. Holding a presence
needs the identity to own the subject and to have a new gate operation,
`Present` (`ReadOp::Present`). The operation is separate because being
allowed to follow a stream does not imply being allowed to claim it is
alive. A `present` cover the identity may not hold is refused
`PERMISSION_DENIED`, as an unowned stream already is, and the call does not
start.

Presence is **per subject, counted**. The first hold of a subject makes it
Up, and the end of its last hold makes it Down, after the grace (§4). A
second holder of a subject that is already present changes nothing that a
subscriber sees. Notices do not name holders, so they reveal no
subscriber's name to other subscribers (open question 6).

## 4. Keepalive and liveness

**The hold is the call.** A Follow with `present` holds its subjects for
as long as the call lives. The hold ends when:

- the call ends, through the client closing or cancelling it, the
  connection closing, or the listener's keepalive lapsing and closing the
  connection. The server cannot tell these apart, so all of them are
  `ENDED`;
- the writer drops it for not reading (`DROPPED`); or
- its credential is revoked, which the hub sees as it revalidates
  (`REVOKED`).

**The keepalive is the listener's HTTP/2 PING** (`Listener::keepalive`),
which already exists. A holder that is alive answers PINGs from its HTTP/2
stack, however long it is idle. A holder that is gone, frozen
(`SIGSTOP`) or partitioned does not answer, and the connection is closed
after interval plus timeout. A listener that serves presence should be set
much tighter than the 60 s/20 s default. The proposal is 5 s/5 s, so a dead
holder is noticed within about 10 s (open question 3).

**The grace (`down_after`)**. When a subject's last hold ends, the board
waits `down_after` before it publishes Down. If a new hold of the subject
starts within the grace, nothing is published, and the presence goes on
under the same `presence_id`. The grace covers the rejoins that are
routine and not deaths:

- the hourly `max_connection_age` close;
- a drop and rejoin;
- a brief reconnect;
- a holder restarting quickly.

The proposed default is 15 s. A holder that really died is therefore
reported within about 25 s (lapse plus grace), and a rejoin inside the
grace is invisible.

**Liveness, not progress.** A hold proves that the holder's HTTP/2 stack
answers. It does not prove that the holder's work is progressing. A holder
whose own logic is stuck while its runtime answers PINGs stays present.
Detecting progress is the application's concern, from its facts (for
example, a turn that was queued and never started).

**Through a proxy.** HTTP/2 PING is hop-by-hop: an HTTP/2-terminating
proxy answers it, which proves the proxy is alive and says nothing about
the holder. Holders are expected to connect directly (UDS or loopback,
which is the case that motivates this proposal). Presence through such a
proxy needs a heartbeat at the application level, upstream, which is
follow-credit.md's option (a) as a new RPC (open question 4).

## 5. What a subscriber sees, given nothing is persisted

1. **Every join starts with a roster.** The first item of every Follow is
   a `PresenceRoster`, sent before any book: every subject present now that
   the subscriber may see (§3.3), with the board's `incarnation`. Under the
   recommendation of follow-credit.md (open question 2) this is also the
   subscriber's confirmation that it has joined.
2. **Then changes.** After the roster come `PresenceUp` and `PresenceDown`
   notices, in the order the board made them for each subject. They have no
   order relative to books, of the subject's stream or of any other (as
   books have none across streams). A reader must not conclude that a
   Down came "after event N".
3. **Losing the stream means unknown, not down.** When a subscriber's
   Follow ends for any reason, it knows nothing about presence until its
   next roster. It must treat every subject as unknown, never as down. A
   Down is only what a Down notice, or a settled roster's absence, says.
4. **The roster replaces, it does not merge.** At a rejoin, for each
   subject the subscriber held:
   - Same `incarnation` and same `presence_id`: the presence continued
     unbroken while the subscriber was away.
   - Same `incarnation` and a different `presence_id`: the subject went
     down and came back while the subscriber was away. The notices it
     missed are not replayed, but it can tell that they happened.
   - Absent from a `SETTLED` roster: down.
   - A new `incarnation`: the writer restarted, and every earlier presence
     is void. The roster is `SETTLING` for one grace after the writer
     starts, because holders are still rejoining. While it settles,
     absence means unknown, and the board sends Up notices as holders
     return. When the grace has passed, the board sends a fresh
     `PresenceRoster` marked `SETTLED`, and absence from it means down.
5. **A stale Down is ignored.** A Down whose `presence_id` is not the
   subscriber's current presence of that subject belongs to an older
   presence and is ignored.
6. **Notices take credit.** Each notice, a roster included, takes one place
   in the subscriber's unsent channel (follow-credit.md §6). A subscriber
   dropped because the channel is full loses the notices queued in it. That
   is harmless: rule 3 makes everything unknown, and rule 4 restores the
   present state at the rejoin.

## 6. The writer's side: one board, two edges

The presence state lives in one place per writer process: a **presence
board** in angzarr-bus (runtime-agnostic, so it builds for `wasm32`).

```rust
// angzarr-bus: a sketch, not an API commitment
pub struct Board { /* incarnation, holds per subject, grace timer */ }
impl Board {
    /// Hold `subject` present until the Hold is dropped (then Down after the grace).
    pub fn hold(&self, subject: Cover, end: impl Into<PresenceEnd>) -> Hold;
    /// The roster now, then every change, for the subjects `sees` admits.
    pub fn watch(&self, sees: impl Fn(&Cover) -> bool) -> (PresenceRoster, Changes);
}
```

- **The gRPC edge.** `TailHub` (`tail.rs`) takes the board. A Follow with
  `present` takes a `Hold` for each of its covers, and the hold is dropped
  with the call, with the end that ended it. Each Follow also watches the
  board, filtered by §3.3. It sends the roster first, then the changes,
  through the same unsent channel as books.
- **The kernel's edge.** The embedded kernel takes the same board (§7). So
  presence held in-process is seen by remote followers, and presence held
  by a remote follower is seen by in-process notice handlers.
- **Publishing never waits.** Fanning out a notice uses `try_send`, as
  `publish` does. A subscriber whose channel is full is dropped, never
  waited for.

Presence is per writer process. Two writer processes have two boards, and
neither sees the other's holders. A deployment that spreads one domain's
holders over several writers needs a relay, which is not specified here
(open question 9).

## 7. How embedded mirrors it

- **Holding in-process.** `App::present(cover) -> Hold`. Dropping the
  `Hold` ends it (`RELEASED`), and Down follows after the grace, timed by
  the bus's `Timer`. There is no network, so there is no lapse. This is a
  divergence: an in-process holder that hangs stays present, because its
  liveness is its guard's lifetime. It is recorded as a tag on the
  scenarios that need a lapse, with that reason.
- **Watching in-process.** `Registry::notices(domains, impl
  NoticeHandler)`, a registration of its own. It is not a projector: it has
  no positions, settlement, credit, dead letters or retries. It is handed
  the roster first, when the app starts, and then the changes of its
  domains, at most once each. A handler that is slow is not waited for;
  its notices are dropped and it is handed a fresh roster. This mirrors
  §5's rule 6.
- **Followed remotely.** The app's `TailHub` and its in-process handlers
  share the one board (§6), so both see the same presence.
- **Absent from the plain path.** No store, migration or port changes.
  `angzarr-embedded` and `angzarr-router` still build for `wasm32`. A
  build without the `tail` feature has the board and in-process presence
  only.

## 8. Why a notice, and not an event

The owner ruled this. The reasons, which also apply to any later kind of
notice:

1. **An event stays true, and a presence does not.** An event states a
   fact about the past, true for good. "Up" is true only while a
   connection lives. A stored `Up`, replayed tomorrow, says nothing about
   tomorrow, and a reader would have to learn the connection's fate from
   somewhere else.
2. **A Down has no reliable writer.** The holder that goes down cannot
   write its own Down. The writer's process can, but if that process dies
   first, the store says Up forever. Then a sweeper has to write Downs at
   every start, and the sweeper can crash too. The roster has no such
   gap: it is rebuilt from live calls, so it is right by construction.
3. **Transport noise would become history.** Every connect, hourly
   connection-age close, drop and flap would append to the subject's
   stream. It would run the whole pipeline (dedup, the expected-sequence
   check, which contends with the stream's business commands, policies,
   projectors, CloudEvents sinks), and it would be stored, upcast and
   retained forever.
4. **The layers forbid it.** The remote projector is a projector, and
   projectors never write. Events come from aggregates deciding commands
   or facts. A transport writing domain events, or an aggregate made to
   accept liveness from a transport, breaks both rules.
5. **Replays and forks would lie.** A rebuilt read model or a forked
   edition would re-project old Ups and Downs as liveness in a timeline
   where no connection exists.
6. **Liveness is local to a process, and a stream is global.** One
   stream's events are one truth for every reader. Presence is what one
   writer process observes (§6).

What *is* recorded is a business consequence that an application decides
from notices. For example, a supervisor that sees a Down, judges a run
crashed, and records that as a fact.

## 9. The alternatives, as rationale

- **Presence as events.** Not this, because of §8.
- **Presence as a persisted lease** (a stored record with a TTL that the
  holder renews, like Kubernetes `Lease` objects or keys with a TTL):
  every renewal is a write, a dead holder is visible only when its TTL
  runs out, and the stored record has §8's problems 2 and 5.
- **A lease RPC** (`Present(subject, ttl)`, renewed by unary calls, like
  Consul sessions with a TTL): it works through proxies and is separate
  from Follow, but it costs a call every renewal, a holder's death is seen
  only when the TTL runs out, and the server keeps lease state that a
  restart forgets anyway. Holding presence on the call that is already open
  gives the same thing with no renewals. Not this, unless proxies are
  ruled in (open question 4).
- **A separate notices stream** (`Notices(NoticesRequest) returns (stream
  Notice)`): additive at any time, and the way to offer notices to
  `EventStreamService.Subscribe` users later. For a follower it would mean
  a second call, a second gate check and a second roster to match up with
  its books. The arm on Follow costs neither, while Follow is still
  unreleased. Not this for Follow. It is the route for Subscribe, if that
  is wanted (open question 5).
- **A field on `EventBook`**: it would put a transport concern into core's
  book, which every reader and the store's tools would then carry. Not
  this.
- **gRPC metadata or trailers**: they exist only at a call's start and
  end. Not this.
- **Scope per domain, per subscription, or global**: see §3.3 and open
  question 1.
- **Prior art (from knowledge, not re-verified).** ZooKeeper's ephemeral
  znodes: they are bound to the session, end after a session timeout (the
  grace), and are watched; on reconnect a client reads the present state
  again, and missed transitions are not replayed. Phoenix Presence: a
  `presence_state` on join, then `presence_diff` messages. This proposal is
  the same pair, roster then changes, bound to a connection with a grace.

## 10. EventStreamService.Subscribe

Subscribe is released (`stream.proto`) and answers `stream EventBook`, with
an SSE binding. Adding a notice arm would change its response type, which
is a break. So Subscribe stays as it is. If its subscribers need presence,
it comes as a separate `Notices` RPC (additive in `v1`), or in a later
package's Subscribe (open question 5).

## 11. Scenarios to write once ruled

These are coordinator-contract, generic, with IDs assigned at authoring
(`features/README.md`). In embedded, each is bound, or tagged with its
reason (the lapse cases):

- A follower that joins is told, first, every stream present that it may
  see.
- A stream whose holder leaves is reported down, to followers entitled to
  it only, after the grace.
- A holder that rejoins within the grace is not reported down.
- A holder that stops answering is reported down (tagged in embedded: no
  lapse in-process).
- A follower that was away is told the present state, not what it missed,
  and can tell that a presence was replaced.
- After the writer restarts, presence is reported unsettled until the
  holders have had one grace to return.
- A holder may not hold a stream it does not own.
- No notice is stored: a rebuilt projection and a read of the stream show
  no trace of presence.

## 12. Open questions for the owner

1. **What is a notice's scope?** A presence notice must reach "every
   subscriber", but subscribers differ in what the gate lets them read. The
   options are (a) per stream: the subject is one stream, sent to
   followers of its domain whom the gate lets read it, exactly as its books
   are; (b) per domain: "something in domain D is up", without the
   stream; (c) per subscription: a follower's own presence, by name; (d)
   every connected subscriber, unfiltered. Recommendation: (a). It reuses
   the gate's unit of authority, names something a reader can act on, and
   leaks nothing that the reader could not already read.

2. **How does a process declare that it holds a stream present?** The
   options are (a) a `present` list of covers on `FollowRequest`, held for
   the life of that call, which needs the identity to own each cover and
   to have a new gate operation, `Present`; (b) a separate lease RPC
   renewed with a TTL; (c) implicitly, with every follower present for
   every stream it owns. Recommendation: (a). The holder already keeps
   Follow open, so the call is the keepalive with no renewals. (c) would
   make every reader look like a holder.

3. **How fast is a dead holder reported?** A Down waits for the keepalive
   to lapse and then a grace, which absorbs routine rejoins (the hourly
   connection-age close, a drop, a quick restart). The listener defaults
   (PING every 60 s, 20 s timeout) would report a dead holder after about
   95 s. The options are (a) a grace of 15 s and, on listeners serving
   presence, a 5 s PING with a 5 s timeout: about 25 s, with rejoins under
   15 s invisible; (b) shorter, with more false Downs; (c) longer, with
   slower detection. Recommendation: (a), both as configurable defaults.

4. **Must presence work through an HTTP/2-terminating proxy?** HTTP/2 PING
   is hop-by-hop, so behind such a proxy the keepalive proves the proxy,
   not the holder. The options are (a) no: holders connect directly (UDS,
   loopback, or a TLS port with no terminating hop), and the PING is the
   keepalive; (b) yes: an application-level heartbeat upstream, which means
   a bidirectional Follow (follow-credit.md option (a)) added as a new RPC;
   (c) yes, through a unary heartbeat RPC with a TTL. Recommendation: (a)
   now. (b) can be added later without breaking anything.

5. **Do EventStreamService.Subscribe users get notices?** Subscribe is
   released and answers bare `EventBook`s, with an SSE binding, so adding an
   arm would break it. The options are (a) not now: notices ride only
   Follow; (b) a new `Notices` RPC beside Subscribe (additive); (c) a
   Subscribe in a later package with an envelope. Recommendation: (a), then
   (b) when a Subscribe user needs it.

6. **What does a Down say?** The server can tell only some causes apart:
   a call that ended (closed, cancelled, lost and lapsed all look the
   same), a drop for not reading, a revocation, or an in-process release.
   The options are (a) carry `PresenceEnd` (ENDED, DROPPED, REVOKED,
   RELEASED) as information that business logic must not decide on, with
   no holder name; (b) no cause at all; (c) the cause and the holder's
   name. Recommendation: (a). It helps operators, and a holder's name would
   show one subscriber's identity to others.

7. **What does a subscriber see right after the writer restarts?** No
   presence survives a restart, and holders rejoin over the next moments,
   so a roster made at once would show live holders as absent. The options
   are (a) mark the roster `SETTLING` for one grace after the start, so
   absence means unknown, then send a `SETTLED` roster; (b) send rosters
   as they are, accepting a burst of false Downs at every restart; (c)
   persist the last roster so it can be restored, which contradicts "never
   persisted". Recommendation: (a).

8. **How does an in-process handler receive notices in embedded?** The
   options are (a) a registration of its own, `Registry::notices(domains,
   handler)`, with no positions, settlement, credit or retries, handed the
   roster then the changes; (b) an optional method on projector sinks, so
   one component gets both. Recommendation: (a). A projector's contract
   (positions, settlement, dead letters) does not apply to a notice, and
   mixing them would invite treating a notice as a delivery.

9. **What happens with more than one writer process?** Presence is held
   on the board of the process a holder is connected to, so followers of
   another process do not see it. The options are (a) state it as a limit:
   one board per writer process, and a domain's holders and followers meet
   at one writer; (b) design a relay of notices between writers now.
   Recommendation: (a). The distributed runtime is retired, and a relay
   belongs to its return.
