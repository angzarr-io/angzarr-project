# Upcasting

**Status:** normative (decisions 14.39, 14.96, 14.97, 14.123, 14.155; §5 and §8's readiness, rather than liveness, decision 14.164; §3.1, a snapshot's state upcast by the same rules, the owner's ruling of 2026-12-16). The service is `io.angzarr.component.v1.UpcasterService`, its messages beside it (`proto/io/angzarr/component/v1/upcaster.proto`); the sidecar describes its rules through `io.angzarr.component.v1.ComponentService.Describe`, the descriptor's upcaster arm (`io.angzarr.v1.UpcasterDescriptor`, `proto/io/angzarr/v1/types.proto`).

The upcaster's service is the component contract's
(io.angzarr.component.v1.UpcasterService,
io/angzarr/component/v1/upcaster.proto, its messages beside it);
what follows is core's (decision 14.64). 

UpcasterService: transforms old event versions to current versions.
An upcaster is PART of the component whose streams it upcasts, never a
component of its own: it has no coordinator, and its one caller is that
component's coordinator. Its kind is COMPONENT_KIND_UPCASTER: it describes
the rules it upcasts by, and its coordinator routes by them (§8; decision
14.155).

## 1. Where it runs

Where it runs: the upcaster SIDECAR (decision 14.39). An upcaster is
deployed as a separate binary, its own process serving UpcasterService,
ComponentService (its descriptor, §8) and gRPC health, never the business
process:
```text
  - in the distributed runtime, a container beside the component's
    business process and coordinator, its address in the coordinator's
    configuration;
  - in angzarr-embedded, a child process the host launches as it
    launches a remote aggregate, or a Rust upcaster registered with the
    kernel in-process, called directly under this same contract, its
    descriptor taken from it as from a sidecar.
```
With no sidecar configured, nothing is upcast.

## 2. Who calls it

The coordinator of the component that owns a stream
upcasts that stream's events on EVERY read and publish path, by calling
the sidecar: loading the stream for Handle (an aggregate's events, a
process manager's state), answering queries (EventQueryService, see
[queries-and-subscriptions.md](queries-and-subscriptions.md) §1), and wherever stored events reach a subscriber: live
publishing and every read of stored history (catch-up, gap fill,
rebuild) alike, and a stored snapshot's state wherever one is offered
(§3.1). It sends the sidecar only the payloads its described
rules take (§8). (Live publishing carries only what was just appended,
which business code wrote in the current shape; old shapes reach
subscribers through stored history.) Consumers of another component's
stream (policies, process managers, projectors, reactors) therefore only ever
see current event shapes and have no upcasters of their own for them; a
reactor's upcasts its kept state alone (§3.1). Stored events
are never rewritten: upcasting happens on the way out.

## 3. Commands and facts

The same coordinator upcasts an incoming Command's or
Fact's payload through the SAME chain, by type URL, before it judges the
input by its type (a process manager's start rule) and before dispatch.
It sends the payload, when a rule takes its type (§8), as the request's lone_payload (it has no stream
sequence) and takes the answer entry keyed no_sequence (decision 14.97,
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

### 3.1 Snapshots

A stored snapshot's state is upcast through the SAME registry and the
same call, keyed by its type URL, exactly as an event's payload is (the
owner's ruling, 2026-12-16): there is no snapshot hook of its own, no
snapshot rule and no snapshot method. When the coordinator offers a
snapshot ([snapshots.md](snapshots.md) §2), and a described rule takes
its state's type (§8), it sends the state as stored, the `Any`'s bytes
unchanged, as the request's lone_payload, and takes the answer entry
keyed no_sequence, before anything decodes it. The coordinator never
decodes and re-encodes a state before the upcaster has it: decoding into
the current type would drop a removed field, and the removed field's old
data is what an upcast of it needs. So a state type that drops a field
an upcast must read is a new type, as an event's is, and the old one is
a rule's from_type. The snapshot's validity is then judged on the upcast
state ([snapshots.md](snapshots.md) §3); the stored snapshot is never
rewritten. A split answered for a snapshot's state (more than one
payload) is a rule bug (§5): a state is one message. Scenario: C-1251.

A reactor's kept state ([reactors.md](reactors.md) §6; decision 14.181)
is upcast the same way, by the reactor's own upcaster, before it is
handed; one that then is not of the declared type, or does not decode, is
the reactor's failure, since nothing can refold it.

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
the coordinator does not hold (§8), stalls what needs it: the
coordinator delivers nothing it would have to upcast and reports its
readiness NOT_SERVING, `RUNTIME_CONDITION_UPCASTER_UNAVAILABLE`
([health.md](health.md) §3), its liveness still SERVING, since a restart
of the coordinator mends no sidecar; a synchronous caller and a query are answered
UNAVAILABLE ANGZARR_REASON_UPCASTER_UNAVAILABLE (retryable; args
aggregate, cause; decision 14.51); queued and reaction deliveries stay
queued. A
rule that fails (an error status from Upcast, or an answer whose
keys are not exactly the requested pages' sequences, or no_sequence for a
lone payload; §6; or a payload of a type its rules do not produce; §8)
is a rule bug, the upcaster's: a bug in decision 14.37's sense, with no
key of its own. On a subscription either costs the stream alone: the
subscriber is sent the stream's cover and next_sequence with no pages, and the
connection stays (decision 14.202;
[queries-and-subscriptions.md](queries-and-subscriptions.md) §5).

## 6. The request and the answer

UpcasterService is the upcaster sidecar's service (decision 14.39),
beside ComponentService (§8).
Its messages follow the component layer's rule (a request carries the
books, read-only; [handler-contract.md](handler-contract.md) §2): the
angzarr-embedded kernel runs a Rust upcaster in process under this same
contract (decision 14.64).

