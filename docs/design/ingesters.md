# Ingesters: an outside feed's records, recorded as facts

**Status:** normative (decisions 14.224, 14.234 and 14.235). The service is `io.angzarr.transport.distributed.v1.IngestService` (`transport/distributed/v1/ingest.proto`) `[proposed]`; the declaration is `IngesterDecl` (`options.proto`), the descriptor `IngesterDescriptor` (`types.proto`). The behaviour is `ingester_delivery.feature`.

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

**Another copy takes over what a copy that is gone had taken in.** One that starts does so at once.
One that already runs looks at 256 lines in 20 seconds: 3,000 target streams take about four minutes, and 100,000 over two hours.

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
one task reads a feed. After any other error too the program asks again. **A call that was given up**
when its time was over may have been saved, or may still be: without a feed, the program sends it
again with the same id, and hears DUPLICATE if it was. A place that lies before the present one is not refused, for angzarr
cannot compare places: the records after it come again, and are recorded once.

A source that keeps its own place, as a webhook's sender does, names no feed. It has no
order of its own, so the facts for one stream keep the order in which they came, and those
for different streams do not wait for each other.

**What a feed is called in the ingester's database.** A feed is a line of numbered facts there,
and its number goes on when it is empty. Its key has the form of a stream's, with the ingester's
name in place of an aggregate's and a root of its own `[proposed]`:

```text
  a feed:                     compute_root(ingester, "feed:{feed}")
  no feed, one line for each
  target stream:              compute_root(ingester, "stream:{aggregate}:{root}")
```

`compute_root` is the derivation of [identity-and-streams.md](identity-and-streams.md) §3.1: a
UUIDv5 under `ANGZARR_ROOT_NAMESPACE`. `{feed}` is the name as the program gives it, and `{root}`
the target's as canonical text. A store that is exported and brought into another finds each feed
under the same key. The line is no stream: it has no events, no handler follows it, and no
operator's call reaches it by that key. So no aggregate may have an ingester's name:
`ANGZARR_REASON_DUPLICATE_COMPONENT` at the start.

**A record may come twice**, after a crash or a slow answer, or because its source says it again.
Its fact has the record's own id ([identity-and-streams.md](identity-and-streams.md) §6.4), and
the ingester's database keeps the ids of the facts that were taken in, each written with its fact.
A fact whose id is there is confirmed, its
feed's place moves on, and it is neither saved nor sent, whichever type, stream or feed it now has. `IngestResponse` says for each fact whether it
was taken in or known, and the generated client's `send` answers it; the source may forget the
record either way. So one record that is told again for another stream is still recorded once,
which no aggregate can see to: each knows only its own streams.

- **An id names one fact, among all that an ingester hands in: all its types and all its feeds
  together**. The likeliest mistake is two feeds that both count from 1: the second
  one's records are taken for repeats and never recorded. Put the feed's name before the number, "nl:1" and "de:1".
- **WARNING: two facts from one record need two ids, whatever their types.** With one id the second is
  taken for a repeat: it is answered DUPLICATE and never recorded. A transfer that gives a
  `RecordDebited` and a `RecordCredited` gives them "tr_7:from" and "tr_7:to". Two types may not
  share an id, because an aggregate knows a repeat by the id alone
  ([identity-and-streams.md](identity-and-streams.md) §6.4): two for one stream would be one there. An id made of the fact's
  marked parts has the stream and the type in it, so facts for two streams, or of two types, have two.
- **A correction needs an id of its own.** Other content under a known id is a repeat too:
  it is dropped, and only the answer DUPLICATE says so, for angzarr keeps no content to compare.
- A fact whose type marks the parts of its id may go without one, as any fact may: two for one
  stream that are alike in those fields count as one, whatever the others hold.
- **Ids are kept for 30 days** by the host's clock `[proposed]`, or as long as the host sets,
  for ever included. Older ones go a few at a time, in the writes that take facts in, so an
  ingester that takes nothing in keeps its last ones longer. After that a repeat is sent again,
  and its aggregate still knows it if it names the same stream; for another stream it is recorded there too.
  A copy whose clock jumps ahead forgets ids by that clock for every copy, and too early.
- **What is kept is the `fact_id`** (§3.3 there), 16 bytes made of the
  outside id, never the content and never the id's own text. It is personal data all the same where the outside id
  names a person: who knows the outside id can find out that it came. It stays for those days
  after the stream was deleted.

## 4. What the coordinator sets and checks

