# Component options: declaring components, and the generator's rules

**Status:** normative (decisions 2.2, 14.24, 14.31, 14.34, 14.37, 14.42, 14.50, 14.69, 14.74 to 14.76, 14.78; as amended by decisions 14.82, 14.87, 14.89, 14.91, 14.93 to 14.98, 14.118, 14.122, 14.124, 14.126, 14.132, 14.146, 14.150, 14.153, 14.154, 14.168, 14.170, 14.173, 14.174 and 14.180; 14.24 dropped by 14.180). The options are `proto/io/angzarr/v1/options.proto`'s: `(io.angzarr.v1.component)` (ComponentOptions and its kind arms), `(io.angzarr.v1.command)` (CommandOptions), `(io.angzarr.v1.fact)` (FactOptions), and the field options `(io.angzarr.v1.root)` and `(io.angzarr.v1.id_part)`.

What a declaration says, and the rules that angzarr-cli's code generator holds
it to. The refusal path at run time is [policies.md](policies.md) §3; an
aggregate that joins others is
[integration-aggregates.md](integration-aggregates.md); how a stale command is
judged is [pipeline.md](pipeline.md) §5.

## 1. The messages are the declaration

A component is declared by a MARKER: a message that carries
`(io.angzarr.v1.component)`. A command carries `(io.angzarr.v1.command)`, and a
fact `(io.angzarr.v1.fact)`. An event carries no mark. There are no services and
no rpcs. The generator reads the descriptors and writes, for each component, a
strict handler interface and a dispatch table; transport stays on the generic
component services and the Any envelope, so the coordinator knows no business
type.

What belongs to a declaration is named by the fields of messages nested in it:

```proto
message PlayerTablePolicy {
  option (io.angzarr.v1.component) = { component_name: "policy-player-table" policy: {} };
  message Follows { MoveDecided move_decided = 1; }
  message Sends   { Hit hit = 1; Stand stand = 2; }
}

message PlayerAggregate {
  option (io.angzarr.v1.component) = { component_name: "player" aggregate: { aggregate: "player" } };
  message Takes {
    DecideMove decide_move = 1;
    io.angzarr.scheduler.v1.RecordAlarm record_alarm = 2;
  }
  message Keeps { PlayerState state = 1; }
  message RecordAlarm { message Emits { MoveTimedOut move_timed_out = 1; } }
}

message DecideMove {
  option (io.angzarr.v1.command) = {};
  message Emits   { MoveDecided move_decided = 1; }
  message Refuses { NotSeated not_seated = 1; }
}

message ItemAdded {
  message CommutesWith { ItemAdded item_added = 1; }
}
```

Only the types of these fields mean something. Their names and numbers are
written because Protobuf asks for them, and these messages are never sent.
Generated code is named after the marker.

## 2. The words

```text
  in                      word           names
  an aggregate's marker   Takes          the commands and facts that it takes
                          Keeps          its state
                          the name of    in an Emits of its own, the events that
                          a fact that    it may record for that fact (§7)
                          any aggregate
                          may take
  a policy's marker       Follows        the events that it is told of
                          Sends          what it may send (§10)
  a projector's marker    Follows        the events that it is told of
  a reactor's marker      Follows        the events that it is told of
                          Sends          what it may send (§10)
  an ingester's marker    Sends          the facts that it may record
  a command               Emits          the events that it may record
                          Refuses        the refusals that it may be answered with
  a fact                  Emits          the events that it may record
  an event                CommutesWith   the events that it commutes with (§13)
```

A word that is left out names nothing. `Keeps` has one field, and stands in an
aggregate's marker only.

A name that no message has does not compile, whatever the language, and an
editor finds it as it is typed. That is why the names are fields: an option
cannot hold a type.

A misspelled word would be passed over in silence, so the generator refuses it
(`ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED`): in a marker, a nested message that
is no word of its kind and, in an aggregate's, is not named after a fact that §7 has it
declare; in a command, a fact or an event, one that is none of
its words and that no field uses. Any other nested message is the author's own.

**Files.** Protobuf lets no two files import each other. A marker imports the
files of what it names, and a command's file those of its events and refusals; no
event needs its command, and no message its component. So one file may hold a
whole aggregate, its marker included; a policy's or a projector's marker, which
names the messages of other components, stands in a file of its own.

## 3. Kinds and the component name