An upcaster is handed either a stream's pages to bring to their current
shape, with their sequences and EventMeta, read-only, or a lone command or
fact payload, which has no stream sequence (decision 14.97).

It answers each payload in its current shape, transformed where a rule
applies, keyed by the page's sequence (decision 14.96), or
no_sequence for a lone payload (decision 14.97; the owner: "NO_SEQ or
something similar"): matched to the request by key, never by position. A
page's sequence and EventMeta are the coordinator's and stay as stored, so
an upcaster cannot rewrite them. An answer missing a requested sequence,
naming one not requested, or naming one twice is a rule bug (an error from
the upcaster; §5). A split (§7) answers several payloads for one page,
keyed by the page's sequence with parts 0, 1, ..., the first carrying the
part count; a split whose parts are not contiguous from 0, or whose count
does not match, is a rule bug too.

## 7. Splits

An upcast may SPLIT one stored event into several (decision 14.123).
Every event's identity is a `Sequence`: (sequence, sub). A stored event is
sub 0; the parts of a split are subs 0, 1, ..., and only part (n, 0)
carries `sub_count`, the number of parts. An unsplit event has sub 0 and no
`sub_count`, so it costs nothing on the wire.

- **All parts are handed in one call**, and what is answered to them names
  the stored event, not a part, as its cause. Its messages are told apart by
  their index in the answer (C-1005).
- **One book.** All parts of a split travel in the SAME `EventBook`,
  consecutive and in sub order. Bus delivery is not strictly ordered; the
  book's page list is what guarantees it. A book holding (n, 0) but not all
  of n's parts is malformed and refused (INVALID_ARGUMENT
  `ANGZARR_REASON_SPLIT_INCOMPLETE`).
- **Positions stay at the plain sequence.** A handler's position passes n
  only when every part of n is handled.
- **Each part keeps the stored event's EventMeta.**
- **Merges are deferred.** The planned design is the merged event at the
  last sequence and no-ops at the others, filtered by the coordinator but
  advanced past. Any merge design must first solve the batch-boundary
  problem (a merge group split across books, snapshots or resume points).
- Precedent: none found for a sub-sequence; Axon 5's `split(...)` gives the
  halves new identities; Young calls split and merge dangerous because of
  identifiers.
