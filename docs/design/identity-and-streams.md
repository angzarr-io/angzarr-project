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
  compute_root("player", "alice@example.com")
    = cfe936c0-2912-5ca9-96e6-f37c0b441759
```

### 3.2 Reaction ids

(See §6.) The command or fact an event handler (a policy or a process
manager) sends from React because of cause T has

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

A process manager handed a purge's tombstone, or a StreamEnded, on
each of its roots
(decision 14.174 Q-G; [process-managers.md](process-managers.md) §1)
adds one netstring after the sequence, ns(the root as canonical lowercase
text). These are the only triggers handed to more than one root, and
the name above does not hold the
sending root, so without it the outputs two roots send for one tombstone
would share their ids and the second would be answered DUPLICATE at its
destination.

A purge meta-event an event handler sends
([bus-interface.md](bus-interface.md) §7.1) takes the same reaction id, with
the purge event's type: the id its
destination deduplicates on, as any input's, though a purged root
already writes nothing again.

The name never includes the handler's rules_version or anything else
about its code, so a re-run reproduces the same ids (§7.4).

The name holds no incarnation: the root is the stream's incarnation
([bus-interface.md](bus-interface.md) §7). A purged root is spent and
never written again, so no later event shares an EventRef with a purged
one, and no output id derived from a purged event is derived again. The
`StreamClosed` a purge leaves at sequence 0 is handed to every handler as
the purge event, at the EventRef `StreamClosed.purge_event` records
([bus-interface.md](bus-interface.md) §7), so its outputs' ids derive from
that EventRef (a process manager's with the root netstring above), never
from sequence 0, whose event was another's.

### 3.3 Fact ids and correlations

```text
  UUIDv5(ANGZARR_FACT_CORRELATION_NAMESPACE, external_id)
  ANGZARR_FACT_CORRELATION_NAMESPACE = e9ef0ae2-6fc6-4c14-b713-ef03971dd867
```

is an external fact's fact_id, and an external fact whose correlation_id
is unset gets the same value as its correlation (as a client command's
absent correlation is its command id; §6.2). Example: external_id
"pi_1234" = 917f26ae-ea2e-58af-86de-77013a69617e.

A produced fact takes the reaction id (§3.2), not this derivation, so a
type its destination turns from a command into a fact keeps its id
(decision 14.69).

An output a refusal callback (a policy's or a process manager's
HandleRefusal) answers takes its id from the REFUSED COMMAND, not from
its cause. An output answering the refusal of command C has

```text
  id = UUIDv5(ANGZARR_COMMAND_NAMESPACE, name)
  name = ns(C.command_id as canonical lowercase text)
         ns(component)
         ns(target aggregate) ns(target root as canonical lowercase text)
         ns(type) ns(place in decimal)
