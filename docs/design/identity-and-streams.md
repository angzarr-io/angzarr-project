# Identity: type URLs, UUIDs, streams, events and commands

**Status:** normative (decisions 9.1, 12.2 to 12.4, 13.4, 14.36, 14.42, 14.64, 14.69, 14.102, 14.106, 14.119, 14.123, 14.126, 14.127, 14.168). Covers type URLs, UUIDs, derived and minted identifiers, stream identity (`Cover`), events and their identity (`EventPage`, `Sequence`, `EventRef`, `EventMeta`), input identity (command and fact ids, correlation, provenance), deduplication, the security log and ending a stream. The messages are `types.proto`'s: the `uuid`, `derived_ids`, `minted_ids`, `cover`, `sequence`, `event_page`, `event_ref`, `command_identity`, `command_page`, `fact_page`, `security_logs` and `event_meta` regions, and `FactOrigin`. The pipeline and concurrency are [pipeline.md](pipeline.md).

## 1. Type URLs

Every google.protobuf.Any an Angzarr implementation emits uses the type
URL "/" + the message's fully-qualified name (TYPE_URL_PREFIX = "/"),
e.g. "/io.angzarr.v1.EventPage", "/orders.OrderCreated". Readers accept
any prefix: a type URL identifies the message whose fully-qualified name
is the text after its last "/", so
"type.googleapis.com/orders.OrderCreated", "/orders.OrderCreated" and
"orders.OrderCreated" all name the same message.

Matching compares full names exactly: "orders.OrderCreated" never matches
"OrderCreated" or "orders.v2.OrderCreated".

