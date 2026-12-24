# Reason keys: the framework's failure vocabulary

**Status:** normative (decisions 14.37, 14.42, 14.44, 14.46, 14.48, 14.49, 14.51, 14.56, 14.60, 14.62, 14.64, 14.65, 14.69, 14.71, 14.80; as amended by decisions 14.84, 14.85, 14.88, 14.91, 14.92, 14.94, 14.95 and 14.100 to 14.107, 14.116, 14.160, 14.162, 14.164, 14.165, 14.170, 14.181, 14.184). Moved from the comments of `proto/io/angzarr/v1/reasons.proto`, `proto/io/angzarr/transport/embedded/v1/reasons.proto` and `proto/io/angzarr/transport/distributed/v1/reasons.proto` (decision 14.109). The enums are those files' AngzarrReason, EmbeddedReason and DistributedReason; the option is `reasons.proto`'s ReasonOptions (the reason region); the English is each file's `reasons.en-US.ftl`.

Every key angzarr answers, once: how keys are named, what travels on the
wire, what a key declares, and, per key, when it is raised, its class and
what is dead-lettered. The status classes themselves (decision 14.37's
four) are `docs/design/command-handling.md` §3.

## 1. Keys by layer

Keys are named by LAYER, never by role (decision 14.104): one enum
per layer, in the package of that layer.

```text
  io.angzarr.v1.AngzarrReason (reasons.proto): core's keys,
      ANGZARR_REASON_*, whichever core component raises them: the client
      library's router and its component host (in every language), core's
      coordinator and the angzarr-embedded kernel, and the generator for
      the protos' own declarations (§13).
  io.angzarr.transport.embedded.v1.EmbeddedReason
      (transport/embedded/v1/reasons.proto): EMBEDDED_REASON_*, the
      local-process transport's (decision 14.64).
  io.angzarr.transport.distributed.v1.DistributedReason
      (transport/distributed/v1/reasons.proto): DISTRIBUTED_REASON_*, the
      distributed transport's (decision 14.64).
```

The rules of this document hold in each transport's file: a key
travels as its value's full name, prefix included, each carries its
(io.angzarr.v1.reason) args, and its English is the reasons.en-US.ftl
beside its file.

## 2. Who raises a key

Which component raises a key is documented in the key's comment ("Raised
by ..."); it is not encoded in the string, so a key keeps its string when
another component comes to raise it. Each key's comment opens with who
raises it. A key's string is unique across every package: it is what
travels.