```

with each part as in §3.2, place counting among this answer's outputs. Not
the trigger, because the
callback's outputs share the trigger with React's: one of the same type to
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

A process manager's coordinator wraps each trigger as a fact it records
and never stores (decision 14.168; [process-managers.md](process-managers.md)
§1). That fact's fact_id is still set, as every fact page's is, but it is
never a deduplication key: for RecordTrigger it is §3.2's id with the
book's first event as the trigger, ending at the process manager's name
(four netstrings; decision 14.174), and for RecordRefusal the
refused command's form above, ending there too (two netstrings). A
name with fewer netstrings never equals an output's, so the wrapped
fact never shares an id with what the process manager sends.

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
bytes). Today the framework mints:

- CommandPage.command_id of a client's command that arrives without one;
- correlation, only indirectly: an absent correlation on a client's
  command is its command id verbatim (§6.2), which may be a minted one;
- ids the client library mints on its caller's behalf (a new aggregate root,
  and the command_id of each command, when it is built, unless the caller set
  one); these count as client-supplied.

Client-supplied identifiers are never inspected beyond their shape: a
command_id, correlation_id or root is any 16 bytes (§2); an external_id
is an opaque string the framework never parses or reformats.

Not identifiers, so not covered: store-assigned row numbers (e.g. the
DLQ's int64 entry ids).

## 5. Streams and events

### 5.1 Stream identity: the Cover

A Cover is stream identity, and nothing else: one stream is (aggregate, root). Everything that varies per write or per page (id,
correlation, provenance) lives on the page and the meta (CommandPage,
FactPage, EventMeta), and how a client's command is handled (its expected
sequence) lives in its client provenance's Handling; never on the
Cover. Parent/child relationships between aggregates are carried
in domain event payloads, not in the Cover.

The aggregate never contains ':' (the root-derivation separator, §3.1).

The stream's root is caller-chosen (any 16 bytes), derived by
compute_root (UUIDv5; §3.1) or minted (UUIDv7). A process manager's
instance stream is rooted at its triggering event's correlation_id
([process-managers.md](process-managers.md) §3).

### 5.2 Events and sequences

An EventPage is one persisted event. Every event sequence on the wire is
one Sequence message (pages, EventRefs, snapshots, next_sequence,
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
is the event's DIRECT cause (§6), one of three arms. For an aggregate's
event it is the producing input's kind, its id and its provenance
(decisions 14.102 and 14.127): CommandCause (a command's command_id and
its client or produced provenance, without Handling) or FactCause (a
fact's fact_id and its external or produced provenance); the id is the
deduplication key on the stream (§7). A process manager's coordinator
receives events only and records each as a fact it never stores
([process-managers.md](process-managers.md); decision 14.168), so its own
event's cause is an event: EventCause, the process manager's produced
provenance (§6.3: the causing event's EventRef, the
process manager's name, the causing event's depth + 1). The causing event
is an event of the book the recorded fact wraps (RecordTrigger), the one
its answer names for it (Accepted.causes; decision 14.174), or, for a
refusal it records (RecordRefusal), the event that caused the refused
command; never an input (the owner's ruling, 2026-12-10). Every event of
one write shares it when the book holds one event. An
EventCause carries no input id: a process manager is deduplicated by its
position (§7.2). Because a produced input's provenance names the event that caused
it, and an EventCause names its event, the store holds the whole
causation chain, event to input to event and event to event. rules_version is always
recorded from the business logic's report.

The event's own identity is the EventRef of its page (its stream plus
EventPage.sequence); EventMeta does not repeat it.

One write is the events one command or fact produced, a process
manager's included. All pages of an input's write share one EventMeta,
so the events of one input are exactly the pages with its id (for a
process manager, with its trigger); the deduplication index (§7) is on
that field. The head the decision saw is not recorded: it is the sequence
of the write's first event (decision 12.4).

correlation_id is the producing input's correlation (§6.2), or for a
process manager's own event its triggering event's, never unset on a
persisted event.

recorded_at is when the event was durably recorded, stamped by the server
that persisted it. It is the only timestamp an event carries;
TemporalQuery.as_of_time selects by it. It is non-decreasing per stream:
the coordinator stamps max(previous event's recorded_at, now), so a clock
step backwards never makes a later event look older. Events of one write
share one recorded_at. Because of this, the events recorded at or before
any time T are always a prefix of the stream
([queries-and-subscriptions.md](queries-and-subscriptions.md) §3).

rules_version is the full version of the business binary that decided
(or ingested) the event (e.g. "1.4.2+build.7"): baked in when the binary
is built (e.g. by versionator), never a label chosen by hand. It is
reported by the business logic with every answer (a process manager's
included) and stamped in full by the coordinator from that response, so
during a rolling deployment each event names the build that decided it.
Business code never sets it on an event. The framework never reads it
back to decide anything: it explains a historical decision. The checks
that use a rules version read other copies of it: the snapshot rule reads
the snapshot's own Snapshot.rules_version ([snapshots.md](snapshots.md)
§3), and the per-answer check
(`ANGZARR_REASON_RULES_VERSION_MISMATCH`; decision 14.56) reads the
answer's rules_version, each against the version the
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
input's own provenance, or, for a process manager's own event, the
handed event its answer names (EventCause, §5.4), so each link of the chain is in the
store.

### 6.1 command_id and fact_id

One per input, a UUID, assigned before deduplication:

```text
  client command  the caller's CommandPage.command_id (any UUID version,
                  reused verbatim on every retry of that command). The
                  client library mints one when the command is built, so
                  sending the same command again is safe, gRPC's retry
                  included. For a command that arrives with none the
                  coordinator mints one (§4). A caller that sends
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
                  FactOrigin.external_id) (§3.3).