The kind is a oneof (decision 14.78): each arm holds only what that kind
declares beside its words.

```text
  aggregate   aggregate: the stream that it OWNS and writes its events to.
              Required. ASCII letters, digits, "-" and "_", starting with a
              letter. Its angzarr.io/aggregate label carries it.
  policy      nothing more
  projector   nothing more
  reactor     idempotent: every effect it runs tolerates running again
              (decision 14.173; reactors.md §3)
  ingester    nothing more (on hold, ingesters.md)
```

A reactor that is `idempotent` has no verdict function, and its coordinator
answers DELIVER in its place. Any other must have one for each event that it
follows, and one for a refusal, called before the effect. For a delete and an end
it is optional ([reactors.md](reactors.md) §3).

**Keeps** names the message that an aggregate's events fold into, and that
it is snapshotted as; one without it declares no state, and is never snapshotted
([snapshots.md](snapshots.md) §1). The message may stand in any package. In one of
its own it can be given a new version whenever the fold changes (a snapshot of
another state type is not offered; [snapshots.md](snapshots.md) §3), while the
commands, facts, refusals and events stay as they are.

**component_name** is the component's ONE name (decision 14.87): the host
configuration's [[component]] entry, the generated registration, the derived
reaction ids and Produced.component all use it. Required, with no default:
lower-case ASCII letters, digits and "-", starting with a letter. Two components
of one descriptor set may not share one (decision 14.132), since it seeds derived
ids and routing.

What each kind may answer, and what its coordinator checks of it:

```text
  kind        answers                          the coordinator checks
  aggregate   its events                       Emits, Refuses (§6, §7)
  policy      commands and facts, its Sends    Sends; causes in the book
  projector   what it publishes, or nothing    nothing
  reactor     commands and facts, its Sends    Sends; causes in the book;
                                               the verdict
  ingester    facts only, its Sends            Sends; the record's id
```

## 4. Which aggregate an event belongs to

An event names no aggregate. It belongs to the one aggregate whose commands and
facts emit it: those that the aggregate `Takes`, and that name it in their
`Emits`, or for which the aggregate names it itself (§7). From that the generator works out the aggregates that a handler follows
(decision 14.78): one for a policy or a reactor, one or several for a projector.
Nothing else says it, so no two statements can disagree.

Generation fails for:

```text
  - an event emitted by commands or facts of two aggregates;
  - an event handler that follows no event;
  - an event handler that follows an event which nothing in the set emits;
  - a policy or a reactor that follows events of two aggregates (C-1730).
```

**An event whose aggregate is generated elsewhere.** The event's own file is then
imported, and not among those that are generated. Generation warns, naming the
handler and the event. The generator learns the aggregate's name from its
marker, so a handler that is to run needs the marker's file in the descriptor
set, imported or listed; without it the description names no aggregate for that
event.

An aggregate that joins several others names none of their events: policies feed
it with facts ([integration-aggregates.md](integration-aggregates.md) §2).

**Every other event of those aggregates.** The events that a handler names stand
in its declaration only; its descriptor holds the aggregates. For an event of
them that it does not name, the generated code answers by itself: the author's
functions are not called, nothing is sent, and its position moves on (C-0994). An event on the meta-event list
([event-receivers.md](event-receivers.md) §2.2) is no such event: the author
answers it, named or not.

## 5. Streams, subscriptions and the policy pair

An aggregate owns its streams, subscribes to nothing, and takes commands and
facts. Event handlers (policies, projectors, reactors) own no stream.

Each marker is one component, served by its own business process behind its own
coordinator ([component-registration.md](component-registration.md) §1). A
policy names no destination: the coordinator stamps each output's aggregate
from the aggregate that takes its type, or from its Cover where none in this
process does (decisions 14.179, 14.180 and 14.187). Guidance, not enforced: one
policy per target aggregate. The rest is [policies.md](policies.md) §2.

A projector's one handler serves all that it follows, dispatching each event by
its type and given its source aggregate with it (decision 14.50). There is no
order across streams.

There are no compensation declarations (decision 14.74): a refused command comes
back to the handler that sent it (§12).

## 6. Commands

`(io.angzarr.v1.command)` marks a request that its aggregate decides and may
refuse (decision 14.91). One aggregate `Takes` it, in the marker's own package:
commands, facts and refusals are the aggregate's contract, and the state's
package may be another (decisions 14.154 and 14.170). It generates one strict
handler, given the typed message, which answers its events or one of its
refusals.

