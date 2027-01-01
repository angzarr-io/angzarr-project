# Upcasting

**Status:** normative (decisions 14.39, 14.96, 14.97, 14.155; §5 and §8's readiness, rather than liveness, decision 14.164). The service is `io.angzarr.component.v1.UpcasterService`, its messages beside it (`proto/io/angzarr/component/v1/upcaster.proto`); the sidecar describes its rules through `io.angzarr.component.v1.ComponentService.Describe`, the descriptor's upcaster arm (`io.angzarr.v1.UpcasterDescriptor`, `proto/io/angzarr/v1/types.proto`).

The upcaster's service is the component contract's
(io.angzarr.component.v1.UpcasterService,
io/angzarr/component/v1/upcaster.proto, its messages beside it);
what follows is core's (decision 14.64). 

UpcasterService: transforms old event versions to current versions.
An upcaster is a HELPER of one component, never a
component of its own: it has no coordinator, and its one caller is that
component's coordinator. A component of any kind may have one, but for an ingester
`[proposed]`, which is given no stored events. Its kind is COMPONENT_KIND_UPCASTER: it describes
the rules it upcasts by, and its coordinator routes by them (§8; decision
14.155).

## 1. Where it runs

An upcaster runs in the program, or as a process of its own, a SIDECAR,
serving UpcasterService, ComponentService (its descriptor, §8) and gRPC
health. It is never the business logic itself. Below, "sidecar" is an upcaster
in either place:
```text
  - in the distributed runtime, a second sidecar: a container beside the
    component's business process and coordinator, in the same pod
    (decision 14.231);
  - in angzarr-embedded, a child process the host launches as it
    launches a remote aggregate, or a Rust upcaster registered with the
    kernel in-process, called directly under this same contract, its
    descriptor taken from it as from a sidecar.
```
With no sidecar configured, nothing is upcast.

In a pod `[proposed]`:

- **A socket of its own.** The business process and the upcaster each serve at
  a socket of their own, in a volume that the pod shares, and the coordinator
  is told both. The two are told apart by place first, then by what each says
  it is: an upcaster at the business process's socket, and a business process at
  the upcaster's, is refused `ANGZARR_REASON_DESCRIPTOR_NO_KIND` (§8), and
  asked again.
- **The start does not wait for it.** The coordinator is ready once its business
  process has described itself. An upcaster that has not come yet is one that
  is away (§5).
- **A pod is ready only while each of its containers runs.** So Kubernetes sends a
  pod no calls while its upcaster is started again, although the coordinator
  could answer most of them. What comes by the bus goes on.

## 2. Who calls it

The coordinator of the component that owns a stream
upcasts that stream's events on EVERY read and publish path, by calling
the sidecar: loading the stream for Handle (an aggregate's events), answering queries (EventQueryService, see
[queries-and-subscriptions.md](queries-and-subscriptions.md) §1), and wherever stored events reach a subscriber: live
publishing and every read of stored history (catch-up, gap fill,
rebuild) alike. It sends the sidecar only the payloads its described
rules take (§8). (Live publishing carries only what was just appended,
which business code wrote in the current shape; old shapes reach
subscribers through stored history.) Consumers of another component's
stream (policies, projectors, reactors) are therefore given events in the shape
that is current as they are published or read. Stored events
are never rewritten: upcasting happens on the way out.

**A consumer's own upcaster** is for the message that waited in a
broker while a new release of the consumer came: it was current as it was
published, and is old as it arrives. A handler names no types that it handles,
and answers an event that it does not know with nothing, so without one such an
event is passed over in silence. The consumer's coordinator puts each event that
it is about to hand over through the consumer's upcaster, whichever of the
followed aggregates it is of, and after the aggregate's own where that runs
beside it. What is on the DLQ, and what positions count, is the event as it came.

## 3. Commands and facts

The same coordinator upcasts an incoming Command's or
Fact's payload through the SAME chain, by type URL, before dispatch.
It sends the payload, when a rule takes its type (§8), as the one message of the stream, a
lone_payload (it has no stream sequence), and takes the answer keyed no_sequence (decision 14.97,
ruled 2026-11-02). An upcaster answers payloads keyed by sequence, or no_sequence
(UpcastResponse, decision 14.96): a page's sequence and EventMeta stay as
stored. The business process (the client library's router) never
upcasts and never sees an old shape. A payload whose type URL, after
upcasting, reaches no handler is refused by the router INTERNAL (a bug:
decision 14.37) with reason ANGZARR_REASON_UNKNOWN_COMMAND_TYPE (ANGZARR_REASON_NO_FACT_HANDLER for a
fact), which is also the status message, naming the type it was given as
ErrorInfo metadata "type_url". The coordinator answers its caller with
that status, its ErrorInfo metadata "type_url" holding the type URL as
sent and "upcast_type_url" the type URL the sidecar returned (the sent
one when no rule applies). Commands are never stored, so a command
upcaster only translates what an out-of-date client sends.

A snapshot of an aggregate is never upcast: one made
under another version is dropped, and the events are read again
([snapshots.md](snapshots.md) §4).

## 4. Prefer, in order

Prefer, in order:
```text
  1. evolving the command compatibly: add fields (proto3 makes an absent
     field its default), never renumber or retype;
  2. having the aggregate handle both versions for a transition: register a
     handler for the old type URL beside the new one, and remove it when
     the old clients are gone. The aggregate decides what an old command
     means, which is a business decision, not a schema one.
```
Command upcasting hides stale clients (they keep working, so nothing
tells anyone to upgrade them) and adds machinery for data that is never
stored. Use it sparingly, as a migration aid with a planned removal (a
date or release by which the old clients are gone and the upcaster is
deleted). Event upcasting has no such caveat: stored events never go
away, so their upcasters are permanent.

## 5. Failure

A sidecar that is configured but unreachable, or whose descriptor
the coordinator does not hold (§8), stalls what needs it and nothing else: a
payload of a type that the component does not have now waits, and current ones go
on. For a handler, what is old is what the rules last held take, and until its
upcaster has first been described every event waits: nothing says yet which are
old `[proposed]`. The coordinator reports `RUNTIME_CONDITION_UPCASTER_UNAVAILABLE`
([health.md](health.md) §3) and alerts, once for one outage `[proposed]`, and stays
ready; a caller and a query that
meet such a payload are answered
UNAVAILABLE ANGZARR_REASON_UPCASTER_UNAVAILABLE (retryable; args
aggregate or component, cause; decision 14.51); an event handler's event waits, with what
follows it in its stream, and leaves no dead letter (BUS-AWAY-001). A
rule that fails (an error status that the upcaster itself answers, or a
finished answer whose
keys are not exactly the requested pages' sequences, or no_sequence for a
lone payload; §6; or a payload of a type its rules do not produce; §8)
is a rule bug, the upcaster's: a bug in decision 14.37's sense, with no
key of its own. On a subscription either costs the stream alone: the
subscriber is sent the event's own sequence and nothing of it `[proposed]`, and the
connection stays (decision 14.202;
[queries-and-subscriptions.md](queries-and-subscriptions.md) §4).

## 6. The request and the answer

UpcasterService is an upcaster's service, in the program or a sidecar,
beside ComponentService (§8).
Its messages follow the component layer's rule (a request carries the
books, read-only; [handler-contract.md](handler-contract.md) §2): the
angzarr-embedded kernel runs a Rust upcaster in process under this same
contract (decision 14.64).

An upcaster is handed either a stream's pages to bring to their current
shape, with their sequences and EventMeta, read-only, or a lone command or
fact payload, which has no stream sequence (decision 14.97).

**One stream for each load.** The coordinator opens a stream for the old events
that one load met, or for one lone payload, sends the events in event books
([handler-contract.md](handler-contract.md) §9 says how many go in one)
and closes its side. The upcaster answers each book by one message, which holds each of its
events in the current shape, as soon as it has it, and closes
with OK after the last. So however long the history, no message grows with it,
and the coordinator must read answers while it still sends, or both sides wait
for each other. A stream that ends before each was answered gave nothing: what
had come back is discarded, and the upcaster has crashed: that is one try of what
needed the old events, or none if other calls were open there too (PLATFORM-CALL-002, BUS-STUCK-007) `[proposed]`. An event is on the DLQ after its
tries, and the sender of a command or a fact, or a reader, is told to send the
same again. An upcaster that could not be reached, so that nothing was sent, is
away, and no try is counted (§5). The upcaster belongs to one
component, so a request names none, and its books leave their cover unset:
an upcaster is told of no stream `[proposed]`.

It answers each payload with exactly one (§7), in its current shape, transformed where a rule
applies, keyed by the page's sequence (decision 14.96), or
no_sequence for a lone payload (decision 14.97; the owner: "NO_SEQ or
something similar"): matched to the request by key, never by position. A
page's sequence and EventMeta are the coordinator's and stay as stored, so
an upcaster cannot rewrite them. An answer missing a requested sequence,
naming one not requested, or naming one twice is a rule bug (an error from
the upcaster; §5).

## 7. One for one

An upcaster answers exactly one event for each event it is given: it never
splits one into several, merges several into one, or drops one. More or
fewer is its bug (§5).

- **Why.** A sequence names one event. Were one stored event to become
  several, every position, cause and derived id would need a second number,
  and every handler would have to take several events in one call.
- **The cost.** An old event that held two things stays one. Whoever handles
  the new kind of event also handles the old, combined one.
- Scenarios: C-1003 (AGG-STATE-001), C-0821.

## 8. The descriptor and routing

The sidecar describes the rules it upcasts by, and the coordinator routes
by them (decision 14.155; the owner: "upcaster should have a description
rpc, coordinator calls it on startup and then routes appropriately").

- **Describe.** The sidecar serves ComponentService beside
  UpcasterService, and answers Describe with a ComponentDescriptor whose
  kind is the upcaster arm (COMPONENT_KIND_UPCASTER), UpcasterDescriptor:
  the name of the component it belongs to; its own build's program_version; and its
  rules.
  Each rule (UpcastRule) is a type it takes (from_type) and the one type it
  makes of it (to_type), each by its fully-qualified name (decision 14.101). What serves the upcaster (the
  client library's host, or the angzarr-embedded kernel for a Rust
  upcaster) builds the descriptor from the rules registered with it, each
  registered with the type it takes and the type it makes; business
  code never writes it.
- **When.** The coordinator calls Describe on the sidecar when it first
  connects to it and again every time that channel comes back up, as it
  does its business process
  ([component-registration.md](component-registration.md) §4). Until it
  holds a descriptor it has checked, the sidecar counts as unreachable
  (§5): what is of a type that the component does not have now waits, and the
  coordinator reports `RUNTIME_CONDITION_UPCASTER_UNAVAILABLE`.
- **The checks.** The coordinator checks the sidecar's descriptor against
  its component's registered descriptor, each time either is described,
  and refuses it, with an alert, for:
  - the checks every descriptor has
    ([component-descriptors.md](component-descriptors.md) §4): an empty
    program_version, `ANGZARR_REASON_MISSING_PROGRAM_VERSION`; no kind, or a
    kind other than COMPONENT_KIND_UPCASTER,
    `ANGZARR_REASON_DESCRIPTOR_NO_KIND`;
  - an upcaster of no component, or of another:
    `ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT`;
  - a rule taking one of the component's current types:
    `ANGZARR_REASON_UPCAST_FROM_CURRENT_TYPE`;
  - two rules taking one type: `ANGZARR_REASON_UPCAST_RULE_DUPLICATE`;
  - a chain that does not end in current types: a rule that makes no type,
    a made type that is neither current nor another rule's from_type,
    or a chain that comes back to a type it has passed:
    `ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT`.

  An aggregate's current types are its events, commands and
  facts, as its registered descriptor lists them ([component-descriptors.md](component-descriptors.md) §3).
  A policy, a projector and a reactor name no types that they handle, so
  nothing says what a chain should end in: the upcaster of one is held to the checks
  that every descriptor has and to its component, and of its rules only two that take one
  type and a chain that comes back to a type it has passed are refused
  `[proposed]`. **Warning:** a rule that makes a type that the handler does not
  know is not noticed, and the handler passes over those events.
  A business process that describes itself as an upcaster is refused
  `ANGZARR_REASON_DESCRIPTOR_NO_KIND`: a kind its coordinator does not take
  from a business process.
- **Routing.** The coordinator calls the sidecar ONLY for payloads whose
  type (the name its type URL ends in; decision
  14.41) a rule casts from (the owner: "so coordinator only uses it when
  it's valuable"). Every other page passes through as stored, and every other
  input as sent, without a call: a read whose pages are all current calls
  nothing. Nor is such a page decoded and encoded on the way: its payload is
  the stored bytes, for whoever reads it. A stream carries only the pages routed
  to the sidecar, and their answers are matched back by key (§6), so the book keeps its order.
- **The answer.** Each payload the sidecar answers for a page or a lone
  payload of type T is of a type T's chain ends in: a current type
  reached from T through the rules. Any other type, T itself among them, is a rule
  bug (§5): nothing of the answer is used.
- Not a second rpc on UpcasterService: Describe already is the one way a
  coordinator learns what it talks to, with its lifecycle (pulled on
  connect and reconnect, checked, refused, asked again); an upcaster arm reuses
  all of it, but for the alert, which is one for one outage `[proposed]`.
- **Its version.** What serves the upcaster may make its program_version from the
  types of its rules alone, and then a rule whose code changed leaves it as it was.
  Nothing decides by it. In a pod the image's tag tells two builds apart
  `[proposed]`.
- Scenarios: C-1112 to C-1118, in a pod C-2525 and C-2526, and a handler's own
  C-2522 to C-2524 (`upcasting.feature`);
  a business process describing an upcaster, C-0687 (`component_discovery.feature`).