```

A sender may set a derived id only to its derivation (an SDK may compute
it); any other value is malformed. Every event the input produces records
it in its causation. Unset on a client's command means "mint one".

### 6.2 correlation_id

The workflow. The caller's when supplied (verbatim; a UUID of any
version). When absent, the coordinator sets it, before business code: a
client's command's correlation is its command_id (client or minted), so
every retry of a client-keyed command lands in one correlation; an
external fact's is its derived fact_id. A produced input's is its cause's
correlation, stamped by the coordinator: an event handler's answer has no
correlation to set. An output a refusal callback answers takes its
trigger's correlation the same way, so correlation traces the causal
chain (decision 14.36).

Correlation is never unset on a persisted event, and the framework never
mints one of its own. It groups a workflow and is not an identity: two
sources' external ids can coincide, and a sender that must keep them
apart supplies correlation_id itself. Correlation is recorded per page
only (covers carry none); Query.correlation_id, CorrelationQuery and
EventStreamService.Subscribe (CorrelationFrom) select by it. Every event
carries it (EventMeta.correlation_id).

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

The coordinator measures depth as a metric, which is how a runaway chain
shows; cycles are found by the generator from the components' sends and
subscriptions. Provenance carries no data hash, and there is no run-time
repeat detection.

Produced is accepted from any caller of Handle or Record: who may claim it
is the deployment's to enforce. A forged one that reproduces a real
handler's derived id pre-empts that handler's output (its own send is
answered DUPLICATE); [distributed-transport.md](distributed-transport.md)
§1 names this risk.

### 6.4 External provenance: FactOrigin

FactOrigin is where an external fact came from: something that already
happened outside the system (a webhook, an integration), kept for audit
and copied onto every event the fact produces (FactCause).

Its external_id is the external system's id for the fact (e.g. "pi_1234"
from Stripe). It is required: an empty one is INVALID_ARGUMENT. It is a
string, not a UUID: it is the external system's id, in that system's
format. The fact's fact_id is derived from it (§3.3), so redeliveries of
one external_id to one stream are deduplicated; a redelivery with a
different payload is NOT detected (it is answered DUPLICATE with the first
delivery's events). external_id must be unique across all sources that
address one stream; prefix it with the source when two might collide.

Its description is a human-readable origin (e.g. "Stripe webhook"):
audit only, not part of the derivation.

### 6.5 Validation of identity

Refused before deduplication (the full list is [pipeline.md](pipeline.md)
§3): a page with no provenance arm; an external fact with an empty
external_id; a set id that is not its derivation (a produced input's, an
external fact's).

A caller's malformed input is answered INVALID_ARGUMENT; an event
handler's has no caller to answer, so it is that handler's bug,
dead-lettered and alerted.

## 7. Deduplication

Deduplication is by id, ON THE EVENTS. There is no separate key store.
"Already applied?" means: the addressed stream (the book's cover) already
holds events whose EventMeta.causation's id (its command or fact arm) is this
input's. A process manager's own events (the event arm) carry no input id and
are not looked up: its position deduplicates (§7.2). Every backend keeps an
index on (stream, id) for that lookup; it is not unique, since one input may
produce several events. Every backend also answers, by causation, what an
event caused: the events whose recorded causation names it or an event of a
given stream after a given sequence (an EventCause's causation, and the
produced provenance of a CommandCause or a FactCause), and the stored messages
(dead letters, and a message outbox's entries) whose produced provenance does.
It serves the lookup that routes a purge's tombstone to a process manager's
roots (decision 14.174 Q-G; [process-managers.md](process-managers.md) §1) and
the admin query of what an event reached ([admin.md](admin.md) §1 and §6). A
purge removes the index's entries for the purged stream's own events and keeps
the entry of the `StreamClosed` it leaves, whose meta keeps the purge's
causation; entries in other streams naming the purged stream's events are
those streams' and stay. So a purge's reach is read after it from the
tombstone: the events and entries caused by the EventRef its `purge_event`
records, followed recursively, a downstream `StreamClosed` among them, a purge
meta-event an event handler sent ([bus-interface.md](bus-interface.md) §7.1),
naming the upstream purge as its cause. Pointers run from downstream to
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
anything is handed ([event-receivers.md](event-receivers.md) §4). A process
manager's events and its position past the trigger are one write, conditional
on the position it read, so a re-run after it finds them instead of deciding
again, and a delivery racing another is answered DUPLICATE. Its outputs, sent
before that write or saved in it ([policies.md](policies.md) §5), carry
derived ids, so a re-run sends none twice
([process-managers.md](process-managers.md) §2).

### 7.3 Facts

A fact's redeliveries are deduplicated on its fact_id, per addressed
stream, before the handler runs (§6.4).

### 7.4 Handler re-runs

A reaction id depends only on the cause, the component, the target stream,
the type and the place among those (§3.2), and a refusal callback's output id
on the same with the refused command for the cause (§3.3), never on the handler's rules_version or code. So a handler run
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
  fingerprinted. A client must mint a new id for every new command. The
  same holds for a handler re-run whose new code answers other content in the
  same type to the same stream (§7.4).
- Deduplication lasts as long as the stream's history: an id that applied
  on a stream never applies on it again while its events are held. There
  is no expiry and no retention window. A purge erases the stream's
  command ids with the rest of its data and spends its root
  ([bus-interface.md](bus-interface.md) §7; decision 14.174), so a
  command resent after a purge is refused FAILED_PRECONDITION
  `ANGZARR_REASON_STREAM_PURGED`, with an expected sequence or without,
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
owned by the deployment. Events record why and under which rules
(EventMeta); the security log records who. Keeping identity out of the
event store keeps personal data out of immutable history, so erasing or
rotating it never rewrites an event (decision 12.3).

## 9. Ending a stream

ENDING keeps every event of a stream and refuses what follows, so it works in
the default build, which has no purge. A PURGE erases the stream and spends
its root ([bus-interface.md](bus-interface.md) §7), its `StreamClosed` saying
that the data was erased, which a reader must be able to tell from an end.

### 9.1 The meta-event

`StreamEnded` is the last event an ended stream takes (decision 14.177), but
for a shred's. A meta-event is a real event, appended to a stream and stamped
like any other, but the framework's. It is told apart by TYPE: an EventPage's
body is `oneof { google.protobuf.Any event; MetaEvent meta_event }` (decision
14.106), and `StreamEnded` is in the `meta_event` arm. A purge's `StreamClosed`
is the framework's too, told by its type in the `event` arm.

- An aggregate's fold never sees it. It is on the meta-event list
  ([event-receivers.md](event-receivers.md) §2.2; decision 14.174): every event
  handler following the stream is handed it, and so learns that the stream is
  over.
- No input carries it: a CommandPage has no meta arm, so a command whose
  payload is a `StreamEnded` is an ordinary command of an unknown type.

Every later input but a purge is refused FAILED_PRECONDITION
`ANGZARR_REASON_STREAM_ENDED` (arg `stream`), checked when it is loaded, before
business code. A client is answered it; an event handler's command is
dead-lettered with it, its sender going on; an event handler's fact so answered
is logged and skipped, a ruled exception to facts not being dropped
([command-handling.md](command-handling.md) §3). Whether a stream has ended is
asked of the store, never told from the pages loaded: a snapshot may cover the
end, and a shred may be recorded after it.

### 9.2 Who ends a stream

- **An operator**, by EndStream (§9.3).
- **The aggregate itself**, deciding `StreamEnded` as the last event of its
  answer: no flag and no type option, the same event an operator's end writes.
  The answer's events and the end land in one write, together or not at all. A
  process manager may end its own root the same way.

The coordinator reads an answer's `io.angzarr.v1.StreamEnded` by its
fully-qualified name (Accepted.events are `Any`s, with no arm), and writes it in
the page's meta_event arm. An answer with an event after a terminal meta-event
(two of them included) is refused as malformed, INTERNAL
`ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST`: the component's fatal bug, nothing of
the answer recorded or sent. `StreamEnded` is listed in no emits and is not
refused `ANGZARR_REASON_UNDECLARED_EVENT`; a `StreamClosed` in an aggregate's
answer is, since only a purge writes it.

`StreamEnded` is empty, so the answer's last `Any` packs `StreamEnded {}`. The
generated answer builder of an aggregate and of a process manager offers
`end_stream()`, which appends it and takes no event after it. A process
manager's, under a book, takes the end's cause too, as each of its events names
one ([process-managers.md](process-managers.md) §2).

A process manager that ends its root is answered for each later trigger of that
correlation as any input to an ended stream: the trigger is dead-lettered as
rejected_events with `ANGZARR_REASON_STREAM_ENDED`, and its failure setting then
applies ([process-managers.md](process-managers.md) §3 and §6).

### 9.3 EndStream

`StreamAdminService.EndStream`, `POST /v1/admin/streams:end`, permission
`end-stream` ([admin.md](admin.md) §1). It appends one `StreamEnded` at the
stream's next sequence and answers its EventRef. A stream already ended is
answered OK with the EventRef of the end it has, and nothing is written. It
calls no handler itself: each is handed the event through its own delivery path.

```text
  INVALID_ARGUMENT     the cover names no aggregate or root;
  FAILED_PRECONDITION  the root was purged (ANGZARR_REASON_STREAM_PURGED);
  PERMISSION_DENIED    the host does not allow the caller to;
  UNAVAILABLE          the append failed (ANGZARR_REASON_STORE_UNAVAILABLE):
                       call again.
```
