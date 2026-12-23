# Component registration: Describe, the descriptor and readiness

**Status:** normative (decisions 14.39, 14.42 as amended, 14.51, 14.155); §8's second status is decision 14.159 (the owner's ruling, 2026-12-14); §7 and §8's readiness, rather than liveness, is decision 14.164 (the owner's ruling, 2026-12-15). Moved from `proto/io/angzarr/component/v1/component.proto`'s comments (decision 14.109). The service is `io.angzarr.component.v1.ComponentService` (`Describe`, `DescribeRequest`); the descriptor is `io/angzarr/v1/types.proto`'s `ComponentDescriptor`, whose validation by the coordinator is [component-descriptors.md](component-descriptors.md) §4.

How a coordinator learns which component its business process is, and
what "registered" means.

## 1. One coordinator, one component, one business process

A component is one aggregate, one policy, one process manager or one
projector, and a business process hosts exactly one. (A projector may
react to several input aggregates, and a process manager may handle events
of several aggregates; that is still one component.)

A component's upcasters are part of it, not components of their own: they
run in the component's upcaster sidecar, which serves UpcasterService to
the component's coordinator and is not a business process (see
docs/design/upcasting.md; decision 14.39). The sidecar serves
ComponentService too, describing the rules it upcasts by with the
descriptor's upcaster arm, COMPONENT_KIND_UPCASTER; the coordinator describes it as it describes
its business process (§4, §6 to §8) and routes by its rules
([upcasting.md](upcasting.md) §8; decision 14.155). That descriptor
registers nothing: the component is its business process's.

## 2. ComponentService and the descriptor

Every business process serves ComponentService beside its kind service
(CommandHandlerService for an aggregate and for a process manager,
which is called on Record only (decision 14.168), PolicyService or
ProjectorService). It never serves
UpcasterService, and never answers COMPONENT_KIND_UPCASTER, the upcaster
sidecar's kind (ANGZARR_REASON_DESCRIPTOR_NO_KIND).

It answers Describe with its component's descriptor, unchanged: always
the one angzarr-cli generated at build time from the component's protos,
never one business code writes (decision 14.146). The client library's
component host serves the RPC, so business code never implements it, and
the router never builds or checks the descriptor. The coordinator
validates it ([component-descriptors.md](component-descriptors.md) §2 and
§4; decision 14.42, amended).

## 3. The coordinator pulls

The coordinator PULLS the descriptor: it already dials the business
process for every delivery, and it calls Describe over that same channel.
The business process never calls its coordinator and needs no coordinator
address.

## 4. Registration

The component is registered with its coordinator while the coordinator
holds its descriptor from the business process's last successful Describe.
"Registered", "the registration" and "the registered version" elsewhere in
the protos mean exactly that. A component's registration with the admin
application, which names its admin address, is another thing, always
called the admin registration ([admin.md](admin.md) §2.2; decision
14.167).

**When.** The coordinator calls Describe when it first connects to the
business process, and again every time its channel to the business
process comes back up after a disconnect. Each successful answer replaces
the descriptor the coordinator held, so a business process restarted on a
new build is re-described before it is delivered to.

## 5. No descriptor, no delivery

The coordinator delivers nothing to its component while it holds no
descriptor (no command, fact, trigger or event). Until it holds one,
deliveries wait: a synchronous caller is answered UNAVAILABLE
DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED (retryable, arg aggregate; see
docs/design/command-handling.md §3; decision 14.51), and queued and
reaction deliveries stay queued. Meanwhile the coordinator reports
`RUNTIME_CONDITION_UNREGISTERED` ([health.md](health.md) §3).

## 6. Refusal

A descriptor that fails the coordinator's validation (see
[component-descriptors.md](component-descriptors.md) §4: an empty
rules_version, no kind, an aggregate or process manager with no state, a
policy with no input aggregate, COMPONENT_KIND_UPCASTER) is refused. The coordinator
does not hold it, delivers nothing, logs an error naming the business
process and the component, and raises an alert.
It answers the business process nothing (the coordinator is the caller):
the refusal is visible as the coordinator's readiness (§8).

## 7. Failure

A failed Describe call (the business process unreachable, or an error
status) leaves the coordinator holding no descriptor, delivering nothing
and its readiness NOT_SERVING (§8), until a later Describe on a
re-established channel succeeds. Its liveness stays SERVING: a restart of
the coordinator mends no business process. Every failed call is logged. An alert is raised only once
Describe has kept failing for longer than the coordinator's
describe_alert_grace_period (configuration; default 2 minutes), so a
business process that is merely restarting does not page anyone.

## 8. Readiness

The coordinator's readiness, grpc.health service `angzarr-readiness`
([health.md](health.md) §2), and with it its overall status `""`, is SERVING
only after a successful Describe, and NOT_SERVING while it holds no
descriptor (`RUNTIME_CONDITION_UNREGISTERED`). With an upcaster sidecar
configured, it also needs the sidecar's descriptor, checked
([upcasting.md](upcasting.md) §5 and §8). A missing descriptor drains the
coordinator and never restarts it: its liveness, `angzarr-liveness`,
stays SERVING, since the business process, not the
coordinator, is what is missing.

Health answers whether the component is serving, never whether it is
current or complete: an event handler reports SERVING whatever its
conditions, and no condition of a component drains it. Beside it, the component's second status,
`ComponentReadiness`, carries the set of conditions that hold (DEGRADED,
UNDELIVERED, HALTED, SUSPENDED, DISCONNECTED; empty is no condition), with its
unreplayed letters, its undelivered outputs, and the count and a sample of its
held streams ([bus-interface.md](bus-interface.md) §2.3; decisions 14.159 and
14.166).
