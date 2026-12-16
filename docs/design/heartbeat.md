# Heartbeat: the one lease

**Status:** normative (decision 14.167, the owner's ruling, 2026-12-16: "app level heartbeat, and we'll likely need it between coordinators and driven grpc as well. one code block"). The one definition of an application-level heartbeat in angzarr: every use names this document and states only what it renews and what an expiry does.

How one party learns that another is still there, when the other may die
without a word: the other renews a lease on an interval, and a lease not
renewed in time expires.

## 1. The mechanism

- **A holder and a watcher.** The holder wants to be known to the
  watcher; the watcher keeps a lease per holder, in its memory.
- **Renewal is the heartbeat.** The holder sends a renewal every
  `heartbeat_interval`. A renewal is an ordinary application call, unary,
  carrying who the holder is; the first one creates the lease, and every
  later one is the same call. The watcher answers each with the lease it
  holds, `lease`.
- **A renewal of an unknown holder creates the lease.** So a watcher
  that restarted, knowing no one, is refilled by the next renewals,
  within one interval, and no holder has to notice the restart.
- **Expiry.** A lease with no renewal for `lease` expires, and the
  watcher drops the holder. What dropping means is the use's.
- **Release.** A holder that stops sends a release, so it is dropped at
  once; the lease's expiry is the backstop for one that died. A release
  of an unknown holder is a success.
- **A failed renewal** is sent again at the next interval, and nothing
  else retries it: the interval already bounds the rate, and the lease
  already tolerates what is missed.

## 2. The defaults

```text
  heartbeat_interval   10 s   the holder's; never above a third of the
                              lease the watcher answers (it renews at the
                              smaller)
  lease                30 s   the watcher's; at least twice the interval
```

Every value is the host's to override; a lease below twice the interval
is refused when the configuration is loaded
(`ANGZARR_REASON_CONFIG_INVALID`). With the defaults a holder misses two
renewals before it expires, and one that died is dropped within 30 s.
Both the holder's interval and the watcher's expiry are judged on the
host's timer and run on the host's executor: the runtime starts no timer
or task of its own.

## 3. Why at the application level

The renewal is an application message, so it crosses whatever carries
the call. HTTP/2 keepalive (gRFC A8) does not: an HTTP/2-terminating
proxy answers the PINGs itself, so a holder behind one would look alive
after it died (decision 14.117's finding, which led it to an application
heartbeat for presence). And it needs no connection held open: a unary
renewal survives the watcher's restart and any reconnect between.

It is not health. grpc.health.v1 says whether to restart a process and
whether to send it calls ([health.md](health.md)); a lease says only
whether its holder is still there and wants to be known.

## 4. Its uses

- **The admin registration** ([admin.md](admin.md) §2.4). Holder: each
  component instance; watcher: the admin application. Renewal:
  `RegisterAdmin`, the same request as the registration; release:
  `DeregisterAdmin`. Expiry drops the instance as a target of forwarded
  calls.
- **A coordinator and the components it drives over gRPC** (child
  handlers, served handlers): named a user of this mechanism by decision
  14.167, not yet specified as one. Until a decision of its own moves
  them onto it, they keep what they have, which differs in who acts: a
  host supervises a child by watching its grpc.health statuses and
  sending a periodic `Health/Check` of `angzarr-liveness` with a deadline
  ([child-protocol.md](child-protocol.md) §8), the watcher asking rather
  than the holder renewing, over the child's own socket with no proxy
  between; and a coordinator re-describes its business process whenever
  its channel comes back up
  ([component-registration.md](component-registration.md) §4).

**What it replaces, and what it does not.** Decision 14.117's
`Heartbeat` on Follow's upstream (a beat every 5 s, a lapse 5 s after,
a 15 s grace) went with Follow (decision 14.134); this is the one
heartbeat now. Presence where NATS is the bus stays NATS KV's TTL
(decision 14.134: presence is not core), a broker's own lease, in which
NATS is the watcher: not this mechanism, and not angzarr's code.

**One code block.** angzarr implements the holder's side and the
watcher's side once, and every use calls that code with its own renewal
and expiry.
