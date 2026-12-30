# Ingesters: an outside feed's records, recorded as facts

**Status:** normative, not built yet (decision 14.224). The service is `io.angzarr.transport.distributed.v1.IngestService` (`transport/distributed/v1/ingest.proto`) `[proposed]`; the declaration is `IngesterDecl` (`options.proto`), the descriptor `IngesterDescriptor` (`types.proto`). The behaviour is `ingester_delivery.feature`.

AN INGESTER IS THE INBOUND MIRROR OF A PROJECTOR. A projector folds
angzarr's events into outside output; an ingester turns an outside feed's
records into angzarr facts. It is woken by its outside feed (a topic, a
webhook's queue, a change log), never by angzarr events.

It records FACTS only, each keyed by the outside record's own id, so a
record read again is answered DUPLICATE. It sends no command: what an
outside system reports has already happened there, and a fact is the
kind that crosses a boundary and is always accepted; a command, which its
destination may refuse, would leave the ingester holding a record nobody
recorded and no business answer to give the outside system. The rules
that may refuse stay in aggregates, which a fact's own events may lead a
policy to command.

An ingester is no reactor: a reactor is woken by angzarr events and runs
an effect outside ([reactors.md](reactors.md)); an ingester is woken from
outside and runs none.

## 1. Declaration and descriptor

An ingester is declared by a marker message
([component-options.md](component-options.md) §1 and §3):

```text
message PaymentsIngester {
  option (io.angzarr.v1.component) = {
    component_name: "ingester-payments" ingester: {} };
  message Sends { RecordPaymentSettled record_payment_settled = 1; }
}
```

It follows no events, so it has no sources; a Follows in its marker
fails generation. Its sends are the facts it may record, of any
aggregate, the coordinator stamping each fact's aggregate from its type's
declaration; a command
in them fails generation. Its descriptor (IngesterDescriptor) copies its
sends ([component-descriptors.md](component-descriptors.md) §3).

**angzarr calls nothing of an ingester.** Its author writes any program: a web server, the
reader of a queue, one task or many. The program hands its facts in by a client that is
generated from the declaration, in the form of an aggregate's client: a function for each
fact in its sends, and none for any other message. The client opens no connection, and never
sends again by itself. What starts the program again after an error is its author's, or
Kubernetes' in a pod.

## 2. The buffer

The ingester's program opens the source, reads it, and turns each record into a fact. It
hands the fact to its coordinator (`IngestService.Ingest`), which saves it with the
feed's place, in one write, in the ingester's own database, and confirms it. Only then does
the program tell the source that the record is done. The coordinator sends the fact on by
gRPC, in the feed's order, and removes it from the buffer once its aggregate has answered
that it is recorded.

```text
  source ─record→ program ─Ingest→ coordinator: buffer and place, one write
  source ←done── program ←ok────── coordinator
                                   coordinator ─Record→ aggregate; then removed
```

So a source is taken in whatever the aggregate does. While a target is away its facts wait,
as any message does (BUS-AWAY-001), and taking in goes on.

**The buffer is limited by the ingester's database alone.** There is no setting for its size
and nothing slows the source down: a target that is away for long fills the disk. Watch
`angzarr.outbox.entries` and `angzarr.outbox.oldest_age` under the ingester's name
([measures.md](measures.md)). When the database takes nothing more, `Ingest` answers
UNAVAILABLE, nothing is confirmed, and the source keeps the record. The program is told, and
does what its source needs: it reads a feed again from its place, and a webhook answers 503. The facts already in the buffer go on being sent, but removing them needs a
little room too: make some.

**Several facts in one call** share one write. The generated client hands in one fact at a
time: a record that becomes two facts sends the first with no feed and the last with the feed,
so that after a crash between them both come again, and are recorded once. The first does not
keep the feed's order.

## 3. The place in a feed

angzarr keeps the place; the program asks for it (`Position`) before it reads anything. The
place is the source's own (an offset, a page token), and angzarr only keeps it. If it cannot
be told, nothing is read: a feed is never started anew by mistake.

A call says where its sender believes that the feed stands. If it stands elsewhere, another
copy of the program was first, as in a release, or another task of it by mistake:
`ANGZARR_REASON_POSITION_MOVED`, nothing is saved, and the program asks for the feed again. So
one task reads a feed. After any other error too the program asks again: a call that was given
up may have been saved. A place that lies before the present one is not refused, for angzarr
cannot compare places: the records after it come again, and are recorded once.

A source that keeps its own place, as a webhook's sender does, names no feed. It has no
order of its own, so the facts for one stream keep the order in which they came, and those
for different streams do not wait for each other.

**A record may come twice**, after a crash or a slow answer. Its fact has the record's own id
([identity-and-streams.md](identity-and-streams.md) §6.4), and its aggregate records it once.
The id must be unique among all that is sent to one stream: a source whose ids may meet
another's puts a prefix before them. A fact whose type marks the parts of its id may go without
one, as any fact may: two that are alike in them count as one, and the second is not recorded.

## 4. What the coordinator sets and checks

It sets the fact's aggregate, which its type's declaration names, its edition, its
correlation where none is given, and the ingester's name as the origin's description.

It refuses at once, with nothing saved: a type that the ingester's sends do not list
(`ANGZARR_REASON_UNDECLARED_OUTPUT`); a fact with no root, or with neither an external_id nor a
fact_id, and a named feed without the place after the facts (INVALID_ARGUMENT); a fact larger
than its database takes (`ANGZARR_REASON_WRITE_TOO_LARGE`). Each is the ingester's bug, and its
feed goes on once a release of the ingester has mended it.

It is called over a socket in the pod's shared volume, whose path the program finds in
`ANGZARR_COORDINATOR_SOCKET` `[proposed]`. No port offers the service.

## 5. A fact that is not recorded

**A bad fact is mended by a release of the aggregate, not of the ingester.** The source was
told that the record is done, and the fact stands as it was handed in. If its aggregate fails
on it, it goes on the DLQ, at once or after a few tries as for any failure, with an alert. The
feed's later facts wait behind it, for the sake of the order; those of a source without a
place wait only where they are for the same stream. Taking in goes on, so the buffer grows
meanwhile. The fact is given again before the feed's next one, or when an operator puts it
back. Such a dead letter cannot be thrown out: it is the only copy (C-2520). So write facts
that an aggregate can take, and check in the ingester what can be checked there.

**A target stream that is over** (ended or deleted) leaves a dead letter at once, and the feed
goes on (BUS-STUCK-008). No release brings the stream back: put back, it ends the same way. Its dead letter
holds the fact, unlike a handler's, which names the target and holds the event alone. Read the fact in its dead letter,
do what has to be done, and throw it out: then nothing of it is left.

**A target stream that does not exist** is started by the fact, and the aggregate's logic
decides. A fact with a wrong key starts a new stream, unless the aggregate checks for it.

## 6. What "removed" means

angzarr keeps no history of what an ingester took in. Once its aggregate has recorded a fact,
no query finds it in the buffer. On the disk that takes longer:

- SQLite overwrites the bytes, but its log may still hold them until it is written over or the
  store is closed.
- PostgreSQL keeps them until vacuum, and longer in its log, its replicas and its backups.
  That is the operator's task.

A dead letter holds its fact, content included, until it is handled or thrown out, also when
the target stream has been deleted: a delete does not reach into an ingester's database. Logs
and measures hold types, ids and codes, and no content.

**Accepted costs.** Each fact is written twice, in the buffer and in its aggregate's store. One
feed sends one fact at a time. That a fact is bad is known only after the source was told that
it is done. A database that is put back from an old backup has its feeds at old places: the
records after them come again, and are recorded once.

Prior art: Propulsion's ingester ("gather/consume data/events from
outside the Bounded Context"), Event Modeling's translation pattern
(outside information turned into the system's own events) and DDD's
anti-corruption layer, an adapter between systems that do not share
semantics. angzarr's own "translation" is a policy's
([policies.md](policies.md)), so this kind is named for its role.