It sets the fact's aggregate, which its type's declaration names, its edition, its
correlation where none is given, and the ingester's name as the origin's description.

It refuses at once, with nothing saved: a type that the ingester's sends do not list
(`ANGZARR_REASON_UNDECLARED_OUTPUT`); a fact with no root, or with neither an external_id nor a
fact_id, and a named feed without the place after the facts (INVALID_ARGUMENT); a fact larger
than its database takes (`ANGZARR_REASON_WRITE_TOO_LARGE`). Each is the ingester's bug, and its
feed goes on once a release of the ingester has mended it.

It is called over a socket in the pod's shared volume, whose path the program finds in
`ANGZARR_COORDINATOR_SOCKET` `[proposed]`. No port offers the service, so nobody outside the
pod can move a feed (C-2519).

## 5. A fact that is not recorded

**A bad fact is mended by a release of the aggregate, not of the ingester.** The source was
told that the record is done, and the fact stands as it was handed in. If its aggregate fails
on it, it goes on the DLQ, at once for a bug or after as many crashes as the platform sets, with an alert; what may pass has it wait. The
feed's later facts wait behind it, for the sake of the order; those of a source without a
place wait only where they are for the same stream. Taking in goes on, so the buffer grows
meanwhile. The fact is given again before the feed's next one, or when an operator puts it
back. So write facts
that an aggregate can take, and check in the ingester what can be checked there.

**The dead letter holds the fact until it is recorded**, also while it is given again ([dead-letters.md](dead-letters.md) §5). It keeps its place in the feed.
From when it is given again until it has failed for good it is on no list, and cannot be thrown out.

**A fact whose aggregate always says "unavailable" holds up its feed until that aggregate is mended** `[proposed]`. It is no dead letter, since such a failure can pass, so
nobody can throw it out. "Falls behind" and the alert on a target that keeps failing show it.

**A fact that no release will ever record.** Its dead letter is the only copy. An operator can throw it out, and then the fact is lost for good.

- **Without a feed** the call is enough (C-2595). Those behind it for its stream go
  on `[proposed]`, and nothing of the fact is left, its id included. A try of the fact that is under way in the same program is
  waited for: once the fact is recorded, the operator is told that there is no such dead letter, and its id
  stays known. Look first whether it was recorded already: another copy may be sending it just then, or have stopped
  after the aggregate recorded it. Handed in again, it would be recorded twice for another
  stream, and for the same one, corrected, it would be dropped without a word.
- **While its feed waits for it**, `DiscardDeadLetter` is refused,
  `ANGZARR_REASON_DEAD_LETTER_ONLY_COPY`, and names the fact's type, stream and id (C-2520). The same call with
  `lose_only_copy` throws it out, and the feed goes on (C-2599) `[proposed]`. **Put it back once more first. If that
  does not come back as a dead letter, and nothing waits in the buffer, it was recorded. Look in its stream before you enter it by hand.** An earlier try may have
  recorded it and been cut off before the ingester had noted that; entered by hand under another id, a payment
  is recorded twice. **Warning: read the fact first, and note it elsewhere.** It may be a payment, and nothing
  brings it back: the feed's place is past it, so its source is not asked for it again. If the call was cut off when the feed
  already went on and the dead letter was still there, throw it out again: that call need not say `lose_only_copy`
  once more, since no feed waits for the fact now `[proposed]`. All else is as without a
  feed: a try that is under way is waited for; and if the source does hand the record in again, it is taken as new.
- **Each time a fact is lost so**, with a feed or without, one line at WARN says it: the operator's call, the ingester, the feed, the fact's type,
  stream and id, and never its content (C-2599) `[proposed]`.
- **Where its aggregate has left the program** it can be thrown out all the same. A start says what waits: one line at WARN for each aggregate that
  facts wait for and that is neither in the program nor known to be elsewhere, or takes them no
  more, with its name and how many wait `[proposed]`. The start is not refused.

**Bad facts can stop the whole ingester.** Once 128 of its lines, each a feed or, without one, a target stream, are held by a
fact that failed for good, or the number that the host sets, it is suspended whole, as any handler is
(BUS-STUCK-006), with an alert. Everything goes on being taken in and confirmed, and nothing is sent, the good facts
of its other feeds included, until an operator resumes it. Whoever may call a webhook can bring that about with 128
bad records for 128 streams: check a record before it is handed in, and answer the bad ones there. Then mend the
aggregate, or throw the dead letters out, and resume the ingester: what waited is sent, in its order.

