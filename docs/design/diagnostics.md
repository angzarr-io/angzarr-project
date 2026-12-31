# Diagnostics: reason keys, arguments and typed refusals

**Status:** normative (decisions 14.37, 14.42, 14.44; as amended by decisions 14.95, 14.104 and 14.114). §7 gathers decisions 14.41, 14.105, 14.120, 14.121, 14.124, 14.147, 14.148, 14.151, 14.152, 14.158, 14.159, 14.160 and 14.163 from the documents it links. Moved from `proto/io/angzarr/v1/types.proto`'s comments (decision 14.109). Covers how every error travels: a key and typed args, never rendered English, on a gRPC status and in a message; typed business refusals on the wire; handler aborts and bugs; the framework's reason keys; how a wrapped cause is held in a message and flattened for a status; and, per component kind, which failures are retried and which are dead-lettered (§7). The message is `types.proto`'s `diagnostic` region (`Diagnostic`); the keys are each layer's `reasons.proto`.

## 1. A key and typed args

Errors carry a KEY and ARGS, never rendered English (decision
14.37). Text is rendered only where it is displayed (a console, a UI, a
client's message()), from a Fluent catalog keyed by the code; logs show
the code and its args as they are. No free text crosses any boundary:
not a gRPC status message, not a dead letter, not a response field.

```text
  On a gRPC status   the status message IS the reason key; the details
                     are one google.rpc.ErrorInfo (domain "angzarr.io"),
                     the same key as its reason and the args as its
                     metadata, then an io.angzarr.v1.DiagnosticList (type
                     URL type.googleapis.com/io.angzarr.v1.DiagnosticList)
                     of the failure's errors, typed: the errors it lists
                     (a store's cascade: the failed write, then its
                     rollback's failure), in the order they happened, or,
                     when it lists none, the one error itself. Every
                     distinct condition has its own key: two conditions
                     never share one and differ only by text.
  In a message       a Diagnostic.
```

Every failure status carries both details. A reader takes the errors
from the list: a list of one item whose code is the ErrorInfo's reason is
that error; any other list is the errors the reason lists. A reader of
the ErrorInfo alone still reads the error answered, and a status with an
ErrorInfo and no list is that error alone.

A Diagnostic's code is a stable identifier, never reused for another
meaning, and a valid Fluent message id. Framework codes are
SCREAMING_SNAKE (`ANGZARR_REASON_NO_COMPONENT_OF_KIND`) or the ports'
kebab-case (angzarr-ports-...); an aggregate's codes are its own. Its args
are data (ids, counts, type URLs, an aggregate), never a sentence, and the
same names every time for a given code.

In a message the args are `Diagnostic.typed_args`, a list of
`DiagnosticArg { name, oneof value { text, int, uint, nested, list } }` in
the diagnostic's own order, each typed as the error that produced it holds
it (a string as `text`, a signed number as `int`, an unsigned one as
`uint`, a wrapped cause as `nested`, a `Diagnostic`, an ordered list of
errors as `list`, a `DiagnosticList` of them in the order they happened). A
cause with no args of its own is still `nested`, never its code as text;
a list is always a `list`, even of one error, never its length as text or
its errors as indexed args (the owner's ruling, 2026-12-17). A name
appears once.

## 2. Typed business refusals

A refusal is TYPED, always (decision 14.95): its refusal object (one of
the messages the command's Refuses names, packed as an Any) is the key,
by its type, and the map, by its fields, so it carries no Diagnostic. It
is a business answer, not an error: it travels in an OK answer's refused
arm, never as a status (decision 14.124).

## 3. Handler bugs

A handler never answers ABORTED, which is the coordinator's alone (the
owner's ruling Q1, 2026-12-09): "re-read and decide again" is a typed
refusal. Nor INVALID_ARGUMENT, the runtime's alone: "bad input" is a
typed refusal too. A component's own INVALID_ARGUMENT or ABORTED is
remapped by the runtime that receives it to INTERNAL
`ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`: its `cause` the component's
key (the status's name when it carries none), its args `cause.<arg>`
(flattened as in §5), `cause.status` the original status's name, and
the errors it listed still its own (decision 14.163; [handler-contract.md](handler-contract.md) §6). Every handler bug carries a diagnostic code and its args: its
reason is `ANGZARR_REASON_UNHANDLED_HANDLER_ERROR`, with the handler's own
code and args as its cause (flattened as in §5; a panic's cause is
`ANGZARR_REASON_HANDLER_PANICKED`, its status UNAVAILABLE: logic that
crashes is a transient, C-0786), and what escaped stays in the
handler's log. A handler that fails with the language's unclassified
error has no cause. In a language with only exceptions (Python), the
client library exports a named unclassified exception for that
(angzarr_client.UnclassifiedError): raising it is a bug with no cause,
and any other exception is a panic, cause
`ANGZARR_REASON_HANDLER_PANICKED` (decision 14.42; C-0786).

## 4. The framework's reason keys

Every framework key, the component that answers it (the router, the
component host or the coordinator, in its comment), the gRPC status it
travels with and its arg names are listed once, as the enum of its layer
(reasons.proto: core's AngzarrReason and each transport's;
[reason-keys.md](reason-keys.md) §1; decisions 14.44 and 14.104);
a key travels as its value's full name, prefix included
(`ANGZARR_REASON_DUPLICATE_COMPONENT`). Which class a status is
(decision 14.37's four classes) is the coordinator's to decide, never the
router's. A Fluent catalog keys a typed refusal by its fully-qualified
type name with each "." replaced by "-" (a Fluent id has no dots).

## 5. Flattening a cause

A cause wrapped inside a diagnostic is flattened into the args: the
cause's code under the arg's name, and each of its args under
"<name>.<arg>" (so "cause" = "angzarr-embedded-store-sql-io",
"cause.errno" = "10"), a number as its decimal text. A Diagnostic holds the
cause as a `nested` arg and is flattened only where text is all there is:
ErrorInfo metadata (a flat string map), a dead-letter line, and the
extras of a router or coordinator error (string pairs, written as `text`
args). The router's own errors never type their extras.

A list of errors is never flattened. A failure lists its errors under
the name "errors"; they travel typed: in a message as its `list` arm, on
a status as its DiagnosticList (§1), and in a router or coordinator
error as its own list of errors, each an error of the same shape, never
in its extras. Where text is all there is, a list is one value, its
errors in order, each its code and its args as `name=value`, in brackets
("errors" = "[angzarr-ports-store-conflict expected=1,
angzarr-ports-store-unavailable class=transient]").

## 6. Third-party text: ext_err_txt

The one text an arg may hold: where angzarr converts a third-party
library's error (a store driver's, an I/O error, a transport or decode
error), that library's own text, verbatim, as the arg "ext_err_txt",
beside its numeric code where it has one ("cause.errno" = "5",
"cause.ext_err_txt" = "database is locked"). angzarr's own errors and a
handler's text never travel (decision 14.37).

**The outermost layer may adapt it** (decision 14.210). Inside, from layer to
layer, into the log and into a dead letter, the text is carried word for word.
The layer that hands an error to what carries or shows it may fit it there. A
gRPC status travels in the response's metadata, which has a limit, and one past
it is lost or arrives as another status, so the layer that answers the call
shortens the longest arg, then the next longest, until the status fits. The
status, the reason key and every arg's name are never changed. The whole text
is in the log.

## 7. Failures by component kind

What follows gathers what the documents it links decide; they are
normative, and this section adds nothing to them. Every failure is a
status, and the status alone decides its class, one of four
([command-handling.md](command-handling.md) §3; decision 14.37):

```text
  Fatal, the caller's  INVALID_ARGUMENT, FAILED_PRECONDITION, NOT_FOUND,
                       ALREADY_EXISTS, OUT_OF_RANGE, PERMISSION_DENIED:
                       never retried. INVALID_ARGUMENT is the runtime's
                       alone (§3).
  Immediate return     ABORTED, the coordinator's alone: re-read and
                       decide again.
  Bug, fatal           INTERNAL, UNKNOWN, DATA_LOSS, UNIMPLEMENTED: never retried;
                       alerted and dead-lettered at once.
  Bug, retryable       UNAVAILABLE, DEADLINE_EXCEEDED, RESOURCE_EXHAUSTED,
                       and every other code: retried with
                       exponential backoff and jitter until it passes, and
                       alerted; a crash is dead-lettered after as many
                       as the platform sets.
```

A handler chooses between the two bug classes by the status it answers
([command-handling.md](command-handling.md) §3; §3 above): a bug a retry
may mend answers a retryable status, any other INTERNAL. A business refusal is none of these: it is an OK answer
(§2).

| Kind | Its business answers | A failure | Retried | Dead-lettered |
|---|---|---|---|---|
| Aggregate, a command a caller waits for (Handle, HandleSync) | accepted, or refused with a typed refusal | a status, answered to the caller | lost races only, by the coordinator, to the race re-run cap; then ABORTED to the caller | never: the caller holds the command |
| Aggregate, a command an event handler sent | accepted, or refused: a refusal goes to that handler's refusal callback | a status | by its sender's bus | the event that led to it: at once for a permanent failure, after as many crashes as the platform sets; for what may pass, or while the target is away, nothing is (BUS-STUCK-002, BUS-AWAY-001); for a stream that is over at once, and the handler goes on (BUS-STUCK-008) |
| Aggregate, a fact (Record, RecordSync) | accepted only: a fact is never refused | a status: the fact was not recorded | a client's by the client; an event handler's by the bus, until it is recorded | a client's never; for an event handler's the event that led to it, at once for a bug or a stream that is over, after as many crashes as the platform sets, and not for what may pass or while the target is away |
| Policy (React, HandleRefusal) | outputs only: it translates, never refuses or decides | every failure is the policy's bug, a failed check of its answer included | a retryable bug, until it passes | the event, for React and for HandleRefusal, at once for a fatal bug, after as many crashes as the platform sets; for the others nothing |
| Reactor (Verdict, React, HandleRefusal) | outputs only: whether one is accepted is its target's | every failure is the reactor's bug, a verdict that fails or is not usable included | a retryable bug, until it passes | the event, at once for a fatal bug, after as many crashes as the platform sets; for the others nothing |
| Projector | a projection only; never refuses | every failure is the projector's bug | a retryable bug, until it passes | the event, at once for a fatal bug, after as many crashes as the platform sets; for the others nothing |

There is no saga: the stateless translator is a policy (decision 14.33).

The rows, in full:

- **A command**: [handler-contract.md](handler-contract.md) §6 (what an
  aggregate answers, and where a refusal goes),
  [command-handling.md](command-handling.md) §3 and §4 (the classes, the
  race re-run cap) and [dead-letters.md](dead-letters.md) §4 (the reason
  each failure records).
- **A fact**: [command-handling.md](command-handling.md) §3 (who sends it again; decision 14.120) and
  [handler-contract.md](handler-contract.md) §3 (Record answers accepted only;
  decision 14.121). A fact that is itself bad (malformed, or one no handler
  takes) is never dead-lettered: an event handler that sent it produced bad
  output, and its trigger is dead-lettered, but for a fact that any aggregate may
  take ([command-handling.md](command-handling.md) §3).
- **A policy**: [policies.md](policies.md) §2 to §4; a failing refusal
  callback, decision 14.151.
- **After the dead letter** nothing tries by itself but a broker, which is asked to
  bring the event again (BUS-FEED-003). The handler is given no later
  event of that stream before the failed one; its other streams go on. The
  stream's next event, a replay or a catch-up has the failed event given first
  (BUS-STUCK-001 and -002), and so has a start if later events wait behind it (C-2468). As it is given, the dead letter is gone (BUS-STUCK-003).
- **A projector**: [projectors.md](projectors.md) §6 (decision 14.41) and
  [bus-interface.md](bus-interface.md) §6.
- **A payload that does not decode**: never retried by itself, and
  dead-lettered at once, DATA_LOSS ANGZARR_REASON_PAYLOAD_UNDECODABLE. See
  [dead-letters.md](dead-letters.md) §1 (decision 14.160).
- **What a dead letter leaves visible**: it is on the DLQ until its event is given again
  ([dead-letters.md](dead-letters.md) §5). An aggregate has none. Health stays SERVING.

Every dead letter is its payload, how often it crashed, and when and why it was given up,
a reason or a transport's own why ([dead-letters.md](dead-letters.md) §2 and §3). Nothing
skips an event by itself, and one stream's or one subscription's failure holds
no other. A replay re-delivers to the
one component that failed, never to every subscriber
([dead-letters.md](dead-letters.md) §7).

Not every failure is recorded as a dead letter. These are logged,
answered or reported instead, each by decision:

- a client's message to a stream that is over is answered
  (FAILED_PRECONDITION ANGZARR_REASON_STREAM_ENDED or
  ANGZARR_REASON_STREAM_DELETED); an event handler's leaves a dead letter
  ([command-handling.md](command-handling.md) §3);
- a handler that a caller waits for and that fails after the decision
  commits is reported to the caller beside the others' results, UNAVAILABLE
  ANGZARR_REASON_SYNC_HANDLER_FAILED, and the caller may retry; the key is never a dead letter's reason
  (decision 14.105);
- a broker that is away is reported at each failed try (an alert
  and an error log), never dead-lettered: the events are
  in the store (decision 14.158;
  [cross-process-delivery.md](cross-process-delivery.md) §3);
- a store that is away has the bus wait, and is never counted as the
  handler's failure ([bus-interface.md](bus-interface.md) §2.2);
- the keys [dead-letters.md](dead-letters.md) §4 lists are never a dead
  letter's reason.

### Why a refusal is an answer, and a bug is a status

A status means "no business answer": handled generically, and a retry
may apply. An OK body means "the business answered": a refusal is final,
never retried (decision 14.124). So the one signal that a retry is
pointless travels where no retry loop reads it, and every loop
(event handlers' outputs, projectors) needs only
the status to know what to do. AIP-193's status model fits resource
APIs, not deciding on current state, and the split is Wlaschin's: domain
errors apart from infrastructure errors.

A refusal is typed (decision 14.95): one of the command's refuses messages,
packed, its type the key and its fields the args (§2). It reaches the caller
as the handler answered it ([handler-contract.md](handler-contract.md) §6), so
a client that wants an error in its own language can raise exactly that
object, matched exhaustively against the command's refusal union. Inside
angzarr it stays data: the event handler that sent the command reacts to it
through its refusal callback (a policy's or a reactor's HandleRefusal), with a compensation.

Only an aggregate refuses, because only it decides on current state. A policy
translates; a projector records what has
happened, and the events it is handed are committed (decision 14.41). Their
failures are bugs, which a fix and a replay mend, so each is dead-lettered as
the record to replay. The events behind it are handled after it, in order, while
the handler's other streams go on. A fact is never refused (decision 14.121): its failure is
infrastructure's or the destination's, and leaves a dead letter, of the event that led to it, only when an event handler sent it, since a
client holds its own (decision 14.120).
