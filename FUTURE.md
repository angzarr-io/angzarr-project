# Future

What angzarr doesn't have yet, why each one matters, and the shape we expect it to take. Each entry ends
with what would settle it.

Order: **timers first, then handlers in other processes, then forgetting personal data.** Set-based
validation, outbound side effects and the web UI are not yet scheduled.

## Why there is no saga primitive

"Saga" means two different things, and angzarr covers both without a primitive of its own.

- **The original saga** (Garcia-Molina and Salem, 1987) is a long-lived transaction split into local
  transactions, each with a *compensating* transaction that undoes it if a later step fails. Its defining
  feature is compensation.
- **The CQRS-framework "saga"** (NServiceBus, Axon) is a stateful event handler that dispatches commands.
  That is Hohpe's *Process Manager* pattern from *Enterprise Integration Patterns*; Microsoft's CQRS
  Journey points out that the name is borrowed. It puts state and decisions in a handler beside the
  aggregates, a second kind of decision-maker with its own persistence, concurrency and testing story.

In angzarr nothing is called a saga:

- A **policy** is a stateless translator from the events of its source to commands and facts for one
  destination, with no logic of its own (14.33).
- An **integration aggregate** is an ordinary aggregate that joins several others. Policies feed it with
  facts, it records events, and policies that follow it send (`docs/design/integration-aggregates.md`).
- **Compensation** is sent as facts, which are never refused. When step N's command is refused, the
  refusal comes back to the policy that sent it, which tells the aggregate with a fact; the aggregate
  decides, and policies send the facts that undo steps 1 to N-1.

So orchestration is an integration aggregate with its policies, choreography is policies alone, and a 1987
saga is an integration aggregate that compensates.

## Timers and deadlines (first)

*"If no payment arrives within 15 minutes, cancel the order."*

The spec already gives this its shape: a deadline reaches an aggregate as a **fact** that the scheduler
fires into it (see `docs/design/scheduler.md`).
Time then stays an input, and replay stays deterministic.

What's missing is anything that produces those facts. There is no scheduler component and no way to say
"deliver this fact at time T". Other frameworks make this central: Axon has `DeadlineManager`, NServiceBus
has `RequestTimeout`, and Temporal is built around timers.

> **Draft proto, 2026-11-02 (decision 14.90):** `proto/io/angzarr/scheduler/v1/scheduler.proto` (its behaviour: `docs/design/scheduler.md`), the owner's "external, firing facts (datetime reached) into the aggregates that asked for them". It supersedes the shape below where they differ: an aggregate asks for an instant (no duration form), and receives `RecordAlarm`, not a fact it handed over.

Decided shape: timers emit facts, in two forms:

- **after a duration:** deliver fact F to stream S once N has elapsed;
- **at an instant:** deliver fact F to stream S at time T.

This is a standard component, not a new primitive. A scheduler aggregate stores each pending timer as its own
events, and something that watches the clock emits the fact once the timer is due. Cancelling a timer is a
command to that aggregate.

Wanted first by: turn timers in the blackjack example, and taskloom's deferred tasks, which wake on a
revive condition.

Settled by: a red-reviewed scheduler component in angzarr-embedded that delivers a fact on time, survives a
restart, and delivers each fact exactly once, together with a decision on how the distributed system runs
the same component.

## Handlers in other processes (second)

*An aggregate or policy written in Go or Python, hosted by angzarr-embedded.*

**Status:** the first slice is built, for an aggregate in Python.
- angzarr-embedded's `angzarr-embedded-host` crate: the config, launch, handshake, Unix-socket gRPC, supervision, and
  `RemoteCommandHandler` as a router `CommandHandler`.
- client-python's `angzarr_client.child`.
- `angzarr scaffold python` and `angzarr scaffold startup` in the CLI.
- A blackjack app scaffolded by the CLI plays a hand between a Rust table and a Python player bot.

Still open: remote policies, Go, and the items below.

The driving case is **Python, for PyTorch**: game engines on angzarr-embedded whose AI runs on PyTorch.

