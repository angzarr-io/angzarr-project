# The dead letter queue

**Status:** normative. Covers what a dead letter holds, why it is there, which
reason each failure records, how dead letters are listed and put back, how one
leaves, and what is measured. The rules are `@BUS-STUCK-002`, `@BUS-STUCK-003`,
`@BUS-STUCK-009` and `@MANAGE-SEE-001` to `@MANAGE-MEASURE-001`; what a failure
stops is [bus-interface.md](bus-interface.md) §6. The message is `types.proto`'s
`dead_letter` region (`AngzarrDeadLetter`); the service is
`transport/distributed/v1/dead_letter_queue.proto`'s `DeadLetterQueueService`.

## 1. What it is, and whose

A dead letter is an event that a handler failed on, a delete or an end of a
stream among them, or an event for which a message that it sent, a delete among
them, could not be taken. It stays on the dead letter queue (DLQ) until its event is
given again, or until an operator throws it out (§5).

An ingester's dead letter holds the fact itself, with its target's stream and its feed
(`rejected_fact`), since the fact is kept nowhere else ([ingesters.md](ingesters.md) §5).

The DLQ belongs to the bus. angzarr's own bus keeps its dead letters with the
handler's records, in the handler's store, and serves them through
`DeadLetterQueueService`. That is so behind a broker too: an event that a handler failed
on is here, with the reason. The broker keeps it too, and what it brings again of itself causes no try (§5). A broker's own DLQ
has only what its readers died on too often. Its tools list it and
put its messages back, and angzarr adds nothing to it
([distributed-transport.md](distributed-transport.md) §5).

A dead letter takes no event out of its stream. What a failure stops is said by
the position, which stays before the failed event.

**A message to a stream that is over** (ended or deleted) is the one exception. The
event is dead-lettered at once, with an alert and no further try, and the position
passes it, once the other messages of the answer are taken: the handler goes on with
the stream's next event (`@BUS-STUCK-008`). A dead letter holds up what follows for the
sake of the order, and a stream that takes nothing any more has none to keep. It holds
for a command, a fact and a compensation alike. A target that never existed is not
over: its first message starts it, and its logic decides.

Never on the DLQ:

- an event whose failure may pass, however long that takes: it waits, and is tried
  until it is handled (`@BUS-STUCK-002`). A crash is such a failure until it has come as
  often as the platform sets; with 0 it always is;

- a client's command or fact: the client is answered a status and tries again
  (`@AGG-FAIL-001`);
- a command, a fact or a delete that a handler sent. It is sent directly, so when it fails,
  the event that led to it is what failed, and the handler, given that event
  again, sends it again. What was recorded before is known by its id;
- an alarm for a target that takes none (`@SCHED-FIRE-006`): an alert is raised, and the
  event counts as handled;
- a delete of a stream that is over: an ended one is deleted, and a deleted one is done
  already (`@AGG-DELETE-001`, C-1713);
- what a handler compensates with for an event whose stream was deleted meanwhile. The event
  is gone, so an alert is all that is left (C-2298);
- a decision. A stale command is answered to its sender, and is no failure.

## 2. What it holds

```text
  id               the store's number for it
  handler          the registered name of the handler that failed
  handler_kind     its kind
  rejected_events  the event itself, with its stream
  crashes          how many crashes were counted before it was given up; 0 for a permanent
                   failure at the first try
  failure          the failure that put it here: when, and why
```

The message has `failures`, `first` and `latest` in the place of the last two until it is changed `[proposed]`.

An event is on one dead letter at most for each handler that failed on it. Nothing is carried over from one to the
next: the crashes are those since the event was last given anew, as this copy counted them in memory. A failure of the refusal
callback, or of the target of a message that the handler sent, is a failure of
the event.

The stream concerned is that of the event's book.

## 3. Why

Why it failed is exactly one of two things, and never text (decision 14.37):

- **reasons**: a key and its args (a Diagnostic; [diagnostics.md](diagnostics.md)), the
  logic's own code if it gave one, else angzarr's. It is always a list, even of one. Each
  entry stands by itself: go by its code, never by its position.
- **transport**: a transport's own why, a message of the transport's package,
  packed, its key implied by its type (decision 14.107). Core cannot name a
  transport's types, so it holds them as an Any.

