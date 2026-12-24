---
title: Dead Letter Queue (DLQ)
---
# Dead Letter Queue (DLQ)

A destination for messages that cannot be processed automatically. Messages are routed to the DLQ when:

1. **Processing failures** of an event handler: fatal bugs at once, others after a few tries
2. **Payload retrieval failures** (external storage unavailable)
3. **Messages given up on**: a command or fact an event handler sent that its destination could not take in a few tries, or at once where the destination has a bug. Nothing sends it again by itself: the stream's next event, or a replay, does. Kept as `rejected_command` or `rejected_fact` and sent when redriven. A command to a stream that was purged or has ended is kept at once. A client's command or fact is never dead-lettered: the client is told.
4. **Failed refusal callbacks**: an event handler's refusal callback (a policy's or reactor's `HandleRefusal`, a process manager's `RecordRefusal`) that fails, or answers what its coordinator's checks refuse. Where the command was sent directly, the default, the event's whole step is unfinished: kept as `rejected_events`, the event, and a redrive runs the step again (decision 14.204). Through a message outbox: kept as `rejected_refusal`, the `RefusedCommand` it was handed (the trigger's book, the refused command as sent, the refusal, and a process manager's instance stream), so a redrive re-runs that callback (decision 14.151).
5. **Undecodable outbox entries**, where a host composes a message outbox: a command or fact an event handler produced whose stored bytes do not decode. Never sent and never retried: kept as `undecodable` (its bytes, the triggering event it came from, and its producer), cleared from the outbox, and counted among its producer's letters. It cannot be replayed, only inspected and deleted (`ANGZARR_REASON_PAYLOAD_UNDECODABLE`; decision 14.160).

## What an Entry Holds

An entry (`AngzarrDeadLetter`) is its payload and exactly one statement of why (decisions 14.101 and 14.107):

- **Payload**, one of: the rejected command (`rejected_command`, a `CommandBook` an event handler sent), the events a policy or projector failed on (`rejected_events`), a stalled fact an event handler sent (`rejected_fact`, a `ReferenceBook`), the refusal, of a command sent through a message outbox, an event handler's refusal callback failed on (`rejected_refusal`), or an outbox entry whose bytes do not decode (`undecodable`, an `UndecodablePayload`).
- **Why**, one of:
  - **reason** — a failure: a key and its args (a `Diagnostic`), never text.
  - **transport** — a transport's own why, packed, its key implied by its type: today the distributed transport's **PayloadRetrievalFailed** (the payload's reference and the retrieval's failure; `DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE`).
- **retry_count**: the retries after the first attempt.

The distributed transport wraps each entry in a `DeadLetterEnvelope` (decision 14.64) that adds what only it knows: a structured stack trace. The angzarr-embedded kernel stores the core entry bare. Which reason each failure records, and how each payload is replayed: `docs/design/dead-letters.md`.

```protobuf file=proto/io/angzarr/v1/types.proto region=dead_letter
```

### Stack traces

`DeadLetterEnvelope.stack_trace` (the distributed transport's) carries a Sentry-compatible structured capture from the [sererr](https://sererr.fyi) schema: per-frame function/file/line, optional source context, and an `ExceptionMechanism` that links chain entries. The array is the cause chain, most-causal-first; the originating caught error is the last element. Producers capture it at the originating failure site, not at the DLQ-publish layer, and operators read it from the status console's DLQ detail view. See [Stack-trace Proto](/reference/stack-trace-proto) for the shape and producer/consumer conventions.

### One letter per failure, kept first

A letter is kept under its key: its stream, where on it (the event, or the command or fact), and the component that failed. The same failure raised again under that key adds no second letter: the kept one counts it, keeps the first cause and the latest, and alerts again.

A letter replayed to a component that no longer runs is delivered nowhere: the replay is recorded `FAILED` with `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN`, and the entry stays for a later replay or a delete.

The admin API (`DlqAdminService`) is served at `/v1/admin/dead-letters` over HTTP, replay at `/v1/admin/dead-letters/{id}:replay`; a caller not allowed a call is refused `PERMISSION_DENIED`. How many of a component's letters are not processed is in its readiness, served at `/v1/admin/readiness` (`ReadinessAdminService`).

### What follows a letter

An event handler that failed is given no later event of that stream before the failed one, while its other streams go on. Nothing tries it again by itself. The stream's next event brings the handler up to date, the failed event first; on a quiet stream, a replay does. Only a skip moves the handler past an event. Once the handler has moved past the letter's event, by whatever way, the letter is flagged as processed, and stays until it is deleted.

## Topic Structure

Per-aggregate DLQ topics: `angzarr.dlq.{aggregate}`

## Resolution

DLQ messages require manual intervention:
1. Inspect the failed message and context
2. Fix the underlying issue
3. Resubmit (replay) or discard (delete) the message; either releases a stream or handler the letter holds
4. Update monitoring/alerting as needed