**Emits.** The whole set of events that the command may record. None: it records
no events (decision 14.146). A handling answers a list of them, empty, one or
many (decision 14.75). The coordinator checks every answer: an event that the
command does not name is a bug, `ANGZARR_REASON_UNDECLARED_EVENT`
([component-descriptors.md](component-descriptors.md) §4). A handler answers
payloads only: the coordinator uses the command's cover, and stamps sequences and
EventMeta.

**Refuses.** The typed refusals that it may be answered with (§11). The generator
warns of a command with none: "never refused: should this be a fact?" (decision
14.126). A warning only, since a client's command that states the sequence it expects and
sets a value is legitimate (decision 14.132).

**conflict.** How a command whose expected sequence is not the head is judged
(§13).

## 7. Facts

`(io.angzarr.v1.fact)` marks something that already happened, which its aggregate
records and cannot refuse (decision 14.91). Its generated handler has no way to
refuse. A message is a command or a fact, never both. A hand-written handler that
is routed as the other kind fails generation (decision 14.110). An event handler
sends each type as it is marked, so only its commands can come back refused
(decision 14.69; [policies.md](policies.md) §2).

`Emits` means what a command's does (§6).

**A fact that any aggregate may take** is one that no aggregate of its own
package takes, such as the scheduler's RecordAlarm. It belongs to whoever tells
it. Each aggregate that wants it names it in its `Takes`, like a fact of its own.
Its sender names the aggregate as well as the root, since the type names neither.

Who declares the fact cannot know what events it leads to, so it has no `Emits`.
Each aggregate that takes it says so itself: a message nested in its marker, with
the fact's name, holds the `Emits` (§1 shows one). That means what it means
everywhere: all the events that the aggregate may record for the fact, and each is
thereby an event of the aggregate (§4). An empty one says that nothing is
recorded. The descriptor lists these events for the fact, and the generated handler
can answer no other. In `Takes` the fact is written with its package, since its
bare name there means the nested message.

Generation fails if the nested message is missing, or if two such facts of one
name, from two packages, are taken by one aggregate
(`ANGZARR_REASON_FACT_EVENTS_UNDECLARED`); and if a nested message is named after
no such fact that the aggregate takes, or after a fact of the aggregate's own package,
which has its own `Emits` (`ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED`).

Two options, not one with a kind: a command alone has a conflict mode.

## 8. Events

An event is a message that a command or a fact names in its `Emits`, or an
aggregate for a fact that any aggregate may take (§7). The
aggregate folds it into its state, if it keeps one, and any number of handlers
may follow it. None of them is named on the event, so an aggregate's files
generate alone, and a new handler changes no file of the aggregate.

A stored event whose command is gone is still read: either an upcaster turns it
into the event that replaces it, one for one ([upcasting.md](upcasting.md)), or
the old command stays declared.

## 10. Sends

A policy, a reactor or an ingester names in `Sends` the messages that it may send
(decisions 14.126 and 14.173). Each is one of:

- a command or a fact that an aggregate takes, its own source's among them
  (decisions 14.140 and 14.180);
- a fact that any aggregate may take (§7);
- `io.angzarr.v1.DeleteStreamRequest`, a delete. A handler that sends one
  without naming it is in error (HANDLER-SEND-002).

An ingester names facts only.

A generated reaction answers a list of a choice of exactly these types: another
output does not compile. What the refusal callback answers is §12's. A delete names its
stream by an aggregate and a root of it. A handler that was not generated and
answers another output is refused at run time, `ANGZARR_REASON_UNDECLARED_OUTPUT`.

Nothing looks for cycles at run time, but a chain of reactions is stopped once
its causation depth passes a limit ([policies.md](policies.md) §2). Not built yet: the
generator draws the graph of what is sent and followed, and warns of each cycle,
naming it; a game loop is a legitimate one.

## 11. Refusals: the refusing side

A command is refused with one of the messages that its `Refuses` names, each of
its own aggregate, in its package (decisions 14.95 and 14.154). One message per
reason, its details its fields, named by every command that refuses with it
(decision 14.82):

```proto
  message PlaceBet {
    option (io.angzarr.v1.command) = {};
    message Refuses {
      AlreadyBet already_bet = 1;
      BetNotEven bet_not_even = 2;
    }
    ...
  }
  message AlreadyBet { int32 seat = 1; }
```