- Scenarios: C-1003 and C-1004 (`upcasting.feature`), C-1005
  (`policy_addressing.feature`).

## 8. The descriptor and routing

The sidecar describes the rules it upcasts by, and the coordinator routes
by them (decision 14.155; the owner: "upcaster should have a description
rpc, coordinator calls it on startup and then routes appropriately").

- **Describe.** The sidecar serves ComponentService beside
  UpcasterService, and answers Describe with a ComponentDescriptor whose
  kind is the upcaster arm (COMPONENT_KIND_UPCASTER), UpcasterDescriptor:
  its component's name, its own build's rules_version, the aggregate it
  upcasts for, and its rules.
  Each rule (UpcastRule) is a type it takes (from_type) and the types it
  may produce (to_types; several for a split, §7), every type by its
  fully-qualified name (decision 14.101). What serves the upcaster (the
  client library's host, or the angzarr-embedded kernel for a Rust
  upcaster) builds the descriptor from the rules registered with it, each
  registered with the type it takes and the types it produces; business
  code never writes it.
- **When.** The coordinator calls Describe on the sidecar when it first
  connects to it and again every time that channel comes back up, as it
  does its business process
  ([component-registration.md](component-registration.md) §4). Until it
  holds a descriptor it has checked, the sidecar counts as unreachable
  (§5): nothing that may need upcasting is delivered, and the coordinator
  reports its readiness NOT_SERVING
  (`RUNTIME_CONDITION_UPCASTER_UNAVAILABLE`), never its liveness.
- **The checks.** The coordinator checks the sidecar's descriptor against
  its component's registered descriptor, each time either is described,
  and refuses it, as a readiness refusal
  ([component-registration.md](component-registration.md) §6), for:
  - the checks every descriptor has
    ([component-descriptors.md](component-descriptors.md) §4): an empty
    rules_version, `ANGZARR_REASON_MISSING_RULES_VERSION`; no kind, or a
    kind other than COMPONENT_KIND_UPCASTER,
    `ANGZARR_REASON_DESCRIPTOR_NO_KIND`; no aggregate,
    `ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE`;
  - an upcaster of another component or aggregate:
    `ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT`;
  - a rule taking one of the component's current types:
    `ANGZARR_REASON_UPCAST_FROM_CURRENT_TYPE`;
  - two rules taking one type: `ANGZARR_REASON_UPCAST_RULE_DUPLICATE`;
  - a chain that does not end in current types: a rule producing nothing,
    a produced type that is neither current nor another rule's from_type,
    or a chain that comes back to a type it has passed:
    `ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT`.

  The component's current types are an aggregate's events, commands and
  facts, and a process manager's own events, as its registered descriptor
  lists them ([component-descriptors.md](component-descriptors.md) §3).
  A business process that describes itself as an upcaster is refused
  `ANGZARR_REASON_DESCRIPTOR_NO_KIND`: a kind its coordinator does not take
  from a business process.
- **Routing.** The coordinator calls the sidecar ONLY for payloads whose
  type (the name its type URL ends in, as for starting_types; decision
  14.41) a rule casts from (the owner: "so coordinator only uses it when
  it's valuable"). Every other page passes through as stored, and every other
  input as sent, without a call: a read whose pages are all current calls
  nothing. A request holds only the pages routed to the sidecar, and their
  answers are matched back by key (§6), so the book keeps its order.
- **The answer.** Each payload the sidecar answers for a page or a lone
  payload of type T is of a type T's chain ends in: a current type reached
  from T through the rules. Any other type, T itself among them, is a rule
  bug (§5): nothing of the answer is used.
- Not a second rpc on UpcasterService: Describe already is the one way a
  coordinator learns what it talks to, with its lifecycle (pulled on
  connect and reconnect, checked, a readiness refusal, an alert at every
  failed call after the first few); an upcaster arm reuses all of it.
- Scenarios: C-1112 to C-1118 (`upcasting.feature`); a business process
  describing an upcaster, C-0687 (`component_discovery.feature`).