## 4. The reason, by failure

- A failure of the business logic that carries its own code records that code and
  its args. One that carries none records `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`.
- A target that failed on a message, or could not do a delete, records the
  reason that the target answered, or `ANGZARR_REASON_HANDLER_UNAVAILABLE` where
  it was given the message and gave no answer. One that is away leaves no dead
  letter (`@BUS-AWAY-001`).
- A target whose stream is over records `ANGZARR_REASON_STREAM_ENDED` or
  `ANGZARR_REASON_STREAM_DELETED`: which of the two it was, and with the arg `stream`
  the target's stream. There is one dead letter for the event and the handler, however many of
  its messages met such a stream: its reasons have one entry for each stream (C-2521). One whose
  reasons are all of these two keys holds nothing up. It holds no
  copy of a message, which might be about somebody whose data was deleted.
- An answer outside what the handler declares records the key of the check that it
  failed: `ANGZARR_REASON_UNDECLARED_OUTPUT`,
  `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT`,
  `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE` and the others. One past the hop
  limit records `ANGZARR_REASON_HOP_COUNT_EXCEEDED`.

- An event that does not decode records `ANGZARR_REASON_PAYLOAD_UNDECODABLE`, its
  `kind` `event`, after one try: another cannot make bytes decode.

Whether a failure may pass, and so leaves no dead letter, is the key's declared status (ReasonOptions'
grpc_status; [reason-keys.md](reason-keys.md) §5).

Never a dead letter's reason:

- `ANGZARR_REASON_RETRY_CAP_EXHAUSTED`: a lost write race passes;

- the readiness keys, the component host's keys,
  `ANGZARR_REASON_NO_HANDLERS_REGISTERED`, `ANGZARR_REASON_DUPLICATE_COMPONENT`
  and `ANGZARR_REASON_HANDLER_PANICKED` (only ever a cause);
- `ANGZARR_REASON_SYNC_HANDLER_FAILED`, whose decision committed and whose caller
  tries again (decision 14.105);
- the DLQ's own keys (`ANGZARR_REASON_DEAD_LETTER_*`), and those of the readiness
  admin and of the suspensions, which are only ever answers to an operator.

## 5. How one leaves

As soon as its event is given again (`@BUS-STUCK-003`), whatever brings that about: the stream's next event, a
start if later events wait, a catch-up, or an operator who puts it back. From then on the event is like any other. If what fails can pass, it
is tried until it is handled; if it fails for good, or crashes too often again, that is a new dead letter, with a new
number and a new alert.

**One write takes the dead letter away and makes the event's entry in the outbox again**
([bus-interface.md](bus-interface.md) §2.4), before the event is given. So the event is always in one of the two, and a crash between that write and
the try loses nothing: the next start gives it (C-2620). The entry is the same as that of an event which was just recorded, and there is no other mark.

- **A handler that another program feeds**, with a broker or without, has its records in its own store and not the event. The entry is made
  there too, in the same write, and refers to the event as the handler's position and its dead letter do. The start reads the event where it is, as for a
  gap. The broker is not relied on: it may hold the event no more (C-2625).
- **An event that the handler went on past** (`@BUS-STUCK-008`) lies below the position, where all else was handled. An entry below the
  position is the mark: it says that this one event is still to be given, alone. So the write of a position removes the entries of the events it moves past, and
  none before them. The event waits by itself: neither its failure nor its pause holds up the stream (C-2626).
- **An ingester's fact** goes back to its place in the buffer ([ingesters.md](ingesters.md) §2) in that write. The row there is its entry (C-2624).

**The cost:** while a bug lasts, each new event of such a stream makes a new dead letter and a new alert. A number that an operator has read may then be gone when
he puts it back: he is told so, and puts back by handler or by stream.

**Behind a broker a dead letter rests just the same** (`@BUS-STUCK-009`). The broker is asked to bring its event, and those that wait behind it,
again later, and that causes no try, no alert and no new dead letter, however often it does and to whichever copy
(C-2627). New is an event that the stream recorded after it stopped. One that waited already is not, though the broker brings it again.

