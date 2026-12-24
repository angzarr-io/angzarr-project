---
title: CommandBook
---
# CommandBook

Exactly one command, addressed to one stream. A CommandBook is the request
itself: the coordinator's `Handle` takes it directly, and
`HandleSync` takes it inside a `HandleSyncRequest` beside the projectors to
wait for. A fact travels in its own book, a `ReferenceBook`, through `Record`
or `RecordSync` (decisions 14.119 and 14.121). Every command travels in a
CommandBook, whoever sent it: a client's, a policy's, and a process
manager's. The page's provenance says which.

## Structure

```protobuf file=proto/io/angzarr/v1/types.proto region=command_book
```

A book never carries several commands: deduplication, the expected-sequence
check and the outcome are all per command, so there is no wire batching
(decision 1.4). A client that has several commands sends several books. The
rules are `docs/design/pipeline.md` §9.

## CommandPage

```protobuf file=proto/io/angzarr/v1/types.proto region=command_page
```

The page is the one command:
- **Payload:** the command, an `Any` whose type URL picks the handler.
- **Provenance**, exactly one arm:
  - `client`: a client's command, carrying its `Handling`.
  - `produced`: a command an event handler sent: the event that caused it
    (`causation`, an `EventRef`), the sending component's registered name,
    and its causation depth. Its coordinator stamps it; the handler never
    does.
- **Identity:** `command_id` (for a client's command the caller's, or the one the client library gives it when it is built, derived from the cause, the component, the target stream, the type and the
  place among those for a produced one) and `correlation_id` (set by the coordinator when absent,
  the cause's for a produced command).

## Handling

`Handling` lives only in the `client` arm, so a produced command cannot carry
one: a shape, not a run-time check. A produced command states what it expects
in its page's own `expected_sequence` instead (decision 14.196). Its one field is `expected_sequence`
(optional; the coordinator never stamps it). Unset, the command is decided at
the head; set and not the head, the command is judged by its conflict mode,
STRICT answering `ABORTED` `ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH`
(decision 14.122).

## ReferenceBook

```protobuf file=proto/io/angzarr/v1/types.proto region=fact_page
```

A fact's book has the same shape: a cover and one `FactPage`, whose
provenance is `external` (a `FactOrigin`, the outside system's id) or
`produced`, and never a `Handling`. Its `fact_id` is derived from whichever
arm is set, so a redelivery is deduplicated.
