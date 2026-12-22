# The distributed transport: entry points, coordinators, the bus and dead letters

**Status:** normative (decisions 14.37, 14.64, 14.105, 14.107, 14.119, 14.121). The services are `CommandHandlerCoordinatorService`, `PolicyCoordinatorService` and `ProjectorCoordinatorService`; the messages are `bus.proto`'s (`BusEnvelope`, `ClaimCheck`, `PayloadReference`) and `dead_letter.proto`'s (`DeadLetterEnvelope`, `PayloadRetrievalFailed`), all in `io.angzarr.transport.distributed.v1`.

What only the distributed transport adds around the core books: who may
call which coordinator RPC, what the policy and projector coordinators do
per call, how the message bus carries books (and oversized payloads), and
how a dead letter is published and stored. The command RPCs' per-RPC
behaviour is docs/design/command-handling.md §10; queries and
subscriptions are docs/design/queries-and-subscriptions.md; the DLQ admin
service is docs/design/dlq-admin.md, the readiness admin service
docs/design/readiness-admin.md, and the admin application, which every
component registers its admin address with and through which a human's
admin call reaches it, docs/design/admin.md; CloudEvents publishing is
docs/design/cloudevents.md.

## 1. Entry points and framework identity

Clients and framework components alike use Handle, HandleAsync and
HandleSync for commands and Record and RecordSync for facts (decision
14.121). Each accepts either provenance, a client's or external one and a
produced one; there is no framework-only input RPC.

Who may claim produced provenance is the deployment's to enforce, not the
coordinator's (decision 14.119). The risk a deployment must close: a
caller that forges a produced provenance reproduces a real event
handler's derived id, and its input then pre-empts that handler's output
(the real one is answered DUPLICATE). A deployment that admits callers it
does not trust restricts produced provenance to framework components,
authenticated by their mTLS identity, at its gateway or in an
interceptor.

A framework component (an event handler's coordinator, the outbox
dispatcher, the DLQ replayer, a coordinator delivering triggers, the
admin application)
authenticates with its mTLS identity, issued to framework components
only. Only such a caller may call PolicyCoordinatorService.Execute, with a
caller-supplied trigger EventBook. A client call to a trigger entry point
is refused PERMISSION_DENIED: the request is well formed, but the caller
is not allowed to make it (INVALID_ARGUMENT would wrongly tell the caller
to fix the message). Deployments may still expose the trigger routes over
HTTP; the gateway forwards the caller's identity, so a client reaching
them is refused the same way.

Who called, framework or client, goes to the security log, never into
the data ([identity-and-streams.md](identity-and-streams.md) §8).

## 2. The policy coordinator: Execute

PolicyCoordinatorService orchestrates policy execution. It hands the
policy's PolicyService.React one source stream's book at a time, checks
each answer's outputs (a listed type, a root, not the trigger's own
stream, a routable destination;
[policies.md](policies.md) §2), and addresses and stamps each one: the
Cover's aggregate from its type's declaration, kept where the type has
none in this process (decision 14.187), and the trigger's edition
(decision 14.179), the
derived id ([identity-and-streams.md](identity-and-streams.md) §3.2), the
trigger's correlation_id and produced provenance (the cause, the policy's
name, the depth). It records them in the transient outbox
([policies.md](policies.md) §5) and sends each through the destination's
coordinator, a command as a CommandBook through Handle and a fact as a
ReferenceBook through Record, retrying retryable failures; a fact is
retried within the bound its cause sets, then dead-lettered as
rejected_fact ([command-handling.md](command-handling.md) §3). On a refusal it calls PolicyService.ReactToRefusal and
checks, stamps and sends the outputs it answers, as React's, through the
outbox (the one refusal path, [policies.md](policies.md) §3).

Execute executes the policy over a source book: React, then send the
stamped outputs to their destinations, the one way above. It is a trigger
entry point: callers authenticated as framework components only; a client
is refused PERMISSION_DENIED (§1).

Execute answers the outputs as the coordinator addressed and stamped
them, in the policy's order (ExecuteResponse, never persisted).

Credit (docs/design/bus-interface.md §2). The coordinator serves each
policy subscription at a credit of its instances: at most that many React
calls at once, and one book of a stream at a time, since its checkpoint
moves with its outbox entries, in order. A policy scales by streams.

## 3. The projector coordinator

ProjectorCoordinatorService orchestrates projection processing.

- HandleSync: synchronous processing: project the events, handed from
  the projector's position through the one delivery path, and return the
  projection ([command-handling.md](command-handling.md) §10). "Sync" is in the name; the request is the EventBook itself,
  with no mode wrapper. The command coordinator's HandleSync (SIMPLE)
  calls this for each projector its caller named; an error status here
  fails that HandleSync with UNAVAILABLE
  ANGZARR_REASON_SYNC_PROJECTION_FAILED, this status's key its cause
  (decision 14.105).
- HandleAsync: asynchronous processing: accept the events for projection
  and return without waiting (fire and forget). Named for the mode, as on
  the command coordinator (HandleAsync / HandleSync).

A projector subscription is served at its credit, its runs' positions
recorded only after the affirmative answer (docs/design/projectors.md §4).

## 4. The bus envelope and the claim check

The message bus's envelope (BusEnvelope), and its claim check (decision
14.64), are what the distributed transport carries between its
coordinators, wrapping the core books unchanged. Nothing here is ever
part of a persisted page: EventPage, CommandPage and FactPage payloads are always a
plain google.protobuf.Any, and the event store records the resolved
payload. The angzarr-embedded kernel never sees an envelope: it hosts a
bus (the same `Bus` trait as the distributed one, bus-interface.md §12),
but its bus reads events from the store and hands them to handlers, with
no BusEnvelope and no claim check.

Claim check. A page whose payload exceeds the bus's size limit travels
with its payload unset and a ClaimCheck naming it in its place; the
receiving side resolves every claim check back into its page's payload
(and checks its content_hash) before anything else sees the book. A
payload that cannot be retrieved, after the retry cap, is
dead-lettered with a PayloadRetrievalFailed as its why
(dead_letter.proto; key DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE).

A PayloadReference (the claim check pattern's reference to an externally
stored payload) is carried only by a bus envelope, never by a persisted
page. Its URI's scheme names the storage backend (decision 14.107,
ruled 2026-11-02: there is no separate storage type), for example:

```text
  file:///var/angzarr/payloads/{hash}.bin
  gs://bucket/prefix/{hash}.bin
  s3://bucket/prefix/{hash}.bin
```

## 5. The dead-letter envelope

A dead letter as the distributed transport publishes and stores it is a
DeadLetterEnvelope: core's AngzarrDeadLetter, whole and unchanged,
wrapped with what only this transport knows (decision 14.64). Topics are
per aggregate: angzarr.dlq.{aggregate}. The DLQ admin store keeps the
envelope's bytes (dlq_admin.proto, StoredDeadLetter.payload;
docs/design/dlq-admin.md). The angzarr-embedded kernel stores the core
entry bare and never builds one.

The envelope's stack_trace is the failure's cause chain, when one was
captured: a flat array of captured errors (most-causal-first; the
originating caught error is the LAST element), matching Sentry's
`exception.values` shape; linkage via each entry's
`mechanism.exception_id` / `mechanism.parent_id`. It is empty when no
capture was attempted. See sererr.fyi/spec/proto for the schema
rationale.
