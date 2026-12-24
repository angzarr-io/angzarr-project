# Tier: handler-contract

Cucumber specs for the **router**: what a client library's router does when
the coordinator calls the business process. Inside
`CommandHandlerService.Handle` (commands) and `Record` (facts; two verbs,
decision 14.121), `PolicyService.React` and `HandleRefusal`,
`Record` of a process manager's `RecordTrigger` and `RecordRefusal`
(decision 14.168), and `ProjectorService.Project`, that is what
happens between the delivery and business code and between business code and
the answer. The messages are the component package's
(`io.angzarr.component.v1`, decision 14.118): each request carries the books,
read-only, and each response only what business code decides; a business
answer (accepted, or a typed refusal) is an OK answer, and a status means
no business answer (decision 14.124). This tier is the
router's COMPLETE contract (decision 14.42): a router that passes it is a
router.

The router does only dispatch: routing by type URL, folding the starting
state and the pages it is given, running a command's or a fact's handler
(its `Emit` or `FactEmit`, continuations included, as one decision; 14.104), a policy's
reaction and its one refusal callback, a process manager's reaction, and a
projector, reporting the rules version and the state, answering a typed
refusal in the refused arm, and turning what escaped business code into a key and its args. It never
upcasts (14.39), never loads a snapshot (14.40), and never admits, guards an
envelope, builds or checks a descriptor, checks an expected sequence,
checks or stamps a policy's outputs or classifies
an error, or judges a conflict mode (14.42, 14.122).
Those are the coordinator's, in [`../coordinator-contract/`](../coordinator-contract/).

## Files

| Feature | Covers |
|---|---|
| `handling.feature` | Refusing a second component (`registered`, `refused`); the post-command state on every answer; the build version on every answer (C-0963); a delivered snapshot used whatever version recorded it; every delivered page folded onto the starting state; the unknown-type refusal naming the type the router was given; a refusal an OK answer in the refused arm (C-0964), a moved price a typed refusal, never ABORTED (C-1060), no business answer a status (C-0965), a fact's error always a bug's (14.121, 14.124), a refusal converted with `Bug::from_error` demoted to a bug whose cause is its key (C-0875; 14.110); typed refusals only, an untyped rejection a bug (14.95); `Emit` for a command and `FactEmit` for a fact (C-0851; 14.110), their steps one decision (C-0966, C-0967), with no step cap and an idempotence test helper for each (C-0853, C-0878; 14.104); errors as a key and an argument map, never English, one reason key per condition (14.37; panics and the unclassified error, 14.42); reading when the input was accepted (`recorded_at`, 14.37) |
| `counter_dispatch.feature` | The CounterAggregate: folding prior events, emitting payloads only, refusing with a typed refusal, an unclassified failure, an unknown command, a failing fold, historical evidence, a starting state, routing under any type-URL prefix |
| `context.feature` | Facts recorded and flagged, a fact of no handler's type refused, appliers seeing sequences, handlers their cover, projector folds their place; a policy handler and a projector fold reading the event's whole metadata (14.61) |
| `policy_dispatch.feature` | The OrderPolicy: an undeclared event emitting nothing, the handler seeing its trigger's sequence |
| `projector_dispatch.feature` | The CounterProjector: an undeclared aggregate folds nothing; no wildcard aggregate (14.53) |

The fixtures every router runs these against are in [`fixture/`](fixture/FIXTURE.md).

## Who runs these

- **Every router**, in CI: angzarr-router (Rust, the reference) and
  client-python's native router. Each binds these scenarios by ID, from this
  directory, against the fixtures in `fixture/`.
- The coordinator's side of the same behaviour (stamping the version,
  choosing snapshots, admitting, checking an expected sequence, checking a
  policy's outputs, its refusal callback's included)
  is in [`../coordinator-contract/`](../coordinator-contract/).

## Domain vocabulary

Generic only: `order`, `inventory`, `payment`, `shipping`. No poker types
(STEP_VOCABULARY.md §12, §17).

## Scenario IDs

`@C-NNNN`, shared with `../client/`, `../coordinator-contract/`,
`../codegen/` and `../../parity/`. Allocate the next with:

```bash
git grep -hoE '@C-[0-9]{4}' -- features parity | sort -u | tail -1
```