**What the bytes are.** An Any that holds a business message has a
`Serialization` beside it, which names the format of the bytes in the Any's
`value`. Where none is set, or its format is empty, they are protobuf, as
[Any's own contract](https://protobuf.dev/reference/protobuf/google.protobuf/#any)
has it. Where another format is named, JSON or one of the platform's own, `value` holds bytes of that format, which
angzarr allows and that contract does not: a protobuf library's own unpacking, and its
JSON form of an Any, then do not work on it. The type URL names the business type in either
case. angzarr's own messages in an Any, and a CloudEvent, are always protobuf.
Only the name travels, and no version: a business type's version stays in its type
name, and a format that is ever written differently gets a new name
([distributed-transport.md](distributed-transport.md) §4).

## 2. UUIDs

A UUID is its 16 bytes, most significant first (RFC 9562 byte order). It
is the ONE type for every UUID on the wire: roots, command ids and
correlation ids. 16 bytes, not 36 characters of text, because every
stored event carries several of them (pass 9, decision 9.1).

Where a UUID comes from:

- caller-chosen roots are any 16 bytes, never inspected;
- framework-derived ids are UUIDv5 (RFC 9562, SHA-1 name-based) under a
  fixed angzarr namespace (§3): roots from compute_root, and the command
  id of every reaction command and every fact;
- minted ids are UUIDv7 (§4).

Client-supplied command and correlation ids must be UUIDs too, of any
version: a set UUID whose value is not exactly 16 bytes (an empty value
included) is malformed and refused INVALID_ARGUMENT wherever it is
accepted. An unset UUID field means "not supplied". The framework checks
only the length, never the version or variant bits.

Operations use UUID objects. Code compares, stores, hashes and passes the
16 bytes; it never round-trips through text. Conversion to and from the
canonical text form (36 characters, lowercase hex, hyphenated
8-4-4-4-12, RFC 9562) happens only at display and input boundaries (logs,
consoles, CLI arguments, URLs a human types), through per-language
helpers (Rust: angzarr-core's angzarr-proto crate, its Display and
FromStr; the other client libraries: backlog UU-1). Input helpers accept
the hyphenated form in either case and output helpers always write
lowercase.

Protobuf JSON (and so REST transcoding) renders the bytes as base64, e.g.
`{"value": "1HQbGlLNQ8+t0T27lhVRCw=="}`. That is accepted: storage cost
wins over JSON readability, and the display helpers are for humans.

## 3. Derived identifiers

Framework-derived identifiers are UUIDv5 (RFC 9562 section 5.5, SHA-1
name-based) under fixed angzarr namespace UUIDs. Every runtime (core,
each client library, angzarr-embedded) derives the same 16 bytes from the
same name. The name is always the UTF-8 encoding of the text shown, with
no normalisation.

### 3.1 Derived roots

```text
  compute_root(aggregate, key) =
    UUIDv5(ANGZARR_ROOT_NAMESPACE, "{aggregate}:{key}")
  ANGZARR_ROOT_NAMESPACE = d4741b1a-52cd-43cf-add1-3dbb9615510b
```

The aggregate never contains ':' (§5.1), so the first ':' splits
the name unambiguously whatever the key holds. A command or fact whose
string field is marked (root) is rooted at compute_root of its
aggregate and that field ([component-options.md](component-options.md)
§15). Example:

```text
  compute_root("inventory", "SKU-42")
    = 370bee4f-60c8-57cc-b2fa-316ae8135346
```

### 3.2 Reaction ids

(See §6.) The command or fact an event handler (a policy or a
reactor) sends from React because of cause T has

```text
  id = UUIDv5(ANGZARR_COMMAND_NAMESPACE, name)
  ANGZARR_COMMAND_NAMESPACE = e2c9f744-9fe1-4b4b-bfee-ae514dde293b
```

where name is eight netstrings, concatenated:

```text
  ns(T.stream.aggregate) ns(T.stream.root as canonical lowercase text)
  ns(T.sequence in decimal)
  ns(component)
  ns(target aggregate) ns(target root as canonical lowercase text)
  ns(type) ns(place in decimal)
```

type is the fully-qualified name of the output's payload type (what its type
URL ends in). place counts, from 0 and in the order answered, the outputs
naming T of that type to that target. And ns(s) is a netstring: the byte length of the UTF-8 s
in decimal, ':', s itself, ','. component is the sending component's registered name.
Netstrings make the split unambiguous whatever the strings hold (a
component's name may contain ':' or ',').

Not the place in the whole answer: a corrected handler that put a message
before the others would have one of them dropped and another recorded twice.
Not a name the author gives: one more thing to write, and a careless one does
the same damage.

Worked example: the trigger {aggregate "list", root
01920c8e-7b3a-7cc2-9f4e-5a1b2c3d4e5f, sequence 7}, component "reminders",
and the first `reminders.v1.ScheduleReminder` to {aggregate "reminder", root
0192a6b0-0000-7000-8000-000000000001} has the 151-byte name (one line, broken
here)

```text
  4:list,36:01920c8e-7b3a-7cc2-9f4e-5a1b2c3d4e5f,1:7,9:reminders,
  8:reminder,36:0192a6b0-0000-7000-8000-000000000001,
  29:reminders.v1.ScheduleReminder,1:0,
```

and the id 873812ef-90f2-55d2-af5f-5382ea3aaacc. A second one of that type to
that stream (place 1) gives 909ab22a-dfdc-5e1d-afdd-6fd131212a5e; a
`reminders.v1.CancelReminder` there, wherever it stands in the answer, gives
1701e540-0851-5fc4-bc9f-b192fa035f3a;
component "a,b:c" (name ...,1:7,5:a,b:c,8:reminder,...) gives
77efeb47-9c6d-5419-b81f-9d15dbaae45d.

A delete that an event handler sends
([bus-interface.md](bus-interface.md) §7.1) takes the same reaction id, with
`io.angzarr.v1.DeleteStreamRequest` as the type: the id its
destination deduplicates on, as any input's, though a deleted root
already writes nothing again.

The name never includes the handler's program_version or anything else
about its code, so a re-run reproduces the same ids (§7.4).

The name holds no incarnation: the root is the stream's incarnation
([bus-interface.md](bus-interface.md) §7). A deleted root is spent and
never written again, so no later event shares an EventRef with a deleted
one, and no output id derived from a deleted event is derived again. The
`StreamDeleted` a delete leaves is an event of its own, at the next sequence the
stream had ([bus-interface.md](bus-interface.md) §7), so its outputs' ids
derive from its EventRef as any event's do.

### 3.3 Fact ids and correlations

```text
  UUIDv5(ANGZARR_FACT_CORRELATION_NAMESPACE, external_id)
  ANGZARR_FACT_CORRELATION_NAMESPACE = e9ef0ae2-6fc6-4c14-b713-ef03971dd867
```

is an external fact's fact_id, and an external fact whose correlation_id
is unset gets the same value as its correlation (as a client command's
absent correlation is its command id; §6.2). Example: external_id
"pi_1234" = 917f26ae-ea2e-58af-86de-77013a69617e.

An external fact without an external_id takes its fact_id from the parts that its
type marks ([component-options.md](component-options.md) §15). Its sender's
component library makes the id and sets it in the page:

```text
  UUIDv5(ANGZARR_FACT_CORRELATION_NAMESPACE, name)
  name = ns(aggregate) ns(root as canonical lowercase text) ns(type)
         and, for each marked field that is set, by ascending number:
         ns(field number in decimal) ns(value)
```

The library has the message as an object, so the id does not depend on the format
in which the fact is sent. A value is what protobuf writes for the field: a varint
or a fixed-width number as its unsigned value in decimal, anything else as its
bytes, a message's own fields by ascending number. A field is set if protobuf would write it. A list, a map, and a message that holds either cannot be a part, and a
build refuses the mark: the bytes of a list do not say where one element ends,
and the order of a map is not fixed. None set: the library sets no id, and the
coordinator refuses the fact (§6.5). Example: a `shop.v1.RecordPriceSeen` with
shop (field 1) "north" and day (field 2) 3, to {aggregate "order", root
0192a6b0-0000-7000-8000-000000000001}, has the 95-byte name (one line, broken here)

```text
  5:order,36:0192a6b0-0000-7000-8000-000000000001,
  23:shop.v1.RecordPriceSeen,1:1,5:north,1:2,1:3,
```

and the id 33ecc2df-174d-5372-8d49-102a75d4ef63.

The coordinator takes such an id as it is. It is needed before
business logic is called, to find a repeat (§7), and the coordinator reads no
business message. A wrong id does no more than a wrong external_id could: the fact counts as another
one, or as a repeat. Who sends without a component library gives an external_id,
or makes the id as above.

The derivation is fixed for good: another one would give a repeated fact another
id, and it would be recorded twice. For the same reason a type that is renamed, or
a marked field that is given another number, gives other ids: a repeat of a fact
from before is then not recognised. A field that is zero or empty is not on the
wire and so is not set, unless it is declared `optional`; a fact whose marked
fields are all so has no id.

A produced fact takes the reaction id (§3.2), not this derivation, so a
type its destination turns from a command into a fact keeps its id
(decision 14.69).

The compensation that a refusal callback (a policy's or a reactor's
HandleRefusal) answers takes its id from the REFUSED COMMAND, not from
its cause. The one for the refusal of command C has

```text
  id = UUIDv5(ANGZARR_COMMAND_NAMESPACE, name)
  name = ns(C.command_id as canonical lowercase text)
         ns(component)
         ns(target aggregate) ns(target root as canonical lowercase text)
         ns(type) ns(place in decimal)
```

with each part as in §3.2, place being 0. Not
the trigger, because the
compensation shares the trigger with React's outputs: one of the same type to
the same stream would have one id with React's, be answered DUPLICATE and
never be recorded (decision 14.145). The refused
command's id is itself derived (§3.2), so a re-run reproduces these ids
too (§7.4), and the refusals of two commands of one trigger never share
an output id. The name is six netstrings, a reaction's eight or nine, so
the two namespaces' names never coincide. The output's causation still
names its cause, the trigger (§6.3).

Worked example: the refused command
873812ef-90f2-55d2-af5f-5382ea3aaacc (§3.2's), component "reminders", and the
first `reminders.v1.CancelReminder` to the same root has the 138-byte name

```text
  36:873812ef-90f2-55d2-af5f-5382ea3aaacc,9:reminders,
  8:reminder,36:0192a6b0-0000-7000-8000-000000000001,
  27:reminders.v1.CancelReminder,1:0,
```

and the id e4d8f882-2c8a-5f6a-9cd5-162fa0095f61; place 1 gives
b22ac24f-8854-5665-85d1-2eaf10d34ee2.

### 3.4 Three namespaces

Three namespaces, not one: "{aggregate}:{key}" is also a valid external_id,
so under one namespace a fact's command id could equal a stream's root;
and a reaction's name could equal some external_id. Separate namespaces
keep the id spaces unrelated by construction. All three values were
generated once as random UUIDv4s, as RFC 9562 suggests for a new
namespace, and never change: changing one changes every derived id, and
with it every stored command id that deduplication looks up.

## 4. Minted identifiers

Every identifier the framework mints is a UUIDv7 (RFC 9562):
time-ordered, so minted ids sort by creation time and index well, with 74
random bits. This holds in angzarr (coordinator and client libraries) and
in angzarr-embedded alike. On the wire a minted id is a UUID message (16
bytes). It mints no id of a message: a client's command brings its caller's
(§6.1), and every other is derived (§3). What the client library mints on its
caller's behalf, a new aggregate root, counts as client-supplied.

Client-supplied identifiers are never inspected beyond their shape: a
command_id, correlation_id or root is any 16 bytes (§2); an external_id
is an opaque string the framework never parses or reformats.

Not identifiers, so not covered: store-assigned row numbers (e.g. a dead
letter's int64 id).

## 5. Streams and events

### 5.1 Stream identity: the Cover

A Cover is stream identity, and nothing else: one stream is (aggregate, root). Everything that varies per write or per page (id,
correlation, provenance) lives on the page and the meta (CommandPage,
FactPage, EventMeta), and how a client's command is handled (its expected
sequence) lives in its client provenance's Handling; never on the
Cover. Parent/child relationships between aggregates are carried
in domain event payloads, not in the Cover.

Editions, a what-if beside the real history, are planned. Until they are built
none is known, so a command, a fact, a read or a subscription whose Cover names
one is refused INVALID_ARGUMENT, naming the `edition` field, and nothing is
recorded (C-2291). The field stays.

The aggregate never contains ':' (the root-derivation separator, §3.1).

The stream's root is caller-chosen (any 16 bytes), derived by
compute_root (UUIDv5; §3.1) or minted (UUIDv7). An aggregate that joins
others may use the correlation_id of their work as its root
([integration-aggregates.md](integration-aggregates.md) §2).

**Warning: never put anything personal in a root.** Not a
name, not an email address, nor a root computed from one: whoever has the address can
work out the same root. A root stands in every event for
good, in addresses, in the log and in every trace, always and in clear, and no shred
or switch takes it out. Leave it a random UUID, which is the default: a UUIDv7
(§4), which also shows when it was made. angzarr refuses
nothing here: a root of your own choosing is allowed, and what it gives away is yours to
answer for.

### 5.2 Events and sequences

An EventPage is one persisted event. Every event sequence on the wire is
one Sequence message (pages, EventRefs, snapshots, an event handler's answers,
expected sequences, positions, query ranges), a uint64, so a stream's
sequence space is not bounded at 2^32. It names one event, upcast or not
([upcasting.md](upcasting.md) §7).

An event has no business-time field of its own: when it was recorded is
EventMeta.recorded_at, and any business time (e.g. when an external fact
originally occurred) belongs in the event payload.

An event's body is an aggregate's event or the framework's meta-event
(§9; decision 14.106); the client library hands an aggregate's business code
only the event arm, and an event handler's the meta-events on the list
too, whichever arm carries them ([event-receivers.md](event-receivers.md)
§2.2).

An event's sequence is its position in its stream (aggregate, root). It is always definite: assigned by the framework when the event is
persisted, never deferred. Together with the stream it is the event's
identity (EventRef).

Sequences are control logic, not data (decision 14.220). They stand in the
envelope, never in a payload, and no business meaning is drawn from them.

### 5.3 Event identity: EventRef

An EventRef identifies one event: the page at `sequence`
in the stream `stream`. This is an event's identity (no separate
event id is minted) and is how an input an event handler sent names the
event that caused it (Produced.causation).

### 5.4 Event provenance: EventMeta

EventMeta is the provenance of one persisted event, stamped by the
framework. Every persisted event carries meta. Business code cannot set
meta: a handler answers payloads only, and reads meta on the pages it is
handed.

causation, correlation_id and recorded_at are always recorded. causation
is the event's DIRECT cause (§6), one of three arms. An end or a delete that a
client or a person asked for names that request (RequestCause: the id that the caller gave
it); a delete that an event handler sent has a CommandCause, from another process too
(DeleteStreamRequest.produced). Neither has a program_version, since no business logic decided it. For an aggregate's
event it is the producing input's kind, its id and its provenance
(decisions 14.102 and 14.127): CommandCause (a command's command_id and
its client or produced provenance, without Handling) or FactCause (a
fact's fact_id and its external or produced provenance); the id is the
deduplication key on the stream (§7). Because a
produced input's provenance names the event that caused it, the store holds the
whole causation chain, event to input to event. program_version is
recorded from the business logic's report.

The event's own identity is the EventRef of its page (its stream plus
EventPage.sequence); EventMeta does not repeat it.

One write is the events one command or fact produced. All pages of an input's write share one EventMeta,
so the events of one input are exactly the pages with its id; the deduplication index (§7) is on
that field. The head the decision saw is not recorded: it is the sequence
of the write's first event (decision 12.4).

correlation_id is the producing input's correlation (§6.2), never unset on a
persisted event.

recorded_at is when the event was durably recorded, stamped by the server
that persisted it. It is the only timestamp an event carries;
TemporalQuery.as_of_time selects by it. It is non-decreasing per stream:
the coordinator stamps max(previous event's recorded_at, now), so a clock
step backwards never makes a later event look older. Events of one write
share one recorded_at. Because of this, the events recorded at or before
any time T are always a prefix of the stream
([queries-and-subscriptions.md](queries-and-subscriptions.md) §3).

program_version is the full version of the business binary that decided
(or ingested) the event (e.g. "1.4.2+build.7"): baked in when the binary
is built (e.g. by versionator), never a label chosen by hand. It is
reported by the business logic with every answer and stamped in full by the coordinator from that response, so
during a rolling deployment each event names the build that decided it.
Business code never sets it on an event. The framework never reads it
back to decide anything: it explains a historical decision. The checks
that use a program version read other copies of it: the snapshot rule reads
the snapshot's own Snapshot.program_version ([snapshots.md](snapshots.md)
§3), and the per-answer check
(`ANGZARR_REASON_PROGRAM_VERSION_MISMATCH`; decision 14.56) reads the
answer's program_version, each against the version the
component registered.

## 6. Input identity

Why an input exists, and how it is deduplicated. Every command carries one
command_id and every fact one fact_id, a correlation_id, and a provenance
(decision 14.119): a client's command its client arm (with its Handling),
an external fact its FactOrigin, and anything an event handler sent its
produced arm. This follows the established message-metadata convention
(KurrentDB's $correlationId / $causationId, NServiceBus, Marten and
Wolverine): one message id, a correlation id, and a causation naming the
message's DIRECT cause. An input's direct cause is the event that caused
it (Produced.causation), or none from outside; an event's direct cause is
the input that produced it (EventMeta.causation), which carries the
input's own provenance, so each link of the chain is in the
store.

### 6.1 command_id and fact_id

One per input, a UUID, assigned before deduplication:

```text
  client command  the caller's CommandPage.command_id (any UUID version,
                  reused verbatim on every retry of that command, so
                  sending it again is safe, gRPC's retry included). A
                  command that arrives with none is refused as
                  malformed, INVALID_ARGUMENT. A caller that sends
                  several commands uses one command id per command and
                  may group them by a shared correlation_id it sets
                  itself.
  produced        a command or fact an event handler sent: derived,
                  UUIDv5 of (cause EventRef, sending component, target
                  stream, type, place among the outputs of that type to
                  that stream); the exact name
                  encoding and worked values are in §3.2. A refusal
                  callback's output: the same with the refused command's
                  id for the cause, §3.3. Stamped by the
                  handler's coordinator, never by the handler.
  external fact   derived, UUIDv5(ANGZARR_FACT_CORRELATION_NAMESPACE,
                  FactOrigin.external_id), or from the parts that its
                  type marks (§3.3).
```

A sender may set a derived id only to its derivation (an SDK may compute
it); any other value is malformed. Every event the input produces records
it in its causation.

### 6.2 correlation_id

The workflow. The caller's when supplied (verbatim; a UUID of any
version). When absent, the coordinator sets it, before business code: a
client's command's correlation is its command_id, so
every retry of a command lands in one correlation; an
external fact's is its derived fact_id. A produced input's is its cause's
correlation, stamped by the coordinator: an event handler's answer has no
correlation to set. An output a refusal callback answers takes its
trigger's correlation the same way, so correlation traces the causal
chain (decision 14.36).

