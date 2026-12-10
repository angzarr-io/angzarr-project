# Upcasting

**Status:** normative (decision 14.39; decisions 14.96, 14.97). Moved from `proto/io/angzarr/v1/upcaster.proto`, which defined no message (decision 14.103); §6 moved from `proto/io/angzarr/component/v1/upcaster.proto`'s and `proto/io/angzarr/handler/v1/upcaster.proto`'s comments (decision 14.109). The service is `io.angzarr.component.v1.UpcasterService`; the messages are `io/angzarr/handler/v1/upcaster.proto`'s.

The upcaster's service is the component contract's
(io.angzarr.component.v1.UpcasterService,
io/angzarr/component/v1/upcaster.proto) and its messages the handler
layer's (io/angzarr/handler/v1/upcaster.proto; decision 14.78);
what follows is core's (decision 14.64). 

UpcasterService: transforms old event versions to current versions.
An upcaster is PART of the component whose streams it upcasts, never a
component of its own: it has no ComponentKind, no descriptor and no
coordinator, and its one caller is that component's coordinator.

## 1. Where it runs

Where it runs: the upcaster SIDECAR (decision 14.39). An upcaster is
deployed as a separate binary, its own process serving UpcasterService
(and gRPC health), never the business process:
```text
  - in the distributed runtime, a container beside the component's
    business process and coordinator, its address in the coordinator's
    configuration;
  - in angzarr-embedded, a child process the host launches as it
    launches a remote domain, or a Rust upcaster registered with the
    kernel in-process, called directly under this same contract.
```
With no sidecar configured, nothing is upcast.

## 2. Who calls it

The coordinator of the component that owns a stream
upcasts that stream's events on EVERY read and publish path, by calling
the sidecar: loading the stream for Handle (an aggregate's events, a
process manager's state), answering queries (EventQueryService, see
[queries-and-subscriptions.md](queries-and-subscriptions.md) §1), and wherever stored events reach a subscriber: live
publishing and every read of stored history (catch-up, gap fill,
rebuild) alike. (Live publishing carries only what was just appended,
which business code wrote in the current shape; old shapes reach
subscribers through stored history.) Consumers of another component's
stream (policies, process managers, projectors) therefore only ever see
current event shapes and have no upcasters of their own. Stored events
are never rewritten: upcasting happens on the way out.

## 3. Commands and facts

The same coordinator upcasts an incoming Command's or
Fact's payload through the SAME chain, by type URL, before it judges the
input by its type (a process manager's start rule) and before dispatch.
It sends the payload as the request's lone_payload (it has no stream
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

## 4. Prefer, in order

Prefer, in order:
```text
  1. evolving the command compatibly: add fields (proto3 makes an absent
     field its default), never renumber or retype;
  2. having the domain handle both versions for a transition: register a
     handler for the old type URL beside the new one, and remove it when
     the old clients are gone. The domain decides what an old command
     means, which is a business decision, not a schema one.
```
Command upcasting hides stale clients (they keep working, so nothing
tells anyone to upgrade them) and adds machinery for data that is never
stored. Use it sparingly, as a migration aid with a planned removal (a
date or release by which the old clients are gone and the upcaster is
deleted). Event upcasting has no such caveat: stored events never go
away, so their upcasters are permanent.

## 5. Failure

A sidecar that is configured but unreachable stalls what needs
it: the coordinator delivers nothing it would have to upcast and
reports NOT_SERVING; a synchronous caller and a query are answered
UNAVAILABLE ANGZARR_REASON_UPCASTER_UNAVAILABLE (retryable; args
domain, cause; decision 14.51); queued and reaction deliveries stay
queued. A
rule that fails (an error status from Upcast, or an answer whose
keys are not exactly the requested pages' sequences, or no_sequence for a
lone payload; §6) is a rule bug, the upcaster's: a bug in decision
14.37's sense, with no key of its own.

## 6. The request and the answer

UpcasterService is the upcaster sidecar's one service (decision 14.39).
Its messages are the handler layer's, under its rule (a request carries
the books, read-only; docs/design/handler-contract.md §2): the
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

- **The sub is identity.** It is in `EventRef`, and so in every derived id
  (identity-and-streams.md §3): two parts' outputs never collide, and
  neither is deduplicated away as the other's.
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
- Scenarios: C-1003 to C-1007 (`upcasting.feature`).
