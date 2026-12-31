---
title: Dead Letter Queue (DLQ)
---
# Dead Letter Queue (DLQ)

Where the bus keeps what an event handler failed on, until its event is given again. A **dead letter** is one of two things:

- an **event** that a projector, a policy or a reactor failed on: at once for a permanent failure, after 16 crashes, or as many as the platform sets, 0 being never. A failure of the handler's refusal callback, or of the target of a command or fact that it sent, is a failure of the event. What may pass leaves none: the event waits, and is tried until it is handled;
- a **delete** that a handler sent and that could not be done.

A command or a fact is never a dead letter. A client's is answered, and the client tries again; a handler sends its own again when it is given the event again. A command or a fact that a handler sends to a stream that is over (ended or deleted) puts the event that led to it on the queue at once.

## What a dead letter holds

```protobuf file=proto/io/angzarr/v1/types.proto region=dead_letter
```

An event that is given again and fails for good again leaves a new dead letter, and alerts again. Which reason each failure records: `docs/design/dead-letters.md`.

## What follows

A message to a stream that is over holds nothing up: the handler goes on with the stream's next event, and only an operator has the dead letter's event given again. For every other cause:

The handler is given no later event of that stream before the failed one, while its other streams go on. Nothing tries the event again by itself, unless a broker carries the events: it is asked to bring the event again. The stream's next event brings the handler up to date, the failed event first. On a quiet stream, an operator puts the dead letter back, and the later events come right after it. If later events wait behind the failed one, the program's next start brings them all too, the failed one first.

A dead letter leaves the DLQ as soon as its event is given again, whatever brings that about, or when its stream is deleted. From then on the event is tried as any other. An operator can also throw one out: only the entry and its alert go. The event is still in the store and the stream still waits, so this does not mend anything: a release that copes with the event does. angzarr never skips an event for a handler.

## Whose it is

The bus owns its DLQ. angzarr's own bus lists it, puts dead letters back and throws one out:

```protobuf file=proto/io/angzarr/transport/distributed/v1/dead_letter_queue.proto region=dead_letter_queue_service
```

That holds behind a broker too. The broker's own DLQ has only what its readers died on too often, and is managed with the broker's own tools.