Correlation is never unset on a persisted event, and the framework never
mints one of its own. It groups a workflow and is not an identity: two
sources' external ids can coincide, and a sender that must keep them
apart supplies correlation_id itself. Correlation is recorded per page
only (covers carry none), and no query or subscription selects by it: an
application that wants a whole workflow at once keeps a projection of it. Every
event carries it (EventMeta.correlation_id).

### 6.3 Produced provenance

Produced is what an event handler's coordinator stamps on every command
and fact the handler sends (decision 14.119):

```text
  causation  the EventRef of the event that caused it:
             the output's cause, named by the handler, or, for a refusal
             fact, the refused command's own causation, so it names the
             very stream the fact is addressed to;
  component  the sending component's registered name;
  depth      the cause's depth + 1, where a client's command and an
             external fact are depth 0 (decision 14.126).
```

The depth is the message's hop count. The coordinator measures it, and sends
none past a limit ([policies.md](policies.md) §2, HANDLER-SEND-003). Provenance carries no data hash, and there is no run-time
repeat detection.

Produced is accepted from any caller of Handle, Record or DeleteStream: who may claim it
is the deployment's to enforce. The coordinator checks its form (§6.5), and
believes and records what it says. A forged one that reproduces a real
handler's derived id pre-empts that handler's output (its own send is
answered DUPLICATE); one that claims a depth near the limit has the handlers that
answer its events stopped by a dead letter on that stream.
[distributed-transport.md](distributed-transport.md) §1 names these risks.

