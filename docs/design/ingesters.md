# Ingesters: an outside feed's records, recorded as facts

**Status:** ON HOLD, not normative: nothing here is to be built (decision 14.173). The owner answered against this draft: "angzarr should hold last ingested position and park. the ingester business logic should return a pkey for the entity and position, outputting facts and that pkey/position", through the policy's step and the outbox. The draft has the ingester keep its own position (its head, §2 to §4). The service is `io.angzarr.component.v1.IngesterService` (`proto/io/angzarr/component/v1/ingester.proto`), its messages beside it. The declaration is `IngesterDecl` (`options.proto`), the descriptor `IngesterDescriptor` (`types.proto`).

AN INGESTER IS THE INBOUND MIRROR OF A PROJECTOR. A projector folds
angzarr's events into outside output; an ingester turns an outside feed's
records into angzarr facts. It is woken by its outside feed (a topic, a
webhook's queue, a change log), never by angzarr events, and it keeps its
own position in that feed, as a projector that keeps its own position
does ([projectors.md](projectors.md) §7).

It records FACTS only, each keyed by the outside record's own id, so a
record read again is answered DUPLICATE. It sends no command: what an
outside system reports has already happened there, and a fact is the
kind that crosses a boundary and is always accepted; a command, which its
destination may refuse, would leave the ingester holding a record nobody
recorded and no business answer to give the outside system. The rules
that may refuse stay in aggregates, which a fact's own events may lead a
policy or process manager to command.

An ingester is no reactor: a reactor is woken by angzarr events and runs
an effect outside ([reactors.md](reactors.md)); an ingester is woken from
outside and runs none.

## 1. Declaration and descriptor

An ingester is declared on an empty marker message
([component-options.md](component-options.md) §1 and §3):

```text
  option (io.angzarr.v1.component) = {
    component_name: "ingester-payments"
    ingester: { sends: "examples.v1.PaymentSettled" } };
```

It names no events, so it has no sources; an (event) entry naming it
fails generation. Its sends are the facts it may record, of any
aggregate, the coordinator stamping each fact's aggregate from its type's
declaration (§2); a command
in them fails generation. Its descriptor (IngesterDescriptor) copies its
sends ([component-descriptors.md](component-descriptors.md) §3).

## 2. The coordinator reads; the ingester serves

The ingester's coordinator is the caller, as it is of every component
service; the ingester's business process serves IngesterService. Each
feed is read one call at a time, in order:

```text
  1. position   where the feed is: the last Read's `through`, or at start
                IngesterService.Positions (§3)
  2. read       IngesterService.Read(feed, from): answered once the feed
                has records past `from`, as facts (IngestedFact) and
                `through`, the position past them; or empty at the call's
                deadline, and read again
  3. record     each fact, in order, through the destination's Record
  4. advance    IngesterService.Advance(feed, past = through, held = from)
```

Why the coordinator pulls (angzarr's inversion of control): the host owns
every connection. It hands the ingester's business process its feed's
client (a broker consumer, a webhook's queue) and the coordinator its
channel to that business process, as for every component. Pulled, the
coordinator is a gRPC client of IngesterService as it is of
ProjectorService, holding the retry policy, the failure setting and the
position asks, as for every handler. Pushed, the ingester would need a
client to the coordinator, handling its own failures beside the
coordinator's, and the coordinator could neither hold its failure
setting nor ask its position before it reads. angzarr never polls: Read
returns when the feed has records, so the feed wakes the ingester; an
outside system that can only be polled is polled by the ingester's own
code, on the host's clock.

**What the coordinator stamps.** An IngestedFact carries a Cover naming
its root, the payload and the record's id (`external_id`); the
coordinator builds the rest, as for an external fact
([identity-and-streams.md](identity-and-streams.md) §3.3 and §6.4), the
Cover's aggregate and edition stamped over whatever the ingester set
(decision 14.179):

```text
  - aggregate: the one its type's declaration names;
  - edition: main;
  - root: the Cover's, the ingester's;
  - external provenance: FactOrigin, external_id the record's id,
    description the ingester's name;
  - fact_id: derived from external_id (§3.3), so the record read again
    is answered DUPLICATE;
  - correlation_id: the fact_id's value, as an external fact's.
```

An external_id must be unique across every source addressing one stream
(identity-and-streams.md §6.4): an ingester whose record ids may collide
with another source's prefixes them.

**What the coordinator checks**, each the ingester's bug, under its
failure setting (§4): a fact its sends does not list
(ANGZARR_REASON_UNDECLARED_OUTPUT), a Cover lacking a root (unset, or a root not 16 bytes), an
empty external_id (INVALID_ARGUMENT, identity-and-streams.md §6.5), a
fact its destination cannot decode or has no handler for.

## 3. Its own position

An ingester keeps its own position in each feed, in its own store, and
angzarr keeps none: no record, no copy between asks. It is asked, with
the contract a projector that keeps its own position answers
([projectors.md](projectors.md) §7; decision 14.172), mapped to a feed:

```text
  ProjectorService               IngesterService
  Positions (a batch of streams) Positions: every feed it reads, each
                                 with its cursor (unset: never read)
  ListPositions                  none: Positions answers every feed
  Clear                          none: a re-read records nothing twice
  Advance(stream, past, held)    Advance(feed, past, held)
  StreamPosition (Cover,         FeedPosition (feed, FeedCursor): the
    Sequence)                    feed's own position, opaque to angzarr
  store (the store's identity)   store, as there
```

The rules are the projector's:

- **Asked, never assumed.** At start, before any Read, the coordinator
  asks Positions; an ingester that does not answer has failed, reported
  UNAVAILABLE ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED and DEGRADED,
  and nothing is read until it answers. The miss is never read as "never
  read": it never starts a feed from its start silently.
- **Advanced after recording.** The ingester records `past` only when
  Advance asks, after every fact before it is recorded: at or past `past`
  it changes nothing; at `held` it records `past` in one commit;
  anywhere else it refuses ANGZARR_REASON_POSITION_MOVED. A crash between
  the facts and the advance reads them again, and each is answered
  DUPLICATE: delivery at least once, the effect once.
- **Its faults are the coordinator's own kinds**: ANGZARR_REASON_POSITION_MOVED,
  ANGZARR_REASON_POSITION_DISCONTINUOUS and ANGZARR_REASON_POSITION_CONFLICT,
  handled as for a projector.
- **The store's identity.** Positions and Advance carry it; an ingester
  holding positions stamped with another identity clears them before it
  answers and reads each feed again from its start, since the facts it
  recorded are not in the store now named.

## 4. Failures

The same failure setting as every handler's, on_handler_failure, with the
retry policy before it ([bus-interface.md](bus-interface.md) §6):

- **A Read or a Positions that fails** (the feed unreachable) holds the
  feed: retried after the retry policy's delay, reported DEGRADED, never
  dead-lettered, since no record failed.
- **A fact its destination fails to record** (unreachable, a lost race) is
  sent again as a policy's fact is, until it is answered or a time limit its
  host set is reached (decision 14.195), then dead-lettered (rejected_fact)
  and alerted, and the feed moves past it: the destination's failure, not the
  ingester's ([policies.md](policies.md) §2).
- **The ingester's bug** (a fact a check of §2 refuses, or a record it cannot
  decode): PARK, the default, letters it (rejected_fact), advances the feed to
  the record before it, and parks the feed there; HALT letters it, parks the
  feed and stops the ingester. A parked feed is not read. Its park mark is the
  ingester's record in the position store under the feed's name, holding no
  position, with the failing record's `after`. A replay of the letter recorded
  APPLIED or DUPLICATE releases the mark, and the feed is read again from its
  position, where the record is now answered DUPLICATE; deleting the letter
  advances the feed past `after` and releases it.

A parked or halted ingester reports DEGRADED or HALTED as any handler
(event-receivers.md §5).

Prior art: Propulsion's ingester ("gather/consume data/events from
outside the Bounded Context"), Event Modeling's translation pattern
(outside information turned into the system's own events) and DDD's
anti-corruption layer, an adapter between systems that do not share
semantics. angzarr's own "translation" is a policy's
([policies.md](policies.md)), so this kind is named for its role.