A refusal is an ANSWER, never an error status (decision 14.124): the coordinator
answers OK, the refusal in the answer's `refused` arm. Its type is its key. The
aggregate records nothing. The generated client's answer is accepted, or refused
with a choice of exactly these types, so a caller matches it exhaustively
(decision 14.132). A refusal that the command does not name is a bug,
`ANGZARR_REASON_UNDECLARED_REFUSAL`.

## 12. Refusals: the event handler's side

When a command that an event handler sent is refused, its coordinator calls the
handler's ONE refusal callback ([policies.md](policies.md) §3; decisions 14.89
and 14.126):

```text
    refused(command, refusal, ctx)
      -> one fact, or nothing, or a Bug
```

It is given the refused command, a choice of exactly the commands in its `Sends`
that declare a refusal, and its refusal, a choice of exactly their refusals; and, by
the library, the whole event that led to the command, without contents if it was
deleted ([policies.md](policies.md) §3). It translates the refusal and
decides nothing (decision 14.220). It answers a compensation: one fact of the
aggregate that it follows, a choice of those in its `Sends`, or nothing; it names
no target. Or a Bug, and cannot decline.

A policy or a reactor must have it if a command that it sends declares a refusal.
One that sends only facts, or commands that declare none, has no refusal callback
(C-0861). A policy written by hand whose router has none
answers `ANGZARR_REASON_NO_REFUSAL_HANDLER` ([reason-keys.md](reason-keys.md)
§8.8).

## 13. Conflict modes and commuting events

CommandOptions.conflict names how the coordinator judges a command whose
expected sequence is behind the head (decision 14.122;
[pipeline.md](pipeline.md) §5). Only a client's command states one:

```text
  CONFLICT_MODE_UNSPECIFIED        STRICT, the default: anything but the
                                   head is a mismatch.
  CONFLICT_MODE_AGGREGATE_HANDLES  the handler is handed the window, the
                                   events after the expected sequence,
                                   and resolves it.
  CONFLICT_MODE_COMMUTATIVE        accepted when every pair of a window
                                   event and an answered event commutes.
```

An AGGREGATE_HANDLES command's generated handler takes the window and can answer
only through the window's resolve; the handlers of commands naming another mode
take no window.

An event's `CommutesWith` names the events of the same aggregate that it commutes
with. One event of a pair declares it for both.

## 14. Generation failures, warnings and lints

Protobuf's own compiler refuses a name that no message has. The generator refuses
the rest, each under a reason key ([reason-keys.md](reason-keys.md) §13; decision
14.157):

```text
  Generation fails for                                      ANGZARR_REASON_
    a nested message that is no word of the declaration it  TYPE_REFERENCE_UNRESOLVED
      stands in (§2); one that names what its word does
      not take: in Takes, no command or fact, or a command
      that another aggregate takes; in Keeps, a second
      field; events declared for a fact that is not taken,
      or that has an Emits of its own (§7)
    a fact that any aggregate may take, taken with no word  FACT_EVENTS_UNDECLARED
      of its events (§7)
    an empty or ill-formed component_name (§3)              COMPONENT_NAME_INVALID
    two components with one name (§3)                       DUPLICATE_COMPONENT
    a component with no kind (§3)                           DESCRIPTOR_NO_KIND
    a handler that follows no event (§4)                    EVENT_HANDLER_NO_EVENT
    a handler that follows an event which nothing in the    EVENT_SOURCE_UNKNOWN
      set emits (§4)
    an event emitted by two aggregates (§4)                 EVENT_FOLDED_TWICE
    a policy or a reactor that follows two aggregates (§4)  TWO_INPUT_AGGREGATES
    a message that is both a command and a fact (§7)        COMMAND_AND_FACT
    a command, a refusal, or a fact with Emits, outside     OUTSIDE_AGGREGATE_PACKAGE
      its aggregate's package (§6, §7, §11)
    in Sends, what §10 does not allow                       SENDS_NOT_INPUT
    in CommutesWith, no event of the same aggregate (§13)   COMMUTING_NOT_OWN_EVENT
    a (root) mark that no root derives from (§15)           ROOT_FIELD_UNUSABLE
    in a generation of policies alone, a source that no     INPUT_AGGREGATE_ABSENT
      aggregate of the set owns
    a handler routed as the other kind (§7)                 HANDLER_KIND_MISMATCH
  Not built yet: the generator warns of
    a handler that follows an event whose aggregate is generated elsewhere (§4)
    a cycle in the graph of what is sent and followed (§10)
    a command with no Refuses (§6)
```