### 6.4 External provenance: FactOrigin

FactOrigin is where an external fact came from: something that already
happened outside the system (a webhook, an integration), kept for audit
and copied onto every event the fact produces (FactCause).

Its external_id is the external system's id for the fact (e.g. "pi_1234"
from Stripe). It may be empty only if the page has a fact_id, which the sender's component
library makes from the parts that the fact's type marks (§3.3); else the fact is INVALID_ARGUMENT. It is a
string, not a UUID: it is the external system's id, in that system's
format. Where it is given, the fact's fact_id is derived from it (§3.3), so redeliveries of
one external_id to one stream are deduplicated; a redelivery with a
different payload is NOT detected (it is answered DUPLICATE with the first
delivery's events). external_id must be unique across all sources that
address one stream; prefix it with the source when two might collide. What an
ingester hands in must have ids unique among all that it hands in, whatever their types
and feeds ([ingesters.md](ingesters.md) §3).

Its description is a human-readable origin (e.g. "Stripe webhook"):
audit only, not part of the derivation.

### 6.5 Validation of identity

Refused before deduplication (the full list is [pipeline.md](pipeline.md)
§3): a page with no provenance arm; a client's command with no command_id; an
external fact with neither an external_id nor a fact_id; a set id that is not its
derivation (a produced input's, or that of an external fact with an external_id).

A caller's malformed input is answered INVALID_ARGUMENT; an event
handler's has no caller to answer, so it is that handler's bug,
dead-lettered and alerted.

## 7. Deduplication

Deduplication is by id, ON THE EVENTS. There is no separate key store. (An ingester's
coordinator keeps the ids of what it took in for some days, before any stream
is asked: [ingesters.md](ingesters.md) §3.)
"Already applied?" means: the addressed stream (the book's cover) already
holds events whose EventMeta.causation's id (its command or fact arm) is this
input's. Every backend keeps an
index on (stream, id) for that lookup; it is not unique, since one input may
produce several events. Every backend also answers, by causation, what an
event caused: the events whose recorded causation names it or an event of a
given stream after a given sequence (the produced
provenance of a CommandCause or a FactCause), and the dead letters that hold it. A
delete removes the index's entries for the deleted stream's own events and keeps
the entry of the `StreamDeleted` it leaves, whose meta keeps the delete's
causation; entries in other streams naming the deleted stream's events are
those streams' and stay. Pointers run from downstream to
upstream, as causation does; no recipient list is stored. How it is indexed is
the backend's. On a hit the coordinator does not run business code: it answers
with those events, in sequence order, and delivery DUPLICATE (DeliveryOutcome;
[pipeline.md](pipeline.md) §8). Deduplication is per addressed stream: the
same id sent to two streams is two inputs, and because the id is written with
the events it is atomic with the append on every backend. (KurrentDB
deduplicates appends by event id the same way, and Equinox keeps processed ids
in the stream.)

### 7.1 Concurrent deliveries

Concurrent deliveries of one input race on the append's optimistic
sequence check: exactly one commits. The losing append writes nothing,
and the coordinator runs the losing delivery again from the
deduplication lookup, which now finds the winner's events and answers
DUPLICATE (or, if the winner produced no events, decides again; see the
costs in §7.5).

### 7.2 Event handlers

An event handler's position on each source stream is its deduplication: an
event below it is not handed over again, which its coordinator decides before
anything is handed ([event-receivers.md](event-receivers.md) §4). Its outputs,
sent before the write that moves the position ([policies.md](policies.md) §5),
carry derived ids, so a re-run sends none twice.

### 7.3 Facts

A fact's redeliveries are deduplicated on its fact_id, per addressed
stream, before the handler runs (§6.4).

### 7.4 Handler re-runs

A reaction id depends only on the cause, the component, the target stream,
the type and the place among those (§3.2), and a refusal callback's output id
on the same with the refused command for the cause (§3.3), never on the handler's program_version or code. So a handler run
again over an event it already handled (a position reset) sends the same
ids, which every destination answers DUPLICATE; and the command it sends
again, refused again, carries the same id, so the refusal callback's
outputs have the same ids and are answered DUPLICATE. If the
handler's code has changed since, messages in another order, or beside new ones
of another type or to another stream, keep their ids. One of the same type to
the same stream with other content is taken for the first, which stands.
Position resets
are for recovery only. Repairing what a buggy handler did is done with
NEW inputs, with new ids, which append new events after the old ones; the
buggy-era events remain, append-only (decision 13.4).

### 7.5 Accepted costs

Accepted costs (decision 12.2):

- A decision that produced NO events leaves nothing to find, so a
  redelivery of that input is decided again, against the stream as it is
  then (Equinox-style). It is answered APPLIED (with the events that
  decision produces, possibly none).
- An id reused for a DIFFERENT input goes undetected: it is answered
  DUPLICATE with the first input's events. Payloads are not
  fingerprinted. A client must give every new command a new id. The
  same holds for a handler re-run whose new code answers other content in the
  same type to the same stream (§7.4).
- Deduplication lasts as long as the stream's history: an id that applied
  on a stream never applies on it again while its events are held. There
  is no expiry and no retention window. A delete erases the stream's
  command ids with the rest of its data and spends its root
  ([bus-interface.md](bus-interface.md) §7; decision 14.174), so a
  command resent after a delete is refused FAILED_PRECONDITION
  `ANGZARR_REASON_STREAM_DELETED`, with an expected sequence or without,
  never applied again.

### 7.6 Refusals and failures leave nothing

A refused command, or an input answered a status, writes no event, so a
retry with the same id runs business code again. A fact's sender resends
it, and the resend is recorded once (decision 14.120; [command-handling.md](command-handling.md) §3).

## 8. Who did it: the security log

Who did it is not data. No message in these protos records an actor,
operator or principal: not events, not commands, not the
dead-letter records. Every coordinator authenticates its caller (a client
principal, or a framework component by its mTLS identity) and writes who
called what, and when, with the command_id, to a separate security log
owned by the deployment. Events record why and under which program version
(EventMeta); the security log records who. Keeping identity out of the
event store keeps personal data out of immutable history, so erasing or
rotating it never rewrites an event (decision 12.3).

## 9. Ending a stream

ENDING keeps every event of a stream and refuses what follows, so it works in
the default build, which has no delete. A DELETE erases the stream and spends
its root ([bus-interface.md](bus-interface.md) §7), its `StreamDeleted` saying
that the data was erased, which a reader must be able to tell from an end.

### 9.1 The meta-event

`StreamEnded` is the last event an ended stream takes (decision 14.177). A
meta-event is a real event, appended to a stream and stamped
like any other, but the framework's. It is told apart by TYPE: an EventPage's
body is `oneof { google.protobuf.Any event; MetaEvent meta_event }` (decision
14.106), and `StreamEnded` is in the `meta_event` arm. A delete's `StreamDeleted`
is the framework's too, told by its type in the `event` arm.

- An aggregate's fold never sees it. It is on the meta-event list
  ([event-receivers.md](event-receivers.md) §2.2; decision 14.174): every event
  handler following the stream is handed it, and so learns that the stream is
  over.
- No input carries it: a CommandPage has no meta arm, so a command whose
  payload is a `StreamEnded` is an ordinary command of an unknown type.

Every later input but a delete is refused FAILED_PRECONDITION
`ANGZARR_REASON_STREAM_ENDED` (arg `stream`), checked when it is loaded, before
business code. A client is answered it; for an event handler's command an alert is
raised that names it and the stream, and an event handler's fact so answered is
logged, a ruled exception to facts not being dropped; for a compensation an alert is
raised too ([policies.md](policies.md) §4). Either way the sender goes on
([command-handling.md](command-handling.md) §3). No snapshot covers an
end: the write that records one carries none, so whoever loads the stream from
its snapshot on is given its end.

### 9.2 Who ends a stream

- **An operator**, by EndStream (§9.3).
- **The aggregate itself**, deciding `StreamEnded` as the last event of its
  answer: no flag and no type option, the same event an operator's end writes.
  The answer's events and the end land in one write, together or not at all.

The coordinator reads an answer's `io.angzarr.v1.StreamEnded` by its
fully-qualified name (Accepted.events are `Any`s, with no arm), and writes it in
the page's meta_event arm. An answer with an event after a terminal meta-event
(two of them included) is refused as malformed, INTERNAL
`ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST`: the component's fatal bug, nothing of
the answer recorded or sent. `StreamEnded` is listed in no emits and is not
refused `ANGZARR_REASON_UNDECLARED_EVENT`; a `StreamDeleted` in an aggregate's
answer is, since only a delete writes it.

`StreamEnded` is empty, so the answer's last `Any` packs `StreamEnded {}`. The
generated answer of an aggregate offers `and_end()`, which appends it and takes no
event after it; an answer may be the end alone.

### 9.3 EndStream

`StreamAdminService.EndStream`, `POST /v1/admin/streams:end` ([admin.md](admin.md) §1). The
caller gives the request an id, as it gives a command one, and may give it a
correlation; without one, the request's id is it. The end names the request as its
cause. It appends one `StreamEnded` at the
stream's next sequence and answers its EventRef. A stream already ended is
answered OK with the EventRef of the end it has, and nothing is written. One
that does not exist is answered `no_such_stream`, as a delete of it is, and
nothing is written: a mistyped root is not closed for good (C-1064). It
calls no handler itself: each is handed the event through its own delivery path.

```text
  INVALID_ARGUMENT     the cover names no aggregate or root, or the request has
                       no id;
  FAILED_PRECONDITION  the root was deleted (ANGZARR_REASON_STREAM_DELETED);
  UNAVAILABLE          the append failed (ANGZARR_REASON_STORE_UNAVAILABLE):
                       call again.
```