angzarr-embedded runs handlers in-process, in Rust. A handler in another language needs a bridge. The
contract for it already exists: an aggregate's business logic implements `CommandHandlerService` (decision
14.31), which is a gRPC service.

Decided approach: **gRPC over a local socket.** It lets a handler in any language angzarr supports
run under angzarr-embedded, with one mechanism for all of them. A remote handler is one more
implementation of the handler interface. The kernel keeps
everything it owns (storage, positions, sending, router dispatch) and calls out
only for the decision itself. Nothing else crosses the boundary: no bus, no pipes between runtimes. That
is what sank the earlier multiprocess local attempt.

The model is HashiCorp's go-plugin (Terraform providers, Vault and Packer plugins):

- angzarr-embedded launches the handler as a child process;
- the child prints a one-line handshake on stdout naming its socket;
- from then on the two talk gRPC over a Unix domain socket, or a named pipe on Windows. A socket pair
  handed to the child works too, where the handler's gRPC library accepts an open descriptor;
- angzarr-embedded supervises the child. An unreachable handler is a retryable failure, which resume by
  position already handles.

The launch protocol itself (the socket in `ANGZARR_SOCKET`, the handshake line, readiness, shutdown and
socket cleanup) is normative in [`docs/design/child-protocol.md`](docs/design/child-protocol.md)
(decisions 14.59 and 14.62), with its scenarios in `parity/client/child.feature`.

The cost is one local round trip per handler call (microseconds over a Unix socket, against nanoseconds
in-process), plus supervising the child process.

The in-process alternative is WebAssembly: handlers compiled to wasm components, run inside
angzarr-embedded with no sockets and no supervision. The router and angzarr-ports already build for wasm.
Language support is the limit: Rust, Go (TinyGo) and C# are workable; Python and Java are not yet, and
PyTorch's native libraries rule wasm out for the driving case.

The alternatives below were considered and are not the approach. Each covers only some languages.

A third option, specific to Python, is embedding the interpreter in-process (PyO3): no sockets and no
round trip, and PyTorch runs as usual. Its costs: the interpreter's global lock limits parallel handler
calls, the Python environment has to be packaged with the binary, and a crash in native Python code takes
angzarr-embedded down with it. The child-process bridge isolates that crash; PyO3 trades the isolation for
speed.

The CLI does the wiring:

- **It scaffolds handlers in the selected language,** the way `angzarr scaffold rust` does for Rust today,
  from the same protos and markers (`emits`, `refuses`, `fact`).
- **It builds the startup stack for angzarr-embedded:** the host binary or config that registers each
  remote handler, launches its child process, reads the handshake, and supervises it. An app mixing
  in-process Rust handlers and handlers in other languages starts with one command.
- **Python aggregates start through uv.** The startup stack runs each Python handler with `uv run --locked`
  against its `pyproject.toml` and `uv.lock`. uv fetches the pinned interpreter (a python-build-standalone
  build) and the locked dependencies into a project environment, so no system Python is assumed and
  developers get a working uv environment for the handler.

Until then, the Rust handler interface keeps to what `CommandHandlerService` hands over and is answered,
so a remote adapter only reads and writes the call's stream.

First step: a spike that runs one Python policy doing a PyTorch inference as a child process over a
local socket. Confirm which transports each supported language's gRPC library accepts (a Unix socket
path, a named pipe, an already-open descriptor). Record the per-call cost, and what happens to
angzarr-embedded when the child crashes or runs out of memory. Measuring PyO3 alongside is optional, for
comparison only.

Settled by: a red-reviewed remote-handler adapter in angzarr-embedded that runs a handler written in
another language as a child process, survives that child dying, and passes the same tests as an
in-process handler.

## Set-based validation

*"Usernames are unique." "A player holds at most one active seat."*

The rule spans many streams, but an aggregate enforces rules within one stream only.