**A target stream that is over** (ended or deleted) leaves a dead letter at once, and the feed
goes on (BUS-STUCK-008). No release brings the stream back: put back, it ends the same way. Such a dead letter
holds the fact, unlike a handler's, which names the target and holds the event alone. Read the fact in its dead letter,
do what has to be done, and throw it out: then nothing of it is left, its id included
`[proposed]`, so that the source may send the record again, corrected. Look first whether it was
recorded already: if a copy stopped after the aggregate recorded the fact and before the buffer heard of it,
and the stream was deleted meanwhile, the fact is sent once more and ends here too.

**A target stream that does not exist** is started by the fact, and the aggregate's logic
decides. A fact with a wrong key starts a new stream, unless the aggregate checks for it.

## 6. In a pod of its own

An ingester's pod is its author's program beside a coordinator, with a database, as every
component's is. The program calls through the same generated client as in one program with its
aggregates; only where the client gets its connection differs `[proposed]`:

```text
  outside source ←reads— program ——Ingest, over a socket in the pod——→ coordinator ——Record→ aggregates' pods
                            └——Describe and gRPC health, over a second socket←———┘
```

- **The program says that it is an ingester.** It serves its descriptor and gRPC health on the
  socket that every component's program has (`ANGZARR_SOCKET`), and nothing else. That is how the
  coordinator learns its kind and its sends; nobody writes them down a second time.
- **A call may come before the coordinator knows that.** It waits for as long as its caller does.
- **The program serves first, and waits for its source inside**, asking it again, instead of
  ending. Its coordinator sends the facts that it confirmed only once a program has said what it
  is. After a restart, a program that ends at once because its source is away keeps them waiting
  for as long as the source is, though their aggregates are there; and a release stands still, for
  the new pod is never ready.
- **It needs no broker.** Nothing is published and nothing handled there. Its facts go by gRPC, as
  a handler's do.
- **A program that hangs is noticed as every other's** ([health.md](health.md) §8), by its health.
  **That says that the program answers, not that it reads.** A program that waits for its source for
  ever, or whose reading task ended while the program went on, looks well. angzarr cannot tell that
  from a source with nothing new. So let the program end when one of its tasks has broken off, give the calls of its source a
  time limit, and watch the source's own lag.
- **After a stop has begun** a call fails, UNAVAILABLE, and nothing of it is saved. What was taken in
  before is still sent for as long as the stop has time; the rest stays in the buffer, and one line at
  WARN says so.
- **Two copies for a moment, in a release,** are safe. The older one's leftovers are sent by the
  newer, which looks at the buffer whether it was just started or not (§2). If both read one feed, the
  slower one hears `ANGZARR_REASON_POSITION_MOVED`: its program asks for the feed again, or ends and is
  started again, and nothing is recorded twice.
- **Two copies for good** help a source that calls, as a webhook does. A feed that is read by place gains nothing by
  them: one reads, and the other fails again and again. Keep one copy of it.
- **While the program is away** what it handed in goes on being sent. A coordinator that was itself
  started anew sends nothing until its program has once said what it is.

## 7. What "removed" means

angzarr keeps no history of what an ingester took in, but the ids of the last days (§3). Once its
aggregate has recorded a fact, no query finds it in the buffer. On the disk that takes longer:

- SQLite overwrites the bytes, but its log may still hold them until it is written over or the
  store is closed.
- PostgreSQL keeps them until vacuum, and longer in its log, its replicas and its backups.
  That is the operator's task.

A dead letter holds its fact, content included, until it is given again or thrown out, also when
the target stream has been deleted: a delete does not reach into an ingester's database. Logs
and measures hold types, ids and codes, and no content.

**Accepted costs.** Each fact is written twice, in the buffer and in its aggregate's store. One
feed sends one fact at a time. That a fact is bad is known only after the source was told that
it is done. An id takes a row for its days, whether or not its record ever comes again. A
database that is put back from an old backup has its feeds at old places, and does not know the
ids that came later: the records after them come again, and are recorded once by the stream
that they name.

Prior art: Propulsion's ingester ("gather/consume data/events from
outside the Bounded Context"), Event Modeling's translation pattern
(outside information turned into the system's own events) and DDD's
anti-corruption layer, an adapter between systems that do not share
semantics. angzarr's own "translation" is a policy's
([policies.md](policies.md)), so this kind is named for its role.
