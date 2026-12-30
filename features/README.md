# Cucumber features

Language-neutral Gherkin specifications. Every `client-*-lang` and `examples-*-lang`
repo vendors this directory (git submodule) and implements step definitions in
its own language against these feature files.

## Tiers

| Tier | Path | Purpose | Domain vocabulary | Execution style | Consumed by |
|------|------|---------|-------------------|-----------------|-------------|
| **unit-client** | `client/` | Exercise what a client provides: consumer clients (`CommandHandlerClient`, `QueryClient`, `DomainClient`). Dispatch behaviour is specified only by the handler-contract tier, which every router (Rust and Python) runs in CI (14.42). | Generic — `Order`, `Payment`, `Inventory`, `Shipping`. Never example concepts. | Synchronous, against an in-process fake of the coordinator stubs. | Every `client-*-lang` repo |
| **handler-contract** | `handler-contract/` | What only a router's own answer shows (14.42): a policy's reactions (one event per call) and its one refusal callback (`HandleRefusal`), projectors, and errors as keys. | Generic — `Order`, `Inventory`, … | Against the shared router core and each binding. | Every router: angzarr-router (Rust) and client-python's native router |
| **codegen** | `codegen/` | Declaration lint and generated handler/dispatch shape for `ComponentOptions`. | Generic — `Order`, `Inventory`, … | Against compiled descriptors. | angzarr-cli |
| **coordinator-contract** | `coordinator-contract/` | Behaviour every coordinator implements (command modes, the per-stream append and race re-runs, the expected-sequence check, facts, snapshots, subscriptions, dead letters). | Generic | Per implementation. | core and every coordinator |
| **blackjack** | `example/blackjack/` | Blackjack house rules (AHR) and wallet/table ledger rules, with exact shoes set up as prior history. | Blackjack — `Player`, `Table`, `RequestSeat`, `RoundSettled`, … | Direct handler invocation. In-process tier only. | Every `examples-*-lang` repo |
| **blackjack-framework** | `example/blackjack-framework/` | Framework concepts (policies, an integration aggregate, the projector, snapshots) through the blackjack components; asserts on internals the cluster does not expose. | Blackjack | Direct handler invocation only. In-process tier only. | Every `examples-*-lang` repo |
| **blackjack-acceptance** | `example/blackjack-acceptance/` | Cluster-only scenarios: command modes, concurrent writes, restarts, snapshots, temporal reads and live views. | Blackjack | `GrpcClient` only, against a deployed cluster. `within N seconds` over the real network. | Every `examples-*-lang` repo |

See [`example/README.md`](example/README.md) for the example's rationale and
layout.

## Step phrasing

Shared vocabulary conventions across all tiers and all languages:
[`STEP_VOCABULARY.md`](STEP_VOCABULARY.md). Advisory; not CI-enforced.

## Exchangeable parts

A platform chooses the parts an application runs on. A scenario that turns on
such a part names it `<part>`, sets it in a Given step, or in the When step
that sends over it, and lists in Examples every kind it must hold for, even if
there is only one. Nothing is read from the environment. The names are these,
everywhere:

| Placeholder | The part | Kinds |
|---|---|---|
| `<event bus>` | what brings events to handlers | the in-process bus; NATS; RabbitMQ |
| `<command path>` | how a message reaches the component it is for | in process; gRPC; NATS |
| `<command bus>` | a `<command path>` that is a bus, in scenarios about nothing else | NATS |
| `<store>` | where streams, positions and dead letters are kept | SQLite; a database server |
| `<logic runs>` | where business logic runs | in the application's own process; in a child process, which the application launched; across a network, over a connection that the platform hands in |
| `<upcaster runs>` | where an upcaster runs | as `<logic runs>` |
| `<handler runs>` | where a handler and its coordinator run | beside the store; in another process, with a store of its own |
| `<handler>` | the kind of handler, before its name | the policy "..."; the projector "..."; the reactor "..." |
| `<format>` | the format in which a business message is sent and kept | protobuf; json; a format of the platform's own |
| `<language>` | what a component is written in | Rust; Python |

NATS (its JetStream) and RabbitMQ as an event bus are brokers: they keep an
event until they are told that the event is done. Over the in-process bus, a handler in another process is sent
the events over gRPC by the process that owns the store. A scenario that moves
from one kind to another calls the second `<new store>`, `<new event bus>`,
and so on. A database server is a store that several processes reach over the
network, PostgreSQL first. It is built; its rows are parked until the suite is run on it.

**When a scenario has a column.** When another kind would need the scenario
checked for its own nature: what it keeps, how it fails, crashes and comes
back, its sizes, order, repeats and addresses. Every other scenario runs on
some store and bus without turning on them. It has no column; the whole suite
is run again on each kind. So it is for the format: the suite is run a second
time with every business message written in json. That is a setting of the test
run, and no scenario says so.

- Kinds that differ in outcome have rows of their own that show the outcome.
  A kind that the scenario cannot be true of has no row.
- For `<handler>`, a kind has a row where the same steps are true of it. It
  need not repeat every case.
- What is not built now goes into Examples tagged `@parked`. No tag says which
  kind a row is for.

**Adding a kind.** Add its name to the table, then go through the scenarios
that have the column and add its rows. No step changes. Rows are cited by
number, counted across all the tables of a scenario (C-1465#2), so new rows
go at the end of the last table that has their tags, and in a new table after
the last if that would move others.

## Scenario IDs

Every scenario carries exactly one tag `@<tier-code>-NNNN`, unique across
the repo, where:

- `C` — framework tiers (`client/`, `coordinator-contract/`, `handler-contract/`, `codegen/`, `../parity/`)
- `EU` — example unit tier
- `EA` — example acceptance tier
- `NNNN` — zero-padded 4-digit number, assigned in authoring order, never reused

`just check-feature-ids [dirs...]` verifies presence, format and uniqueness;
the Contracts workflow runs it on the framework tiers.

IDs survive file renames and reorderings. Promoting a scenario across tiers
gets a new ID in the new tier's namespace; the old ID is retired.

To allocate the next ID in a tier:

```bash
git grep -hoE '@C-[0-9]{4}' -- features parity | sort -u | tail -1
```

Take `max + 1`. If two concurrent PRs both allocate the same number, the
later-merging PR rebases and bumps.

## Ownership

- **Feature files** live here in `angzarr-project`. One PR adds/edits
  scenarios.
- **Step definitions** live in each consumer repo, implemented in that
  language. Feature-file PRs merge first; step-def PRs follow. CI in consumer
  repos runs red in the window between — by design.

## Consumer wiring

No symlinks. Each consumer repo configures its Gherkin runner to read feature
files directly from the `angzarr-project/` submodule mount path. See each
repo's README under `tests/client/`, `tests/example/unit/`, or
`tests/example/acceptance/` for the exact invocation. Python flavor uses
`unit_steps/` and `acceptance_steps/` at the repo root instead of nested
under `tests/`.