Decided approach: **an integration aggregate**. It keeps the state the rule needs, policies feed it the events
that bear on it, and a policy that follows it sends the compensating facts that undo a claim that breaks the
rule. It needs no new mechanism.

**Reservation aggregates are a possible future option.** An aggregate whose streams are the constrained values
(for example, one stream per username), where a duplicate claim is refused. It is seen as added
complexity that the existing primitives already cover, so it is not planned.

**Dynamic Consistency Boundaries are not pursued at this time.** DCB (Sara Pellegrini and others) checks
a write's consistency with a query over tagged events after a position in one globally ordered log.
angzarr has no global position and orders per stream only, so DCB cannot be built on it.

Settled by: a guide page and an example of an integration aggregate enforcing a uniqueness rule.

## Outbound side effects

*Sending an email, calling a payment API, publishing to a partner.*

Facts bring the outside world in. The principles for going out are stated: no raw domain event leaves
the system; a projector (or another internal event reader) whose business code maps events to the
system's own versioned integration events, each carrying state plus a version, is what sends; CloudEvents
is one transport it may use, not the only one; and an external call is keyed by the event's id. What is
missing is the machinery: no component yet gives such a call a stated retry and deduplication behaviour.
Other frameworks call this a gateway, a connector, or an integration event handler.

Expected shape: assembled from a reactor, with the external call keyed by the event's id
so a retry stays idempotent. The external system's answer comes back in as a fact.

A projector that publishes CloudEvents is designed (`docs/design/cloudevents.md`) and parked, until
somebody needs it. Until then, use a reactor.

Settled by: a guide page and one example that sends and retries an external call without sending it twice,
plus a decision on whether this needs a named component.

## Forgetting personal data (third)

*A GDPR erasure request.*

Event stores are append-only, and ending or wiping a stream doesn't cover this: erasure targets one
person's data across every stream they appear in. History is never deleted: it is ended, superseded or shredded.

Decided technique, and the approach angzarr takes to GDPR erasure: **crypto-shredding.** Personal fields are encrypted with a key per data subject, and
destroying the key forgets them everywhere at once, without rewriting any stream.

Decided shape:

- **An annotation marks personal data.** A field option on the proto, for example
  `(angzarr.personal) = { subject: "player_id" }`, marks the field as personal and names the field that
  identifies the data subject (when the subject is the aggregate itself, the stream's root).
- **The code generator emits a field map, not crypto.** At build time it emits a static table: which fields
  of which messages are personal, under which subject.
- **Shared Rust code in angzarr-core does the encryption,** at the store boundary. It encrypts personal
  fields on the way into the store (events and snapshots) and decrypts them on the way out. Handlers,
  policies and projectors in every language see plaintext and never hold a key, including handlers in
  other processes. There is one crypto implementation and one key store.

Open questions for the design:

- **Ciphertext doesn't fit the field's type** (an encrypted `string` isn't a string). The likely answer is
  an envelope on the stored page: the field is cleared in the payload, and its ciphertext is kept
  alongside, keyed by field number.
- **The erased-field marker.** After shredding, a read gets the field's default value plus a marker that it
  was erased, so upcasters and projectors can tell "erased" from "never set".
- **Plaintext copies.** Projections hold decrypted data; erasure must delete or rebuild them
  (the `Delete` port and resume by position give a path).
- **Searching by a personal field** (an email lookup) needs a separate, non-reversible index.

This isn't needed for the proof of concept, but it is hard to retrofit onto data that is already stored,
so it should land before real personal data does.

Settled by: a red-reviewed implementation in angzarr-core with the annotation, the generated field map,
the envelope, and a store-suite check that a shredded subject's fields read back as erased once the key is
destroyed.

## A JSONL event store for low-frequency work

*A task log, a config history, a tool that writes a few events a day.*

Owner's idea, 2026-10-29: event streams are append-only, so a store that appends one JSON line per event to a
plain file fits low-frequency work, with no database to install, a format people can read and grep, and files that
diff and merge in git. taskloom's existing JSONL task log is the precedent.

Not decided. It would be one more adapter held to angzarr-ports' store contract, so the questions are the contract's:

- **Layout:** one file per stream fits per-stream ordering (no global position, 14.35); one file per aggregate or
  project needs a stream key on every line and a scan to read one stream.
- **Atomicity:** the store's single `write` covers events, positions and marks together. A line append is atomic
  only up to the filesystem's guarantees, so a crash mid-write needs a defined recovery (truncate a torn last line).
- **Concurrency:** two processes appending to one stream need a lock or an expected-sequence check on append.
- **Snapshots, positions and waiting marks, and a delete still to be sent:** each needs a file-backed form, or
  the adapter documents which it lacks.
- **Merging in git:** a `merge=union` JSONL file reorders lines; sequence numbers per stream make that recoverable,
  where wall-clock order was not (the Go taskloom's known limit).

Settled by: a decision on layout and atomicity, then an adapter that passes the angzarr-ports store suite.

## A web UI for operators

*An operator reads the DLQ and puts dead letters back through calls, with no picture of the state behind them.*

A web UI in front of the admin gRPC (`docs/design/admin.md`). It shows, as JSON, a stream's state at a sequence, its
state now (at the time it is rendered) and an event, and lets a person send a command or a fact.

**What may be written: a command or a fact, never an event.** A stored event is not changed. A wrong one is reversed
by another event, and what should have been recorded is then sent as a command. A message a person sends is a new
input with an id of its own.

Nothing in the runtime waits for it: the DLQ's list and its replay are there now.

Settled by: the first screen built on the admin application, and a decision on how a payload becomes JSON there.

## Editions: a what-if beside live data

*An airline swaps one aircraft for another, only to see what the plan becomes.*

Changed or invented data, run through the same logic as the real data, beside it. Trying other logic is not
the purpose: that is a copy of the data in another deploy.

The best form found: an **edition** is a name and one split time, and both are part of a stream's address, so
every message carries them. A stream joins by itself, at the split time, when an edition's message reaches it
and something is recorded: its fork event goes first, in the same write. The list of joined streams is then
the list of what the change touched. A stream begun after the split time starts empty in the edition.

Known costs: work under way at the split time, and alarms set before it, are missing; an edition does not
follow what happens later; clocks blur the split time; one change may reach thousands of streams, which stay
for ever; ending one while messages are under way must be repeated.

To solve first:

- **Reactors act for real.** An imagined swap would rebook real passengers. The author of a reactor, or of
  a projector that publishes, must have to say what it does in an edition.
- **Reading a stream that was not touched** must give it as of the split time, in queries and in a
  projector's own storage.

Settled by: an application that needs it, and the swap written as one scenario over several stores.

## Stored command queues

While the target of a policy's command is away, the event that led to it waits in the policy's own queue; a
stored queue at the target would hold the command instead, so that a policy with two targets does not hold up
the healthy one. It needs a stored way back for refusals, an order for commands and dead letters of
commands, and would be settled by an application that two policies, one for each target, do not serve.

## Already covered

Not gaps, listed so they aren't rediscovered as missing:

- **Snapshots:** one that is due commits in the same write as the step's events (decision 14.183).
- **Upcasters:** event and command upcasting, by the coordinator through
  the component's upcaster sidecar (decision 14.39); never in the router.
- **Transactional outbox:** each event is saved with an entry for each that has to hear of it, a handler or a broker.
  What a crash cut off goes on at the next start, to the program's own handlers and to a broker
  (`docs/design/bus-interface.md` §2.4).
- **Sending:** a handler sends its commands and facts directly, before its position moves (decision 14.217);
  none is saved for sending, since the event that led to it is given again.
- **Inbox:** deduplication on arrival, by command or fact id.
- **Read-your-writes:** a call can wait for the projections it names (`HandleSync`).
- **Live subscriptions:** `EventStreamService.Subscribe`, what commits from the moment it is open; history is `GetEvents`.
- **Projection rebuilds:** `Delete` and resume by position.
- **Compensation:** the refusal path, as described above.