A misconfiguration is something wrong in what a host, or its
configuration, declares (its components and their wiring, its
registrations, its listeners, its executor, its children's launch), found
before what it declares serves. The protos are a component's
declarations, so what is wrong in them is one too. Every one is refused
under a key, in every runtime alike, and a build tool that finds the same
condition before the build (the generator, `angzarr lint`,
`angzarr lint app`) answers the same key, so a host, a tool or an alert
keys off one name wherever it was found (decisions 14.65 and 14.157). A failure of the machine around the host is no misconfiguration:
a configuration file that cannot be read, a launch program that is not
found or cannot be spawned, a socket directory that is not private to its
owner, a socket already in use, a store whose migrations are pending or
newer than the build. Such a failure keeps its implementation's code,
unless a key is ruled for it.

## 3. The wire form

The key on the wire is the VALUE'S FULL NAME, its enum's prefix included:
the gRPC status message, the google.rpc.ErrorInfo reason and
Diagnostic.code are "ANGZARR_REASON_DUPLICATE_COMPONENT", never a number.
The prefix is buf's standard ENUM_VALUE_PREFIX rule, kept with no
exception, and names the key's layer. The numbers are bookkeeping only: no
message carries these enums as a field, nothing encodes a key by its
number, and renumbering one breaks nothing on the wire. Each
*_UNSPECIFIED value exists because proto3 demands a zero; it is never
answered.

## 4. Args

Each value's (reason) option declares the names of its args (the
ErrorInfo metadata keys and Diagnostic.args names) and how it surfaces
(§5; decision 14.65). Every live key carries the option, so `just
check-reason-keys` tells a key with no args from one whose args were never
declared, and each language's generated status table is read off it,
never typed again by hand (decision 14.60: arg-name constants are
generated from it, as options.proto's options are read).

```text
  - Args are listed by name, in the order the key's prose lists them:
    snake_case, each a valid Fluent variable name.
  - A key that concerns one stream declares a `stream` arg: the stream's
    text, its aggregate, `/`, its root as canonical lowercase UUID text,
    then `@` and its edition when it is in one (the main timeline is
    unset, and adds nothing), as
    `order/0192f3a4-5b6c-7d8e-9f01-23456789ab07@what-if` (decision
    14.65).
  - A key whose answerers differ declares every name any of them gives
    (the key's section says which gives which), and an answer gives none
    it does not declare.
  - A `cause` arg flattens a wrapped key and its args as `cause` and
    `cause.<arg>` ([diagnostics.md](diagnostics.md) §5). `cause` stands
    for itself and the `cause.<arg>` names it flattens to; no other
    dotted name is declared.
```

## 5. Surfaces and class

How a key surfaces is required: every live key names one, by kind
(decision 14.91).

```text
  grpc_status  the gRPC status the key travels with (decisions 14.65 and
               14.104): google.rpc.Code itself, never OK. The
               key's section says when an answerer may pick another (a
               retryable bug's status, C-0678).
  readiness    a readiness refusal: the key never travels as a status; it
               is logged and alerted as the coordinator's readiness
               ([component-registration.md](component-registration.md)
               §8; decisions 14.88 and 14.91).
```

Which class a status is (decision 14.37's four classes) is the
coordinator's to decide (`docs/design/command-handling.md` §3), not
listed in the protos. The class each key is answered in is given in its
section below.

## 6. Catalogs

English for a key comes from a Fluent catalog keyed by it, never from the
proto: the spec's en-US catalog is reasons.en-US.ftl, beside each
reasons.proto, one message per live key using only that key's args, which
every runtime embeds (decision 14.60).

## 7. Retryable failures carry keys; removed keys

A retryable failure carries a key too (decision 14.51): every failure a
coordinator retries, or hands back for its caller to retry, is answered
under a key of its own, so that when the retries are spent, whoever gives
up (the coordinator, as the dead letter's reason, or a caller that owns
its retries, as its last answer) reports the key, never a bare status.

A key that is removed is simply gone from its enum; the decision log
records what was removed and why (decision 14.100: the rewrite
holds no reservations). The numbers are bookkeeping, contiguous.

## 8. Core keys raised by the router

The router is the client library's, in every language.

### 8.1 `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`

A handler failed with an error it does not classify, its own key the
`cause`. INTERNAL, or, in its status's place, the retryable status a
handler picks (C-0678). Class: bug, fatal under INTERNAL; bug, retryable
under the status the handler picks (`docs/design/command-handling.md` §3).
The coordinator answers it too for a component's own INVALID_ARGUMENT or
ABORTED, statuses only the runtime answers (decision 14.163): INTERNAL,
`cause` the component's key (the status's name when it carried none),
its args `cause.<arg>`, and `cause.status` the original status's name
(`docs/design/handler-contract.md` §6).

### 8.2 `ANGZARR_REASON_HANDLER_PANICKED`

A handler panicked. Travels only as
ANGZARR_REASON_UNHANDLED_HANDLER_ERROR's cause.

### 8.3 `ANGZARR_REASON_FOLD_FAILED`

A stored event could not be folded into the state (`state_type_url`): a
bug, or a missing upcaster. Its page or range args may be absent. Class:
by its status, INTERNAL, bug, fatal.

### 8.4 `ANGZARR_REASON_FOLD_FAILED_EMITTED`

An event the command emitted could not be folded into the state. Class: by
its status, INTERNAL, bug, fatal.

### 8.5 `ANGZARR_REASON_PAYLOAD_UNDECODABLE`

A payload does not decode (decision 14.160): `kind` says what it is (`event`
or `snapshot`, stored; `command` or `fact`, an input or an entry of a message
outbox), `type_url` its Any's type URL as held, `message_type` the type it was
decoded as and `ext_err_txt` the protobuf library's text. Raised by the router
for an input, a stored event or a snapshot it is handed, and by the
coordinator for a stored event, a snapshot or a message outbox's entry it
reads. The key is named for what failed, never for where the payload sat.
Class: by its status, DATA_LOSS, bug, fatal, for every kind: never retried by
itself, since the same bytes fail the same way. An event handed to a handler
is its failure like any other, held under its failure setting
(`docs/design/command-handling.md` §3; decision 14.197): under PARK its letter
parks the stream, under HALT it halts the handler, and a build that reads the
bytes and a replay clear it. A command no caller waits for is dead-lettered
with it. A command or fact its destination answers it is the message's own
badness, its sender's bug, as a malformed one is, its trigger under the
sender's failure setting (command-handling.md §3). A message outbox's entry is
dead-lettered as `undecodable` and cleared, and its replay is refused under
this key ([dead-letters.md](dead-letters.md) §2 and §7).

### 8.6 `ANGZARR_REASON_UNKNOWN_COMMAND_TYPE`

No handler takes the command type, after upcasting. The router sends
type_url only; the coordinator relays it with upcast_type_url (14.39).
Class: by its status, INTERNAL, bug, fatal. A policy's command of a type
its destination declares a fact is one case (`docs/design/policies.md`
§2).

### 8.7 `ANGZARR_REASON_NO_FACT_HANDLER`

No handler takes the fact type. Relayed as
ANGZARR_REASON_UNKNOWN_COMMAND_TYPE is (§8.6). Class: by its status,
INTERNAL, bug, fatal.

### 8.8 `ANGZARR_REASON_NO_REFUSAL_HANDLER`

An event handler's router handed what its target answered for a command of
type `command_type` it sent, a refusal or that the target has moved
(PolicyService.HandleRefusal, for a policy), with no refusal callback for it:
a handler written by hand, outside Rust (a generated one has its one callback
for every refusal that can come back, decisions 14.76, 14.89 and 14.196, and a
Rust one fails to compile without it; `docs/design/component-options.md` §12),
or a policy that stated an expected sequence, which it never may
([policies.md](policies.md) §2), and is told that its target moved. Re-scoped
by decision 14.78 (decision 46, Q6) from the source aggregate's router, which
no longer dispatches refusals (the one refusal path). Bug, fatal (decision
14.37): dead-lettered as a failed refusal callback is (policies.md §4; decision
14.151) and alerted.

### 8.9 `ANGZARR_REASON_NO_COMPONENT_OF_KIND`

The business process hosts no component of the kind dispatched to. Class:
by its status, UNIMPLEMENTED.

### 8.10 `ANGZARR_REASON_NO_HANDLERS_REGISTERED`

No component is registered with the router. Class: by its status,
INTERNAL, bug, fatal.

### 8.11 `ANGZARR_REASON_DUPLICATE_COMPONENT`

A second component registered where one already is: one business process
hosts one component. ONE owner and one arg set (decision 14.88):
the router answers it, naming the component already registered
(`registered`) and the one refused (`refused`), each by its component
name. The component host does not check it again: it registers through
the router (C-0579; decision 14.44, amended). A runtime that holds many
components (angzarr-embedded's registry, and its host's configuration)
answers it for one name registered, or listed, twice, naming that name as
both (decisions 14.65 and 14.157), as `angzarr lint app` does for a name
an application's configuration lists twice, and the generator for one
component_name two components of the protos declare (C-1039).

## 9. Core keys raised by the component host

The component host is the client library's, in every language
(parity/client/hosting.feature). Each key here is a refusal to start.

### 9.1 `ANGZARR_REASON_UPCASTER_WITH_COMPONENT`

An upcaster hosted beside a component (`component`): an upcaster is its
own sidecar (14.39), never hosted beside a component.

### 9.2 `ANGZARR_REASON_NO_COMPONENTS_REGISTERED`

A host with no component registered (C-0504).

### 9.3 `ANGZARR_REASON_UPCASTER_UNKNOWN_AGGREGATE`

An upcaster given for `aggregate`, which no component of the host handles:
there is nothing for it to upcast. Refused at registration, and nothing is
registered (decision 14.65). A runtime's configuration listing an upcaster
for an aggregate not registered there is refused so too, at start
(decision 14.157).

### 9.4 `ANGZARR_REASON_UPCASTER_OTHER_AGGREGATE`

The upcaster registered for `aggregate` upcasts another aggregate's payloads
(`upcaster`, the aggregate it names). Refused at registration, and nothing is
registered (decision 14.65).

### 9.5 `ANGZARR_REASON_REMOTE_SOURCE`

An event handler here (`component`) reading the events of `aggregate`,
which a coordinator elsewhere handles, that its host gives no stream
from that coordinator ([bus-interface.md](bus-interface.md) §16.10): no
event of it would ever arrive, so the component would never run. A
process manager is refused with it whatever its host gives. Refused at
registration, and nothing is registered (decisions 14.65 and 14.186).

### 9.6 `ANGZARR_REASON_UNDO_TARGETS_COMMAND`

A process manager's step (`step`, the name it is registered under) whose
undo sends a command (`command_type`, its full name) that its destination
may refuse, where an undo is a fact its destination records, never
refused (decisions 14.74 and 14.83). Which event undoes which step is
known only in code, so the client library's process-manager tooling checks
it when the step is registered, at start, and nothing is registered
(C-0792; decision 14.157).

## 10. Core keys raised by the coordinator

The coordinator is core's and the angzarr-embedded kernel's.

§10.40 to §10.58 are misconfigurations (decision 14.157), raised by the
coordinator and by what hosts it: its registry, its bus, the runtime's
host (what starts a runtime in a process, hands it its executor and reads
its configuration) and the coordinators' gRPC server. Each is a refusal
to register, subscribe, bind or start, and nothing of what it refuses
runs: INTERNAL, bug, fatal (decision 14.37), fixed by the operator or the
application's author, never by a retry (as §10.7 is, decision 14.49).
Where `angzarr lint app` finds the same condition in an application's
configuration and protos before the build, it answers the same key.

### 10.1 `ANGZARR_REASON_PM_NO_INSTANCE`

An event for a process manager whose correlation has no instance, of a
type (`type_url`) the PM does not declare as starting: it is not handed to
the PM, but skipped, and this key is the code of the coordinator's debug
log line, never a status and never a dead letter's reason
(`docs/design/process-managers.md` §4).

### 10.2 `ANGZARR_REASON_POLICY_COMMAND_NO_ROOT`

An event handler's output (io.angzarr.component.v1.Output) whose Cover
lacks a root: the Cover or its root unset, or a root not 16 bytes. The
root is business code's and nothing fills one in, for any destination
(decision 14.36, as amended); the Cover's aggregate and edition are the
coordinator's, stamped (decision 14.179), so `aggregate` names the
stamped one. Refused by the handler's coordinator, the trigger
dead-lettered and alerted, nothing delivered. Bug, fatal (decision 14.37).
(`docs/design/policies.md` §2.)

### 10.3 `ANGZARR_REASON_MISSING_RULES_VERSION`

A component's descriptor with no rules version. Readiness.

### 10.4 `ANGZARR_REASON_MISSING_STATE_TYPE`

Raised by nothing: a stateful component's descriptor (`component_kind`)
with no state type declares no state, and is never snapshotted (decision
14.170). The key stays live, numbered, until the pre-1.0 renumber removes
it (decision 14.130), so that no other key moves before then.

### 10.5 `ANGZARR_REASON_POLICY_NO_OUTPUT_AGGREGATE`

Raised by nothing: a policy declares no output aggregate, each output's
aggregate being its type's (decision 14.180). The key stays live,
numbered, until the pre-1.0 renumber removes it (decision 14.130), so
that no other key moves before then.

### 10.6 `ANGZARR_REASON_RETRY_CAP_EXHAUSTED`

The race re-run cap, whose rules are `docs/design/command-handling.md` §4: every run of an input with no expected sequence lost a race at the write to another write to the same stream, until the cap. `attempts` is how many times business code ran, `cap` the configured limit reached. Nothing is persisted. ABORTED, a transient race (the conflict-modes review, g2): the caller re-reads and sends again.

What happens at the cap follows the delivery mode (decision 14.120): a waiting
caller (Handle, HandleSync, Record, RecordSync) is answered this key and its
input is not dead-lettered, since the caller holds it; a HandleAsync command
is dead-lettered and alerted with this key as its AngzarrDeadLetter.reason; a
command or fact an event handler sent is sent again after a delay, for as long
as its host lets it, and dead-lettered with this key only at a time limit its
host set (decision 14.195). The key is for write races only: a retryable bug
dead-lettered at its cap records its own key, as last answered. The race
re-run cap is at least 1 (decision 14.84).

### 10.7 `ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE`

A reaction command (a policy's) addressed to an aggregate its coordinator
cannot route: no component of the aggregate is registered with it, and it
knows no coordinator for the aggregate elsewhere; or it names none
(`aggregate` empty), its type undeclared in this process and its Cover
naming no aggregate (decision 14.187). Found when the policy's
answer is checked (io.angzarr.component.v1.ReactResponse): refused, its
trigger dead-lettered with this key as its AngzarrDeadLetter.reason, and
alerted. Never delivered. Bug, fatal (decision 14.37): a deployment that
wires a policy to an aggregate it does not host is fixed by its operator, not
by a retry. A client's command for an unknown aggregate is the client's
malformed input, never this. (Decision 14.49.)

### 10.8 `ANGZARR_REASON_HANDLER_UNAVAILABLE`

The coordinator could not reach the business process that handles `aggregate`:
its process is not running, the connection or the transport failed, or the
call timed out before an answer (`cause`, the transport's failure, a
third-party library's text as `cause.ext_err_txt`). Nothing ran and nothing
was written. Bug, retryable (decision 14.37): UNAVAILABLE means resend, with
backoff and jitter. Where the retries end (a HandleAsync command's cap, an
event handler's time limit, [command-handling.md](command-handling.md) §3) the
input is dead-lettered with this key and its args, as last answered, as its
AngzarrDeadLetter.reason (transient, by its status), never
ANGZARR_REASON_RETRY_CAP_EXHAUSTED, which is for write races only (decision
14.48, amended), and alerted. A business process that is reached and answers a
retryable bug of its own answers ANGZARR_REASON_UNHANDLED_HANDLER_ERROR
(C-0678), never this. The timeout here is the coordinator's own, on business
code: a caller's own deadline that passes first is
ANGZARR_REASON_DEADLINE_PASSED (§10.39). (Decision 14.49.)

### 10.9 `ANGZARR_REASON_STORE_UNAVAILABLE`

The coordinator's event store failed to answer, transiently: its medium
refused (full, an I/O error, read-only, cannot be opened), it was busy or
locked, or a request timed out or was dropped (`cause`, the store's
`StoreError::Unavailable`, its `class` (`transient` or `unwritable`) and the
driver's whole extended code among its args, a third-party driver's text as
`cause.ext_err_txt`; [health.md](health.md) §5); a write may or may not have
landed. A connection lost for good is §10.64 and a damaged store §10.65, never
this. Bug, retryable (decision 14.37): resent with backoff and jitter, safe
because a resend starts at deduplication (a write that landed after all is
answered DUPLICATE). Where the retries end
([command-handling.md](command-handling.md) §3) the input is dead-lettered
with this key and its args, as last answered, as its AngzarrDeadLetter.reason
(transient, by its status), and alerted; a waiting caller is answered this
key. A write that lost a race is never this: the store was sure, and the
coordinator re-runs it. Its `unwritable` class sets the runtime's UNWRITABLE
or STORE_UNREADABLE condition, readiness, never liveness
([health.md](health.md) §4). (Decisions 14.51 and 14.164.)

### 10.10 `ANGZARR_REASON_UPCASTER_UNAVAILABLE`

The upcaster sidecar `aggregate`'s coordinator upcasts through (decision
14.39) is configured but could not be reached, or answered under a
retryable status (`cause`): the coordinator delivers nothing it would have
to upcast and reports its readiness NOT_SERVING
(`RUNTIME_CONDITION_UPCASTER_UNAVAILABLE`; `docs/design/upcasting.md` §5;
decision 14.164). A
waiting caller and a query are answered this key, to resend; queued and
reaction deliveries stay queued until the sidecar is back, so it is never
a dead letter's reason. A rule that fails (an error status from Upcast) is
a handler bug, never this. Class: by its status, UNAVAILABLE, bug,
retryable. (Decision 14.51.)

### 10.11 `ANGZARR_REASON_RULES_VERSION_MISMATCH`

A handler's answer (io.angzarr.component.v1.HandleResponse) whose
rules_version (`reported`, an empty one included) is not the version the
component registered (`registered`: its ComponentDescriptor.rules_version).
Bug, fatal (decision 14.37): refused and nothing persisted; a caller of
Handle or HandleSync is answered it, an asynchronous or reaction delivery
dead-lettered with it as its AngzarrDeadLetter.reason and alerted
(`docs/design/command-handling.md`; C-0558, C-0559, C-0748). (Decision
14.56.)

### 10.12 `ANGZARR_REASON_EDITION_NOT_FORKED`

An input (a client's command or fact, or a policy's reaction) to a stream in
an edition (`edition`) that is not forked there (`stream`, the input's stream
in that edition; both args name the edition, so `stream` alone says which
stream of which edition): the store knows no EditionCreated of the stream in
the edition, whether the edition was never created or simply does not hold
this stream. Checked when the input is loaded, before business code runs:
nothing runs and nothing is persisted. Business, fatal (decision 14.37): a
client forks the stream (ForkStream) and resends; an event handler's message
is sent again until the stream is forked, and is dead-lettered with this key
only at a time limit its host set (decision 14.195). There is no automatic
fork (decision 14.107). (C-0633; decision 14.65.)

### 10.13 `ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER`

A policy's reaction, a command or a fact, addressed to its trigger's own
stream (`stream`: the trigger's aggregate and root, and its edition, which
every output is stamped with), of type `command_type`. A policy may
address its own aggregate at another root, never the stream that triggered
it, but for a refusal callback's compensation, a fact, never a command
([policies.md](policies.md) §4); the rule is a policy's alone, and a reactor's output may (decision
14.184; [reactors.md](reactors.md) §4). Refused by the policy's coordinator
(io.angzarr.component.v1.ReactResponse, the output stamped with the
trigger's edition): nothing is delivered, and the trigger is dead-lettered
with this key as its AngzarrDeadLetter.reason (retry_count 0), and
alerted. Bug, fatal (decision 14.37): the same policy answers the same way
again. (C-0784; decision 14.71.)

### 10.14 `ANGZARR_REASON_NO_INPUT_AGGREGATE`

An event handler's descriptor (a policy's, a process manager's, a
projector's) that names no source: empty input_aggregates (`component_kind`
says which). Its sources are derived from the events it names (decision 14.78;
`docs/design/component-options.md` §4), and there is no wildcard aggregate
(decision 14.53), so it would react to or fold nothing. One rule, the
coordinator's, for both kinds (decision 14.101): readiness, as
every descriptor rule's (decision 14.65).

### 10.15 `ANGZARR_REASON_DESCRIPTOR_NO_KIND`

A descriptor whose kind (the ComponentDescriptor.kind oneof) is unset, or
an arm this coordinator does not take from the peer that answered: a
business process answers its component's kind, never
COMPONENT_KIND_UPCASTER, and an upcaster sidecar answers
COMPONENT_KIND_UPCASTER only (decision 14.155). Readiness (decisions
14.65, 14.78).

A registration that names its component's kind takes no other kind's
descriptor, as a coordinator takes none from a peer that cannot answer it:
a component registered in process as one kind and given another kind's
descriptor (a policy by an aggregate's), and a host's child described as
another kind than its configuration names, or a restarted child
described as another kind than its first, are refused this key, as a
refusal to register; the generator refuses a component declaring no kind
arm with it, before the build (decision 14.157; with 14.155, a real kind
that does not match is this key's, and has none of its own). A
descriptor of the right kind and another component is
ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT (§10.42).

### 10.16 `ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE`

An aggregate's, a process manager's or an upcaster's descriptor with no
aggregate: after the one component name (decision 14.87) the name no longer
implies it.
Readiness (decisions 14.65, 14.101). An upcaster a runtime's configuration
lists with no aggregate to upcast is refused this key too
(`component_kind` COMPONENT_KIND_UPCASTER), as a refusal to start
(decision 14.157).

### 10.17 `ANGZARR_REASON_STATE_TYPE_MISMATCH`

A handler's answer whose state (`state_type`, the name its type URL ends
in) is not the type the component registered (`registered`, its
StateDescriptor.type_name): its snapshots would never be offered back to
it. Bug, fatal (decision 14.37): refused, nothing persisted; a caller of
Handle or HandleSync is answered it, any other delivery dead-lettered with
it and alerted. The coordinator's equivalent of the retired host check
(decision 14.102: the coordinator owns every descriptor check),
beside ANGZARR_REASON_RULES_VERSION_MISMATCH, which is the equivalent for
the rules version.

### 10.18 `ANGZARR_REASON_SYNC_PROJECTION_FAILED`

HandleSync only ([command-handling.md](command-handling.md) §10): the
decision committed, and a projector the call named (`projector`, its
registered name) then failed to project its events (`cause`, the
projector's failure, its key and args;
`ANGZARR_REASON_HANDLER_UNAVAILABLE` where it had not answered in the time the
coordinator waits), or could not be handed them, its
stream parked or suspended or the projector halted (`cause` the parking
letter's key, or empty for a suspension). The decision stays committed. Bug,
retryable (decision 14.37), but a command sent again gets a sequence error
(C-0811): the caller reads instead. Never a dead letter's reason: a caller waits, and
nothing is undone. There is no partial answer (decision 14.105,
deleting ProjectorFailure).

### 10.19 `ANGZARR_REASON_SYNC_NO_PROJECTORS`

HandleSync with no projector named (HandleSyncRequest.projectors empty): a
caller that waits for no projector calls Handle. Business, fatal (decision
14.37): nothing runs. (Decision 14.107.)

### 10.20 `ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED`

HandleSync naming a projector (`projector`) that is not subscribed to the
command's aggregate (`aggregate`), a name no projector is registered under
included. Business, fatal (decision 14.37): nothing runs. (Decision
14.107.)

### 10.21 `ANGZARR_REASON_UNDECLARED_REFUSAL`

A command's handler answered refused with a refusal (`refusal_type`) that the command (`command_type`) does not list in its refuses (decision 14.124): the command's refuses is the whole set it may answer, so this is a bug in the component. INTERNAL, fatal. The coordinator checks it against the aggregate's descriptor, after the answer's rules version (§10.11), so another build's refusal is ANGZARR_REASON_RULES_VERSION_MISMATCH; nothing is recorded, and the refusal is not passed on (decision 14.146).

### 10.22 `ANGZARR_REASON_UNDECLARED_OUTPUT`

An event handler (`component`, a policy, a process manager or a reactor) answered an output whose type (`output_type`) it does not list in its sends (decision 14.126), the purge meta-event excepted, which no sends lists ([bus-interface.md](bus-interface.md) §7.1): a bug. INTERNAL, fatal: nothing is sent, nothing of the answer is recorded, and the events it was handed are dead-lettered.

### 10.23 `ANGZARR_REASON_SPLIT_INCOMPLETE`

A book holding part 0 of a split event (`stream`, `sequence`), which says it has `sub_count` parts, without all of them, consecutive and in part order (decision 14.123; [upcasting.md](upcasting.md) §7): malformed. INVALID_ARGUMENT; no handler is called with the book.

### 10.24 `ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH`

A command whose expected sequence (`expected`) is not the stream's head
(`actual`) under its conflict mode (decision 14.122): a STRICT command behind
or ahead, any command ahead, or a window longer than the configured cap; and
an event handler's command whose expected sequence its conflict mode refuses,
whichever the mode (decision 14.196). ABORTED: no business answer; the caller
re-reads and decides again. Never re-run by the coordinator (decision 14.120).
A HandleAsync command is dead-lettered with it as its reason
([pipeline.md](pipeline.md) §5); an event handler's is neither sent again nor
dead-lettered, and comes back to the handler's refusal callback as TargetMoved
([policies.md](policies.md) §3).

### 10.25 `ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE`

A stale COMMUTATIVE command (decision 14.122): the coordinator called Handle
once, at the head, and some pair of a window event's type and an event type of
the answer is not declared commuting (the events' (commutes_with) options). A
client's: an event handler's is answered
`ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH` (§10.24). `window_event_types` are
the window's event types, `command_event_types` the answer's. ABORTED: a
genuine conflict, not a transient race; nothing is recorded, and the caller
re-reads and decides again. Never re-run by the coordinator.

### 10.26 `ANGZARR_REASON_DEAD_LETTER_STORE_UNAVAILABLE`

DlqAdminService's dead-letter store could not be reached or failed to answer, on any method ([dlq-admin.md](dlq-admin.md)). UNAVAILABLE, `cause` the store's failure. Core's, since every runtime that keeps dead letters serves the admin (decision 14.132). Never a dead letter's reason.

### 10.27 `ANGZARR_REASON_DEAD_LETTER_NOT_FOUND`

GetDeadLetter or ReplayDeadLetter given an id (`id`) with no entry. NOT_FOUND. Never a dead letter's reason.

### 10.28 `ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID`

ListDeadLetters given a filter or page token (`field`, "filter" or "page_token") that does not parse. INVALID_ARGUMENT. Never a dead letter's reason.

### 10.29 `ANGZARR_REASON_EDITION_ENDED`

An input, but a purge ([edition-meta-events.md](edition-meta-events.md) §4),
to a stream (`stream`, which names its edition too, as in §10.12) whose
EditionEnded is written in its edition (`edition`, empty for main): its
edition was ended, or the stream alone, main's included
([edition-meta-events.md](edition-meta-events.md) §2 and §4.1; the owner's
ruling Q4, 2026-12-09; decision 14.177), checked per stream when it is loaded,
before business code. FAILED_PRECONDITION. A client is answered it; an event
handler's command is dead-lettered with it as its reason; an event handler's
fact so answered is logged and skipped, neither retried nor dead-lettered: a
ruled exception ([command-handling.md](command-handling.md) §3). A process
manager's trigger whose own root it ended is dead-lettered as rejected_events
with it, the PM's failure setting following
([process-managers.md](process-managers.md) §3; decision 14.177).

### 10.30 `ANGZARR_REASON_CAUSE_NOT_IN_BOOK`

An event handler (`component`, a policy, a process manager or a reactor) answered an output whose cause is unset or names a page (`sequence`, empty when unset) that the book it was handed from `stream` does not hold (decision 14.141): a bug. A process manager's book is the trigger its recorded fact wraps (RecordTrigger, or RecordRefusal's trigger), and each of its own events names its cause in that book too (Accepted.causes, one per event; decision 14.174): a cause unset or not in the book, or causes not one per event, is this key; an aggregate, handed no book, answering any cause is this key as well. For causes not one per event `sequence` is empty, there being no one page to name; for an aggregate `stream` and `sequence` both are. INTERNAL, fatal: nothing is appended, nothing is sent, the book is dead-lettered and alerted, and the handler's position follows its failure setting (on_handler_failure; decision 14.163). For a refusal callback the causes are checked against the trigger's book, the one the request hands, but the dead letter carries the whole request (rejected_refusal; decision 14.151).

### 10.31 `ANGZARR_REASON_UNDECLARED_EVENT`

A component (`component`) answered an input (`input_type`: a command, a fact, or the event that triggered a process manager) with an event (`event_type`) that the input's emits does not list, or, for a process manager, that is not one of its own events (decision 14.146): a bug. INTERNAL, fatal. The coordinator checks every answer against the registered descriptor, after the answer's rules version (§10.11), and nothing of the answer is recorded or sent. It takes the component's fatal-bug path, as ANGZARR_REASON_UNDECLARED_REFUSAL and ANGZARR_REASON_UNDECLARED_OUTPUT do: a waiting caller is answered it, an input nobody waits for is dead-lettered with it and alerted, and a process manager's trigger is dead-lettered as rejected_events, alerted, its position following its failure setting (on_handler_failure; decision 14.163).

### 10.32 `ANGZARR_REASON_NOT_ITS_STREAM`

An input (`input_type`, a command or a fact) whose type marks a (root) field, and whose payload disagrees with its stamped Cover (`stream`): the field names another stream (decisions 14.150 and 14.180; [component-options.md](component-options.md) §15): its natural key's compute_root under the type's aggregate, or its UUID. `key` is the field's value as text (empty when unset). Malformed, INVALID_ARGUMENT: the sender's mistake, never a typed refusal. Checked by the coordinator from the descriptor's RootField, on the upcast payload, before business code: nothing runs and nothing is persisted. A caller is answered it; a command no caller waits for is dead-lettered with it and alerted; an event handler's output answered it is that handler's bug ([command-handling.md](command-handling.md) §3).

### 10.33 `ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT`

An upcaster descriptor answered by the upcaster sidecar of `component` (of
`aggregate`) that names another component (`described_component`) or
aggregate (`described_aggregate`): the sidecar of some other component.
An upcaster naming no aggregate is ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE,
and another kind ANGZARR_REASON_DESCRIPTOR_NO_KIND. Readiness: the
coordinator does not hold it, and the sidecar counts as unreachable
(`docs/design/upcasting.md` §5 and §8; decision 14.155).

### 10.34 `ANGZARR_REASON_UPCAST_FROM_CURRENT_TYPE`

An upcaster of `component` with a rule taking one of the component's
current types (`from_type`): it would rewrite what business code reads in
the current shape. Readiness (`docs/design/upcasting.md` §8; decision
14.155).

### 10.35 `ANGZARR_REASON_UPCAST_RULE_DUPLICATE`

An upcaster of `component` with two rules taking one type (`from_type`):
which one runs would be the sidecar's secret. Readiness
(`docs/design/upcasting.md` §8; decision 14.155).

### 10.36 `ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT`

An upcaster of `component` whose chain from `from_type` does not end in
the component's current types: a rule producing nothing, a produced type
(`to_type`, empty for a rule producing nothing) that is neither current
nor taken by another rule, or a chain coming back to a type it has
passed. Readiness (`docs/design/upcasting.md` §8; decision 14.155).

### 10.37 `ANGZARR_REASON_COMPONENT_BUSY`

A call that finds the inbox of a component (`component`, its registered name)
full. A component's coordinator holds a bounded number of calls waiting to
start, and a call that finds no room is answered at once, never queued and
never blocked. Nothing ran and nothing was written. UNAVAILABLE, bug,
retryable (decision 14.37): the caller resends under its retry cap with
backoff and jitter. Where its retries end, a command, or an event handler's
command or fact at its host's time limit
([command-handling.md](command-handling.md) §3), is dead-lettered with this
key and its args, as last answered (decision 14.51), never
ANGZARR_REASON_RETRY_CAP_EXHAUSTED, which is for write races only, and
alerted. The embedded runtime answers it from a component task's inbox; a
distributed coordinator answers it when its concurrency limit sheds a call, so
a client sees the same failure whichever runtime serves it. Event delivery
from the bus never answers it: a full subscription does not pull, and its
events wait on the bus. (Decision 14.156.)

### 10.38 `ANGZARR_REASON_COMPONENT_STOPPED`

A call to a component (`component`, its registered name) that has
stopped, or whose stop has been requested. The calls already accepted
into its inbox when the stop is requested are served before it stops
(the owner's ruling Q16, 2026-12-12); only a call arriving after the
request is answered this key. Nothing ran and nothing was written.
UNAVAILABLE, bug, retryable (decision 14.37): resent, and dead-lettered at
the cap, as ANGZARR_REASON_COMPONENT_BUSY is (§10.37). The embedded
runtime answers it from a component task that is stopping or has
stopped; a distributed coordinator, to a call arriving once its own stop
is requested. A running coordinator that cannot reach its business
process answers ANGZARR_REASON_HANDLER_UNAVAILABLE (§10.8), never this.
(Decision 14.156.)

### 10.39 `ANGZARR_REASON_DEADLINE_PASSED`

A call whose caller's own deadline (`deadline`, the instant it fell, as
RFC 3339 text in UTC with a trailing `Z`) passed before it was answered.
The gRPC server answers it when it cuts a call at its `grpc-timeout`, and
a client library maps its own timeout to it, so every runtime gives the
same keyed answer, never a bare DEADLINE_EXCEEDED (decision 14.51).

A call cut so, or dropped by its caller, cancels its handler only before
its store write begins, and then nothing is written; once the write has
begun, the step completes and its answer is discarded (the owner's ruling
Q11, 2026-12-12; [pipeline.md](pipeline.md) §2). The input may therefore
be applied although its caller was answered this key.

DEADLINE_EXCEEDED, bug, retryable (decision 14.37: the status alone
decides the class). DEADLINE_EXCEEDED means resend only if the call is
idempotent ([command-handling.md](command-handling.md) §3), and an input
is, by its id: a resend under the same command_id (a client's own,
reused) or fact_id (always derived) is answered DUPLICATE when the write
landed, and decided afresh when it did not. Whoever gives up when the
retries are spent reports this key (§7): a caller that owns its retries
as its last answer, a coordinator as the dead letter's reason.

Not ANGZARR_REASON_HANDLER_UNAVAILABLE (§10.8), the coordinator's own
timeout on business code, which travels UNAVAILABLE: this key is the
caller's deadline, wherever the call was when it passed (waiting in an
inbox, loading, in business code or writing). Whichever comes first is
the answer. (Decision 14.156.)

### 10.40 `ANGZARR_REASON_COMPONENT_NOT_DECLARED`

A component registered, or listed in an application's configuration, by
a name (`component`) that no generated descriptor declares: the protos it
was built from declare no component of that name, and a descriptor is
always generated, never written by business code
([component-descriptors.md](component-descriptors.md) §2; decision
14.146). Raised where a component is registered in process by its
generated descriptor, found by its component name (angzarr-embedded's
escape hatch for a component written by hand; a client library's
component host finding its component's descriptor), and by
`angzarr lint app` for a component the configuration lists. A
distributed coordinator pulls its descriptor by Describe, and never
raises it. Nothing is registered (decision 14.157).

### 10.41 `ANGZARR_REASON_DESCRIPTOR_UNDECODABLE`

The generated descriptor of `component`, found by its name, whose bytes do
not decode as a ComponentDescriptor (`ext_err_txt`, the protobuf
library's text): a table that is not the build's, or not this runtime's
version. Raised where ANGZARR_REASON_COMPONENT_NOT_DECLARED is; a Describe
answer that does not decode is a failed Describe
([component-registration.md](component-registration.md) §7), never this.
Not ANGZARR_REASON_PAYLOAD_UNDECODABLE (§8.5), a payload's (an event,
snapshot, command or fact): this one is the build's to generate
again. Nothing is registered (decision 14.157).

### 10.42 `ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT`

A component (`component`, as it is registered or configured;
`component_kind`, its kind) given, or answering, the descriptor of
another component of its kind: one naming another aggregate, output
aggregate or sources than the component's code reads or sends to; or, for
a child its host registered by its first description, a restarted child
describing another name or other routing than that one. Raised where a
runtime knows its component before it reads the descriptor: a registration
in process, by the component's type or by its name (angzarr-embedded's
generated adapters and escape hatch), and a host's child, by its
configuration and its first description. A descriptor of another kind is
ANGZARR_REASON_DESCRIPTOR_NO_KIND (§10.15); the upcaster sidecar's
counterpart is ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT (§10.33). Nothing
is registered; a restarted child's refusal stops it and keeps the first
registration (decision 14.157).

The embedded runtime takes a component's shape (its name, kind and
routing) only when it starts: its kernel routes by it for good. A
distributed coordinator learns its component from Describe, and each
successful answer replaces the descriptor it held
([component-registration.md](component-registration.md) §4; decision
14.10), so it takes a reconnected business process's new description
(C-1127) and never raises this key. The embedded host refuses such a
restarted child instead (C-1128): a divergence the embedded runtime tags
on C-1127.

### 10.43 `ANGZARR_REASON_POSITIONS_NOT_ATOMIC`

An event handler that sends (`component`: a policy or a process manager)
subscribed with positions that cannot be written in the write of its outputs:
kept in memory, or by any tracker that is not atomic with them
([bus-interface.md](bus-interface.md) §17). A sender's position moves with the
step that sent its outputs, saved ones included ([policies.md](policies.md)
§5), so a position kept apart would lose or repeat them after a crash; a
projector may keep its positions in memory. Refused when it is subscribed,
before anything is served, and the runtime does not start with it. Every
runtime that serves a bus subscription raises it, a distributed coordinator's
as angzarr-embedded's (§17's distributed parity; decision 14.157).

### 10.44 `ANGZARR_REASON_STORE_NO_OUTBOX`

A component that sends (`component`), hosted with a message outbox
([bus-interface.md](bus-interface.md) §5; decision 14.194) over a store that
keeps none: a saved message is a row of the step's one write, so only the
handler's own store can keep it. Refused before anything runs: at the start,
and at every call over that store (decision 14.157). A runtime composed
without a message outbox never raises it.

### 10.45 `ANGZARR_REASON_AGGREGATE_NOT_REGISTERED`

A read or step of an aggregate (`aggregate`) that its host's own code asks
of the coordinator, by the aggregate's type (its stream folded, upcast or
decoded, its typed step run), while the aggregate is not registered with
it: the application did not register it. Not a caller's input for an
unknown aggregate, which is that caller's malformed input, and not
ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE (§10.7), a policy's
output (decision 14.157).

### 10.46 `ANGZARR_REASON_NO_EXECUTOR`

A runtime started with no executor to run its tasks on (a bus's serve, a
child's supervisor): angzarr is a library its host controls, and starts no
runtime, thread or task of its own, so the host hands it the executor
every task runs on. A runtime given none, and none around it to take, is
refused before anything of it runs, what it opened closed again
(decision 14.157). Every runtime's host meets it: angzarr-embedded's
application and its child launcher, and a distributed coordinator's
process.

### 10.47 `ANGZARR_REASON_CONFIG_INVALID`

A runtime's configuration (`path`, where it was read from; raised by
the runtime's host, and by `angzarr lint app` reading the same
configuration before the build) that does not load: text its reader does not take, a schema version newer than the
build reads or older than the oldest it reads, an unknown key, a missing
one, or a value outside its closed set or of the wrong type. `cause` is
the reader's own error, naming for a value the key path where it goes
wrong: it rides as a cause, as a store's own error rides
ANGZARR_REASON_STORE_UNAVAILABLE (§4). A configuration that cannot be read
at all (its file missing or unreadable) is an I/O failure, never this.
Refused before anything starts (decision 14.157).

### 10.48 `ANGZARR_REASON_CONFIGURED_NOT_REGISTERED`

A component (`component`, of `component_kind`) that the runtime's
configuration lists to run in process, and the application did not
register. The configuration and the registry are held to each other at
start, both ways (§10.49): no component runs that the configuration does
not name, and none it names is missing. An upcaster it lists for an
aggregate not registered here is ANGZARR_REASON_UPCASTER_UNKNOWN_AGGREGATE
(§9.3). Decision 14.157.

### 10.49 `ANGZARR_REASON_REGISTERED_NOT_CONFIGURED`

A component (`component`, of `component_kind`) the application registered
in process, which the runtime's configuration does not list as an
in-process component of that kind: every component is listed (§10.48;
decision 14.157). `angzarr lint app` answers it before the build for an
aggregate or process manager the application's protos declare and its
configuration does not list.

### 10.50 `ANGZARR_REASON_EXPOSED_NOT_AGGREGATE`

A component (`component`, of `component_kind`) that the runtime's
configuration exposes to callers through its listener, and is not an
aggregate: only an aggregate takes calls from outside (its commands and
facts), and a policy, a process manager, a projector or an upcaster takes
none (decision 14.157). Raised by the runtime's host at start, and by
`angzarr lint app` before the build.

### 10.51 `ANGZARR_REASON_LISTENER_NOT_LOOPBACK`

A listener declared loopback (its callers admitted as on this machine)
bound to an address (`address`, as `host:port`) that is not a loopback
one: refused at bind, so no request from the network arrives as loopback.
The coordinators' gRPC server raises it in either runtime, as it does
§10.52 to §10.55 (decision 14.157).

### 10.52 `ANGZARR_REASON_LISTENER_TLS_ON_UNIX_SOCKET`

TLS asked of a listener on a Unix socket (`path`): TLS is for TCP, and a
Unix socket is kept private by its file's mode and its directory. Refused
at bind (decision 14.157).

### 10.53 `ANGZARR_REASON_LISTENER_TLS_INVALID`

A listener's TLS configuration that the TLS library refuses: no identity,
or a certificate or key that does not parse (`ext_err_txt`, the library's
text). Refused at bind (decision 14.157).

### 10.54 `ANGZARR_REASON_LISTENER_AGE_GRACE_ZERO`

A listener given a maximum connection age with a grace of zero: a
connection at its age is closed once the calls in flight on it have had
their grace, so a grace is required, and never zero. Refused at bind
(decision 14.157).

### 10.55 `ANGZARR_REASON_LISTENER_SOCKET_NO_DIRECTORY`

A Unix socket listener whose path (`path`) names no directory to put the
socket in. Refused at bind. A live listener already on the path, or a
file there that is not a socket, is the system's state, not a
misconfiguration, and not this key (decision 14.157).

### 10.56 `ANGZARR_REASON_BEARER_NOT_TEXT`

A bearer secret, given to whatever presents it to a coordinator
(angzarr-embedded's client of a remote coordinator), that an
`authorization` header cannot carry: it is not visible ASCII. Refused when
the client is built, before any call. No args: a secret is never in a
key (decision 14.157).

### 10.57 `ANGZARR_REASON_INPUT_AGGREGATE_ABSENT`

A policy (`component`) an application's configuration lists, whose input
aggregate (`aggregate`) no component the configuration lists has: no
event of it is ever written for the policy to react to, so the policy
would never run. Raised by `angzarr lint app` before the build, and by a
runtime's host that checks its configuration so at start; the generator
raises it, and §10.58, for a generation of policies alone whose
descriptor set has no aggregate or process manager owning the policy's
input, or output, aggregate ([component-options.md](component-options.md)
§14). An input
aggregate the configuration declares elsewhere is
ANGZARR_REASON_REMOTE_SOURCE (§9.5); a descriptor naming none is
ANGZARR_REASON_NO_INPUT_AGGREGATE (§10.14). Decision 14.157.

### 10.58 `ANGZARR_REASON_OUTPUT_AGGREGATE_ABSENT`

Raised by nothing: a policy declares no output aggregate (decision
14.180), so there is none to find absent; an output no coordinator can
route is ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE (§10.7). The key
stays live, numbered, until the pre-1.0 renumber removes it (decision
14.130), so that no other key moves before then.

### 10.59 `ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN`

ReplayDeadLetter of an event or refusal letter (rejected_events,
rejected_refusal) whose source_component (`component`, of
`component_kind`, both the letter's) no running component is: there is
nowhere to re-deliver it. Raised by the dead-letter admin as the replay's
why, never as the call's status: the replay is recorded FAILED with it,
and the call succeeds, answering that replay; nothing is delivered and
the entry stays ([dlq-admin.md](dlq-admin.md) §4). FAILED_PRECONDITION
is its declared class: the replay waits on the component running again,
which no resend of the replay mends. Never a dead letter's reason.
Decision 14.162.

### 10.60 `ANGZARR_REASON_COMPONENT_NOT_FOUND`

GetComponentReadiness, WatchComponentReadiness, ListHeldStreams,
ListBehindStreams or CatchUp given a component (`component`, the name asked
for) the runtime does not run ([readiness-admin.md](readiness-admin.md) §2 and
§3). NOT_FOUND. Core's, since every runtime that reports readiness serves the
readiness admin. Never a dead letter's reason. Decision 14.162.

### 10.61 `ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID`

ListComponentReadiness or ListHeldStreams given a page token that does not
parse ([readiness-admin.md](readiness-admin.md) §2). No args: the token is the
server's own opaque text. INVALID_ARGUMENT. Never a dead letter's reason.
Decision 14.162.

### 10.62 `ANGZARR_REASON_SUSPENSION_NOT_FOUND`

ResumeSuspension given a suspension not in place: for `component`
(empty: every event handler), of the whole `aggregate` or of one
`stream`, in its edition (empty: the whole aggregate; decision 14.180) ([bus-interface.md](bus-interface.md) §6.1). NOT_FOUND.
Never a dead letter's reason. Decision 14.163.

### 10.63 `ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD`

SuspendStream or SuspendAggregate given an aggregate (`aggregate`) the
handler (`component`; empty: every event handler) does not read, so
there is nothing to suspend ([bus-interface.md](bus-interface.md) §6.1).
FAILED_PRECONDITION. Never a dead letter's reason. Decision 14.163.

### 10.64 `ANGZARR_REASON_STORE_LOST`

The coordinator's event store connection is lost for good, or must be
reopened (the file moved, an fsync failed) (`cause`, the store's
`StoreError::Lost`): a store's pool never reconnects, so only a restart
of the runtime mends it ([health.md](health.md) §5). UNAVAILABLE:
the caller resends, and the resend reaches the restarted runtime. The
runtime never retries it in place and never dead-letters for it: a
delivery that met it is left unsettled and handed again after the
restart, and the runtime reports `RUNTIME_CONDITION_STORE_LOST`, its
liveness, `angzarr-liveness`, NOT_SERVING. Never a dead letter's reason. Decision 14.164.

### 10.65 `ANGZARR_REASON_STORE_DAMAGED`

The coordinator's event store is damaged (`cause`, the store's
`StoreError::Damaged`: a corrupt page or file, a truncated file, a
corrupt filesystem): its content is not what it wrote
([health.md](health.md) §5). DATA_LOSS, a fatal bug: no resend mends it,
an operator repairs or restores the store. Found while running, the
runtime reports `RUNTIME_CONDITION_STORE_DAMAGED`, readiness NOT_SERVING,
and alerts, its liveness still SERVING; a delivery that met it is held as any store failure inside
a delivery is, never dead-lettered for it. Found at open, the open
refuses it and the runtime never starts. One event that does not decode
is not this: it is that event's `StoreError::Unreadable`
(ANGZARR_REASON_PAYLOAD_UNDECODABLE, §8.5). Never a dead letter's
reason. Decision 14.164.

### 10.66 `ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER`

ListHeldStreams, ListBehindStreams or CatchUp given a component (`component`,
of
`component_kind`) that receives no events, an aggregate: it holds no
positions to compare or catch up, and no stream ([readiness-admin.md](readiness-admin.md)
§2, §5 and §6). FAILED_PRECONDITION. Never a dead letter's reason. Decision
14.166.

### 10.67 `ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD`

ListBehindStreams or CatchUp given an aggregate (`aggregate`, the
filter or the named stream's) that the receiver (`component`) does not
read ([readiness-admin.md](readiness-admin.md) §5 and §6).
FAILED_PRECONDITION. Never a dead letter's reason. Decision 14.166.

### 10.68 `ANGZARR_REASON_CATCH_UP_REQUEST_INVALID`

ListBehindStreams or CatchUp given a request field (`field`, its name)
missing or malformed: no component, no scope, a stream with no aggregate
or a root not 16 bytes ([readiness-admin.md](readiness-admin.md) §5 and
§6). INVALID_ARGUMENT. Never a dead letter's reason. Decision 14.166.

### 10.69 `ANGZARR_REASON_SUSPENSION_REQUEST_INVALID`

SuspendStream, SuspendAggregate or ResumeSuspension given a request
field (`field`, its name) missing or malformed: no aggregate, a
SuspendStream with no stream, a stream's root unset or not 16 bytes, a component set but
empty ([admin.md](admin.md) §4). INVALID_ARGUMENT. Never a dead
letter's reason. Decision 14.167.

### 10.70 `ANGZARR_REASON_REPUBLISH_REQUEST_INVALID`

Republish given a request field (`field`, its name) missing or
malformed: no scope, no aggregate, no `from_sequence`, a stream's root
unset or not 16 bytes, an edition set but empty, a `to_sequence` below
`from_sequence`
([admin.md](admin.md) §5). INVALID_ARGUMENT. Never a dead letter's
reason. Decision 14.167.

### 10.71 `ANGZARR_REASON_REPUBLISH_AGGREGATE_NOT_OWNED`

Republish of an aggregate (`aggregate`) whose events the runtime does
not own: a distributed coordinator of another aggregate, or an
aggregate angzarr-embedded's application does not register
([admin.md](admin.md) §5). FAILED_PRECONDITION: republish at the
aggregate's own coordinator. Never a dead letter's reason. Decision
14.167.

### 10.72 `ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE`

A replay of a letter whose event lies below its receiver's (`component`)
position on `stream` that cannot be resequenced
([event-receivers.md](event-receivers.md) §4.1): `check` is "projector"
(a projector that does not declare accepts_resequenced), the one value
there is: a purge erases the letters about its stream, so none is left to
replay. A stream parked by another letter
fails nothing: the replay is held PENDING (§4.2 there). FAILED_PRECONDITION:
the replay is recorded FAILED with it as its why, nothing is delivered,
and the letter stays. Never a dead letter's reason. Decision 14.168.

### 10.73 `ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED`

A projector that keeps its own position (`component`;
ProjectorDecl.keeps_position) did not answer where it is, at its start or at
any later ask (ProjectorService.Positions or ListPositions;
[projectors.md](projectors.md) §7): it cannot open its store, or its query
failed, its own failure the `cause`. UNAVAILABLE: nothing is handed to it
until it answers, and its streams are held, reported DEGRADED with the key;
the miss is never read as "never seen", so it never starts from 0 silently.
Asked again after the retry policy's delay. Never a dead letter's reason: no
event failed. Decision 14.172.

### 10.74 `ANGZARR_REASON_POSITION_MOVED`

A projector that keeps its own position (`component`) found its position
on `stream` not where an ask expected it (`expected`, the next sequence
the ask read; `actual`, its own next): another instance moved it, or the
ask (an `Advance`) would move it backwards ([projectors.md](projectors.md)
§7). FAILED_PRECONDITION. The coordinator handles it as its own moved
position: covered when `actual` is at or past where the ask would move
it, else the position is read again. Answered to `Project`, it is the
projector's failure, as any. Decision 14.172.

### 10.75 `ANGZARR_REASON_POSITION_DISCONTINUOUS`

A projector that keeps its own position (`component`) was handed what does
not continue its position on `stream`: sequence `found` where `expected`
was due, a gap (`found` past it) or out of order (`found` before it).
FAILED_PRECONDITION. The coordinator handles it as its own
discontinuity: the stream is left owed and the fault reported. Answered to
`Project`, it is the projector's failure, as any. Decision 14.172.

### 10.76 `ANGZARR_REASON_POSITION_CONFLICT`

A projector that keeps its own position (`component`) found, at its
commit on `stream`, its position at `actual`, past `expected` where the
commit expected it: a duplicate, the event already held by another
write. FAILED_PRECONDITION. The coordinator handles it as its own
conflict: the stream is left owed and the fault reported. Answered to
`Project`, it is the projector's failure, as any. Decision 14.172.

### 10.77 `ANGZARR_REASON_REACTOR_VERDICT_INVALID`

A reactor (`component`) answered ReactorService.Verdict with verdicts
that are not one per event of its book (one for a refusal), with one
unset (REACTOR_VERDICT_UNSPECIFIED), with a DELIVER before a SKIP,
with an output caused by an event it did not SKIP, or with a state and
nothing SKIPped (`verdict`, the values
it answered, as text; [reactors.md](reactors.md) §3; decision 14.174).
INTERNAL: the reactor's bug. Nothing is guessed: no effect is run,
and the trigger is dead-lettered and follows the reactor's failure
setting. Never raised for a reactor declared idempotent, whose verdict
its coordinator answers. Decision 14.173.

### 10.78 `ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST`

A component (`component`, an aggregate or a process manager) answered an
input (`input_type`: a command, a fact, or a process manager's trigger)
with an event after a terminal meta-event (`event_type`,
`io.angzarr.v1.EditionEnded`; two terminal meta-events included): a
terminal meta-event closes the write that appends it, so business code
deciding one decides it last ([event-receivers.md](event-receivers.md)
§2.2; [edition-meta-events.md](edition-meta-events.md) §4.1). Malformed:
a bug. INTERNAL, fatal. The coordinator checks every answer, after the
answer's rules version (§10.11), and nothing of the answer is recorded
or sent: no event, and the stream does not end. It takes the component's
fatal-bug path, as ANGZARR_REASON_UNDECLARED_EVENT (§10.31) does. Not
ANGZARR_REASON_UNDECLARED_EVENT, because every event of the answer may
be declared and the answer still be malformed by its order. Decision
14.177.

### 10.79 `ANGZARR_REASON_STREAM_PURGED`

Any input but a purge, which finds the root done and writes nothing
([bus-interface.md](bus-interface.md) §7.1), to a purged stream
(`stream`), with an expected sequence or without: its root is spent, its only event the terminal `StreamClosed`,
from the purge's write on
([bus-interface.md](bus-interface.md) §7; decision 14.174). Checked at
load, before business code and before the expected sequence, which plays
no part. FAILED_PRECONDITION. Not ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH
(§10.24), because the client learns the true reason at once, and does not retry as ABORTED would invite it to. A client is answered it; an event
handler's command is dead-lettered with it as its reason; an event
handler's fact so answered is logged and skipped, as for
ANGZARR_REASON_EDITION_ENDED ([command-handling.md](command-handling.md)
§3).

### 10.80 `ANGZARR_REASON_PURGE_NOT_ENABLED`

A purge meta-event (`io.angzarr.v1.StreamClosed`) a component
(`component`, a policy, a process manager or a reactor) sent to a stream
(`stream`), received in a build without the `purge` feature, whose
purge processing is disabled ([bus-interface.md](bus-interface.md)
§7.1; decision 14.174): the target removes nothing. FAILED_PRECONDITION, the sender's
error, never retried: the build is what must change, not the call. The sender's coordinator takes it as a destination rejecting an
output as the sender's own ([policies.md](policies.md) §5): the entry is
dead-lettered at the sender and alerted, and the sender's failure
setting applies at its position (on_handler_failure), so the letter can
be replayed once the application is built with purge.

### 10.81 `ANGZARR_REASON_REACTOR_STATE_UNSET`

A reactor (`component`) that declares a kept state (`registered`, its
StateDescriptor.type_name) answered React or HandleRefusal for a trigger of
`stream` with its state unset ([reactors.md](reactors.md) §6; decision
14.181). INTERNAL, fatal: the reactor's bug. The whole answer is refused:
nothing is sent or stored, the state it was handed stands, and the trigger is
dead-lettered and follows the reactor's failure setting. An empty state
message is not unset: it is how a reactor clears its state. Not
ANGZARR_REASON_STATE_TYPE_MISMATCH (§10.17), because there is no state whose
type could differ. C-1440.

### 10.82 `ANGZARR_REASON_REACTOR_STATE_UNREADABLE`

The kept state stored for a reactor (`component`) on `stream` cannot be handed
to it: upcast as stored, its type (`state_type`, the name its type URL ends
in) is not the one the reactor declares (`registered`), found by its
coordinator, or it does not decode as it, found by its router (`ext_err_txt`,
the protobuf library's text; empty when the type is what differs)
([reactors.md](reactors.md) §6; decision 14.181). INTERNAL, fatal: the
reactor's failure, since it must read what its older releases wrote or ship an
upcaster for it. No effect is run, and the trigger is dead-lettered and
follows the reactor's failure setting. Not ANGZARR_REASON_PAYLOAD_UNDECODABLE
(§8.5), which names an input that does not decode: here the trigger is sound,
and the kept state is what fails. C-1439.

### 10.83 `ANGZARR_REASON_PURGE_EDITIONS_EXIST`

A purge of a stream (`stream`) that editions were forked from
([bus-interface.md](bus-interface.md) §7; decision 14.192). `editions` names
each one and the sequence it forks at, as text. FAILED_PRECONDITION: nothing
is erased, and the operator purges each named edition's stream first. A purge
an event handler sent is answered it too, as its sender's error
([bus-interface.md](bus-interface.md) §7.1). C-1469.

### 10.84 `ANGZARR_REASON_WRITE_TOO_LARGE`

A step's write to `stream` that is larger than the store takes, made of what a
component (`component`) answered; `cause` is the store's own code
([health.md](health.md) §5; decision 14.189). INTERNAL, bug, fatal: the same
write is refused every time, so it is never retried and nothing of it lands.
An event handler's follows its failure setting, its letter carrying this key;
an aggregate's is answered to its caller, or dead-lettered with it where no
caller waits for a client's command; a message an event handler sent is
sent again, as after any bug of the destination's
([command-handling.md](command-handling.md) §3; decision 14.207). Not
ANGZARR_REASON_UNHANDLED_HANDLER_ERROR, because the component answered: what
it answered is what is refused. C-1472.

### 10.85 `ANGZARR_REASON_PURGE_REACH_REQUEST_INVALID`

GetPurgeReach given a request field (`field`) that is missing or malformed: no
stream, a stream with no aggregate or no root, a root not 16 bytes, an edition
set empty ([admin.md](admin.md) §6). INVALID_ARGUMENT. Raised by the admin
application, and by a runtime that serves the walk in process. C-1473.

## 11. The local-process transport's keys

EmbeddedReason (decision 14.64): what whatever runs a child process (the
component host) answers when the child breaks the launch protocol
(`docs/design/child-protocol.md` §7): its readiness (its readiness
service SERVING on the host's path), its exit, and a conformance probe's input; and when its
configuration cannot launch a child (§11.5 to §11.8, decision 14.157):
each of those a refusal to start, INTERNAL, before any child starts, as
core's misconfigurations are (§10). `angzarr lint app` answers §11.6 and
§11.7 for the same configuration before the build.

### 11.1 `EMBEDDED_REASON_CHILD_NOT_SERVING`

A child whose readiness (grpc.health.v1 service `angzarr-readiness`) did
not report SERVING on the socket path the host chose, within the host's
time limit for a start (`timeout_ms`, in milliseconds), or that exited
first, or whose health answered a name NOT_FOUND or UNIMPLEMENTED (at
its start, or later, when the host stops it and starts no other): `component` its
name in the host's configuration, `status` the last readiness status it
answered by its name (`NOT_SERVING`, `SERVICE_UNKNOWN`, `NOT_FOUND`,
`UNIMPLEMENTED`), or its number when it has none, or `none` when no
check was answered. The host fails to start the child, or, later, stops
it for good (`docs/design/child-protocol.md` §2, §7 and §8;
decisions 14.62, 14.80 and 14.164).

### 11.2 `EMBEDDED_REASON_CHILD_EXIT_STATUS`

A child that exited on its stdin's end with a status other than 0
(`exit_code`), when a child shutting down exits with 0: what a host's
conformance probe refuses (`docs/design/child-protocol.md` §5 and §7;
decision 14.62).

### 11.3 `EMBEDDED_REASON_CHILD_NOT_EXITED`

A child that did not exit by itself on its stdin's end within its grace:
`ended` is how it did end, `signalled` (a signal ended it), `terminated`
(by the host's SIGTERM), `killed` (by its SIGKILL) or `not-running`. What
a host's conformance probe refuses (`docs/design/child-protocol.md` §5 and
§7; decision 14.62).

### 11.4 `EMBEDDED_REASON_PROBE_INPUT`

A host's conformance probe given an input a child of its kind (`kind`, as
its configuration names it: `aggregate`, `policy`, `projector`) does not
handle: a command for a policy, a book of events for an aggregate. Nothing is
sent to the child (`docs/design/child-protocol.md` §7; decision 14.62).

### 11.5 `EMBEDDED_REASON_LANGUAGE_NOT_LOADED`

A component (`component`, its name in the host's configuration) written in
a language (`language`) that is not one of the languages the host loaded
(`loaded`, their names, in order, comma-separated). A component's
language says where it runs, in the host's process or as a child, and how
a child of it is launched (`docs/design/child-protocol.md` §9; decision
14.157).

### 11.6 `EMBEDDED_REASON_NO_LAUNCH`

A component to run as a child (`component`), written in a language
(`language`) with no default launch command, and given no launch command
of its own (decision 14.157).

### 11.7 `EMBEDDED_REASON_LAUNCH_EMPTY`

A component (`component`) given a launch command with no program in it
(decision 14.157).

### 11.8 `EMBEDDED_REASON_SOCKET_DIR_TOO_LONG`

A socket directory (`socket_dir`) too long to hold the socket names the
host gives within the protocol's path limit
(`docs/design/child-protocol.md` §1: 103 bytes): at most `max_bytes`
bytes (decision 14.157).

## 12. The distributed transport's keys

DistributedReason (decision 14.64): what only a distributed coordinator
raises, for registration by Describe, a standalone query server and the
bus's claim check, and for DlqAdminService; and what the admin
application raises (§12.5 to §12.10, decision 14.167), before it
forwards anything: a forwarded call's own failure comes back as the
component answered it.

### 12.1 `DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED`

The coordinator holds no descriptor of `aggregate`'s component
([component-registration.md](component-registration.md) §4 and §5): it has not yet been
described, or its Describe failed or was refused, so the coordinator
delivers nothing to it. A waiting caller is answered this key, to resend;
queued and reaction deliveries stay queued until the component is
registered, so it is never a dead letter's reason. A business process that
is described and then cannot be reached is
ANGZARR_REASON_HANDLER_UNAVAILABLE (§10.8). Class: by its status,
UNAVAILABLE, bug, retryable. (Decision 14.51.)

### 12.2 `DISTRIBUTED_REASON_COMMANDS_NOT_SERVED`

A command or fact sent to a standalone query server for `aggregate`'s event
store, which has no component behind it and takes no commands
(query_server.feature, C-0588). Bug, retryable (decision 14.37): a
misroute or a stale deployment, which the caller's resend to the right
address, or a corrected deployment, can clear. Never a dead letter's
reason: a query server queues nothing. (Decision 14.51.)

### 12.3 `DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE`

A claim-checked payload (PayloadReference, at `uri`) the coordinator could
not retrieve from its payload store (`cause`, the store's failure, a
third-party library's text as `cause.ext_err_txt`). Bug, retryable
(decision 14.37): retried under the retry cap with backoff and jitter; at
the cap dead-lettered with a PayloadRetrievalFailed as its why
(AngzarrDeadLetter's transport arm, dead_letter.proto), whose type implies
this key, and alerted. (Decisions 14.51 and 14.107.)

### 12.4 `DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW`

EventStreamService.Subscribe ([queries-and-subscriptions.md](queries-and-subscriptions.md)
§5): the subscriber stopped reading, so the books the server holds unsent
for it filled and it was dropped. No args. The call ends
RESOURCE_EXHAUSTED. Class: by its status. The subscriber may subscribe again,
and is sent what commits from then on; what it missed is GetEvents'. Not a
dead letter's reason: nothing is queued for a subscriber. (Decisions 14.134
and 14.202.)

### 12.5 `DISTRIBUTED_REASON_ADMIN_TARGET_MISSING`

A human's admin call to the admin application whose metadata names no
component (`angzarr-admin-component`; [admin.md](admin.md) §2.5). No
args. INVALID_ARGUMENT; nothing is forwarded. (Decision 14.167.)

### 12.6 `DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED`

An admin call naming a component (`component`) of which the admin
application holds no live admin registration, or no live instance of
the id named: never registered, found lost by its liveness ([liveness.md](liveness.md); a lease expired, by default), or deregistered
([admin.md](admin.md) §2.4 and §2.5). NOT_FOUND; nothing is forwarded.
(Decision 14.167.)

### 12.7 `DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED`

An admin call to a service (`service`, its fully-qualified name) that no
live instance of the component (`component`) serves, as reflection
answered when each registered ([admin.md](admin.md) §2.3 and §2.5).
UNIMPLEMENTED; nothing is forwarded. (Decision 14.167.)

### 12.8 `DISTRIBUTED_REASON_ADMIN_TARGET_UNREACHABLE`

An admin call that no live instance of the component (`component`) took
at its admin address: each was unavailable before the call was
delivered ([admin.md](admin.md) §2.5). UNAVAILABLE, retryable: the call
was not delivered, so it may be sent again. A call delivered and then
failed is answered as the component failed it, never this key.
(Decision 14.167.)

### 12.9 `DISTRIBUTED_REASON_ADMIN_REGISTRATION_INVALID`

A RegisterAdmin request field (`field`, its name) missing or malformed:
no component, a kind unspecified or an upcaster's, an admin address that
is no gRPC target, an instance not 16 bytes, or a kind unlike the
component's other live instances' ([admin.md](admin.md) §2.2).
INVALID_ARGUMENT; nothing is registered. (Decision 14.167.)

### 12.10 `DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED`

A RegisterAdmin of a component (`component`) whose admin address
(`admin_address`) did not answer gRPC server reflection's
`list_services` ([admin.md](admin.md) §2.3). UNAVAILABLE, retryable:
nothing is registered, and the instance registers again at its next
heartbeat ([liveness.md](liveness.md) §2). (Decision 14.167.)

## 13. Core keys raised by the generator

The generator (angzarr-cli's `angzarr lint` and generation, angzarr-build
in a build script) refuses the protos' own declarations that the
contract forbids ([component-options.md](component-options.md) §14). The
protos are a component's declarations, so each refusal is a
misconfiguration under a key (decision 14.157): INTERNAL, before anything
is generated, fixed in the protos. Where a runtime refuses the same
condition, the generator answers that key: one component_name for two
components (§8.11), a component with no kind arm (§10.15), and in a
generation of policies alone a policy's input aggregate that no component
owns (§10.57). §13.1 to §13.15 are the conditions only the generator
sees in the component options, each in its section of
component-options.md; their scenarios are
features/codegen/component_options.feature. §13.16 to §13.22 refuse a
shape the generated code cannot take: the names and types the generator's
domain layer and JSON writer derive from the protos (in every language it
writes, under the options angzarr-build holds in io.angzarr.codegen.v1:
options.proto), and a hand-written handler that contradicts its message's
option. The generator's other refusals are no declaration's: a descriptor
set protoc could not have written is protoc's or the tool's failure, and
a build script's or scaffold's request (a file or a Rust path it asks
for, what to scaffold, which components take snapshots) and the state of
hand-written code it completes are the request's, so each keeps its
implementation's code (decision 14.157).

### 13.1 `ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED`

A declaration on `message` naming a type (`type_name`) that the
descriptor set does not declare as what the declaration takes: an
input's component that is no component (§6), an emitted event or a
refusal that is no message (§2, §11). An (event) entry's component
outside the generation is a reference, skipped with a warning, never
this (§8). C-0627.

### 13.2 `ANGZARR_REASON_ROOT_FIELD_UNUSABLE`

A (root) mark on a field (`field`) of `message` that no root derives from
(§15): a field of another type than string or io.angzarr.v1.UUID, a
repeated or map field, a oneof member, a second marked field of one
message, or a mark on a message that is neither a command nor a fact.
C-1102.

### 13.3 `ANGZARR_REASON_COMPONENT_NAME_INVALID`

A component anchored on `message` whose component_name
(`component_name`) is empty or ill-formed: lower-case ASCII letters,
digits and "-", starting with a letter (§3; decision 14.87). C-0859.

### 13.4 `ANGZARR_REASON_EVENT_HANDLER_NO_EVENT`

An event handler (`component`; `component_kind`, a policy, a projector or
a process manager) whose (event) entries name no event: its sources are
derived from the events it names, so it would handle nothing (§4;
decision 14.78). Not ANGZARR_REASON_NO_INPUT_AGGREGATE (§10.14), a
descriptor's empty sources, which is a policy's or a projector's only.
C-0855.

### 13.5 `ANGZARR_REASON_OVERRIDE_ON_OWNED_EVENT`

An (event) entry of `component` overriding the source aggregate
(`aggregate`) of an event (`event_type`) whose owner is in the descriptor
set: the override is for an owner outside it only (§8; decision 14.78).
C-0857.

### 13.6 `ANGZARR_REASON_EVENT_FOLDED_TWICE`

An event (`event_type`) folded by two stateful components (`first`,
`second`): two aggregates, or, when no aggregate folds it, two process
managers each naming it as its own. An event has one owner (§4). C-1037.

### 13.7 `ANGZARR_REASON_EVENT_SOURCE_UNKNOWN`

An event (`event_type`) that a policy or projector (`component`) names,
with no owner in the descriptor set and no aggregate override on its
entry: its source is unknown (§4). C-0879.

### 13.8 `ANGZARR_REASON_STARTING_TYPE_NOT_HANDLED`

A process manager (`component`) whose starting type (`starting_type`) is
no event it handles: it takes events only, so it starts from one (§9;
decision 14.118). C-1040.

### 13.9 `ANGZARR_REASON_INPUT_FOR_PROCESS_MANAGER`

A command or a fact (`message`; `input_kind`, `command` or `fact`) naming
a process manager (`component`), which takes events only (§6, §7;
decision 14.118). C-1041.

### 13.10 `ANGZARR_REASON_COMMAND_AND_FACT`

A message (`message`) carrying both (command) and (fact): a message is a
command or a fact, never both (§7; decision 14.91). C-0865.

### 13.11 `ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE`

A command, a fact or a refusal (`message`) declared in a package
(`package`) other than its aggregate's (`aggregate_package`): an
aggregate's inputs and refusals are its own contract, generated in its
own package (§6, §7, §11; decision 14.154). A refusal of another
aggregate is in another package, so it is this key. C-1111, C-0626.

### 13.12 `ANGZARR_REASON_SENDS_NOT_INPUT`

An event handler (`component`) whose sends lists a type (`output_type`)
that is no command or fact of an aggregate (§10; decisions 14.126,
14.140, 14.180). Not ANGZARR_REASON_UNDECLARED_OUTPUT (§10.22), an
answer's output missing from the sends. C-1043.

### 13.13 `ANGZARR_REASON_COMMUTING_NOT_OWN_EVENT`

An event (`event_type`) declared to commute with a type (`other_type`)
that is no event of its own aggregate: a window holds the stream's own
events (§13; decision 14.122). C-1049.

### 13.14 `ANGZARR_REASON_COMMUTING_ONE_SIDED`

An event (`event_type`) declared to commute with another (`other_type`)
that does not name it back: commuting is symmetric, so both declare the
pair; `declaration` is the option to add to the other (§13; the owner's
ruling Q8). C-1070.

### 13.15 `ANGZARR_REASON_COMMUTING_ON_PROCESS_MANAGER`

A commuting pair declared on an event (`event_type`) that a process
manager (`component`) folds: conflict modes are an aggregate's (§13;
decision 14.122). C-1050.

### 13.16 `ANGZARR_REASON_GENERATED_NAME_TAKEN`

Two declarations (`first`, `second`, each by its full name) for which the
generated code would take one name (`name`): two of a package's types (a
nested one named after its enclosing messages), a type and a name the
generator gives another (a oneof's choice, an id type, a command's
refusal choice, a component's interface or its facts' choice), or two
policies of one generation, in two packages, whose generated items take
one name. Nothing is renamed silently: one of them is renamed in the
protos.

### 13.17 `ANGZARR_REASON_NAME_RESERVED`

A message or enum (`message`) whose generated name (`name`) is one the
generated code gives the runtime's own types (its context, refusal,
failure and retryable-status types): the code would collide, and nothing
is renamed silently.

### 13.18 `ANGZARR_REASON_FLATTEN_FIELD_UNUSABLE`

A field (`field`) of `message` marked to be written flattened into its
parent's JSON object (io.angzarr.codegen.v1's json_flatten) that is not a
singular message field of a type written as an object.

### 13.19 `ANGZARR_REASON_WELL_KNOWN_TYPE_UNMAPPED`

A field (`field`) of `message` of a well-known type (`type_name`) the
generated domain layer or JSON writer does not map: every one but
google.protobuf.Timestamp and google.protobuf.Duration.

### 13.20 `ANGZARR_REASON_ENUM_ZERO_NOT_UNSPECIFIED`

An enum (`enum_name`) whose zero value (`value`) is not named
*_UNSPECIFIED: zero is the wire's absence, never a domain value, so the
enum says so (as reasons.proto's own enums do, §3).

### 13.21 `ANGZARR_REASON_STATE_NAME_WITHOUT_SUFFIX`

An aggregate's or process manager's state message (`message`) whose name
does not end in State: its component's generated interface, named for it
less that suffix, would take the state's own name. `suggested_name` is
the name to give it.

### 13.22 `ANGZARR_REASON_HANDLER_KIND_MISMATCH`

A handler of a message (`message`; its `input_kind`, command or fact)
routed as the other kind's handler (`handler_kind`): how a handler is
routed follows its message's option (decision 14.110). Raised where the
generator's scaffold completes a hand-written component and finds its
handler taking the input as the other kind. C-0877.
