# The child-process launch protocol (v1)

**Status:** normative, decisions 14.59 (2026-10-31), 14.62 and 14.63
(2026-11-01), as amended by 14.80 (ruled 2026-11-02: no handshake line);
§2's second status is decision 14.159 (the owner's ruling, 2026-12-14);
the split of liveness from readiness in §2, §5 and §8 is decision 14.164
(the owner's ruling, 2026-12-15).
Scenarios:
[`parity/client/child.feature`](../../parity/client/child.feature), run by
every child shim, and
[`parity/host/supervision.feature`](../../parity/host/supervision.feature)
(C-0763 to C-0768), run by every host; `child.feature`'s handshake
scenarios, falsified by 14.80, are rewritten to its readiness rule
(health SERVING on the host's path). Reason keys:
EmbeddedReason's `EMBEDDED_REASON_CHILD_*` and `EMBEDDED_REASON_PROBE_INPUT`, the
local-process transport's
(`proto/io/angzarr/transport/embedded/v1/reasons.proto`, English in
`reasons.en-US.ftl` beside it; section 7; decision 14.64). The protocol's
constants (`ANGZARR_SOCKET` and the 103-byte path limit) are declared once,
as the `(child_protocol)` option of
`proto/io/angzarr/transport/embedded/v1/child_protocol.proto`.

A **host** (angzarr-embedded, or any runtime that runs a business process
written in another language) launches the business process as a **child**
process and talks to it over gRPC on a Unix socket. This page is the whole
launch contract: a client library that provides a child shim (client-python's
`angzarr_client.child.run_child`) implements the child's side, and a host
the host's side. Everything served over the socket is ordinary angzarr gRPC
(`ComponentService`, the kind's service, `grpc.health.v1`), specified
elsewhere; this page covers only how the host finds the child ready, and
how the child ends.

The key words MUST, MUST NOT, SHOULD and MAY are used as in RFC 2119.

## 1. The socket: `ANGZARR_SOCKET`

- The host chooses the socket path and passes it to the child in the
  environment variable `ANGZARR_SOCKET`. The path is absolute, UTF-8, and
  at most 103 bytes long: the portable minimum of a Unix socket address's
  `sun_path`, less its NUL. macOS and the BSDs give `sun_path` 104 bytes
  (103 usable), Linux 108 (107 usable), so 103 is the longest path every
  platform a host or child may run on accepts (decision 14.108); a
  host refuses a socket directory too long to hold the names it
  gives (`EMBEDDED_REASON_SOCKET_DIR_TOO_LONG`, section 7; decision
  14.157).
- Before launching, the host removes any file already at that path (a stale
  socket from an earlier child).
- The child MUST listen on exactly that path. The host chose it, so the
  child names it back nowhere (decision 14.80). A child launched with
  `ANGZARR_SOCKET` unset, or set to a path that is not UTF-8, MUST NOT
  serve: it exits with a status other than 0 (it fails to start, section
  3).
- The host connects to the path it chose.

## 2. Liveness and readiness: health on the host's path

There is no handshake line (decision 14.80; the owner's ruling F1 of
2026-11-02). The child MUST serve `grpc.health.v1.Health` on the socket
with two named statuses ([health.md](health.md) §1 and §2; decision
14.164), both registered before it serves, and the overall status:

- **Liveness**, `angzarr-liveness` (this protocol's `liveness_service`,
  section 10): `SERVING` from the start, `NOT_SERVING` only for a failure
  a restart of the child mends.
- **Readiness**, `angzarr-readiness` (`readiness_service`):
  `NOT_SERVING` until it is ready (its component's services registered
  and its readiness probes passing), `SERVING` then, and `NOT_SERVING`
  again while it cannot take calls and once shutdown begins (section 5).
- **The overall status**, service `""`: `NOT_SERVING` whenever either is.

The host connects to the path it chose and asks the child's readiness,
with a deadline, until it answers `SERVING`, within its time limit for a
start; the moment it does, the host may call `ComponentService.Describe`.
A path with no listener yet, or readiness answered `NOT_SERVING`, is not
yet ready, and the host asks again. A health service that answers either
name `NOT_FOUND`, or `UNIMPLEMENTED` (no health service), is a child that
breaks this protocol, not one still starting: its start fails at once
(`EMBEDDED_REASON_CHILD_NOT_SERVING`, section 7). Health never says
whether the child's component is current: that is its second status,
`ComponentReadiness` ([bus-interface.md](bus-interface.md) §2.3), and a component is `SERVING` whatever its
conditions.

## 3. Stdout and stderr

- **Stdout carries no protocol.** The host never parses it: it drains it,
  so the child never blocks on a full pipe, and passes it on to its own
  stderr. Whatever the child writes there is its own output.
- **Stderr** is the child's log. The host passes it through (inherits it).
- A child that exits before its readiness reports `SERVING` failed to
  start; its stderr says why.

## 4. (Merged into section 2.)

## 5. Shutdown

- The host writes nothing on the child's stdin, and holds it open while the
  child is to run. A child reads and discards anything it is given there.
- The child MUST shut down when its stdin reaches end of file (the host
  closed it, or exited) and when it receives SIGTERM. It MAY also shut down
  on SIGINT. Shutting down, it first reports its readiness `NOT_SERVING`,
  then refuses new calls, lets the calls in flight finish within its
  grace (its liveness still `SERVING`, its overall status `""` following
  readiness), reports its liveness `NOT_SERVING` as its server stops, removes its socket file (section 6),
  and exits with status 0.
- A host stops a child in three steps: it closes the child's stdin and
  waits a grace for it to exit; then it sends SIGTERM and waits a second
  grace; then it kills it (SIGKILL).

## 6. Socket cleanup

- The child MUST remove its socket file when it shuts down (section 5).
- The host removes the socket file at the path it chose once the child has
  ended, however it ended, so a child that crashed or was killed leaves no
  file behind; and before every launch (section 1) and when a launch
  fails.

## 7. The host's failures with a child

A host that launches a child, and a conformance probe that takes one
child through this protocol a step at a time (angzarr-embedded's
`angzarr_embedded_host::probe`, the cli's `angzarr probe`), refuse a child
that breaks it under EmbeddedReason's keys (decision 14.62). `component` is
the child's name in the host's configuration.

| Key | Status | Args | When |
|---|---|---|---|
| `EMBEDDED_REASON_CHILD_NOT_SERVING` | INTERNAL | `component`, `status`, `timeout_ms` | its readiness did not report SERVING on the host's path within the host's time limit for a start (`timeout_ms`), or it exited first, or its health answered a name `NOT_FOUND` or `UNIMPLEMENTED` (sections 2 and 8); `status` the last readiness status it answered, by its name, or its number when it has none, or `none` when no check was answered |
| `EMBEDDED_REASON_CHILD_EXIT_STATUS` | INTERNAL | `component`, `exit_code` | it exited on its stdin's end with a status other than 0 (section 5) |
| `EMBEDDED_REASON_CHILD_NOT_EXITED` | INTERNAL | `component`, `ended` | it did not exit by itself on its stdin's end within its grace (section 5); `ended` how it did: `signalled`, `terminated`, `killed` or `not-running` |
| `EMBEDDED_REASON_PROBE_INPUT` | INVALID_ARGUMENT | `component`, `kind` | a probe given an input a child of its kind (`aggregate`, `policy`, `projector`) does not handle; nothing is sent |
| `EMBEDDED_REASON_LANGUAGE_NOT_LOADED` | INTERNAL | `component`, `language`, `loaded` | its configuration names a language the host has not loaded (`loaded`, the languages it has, comma-separated) |
| `EMBEDDED_REASON_NO_LAUNCH` | INTERNAL | `component`, `language` | its language has no default launch command, and its configuration gives none |
| `EMBEDDED_REASON_LAUNCH_EMPTY` | INTERNAL | `component` | its configuration gives a launch command with no program in it |
| `EMBEDDED_REASON_SOCKET_DIR_TOO_LONG` | INTERNAL | `socket_dir`, `max_bytes` | the host's socket directory is too long for a socket name in it to fit the path limit (section 1): at most `max_bytes` bytes |

The first fails a host's start of the child, which then stops it
(section 5). The two shutdown keys are a probe's: a host stopping its
children reports how each ended rather than refusing one. The last four
are misconfigurations, refused before any child starts (decision 14.157),
as are core's a host meets: a child described as another kind than its
configuration names (`ANGZARR_REASON_DESCRIPTOR_NO_KIND`), or as another
component of its kind (`ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT`).
`angzarr lint app` answers `EMBEDDED_REASON_NO_LAUNCH` and
`EMBEDDED_REASON_LAUNCH_EMPTY` for the same configuration before the
build. A host's failures of the machine around it, which are no
misconfiguration (a launch program not found or that cannot start, a
socket directory not private to its owner, a socket it cannot connect
to), are its own, under codes of its own.

## 8. Supervision

Once a child's readiness has reported SERVING (section 2), its host
supervises it by its two named statuses, never by `""` (decisions 14.63
and 14.164): readiness withdraws calls, liveness restarts. Whether the
child is alive is angzarr's one liveness API's outcome
([liveness.md](liveness.md); decision 14.167), its mechanism `health`,
the default for children: the watch and the wedge check below. A host
may select another mechanism by configuration; supervision acts on the
outcome the same way whichever it is.

- **Watch, and the wedge check.** The host watches both
  (`Health/Watch`), acting on each status as it arrives rather than
  polling for it. Every check interval it also sends a `Health/Check`
  for `angzarr-liveness` with a deadline: the one probe a watch cannot
  replace, since a wedged child's watch stays open, still reporting
  SERVING, while it answers nothing. Every call the host makes to the
  health service has a deadline.
- **The failure threshold.** One failed observation is not acted on: a
  status is taken as failed only once the failure threshold of
  consecutive failed observations is reached (a status other than
  SERVING, a check failing or passing its deadline), and
  as SERVING again at the first observation of SERVING.
- **A connection that closes.** The connection to a child may close while
  the child lives on: HTTP/2 closes one by itself, as after many calls that ran
  out of their time. Or the child takes no new call on it and only finishes what is
  open, as a server with a maximum connection age does; the host's watches would
  keep such a connection for ever, so for the host it has closed. That says nothing of the child's health, and restarts
  nothing. The host sends it no call, connects to it again, and goes on
  once its health has answered there, both statuses watched anew. A watch
  that ends alone is taken the same way. The host's channel never connects
  again by itself: the socket of a child that has ended still takes
  connections for a moment, and an event sent there would break off. A child
  that cannot be connected to again fails its checks, and is restarted for
  that as any unhealthy one.
- **Ready, unready.** A child is unready once its readiness is failed by
  the threshold, and while it is unhealthy (below); ready again once its
  readiness is SERVING and it is healthy. While it is unready, the host
  sends it no new call: a call to it fails retryably, as a call to a
  child that is not running does (`ANGZARR_REASON_HANDLER_UNAVAILABLE`).
  Unready alone never restarts a child: a dependency it waits for is not
  mended by a restart.
- **Healthy, unhealthy.** A child is unhealthy once its liveness is
  failed by the threshold, and healthy again once its liveness is seen
  SERVING. During a stop the host itself started (section 5, and a
  restart's stop), its liveness is ignored: a child stopping reports it
  `NOT_SERVING` as its server stops.
- **A name not served.** A child whose health answers either name
  `NOT_FOUND`, or `UNIMPLEMENTED`, after its start is misconfigured, not
  unhealthy: the host logs `EMBEDDED_REASON_CHILD_NOT_SERVING` (its
  `status` the answer's name), stops it, and starts no other; the
  component stays down, every call to it failing retryably, until the host itself is
  started again.
- **The grace, and a restart.** A child unhealthy for its whole grace,
  unbroken, is restarted: the host stops it (section 5), launches a new
  child, waits for its readiness to report SERVING, and describes it as
  it did the first. The host takes its component's shape only when it starts, so the
  new child is held to the first child's description: one described as
  another kind (`ANGZARR_REASON_DESCRIPTOR_NO_KIND`), or as another
  component of its kind, another name or other routing
  (`ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT`), is refused and stopped,
  and the component stays registered as the first child described it. A
  distributed coordinator takes a reconnected business process's new
  description instead ([component-registration.md](component-registration.md)
  §4; C-1127), a divergence the embedded runtime tags on C-1127 (C-1128;
  decision 14.157).
  The host judges the grace when it sees the child's liveness, so the
  restart comes at the first check, or watch report, at or after the
  grace's end.
- **The restart backoff.** Each restart for liveness waits out a delay
  first, growing exponentially, on gRPC's connection backoff (1 s
  initial, 1.6 multiplier, 0.2 jitter, at most 120 s; the host's to
  override), as often as it takes (C-2107). The delay starts afresh once the child
  has been healthy for the reset window (`unhealthy_reset_ms`), unbroken.
- **In flight.** A call in flight on a child the host stops, or on one that
  ended, broke off, which is a crash of the logic
  ([handler-contract.md](handler-contract.md) §9). A command or fact fails
  retryably; the host never sends it again by itself, to that child or the
  next. An event is given again once the logic can be reached, and that was one
  try if nothing else was open.

The interval, the deadline, the failure threshold (3 by default, at
least 1), the grace, the restart backoff and the reset window
are the host's configuration (angzarr-embedded: `angzarr.yaml`'s `supervision`,
the window `unhealthy_reset_ms`, 10 minutes by default). A child
that exits by itself is the host's to restart as it chooses
(angzarr-embedded: at once, then with a backoff while restarts fail).

## 9. Not specified here

- Which command launches a child of a given language: the host's
  configuration.

## 10. The constants' declaration

The protocol's declared constants (decision 14.64) are the words both
sides of the protocol must spell alike: `ANGZARR_SOCKET` (section 1),
the 103-byte socket path limit (section 1) and the two health service
names, `angzarr-liveness` and `angzarr-readiness` (section 2; decision
14.164). They are stated once, as the
`(child_protocol)` file option of
`proto/io/angzarr/transport/embedded/v1/child_protocol.proto`, for every
language's code generator to read, as each reads the
`(io.angzarr.v1.reason)` args.

Why a file option: proto3 has no constants, an enum value holds a number
and never a string, and the spec states no constant any other way. A
custom option is the spec's existing idiom for data a generator reads off
the descriptor (options.proto's `(component)`, `(command)` and `(fact)`,
reasons.proto's `(reason)`), so the constants are a typed message set as
that file's option, read the same way, and nothing else on the wire.
