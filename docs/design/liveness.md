# Liveness: one API, its mechanism selectable

**Status:** normative (decision 14.167, the owner's rulings, 2026-12-16: "app level heartbeat, and we'll likely need it between coordinators and driven grpc as well. one code block"; "one api for keepalive/heartbeat, lets make it adjustable/selectable/trivial to change. but children keep health as a default"). The one definition of how angzarr learns that a party it depends on is still there: every use names this document, its mechanism and what it does with the outcome.

One party, the **watcher**, must learn when another, the **holder**, has
gone without a word. Every use does it through one API; the mechanism
underneath is selected per use, by the host's configuration.

## 1. The API

- **The watcher's outcome.** For each holder it watches, the watcher
  answers one of two outcomes, `alive` or `lost`, and is woken at each
  change, now and on change, as a health service answers. A holder is
  `alive` from its first sign until the mechanism declares it `lost`.
- **The holder's duty.** Whatever the holder must do for the watcher to
  see it alive (renew a lease, serve health, answer pings), started when
  it starts and stopped when it stops; a holder that stops tells the
  watcher where the mechanism can (§2), so it is `lost` at once.
- **The users consume the outcome, never a mechanism.** Supervision, the
  admin application and any later use act on `alive` and `lost` alone, so
  switching the mechanism changes none of them.
- **One code path.** angzarr implements the API once, with each
  mechanism behind it: one shared code block for the watcher's side and
  one for the holder's, whatever the use.
- **Selected by configuration.** Each use names its default mechanism
  (§3); the host switches it with one setting, `liveness.mechanism`
  (`heartbeat`, `health` or `keepalive`), per use, and every parameter
  below is the host's to override. Timers run on the host's timer and
  calls on its executor: the runtime starts no timer or task of its own.

## 2. The mechanisms

**`heartbeat`: an application-level lease.**

- The holder sends a renewal, an ordinary unary call carrying who it
  is, every `heartbeat_interval`; the first creates the lease and every
  later one is the same call. The watcher keeps the lease in its memory
  and answers each renewal with it, `lease`.
- A renewal of a holder the watcher does not know creates the lease, so a
  restarted watcher is refilled within one interval and no holder has to
  notice the restart.
- A lease with no renewal for `lease` expires: `lost`. A holder that
  stops sends a release: `lost` at once. A failed renewal is sent again
  at the next interval, and nothing else retries it.
- Defaults: `heartbeat_interval` 10 s, never above a third of the lease
  answered (the holder renews at the smaller); `lease` 30 s, at least
  twice the interval, else the configuration is refused
  (`ANGZARR_REASON_CONFIG_INVALID`). A holder misses two renewals before
  it is lost.
- It crosses anything that carries the call: an HTTP/2-terminating proxy
  answers HTTP/2 PING itself, so a holder behind one would look alive to
  keepalive after it died (decision 14.117's finding), but not to a
  renewal.

**`health`: the gRPC health watch and a periodic liveness check.**

- The holder serves `grpc.health.v1.Health` with its statuses
  ([health.md](health.md) §1). The watcher watches `angzarr-liveness`
  (`Health/Watch`), and every `check_interval` also sends a
  `Health/Check` of it with a `check_deadline`, the one probe a watch
  cannot replace: a wedged holder's watch stays open, still SERVING,
  while it answers nothing.
- One failed observation (a status other than SERVING, a check failing
  or passing its deadline) is not acted on: the holder is
  `lost` once `failure_threshold` consecutive observations failed, and
  `alive` again at the first SERVING. A watch that ends is no observation:
  it is opened again, on a new connection.
- Its parameters and their defaults are child supervision's
  ([child-protocol.md](child-protocol.md) §8; `failure_threshold` 3, at
  least 1). The holder's stop is told by its liveness going NOT_SERVING
  as its server stops; a watcher ignores it during a stop it started
  itself.
- It also says what the other mechanisms cannot: readiness, which a
  user may watch beside the outcome (supervision does, §3).

**`keepalive`: transport keepalive (HTTP/2 PING, gRFC A8).**

- On a connection the holder holds open to the watcher (or the watcher
  to the holder), each side pings every `keepalive_time` and counts the
  connection dead when a ping is unanswered for `keepalive_timeout`:
  `lost`. The side receiving pings permits them as often as
  `keepalive_min_time`. A holder that stops closes the connection: `lost`
  at once.
- Defaults: `keepalive_time` 20 s, `keepalive_timeout` 10 s,
  `keepalive_min_time` 10 s.
- Only where no HTTP/2-terminating proxy sits between the two: one would
  answer the pings itself. Selecting it is the host's statement that
  none does.

## 3. The uses, and their defaults

```text
  use                                         default     watcher
  a host and its local child processes        health      the host
  the admin registration                      heartbeat   the admin application
  a coordinator and the components it drives  keepalive   the coordinator
    over a network
```

- **A host and its child processes** ([child-protocol.md](child-protocol.md)
  §8): `health`, the default for children. The child's socket is the
  host's own, with no proxy between, and health already carries the
  readiness supervision needs. Supervision acts on the outcome: `lost`
  for its grace restarts the child, with its backoff, limit and reset
  window, unchanged; readiness, which it watches beside the outcome,
  withdraws calls and never restarts.
- **The admin registration** ([admin.md](admin.md) §2.4): `heartbeat`.
  `RegisterAdmin`, the same request as the registration, is the renewal;
  `DeregisterAdmin` the release. `lost` drops the instance as a target of
  forwarded calls. Its registrations are the admin application's memory,
  so a renewal refilling a restarted watcher is what keeps them.
- **A coordinator and the gRPC components it drives across a network**
  (business processes: an aggregate's, driven by its pipeline,
  [pipeline.md](pipeline.md); a projector's, a policy's or a
  reactor's, driven by the event receiver's coordinator,
  [event-receivers.md](event-receivers.md)): `keepalive`, on the
  coordinator's own connection and only while a stream is open on it, with a
  `keepalive_time` of 45 s and a `keepalive_timeout` of 15 s `[proposed]`, so a
  machine that vanished is noticed after about a minute. The business process
  permits a ping every 30 s (`keepalive_min_time`) `[proposed]`. A host that sets
  other times sets both ends, `keepalive_min_time` below `keepalive_time`, or the
  server ends the connection for too many pings. `lost` breaks the connection,
  and with it each call on it, which counts as a crash of the logic
  ([handler-contract.md](handler-contract.md) §9). A coordinator re-describes
  its business process whenever its channel comes
  back up ([component-registration.md](component-registration.md) §4).

**What it replaces, and what it does not.** Decision 14.117's
`Heartbeat` on Follow's upstream (a beat every 5 s, a lapse 5 s after,
a 15 s grace) went with Follow (decision 14.134); `heartbeat` here is
the one application-level heartbeat now. Presence where NATS is the bus
stays NATS KV's TTL (decision 14.134: presence is not core), a broker's
own lease, in which NATS is the watcher: not this API, and not angzarr's
code. Neither is grpc.health's meaning: [health.md](health.md) still
says whether to restart a process and whether to send it calls; this
API only carries one of its statuses as a mechanism.