When the stream is deleted, its dead letters go with it (`@STORE-DELETE-001`).

angzarr itself removes a dead letter in these two cases only. An operator can throw one
out: `DiscardDeadLetter`, one at a time, by its id (`@MANAGE-DISCARD-001`).
The entry and its alert go, and nothing else changes: the event is still in the
store, and its stream still waits. The stream's next event, or a start if later events wait
behind it (C-2468), has the failed one given first, and if it fails again it leaves a
new dead letter. One that its handler went on past is given to nobody again. So throwing one out mends nothing: a release that copes with the event
does. angzarr never skips an event for a handler.

An ingester's fact is in no store but this, and is lost with its dead letter. While its feed waits for it, the call is refused:
FAILED_PRECONDITION `ANGZARR_REASON_DEAD_LETTER_ONLY_COPY`, which names the fact's type, stream and id (C-2520). Whoever wants to
lose it says so, with `lose_only_copy`: the fact goes, and its feed goes on (C-2599). Of a source without a feed it is thrown
out at once, and what waits behind it for its stream goes on (C-2595). Before either: [ingesters.md](ingesters.md) §5.

One that a message to a stream that is over left holds nothing up, and nothing but an
operator has its event given again, neither the stream's next event nor a start
(C-2505). It stays until it is put back, an operator throws it out, or the stream of its
event is deleted. Here throwing it out ends the matter: nothing waits behind it.

## 6. Listing

`ListDeadLetters` lists the DLQ by pages, of one handler, of one stream, of both,
or all. `page_size` 0 is the server's default and a larger one than its cap is
clamped; `next_page_token` is empty on the last page (AIP-158). A page token that
does not parse is INVALID_ARGUMENT `ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID`,
arg `field` `page_token`.

The readiness admin says for each handler how it does otherwise
([readiness-admin.md](readiness-admin.md)); its dead letters are listed here only.

## 7. Putting back

`ReplayDeadLetters` puts back one dead letter, all of one handler, or all of one
stream: those of the stream's events, whichever handler they are of. For each, the
dead letter leaves the DLQ and its event waits for the handler again, as in §5. No other handler is given it.

The call answers at once, for each, and does not wait for the try `[proposed]`:

```text
  put_back         it has left the DLQ, and its event is tried as any other
  not_put_back     and why; it is as it was, or gone already
```

So the answer does not say whether a repair helped: that is seen on the DLQ afterwards, and in the outbox's measures. For a suspended
handler the event is put back too, and waits for the resume as any other (C-1180, C-2623).

What the stream recorded after it follows once it is handled, in order and up to
the stream's end, with no further event of the stream (C-1159, C-1900). If one of the later events fails, it is a dead letter of its
own (C-2310). What the handler has handled already is not given to it again.

Not put back is one that left the DLQ since it was looked up (`ANGZARR_REASON_DEAD_LETTER_NOT_FOUND`): its event was given again, its stream was deleted,
or somebody threw it out.

One that a message to a stream that is over left ends the same way when it is put back,
unless the logic has changed: a corrected release may send elsewhere, or nothing (C-2504).

A dead letter whose handler no running component is, is not put back: it is answered
not_put_back with `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN` (args `component`
and `component_kind`), and stays as it was.

A request that names nothing is INVALID_ARGUMENT
`ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID`, arg `field` `which`; an id that is not
on the DLQ is NOT_FOUND `ANGZARR_REASON_DEAD_LETTER_NOT_FOUND`; and while the store
that keeps the handler's records is away, every call answers UNAVAILABLE
`ANGZARR_REASON_STORE_UNAVAILABLE`.

angzarr puts none back by its age. Whoever wants the crashed ones tried again by the clock calls
`ReplayDeadLetters` from a job of his own.

## 8. What is measured

For each handler, three OpenTelemetry measures on the meter that the platform
hands in: how many dead letters it has, how old the oldest is, and whether it is suspended (`@MANAGE-MEASURE-001`).
Their names, and how they are looked up: [readiness-admin.md](readiness-admin.md) §6.

## 9. Who may

Whether an operator may list the DLQ, put dead letters back or throw one out is the host's to
check ([admin.md](admin.md) §2.6). An embedded application's host calls the same
operations in process.
