# Readiness administration

**Status:** normative (decision 14.162, the owner's ruling, 2026-12-14; amends decision 14.159); §4, the runtime's own readiness, is decision 14.164 (the owner's ruling, 2026-12-15). The service is `io.angzarr.transport.distributed.v1.ReadinessAdminService`; its requests and responses are `transport/distributed/v1/readiness_admin.proto`'s, and the readiness it answers is core's `ComponentReadiness` (`io/angzarr/v1/types.proto`; [bus-interface.md](bus-interface.md) §2.3).

The readiness admin answers each component's second status, beside
grpc.health.v1: the set of conditions that hold for it (BEHIND, DEGRADED,
UNDELIVERED, HALTED, SUSPENDED), its unreplayed letters, its undelivered
outputs, its held streams and what an operator suspended
([bus-interface.md](bus-interface.md) §2.3; decisions 14.159 and 14.163).
It only reads: resuming a halt and suspending or resuming a scope are
admin operations of their own, whose RPCs the admin design will place
([bus-interface.md](bus-interface.md) §6.1). It
lists them, gets one, and watches them change, so an operations console
or a deployment's probe reads the same status in every runtime. It also
gets and watches the runtime's own readiness, `RuntimeReadiness`, the
process's conditions that drain it ([health.md](health.md) §3; decision
14.164), beside its components'.

## 1. The service and its failures

ReadinessAdminService is defined in the distributed transport's package,
beside DlqAdminService and EditionAdminService (decision 14.64: admin
RPCs live in the transport package, and core holds the messages). Every
runtime that reports readiness serves it, angzarr-embedded included, as
every runtime that keeps dead letters serves the DLQ admin (decision
14.132): the runtime provides the service, and the host serves it on a
listener of its own choosing. Its failure keys are core's for that reason.

A runtime answers for the components it runs: a distributed coordinator
for its component, angzarr-embedded for every component of its
application. Each component is named by its registered name
(`ComponentReadiness.component`). An aggregate is answered as any
component is: no condition and zero counts (decision 14.159).

Every method returns its plain result (decision 14.106); a failure is a
gRPC status with a google.rpc.ErrorInfo key (decision 14.37):

```text
  NOT_FOUND          ANGZARR_REASON_COMPONENT_NOT_FOUND
                     a component the runtime does not run
                     (GetComponentReadiness, WatchComponentReadiness)
  INVALID_ARGUMENT   ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID
                     a page token that does not parse
                     (ListComponentReadiness)
  PERMISSION_DENIED  a caller not allowed the call, as every denied
                     call is answered (decision 14.143)
```

(io/angzarr/v1/reasons.proto; [reason-keys.md](reason-keys.md) §10.60
and §10.61.) None of these keys is ever a dead letter's reason.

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
  ComponentReadiness: a condition added or cleared, either count moved,
  a stream held or released.
- **The latest, never a backlog.** As Health/Watch does, the server may
  coalesce changes a slow reader has not taken: it may skip an
  intermediate value, never the latest, so a watcher always ends on the
  component's current readiness and never holds the server's memory.
  The watch is never dropped for reading slowly.

## 4. The runtime's own readiness

GetRuntimeReadiness answers the runtime's `RuntimeReadiness`
([health.md](health.md) §3): the set of its `RuntimeCondition`s, empty
when it is ready, and for each condition a failure set, that failure.
WatchRuntimeReadiness has Health/Watch's semantics, as
WatchComponentReadiness has (§3): its current readiness first, then its
readiness at each change, the latest never skipped. Both take nothing:
a runtime has one readiness. Their HTTP paths are `GET
/v1/admin/runtime-readiness` and `GET /v1/admin/runtime-readiness:watch`.
A caller not allowed either is PERMISSION_DENIED, as for every method.

`RuntimeReadiness` is the detail behind the runtime's readiness status,
grpc.health service `angzarr-readiness`, which is SERVING exactly when
its conditions are empty ([health.md](health.md) §2). A
component's conditions never appear in it: they never drain the runtime.