An empty or ill-formed aggregate name (§3), and an (id_part) mark on a message
that is no fact (§15), fail generation too. Which of several mistakes is
reported first is unspecified. The names and types that the generated code
derives are refused under keys of their own ([reason-keys.md](reason-keys.md)
§13.16 to §13.22).

`angzarr lint app` answers each lint of an application's configuration under the
key that a runtime's host answers for the same condition at start
([reason-keys.md](reason-keys.md) §10): a component listed that the protos do not
declare, `ANGZARR_REASON_COMPONENT_NOT_DECLARED`; one name listed twice,
`ANGZARR_REASON_DUPLICATE_COMPONENT`; an aggregate declared and not listed,
`ANGZARR_REASON_REGISTERED_NOT_CONFIGURED`; an `expose` on what is no aggregate,
`ANGZARR_REASON_EXPOSED_NOT_AGGREGATE`; a policy whose input aggregate no listed
component has, `ANGZARR_REASON_INPUT_AGGREGATE_ABSENT`; a configuration that does
not load, `ANGZARR_REASON_CONFIG_INVALID`; a language with no launch,
`EMBEDDED_REASON_NO_LAUNCH`; a launch with no program,
`EMBEDDED_REASON_LAUNCH_EMPTY`.

## 15. Root fields

`(io.angzarr.v1.root)` marks the ONE field of a command or a fact that names its
stream's root (decision 14.150). The sender's generated code fills the Cover's root
from it, and the receiver's checks that the payload agrees with the stamped Cover
(decisions 14.179 and 14.180).

```proto
  message ReserveStock {
    option (io.angzarr.v1.command) = {};
    message Emits { StockReserved stock_reserved = 1; }

    string sku = 1 [(io.angzarr.v1.root) = true];
    int32 quantity = 2;
  }
```

The field's type says how it names the stream:

```text
  string                a natural key: the root is compute_root(the
                        aggregate that takes the type, the key)
                        (identity-and-streams.md §3.1). ReserveStock with
                        sku "SKU-42" lands on the inventory stream rooted
                        at compute_root("inventory", "SKU-42").
  io.angzarr.v1.UUID    the root itself.
```

**Warning:** a natural key must hold nothing personal, since the root made from it points to
its owner for good, in events and in traces
([identity-and-streams.md](identity-and-streams.md) §5.1).

Any other type, a repeated or map field, a oneof member, a second marked field,
or a mark on a message that is neither a command nor a fact fails generation.

Generated senders (a handler's output, a client's builder) cannot get the root
wrong:

```text
  - a type marking a root field is sent with no root: the generated code
    derives it from the field. An empty field is refused before anything is
    sent, ANGZARR_REASON_ROOT_FIELD_EMPTY: every empty key would name one and
    the same stream;
  - a type marking none takes a typed root of its aggregate, one root
    type per aggregate, built from a UUID or from a natural key under
    that aggregate. Another aggregate's root, or raw bytes, does not
    compile (or, where a language types nothing, is not accepted by the
    generated sender).
```

**The receiver checks it too.** The component library that is handed
the input has it as an object, whatever its format. Before it calls the author's
code it compares the field with the Cover, and refuses an input whose field names
another stream, whoever sent it: INVALID_ARGUMENT `ANGZARR_REASON_NOT_ITS_STREAM`
([pipeline.md](pipeline.md) §2 and §3). The coordinator passes that on as it is, and
nothing is recorded. The coordinator does not look itself, since it reads no
business message. The cost: a component written without a component library has no such
check, unless it makes its own.

`(io.angzarr.v1.id_part)` marks the fields of a fact that together say which fact
it is, when its sender gives no external_id. The sender's component library makes
the fact's id from them ([identity-and-streams.md](identity-and-streams.md) §3.3). On any other message it fails
generation.

## 16. What a call hands an event handler

Every call of an event handler's function (a policy's, a projector's, a reactor's) hands it one event
(BUS-ORDER-001; [event-receivers.md](event-receivers.md) §2.1), and nothing
declares otherwise, also where one gRPC stream carries several `[proposed]`. The generated
handler takes one typed event, and the generated adapter names that event as the
cause of every output.
