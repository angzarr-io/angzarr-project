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
no business answer (decision 14.124). What a
client meets in the end is pinned by the @AGG rules of
[`../coordinator-contract/`](../coordinator-contract/), run with a real
router; this tier holds what only a router's own answer shows.

The router does only dispatch: routing by type URL, folding the starting
state and the pages it is given, running a command's or a fact's handler, a policy's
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
| `handling.feature` | Refusing a second component (`registered`, `refused`); errors as a key and an argument map, never English, one reason key per condition (14.37; panics and the unclassified error, 14.42); reading when the input was accepted (`recorded_at`, 14.37) |
| `context.feature` | Appliers seeing sequences, handlers their cover, projector folds their place; a policy handler and a projector fold reading the event's whole metadata (14.61) |
| `policy_dispatch.feature` | The OrderPolicy: the handler seeing its trigger's sequence |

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
