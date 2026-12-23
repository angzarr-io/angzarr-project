---
title: Dead Letter Queue (DLQ)
---
# Dead Letter Queue (DLQ)

A destination for messages that cannot be processed automatically. Messages are routed to the DLQ when:

1. **Lost races**: a `HandleAsync` command that lost a race at every write until the race re-run cap (`ANGZARR_REASON_RETRY_CAP_EXHAUSTED`; decisions 14.46 and 14.85). A caller that waits is answered the key instead, and a command or fact an event handler sent is sent again (item 5).
2. **Refusals with no caller**: a `HandleAsync` command its handler refused, or one a STRICT conflict mode aborted (`ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH`; decision 14.122)
3. **Processing failures** past a retry cap (a `HandleAsync` command) or a time limit the handler's host set, and fatal bugs at once
4. **Payload retrieval failures** (external storage unavailable)
5. **Messages given up on**: a command or fact an event handler sent that its destination had not taken by a time limit the host set. There is none by default: the message is sent until it is answered, one alert says that it waits, and the handler is `DEGRADED` meanwhile (decision 14.195). Kept as `rejected_command` or `rejected_fact` and sent when redriven. A command to a stream that was purged or whose edition ended is kept at once. A client's fact is never dead-lettered.
6. **Failed refusal callbacks**: an event handler's refusal callback (a policy's or reactor's `HandleRefusal`, a process manager's `RecordRefusal`) that fails, or answers what its coordinator's checks refuse. Where the command was sent directly, the default, the event's whole step is unfinished: parked as `rejected_events`, the event, and a redrive runs the step again (decision 14.204). Through a message outbox: parked as `rejected_refusal`, the `RefusedCommand` it was handed (the trigger's book, the refused command as sent, the refusal, and a process manager's instance stream), so a redrive re-runs that callback (decision 14.151).
7. **Undecodable outbox entries**, where a host composes a message outbox: a command or fact an event handler produced whose stored bytes do not decode. Never sent and never retried: parked as `undecodable` (its bytes, the triggering event it came from, and its producer), cleared from the outbox, and counted as its producer's undelivered output. It cannot be replayed, only inspected and deleted (`ANGZARR_REASON_PAYLOAD_UNDECODABLE`; decision 14.160).

## What an Entry Holds

An entry (`AngzarrDeadLetter`) is its payload and exactly one statement of why (decisions 14.101 and 14.107):

- **Payload**, one of: the rejected command (`rejected_command`, a `CommandBook`, a client's or one an event handler sent, its provenance saying which), the events a policy or projector failed on (`rejected_events`), a stalled fact an event handler sent (`rejected_fact`, a `ReferenceBook`), the refusal, of a command sent through a message outbox, an event handler's refusal callback failed on (`rejected_refusal`), or an outbox entry whose bytes do not decode (`undecodable`, an `UndecodablePayload`).
- **Why**, one of:
  - **refusal** — a typed business refusal of an asynchronous command, packed; its key is implied (`ANGZARR_REASON_COMMAND_REFUSED`) and its type is the `Any`'s type URL.
  - **reason** — every other failure: a key and its args (a `Diagnostic`), never text.
  - **transport** — a transport's own why, packed, its key implied by its type: today the distributed transport's **PayloadRetrievalFailed** (the payload's reference and the retrieval's failure; `DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE`).
- **retry_count**: the retries after the first attempt.

The distributed transport wraps each entry in a `DeadLetterEnvelope` (decision 14.64) that adds what only it knows: a structured stack trace. The angzarr-embedded kernel stores the core entry bare. Which reason each failure records, and how each payload is replayed: `docs/design/dead-letters.md`.

```protobuf file=proto/io/angzarr/v1/types.proto region=dead_letter
```

### Stack traces

`DeadLetterEnvelope.stack_trace` (the distributed transport's) carries a Sentry-compatible structured capture from the [sererr](https://sererr.fyi) schema: per-frame function/file/line, optional source context, and an `ExceptionMechanism` that links chain entries. The array is the cause chain, most-causal-first; the originating caught error is the last element. Producers capture it at the originating failure site, not at the DLQ-publish layer, and operators read it from the status console's DLQ detail view. See [Stack-trace Proto](/reference/stack-trace-proto) for the shape and producer/consumer conventions.

### One letter per failure, kept first

A letter is kept under its key: its stream, where on it (the event, or the command or fact), and the component that failed. The same failure raised again under that key leaves the kept letter as it was first written; a replay that fails again is recorded `FAILED` with the new failure as the replay's why, and a re-run with no replay behind it changes nothing (decision 14.162).

A letter replayed to a component that no longer runs is delivered nowhere: the replay is recorded `FAILED` with `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN`, and the entry stays for a later replay or a delete.

The admin API (`DlqAdminService`) is served at `/v1/admin/dead-letters` over HTTP, replay at `/v1/admin/dead-letters/{id}:replay`; a caller not allowed a call is refused `PERMISSION_DENIED`. Which of a component's letters keep it degraded or undelivered is its readiness, served at `/v1/admin/readiness` (`ReadinessAdminService`).

### A letter that holds its handler

An event handler's own failure is dead-lettered, and then parked or halted as its `on_handler_failure` setting says (decisions 14.163 and 14.197). Under `PARK`, the default, the letter holds its stream: the events behind it wait while the handler's other streams flow. Under `HALT`, or once a handler has more streams parked than its park bound (100 by default), it holds the whole handler. A replay of the letter that lands, or its deletion, releases what it holds; a halted handler runs again once its parked streams no longer call for the halt: none under `HALT`, no more than the bound under `PARK`. An event that does not decode is a failure like any other: it waits for a build that reads it and a replay, or for you to move past it.

## Topic Structure

Per-aggregate DLQ topics: `angzarr.dlq.{aggregate}`

## Resolution

DLQ messages require manual intervention:
1. Inspect the failed message and context
2. Fix the underlying issue
3. Resubmit (replay) or discard (delete) the message; either releases a stream or handler the letter holds
4. Update monitoring/alerting as needed
