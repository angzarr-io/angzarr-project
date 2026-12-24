# English for the framework's reason keys (reasons.proto; decision 14.60).
# Each message id is a live key of core's reasons.proto, verbatim:
# AngzarrReason's values but the zero.
# Each transport's keys have a catalog of their own, beside its reasons.proto
# (decision 14.64), so a runtime embeds only its packages' English. Its variables are that key's
# args, from the value's (reason) option, and only args every answer of the
# key gives: where answerers give different args (the comment on the value
# says which), or an arg may be absent (a fold's page or range, a
# relayed upcast type), the message uses none of them. A wrapped `cause`
# renders as its own key's message, so no message names it. Messages are
# lowercase fragments, so a key reads well inside another message.
# `just check-reason-keys` holds this file to reasons.proto; every runtime
# embeds it.

## Raised by the router.

ANGZARR_REASON_UNHANDLED_HANDLER_ERROR = a handler failed with an error it does not classify: a bug in the handler
ANGZARR_REASON_HANDLER_PANICKED = a handler panicked: a bug in the handler
ANGZARR_REASON_FOLD_FAILED = a stored event could not be folded into a { $state_type_url }: a bug, or a missing upcaster
ANGZARR_REASON_FOLD_FAILED_EMITTED = an event the command emitted could not be folded into a { $state_type_url }: a bug in the aggregate
ANGZARR_REASON_PAYLOAD_UNDECODABLE = a { $kind } of type { $type_url } does not decode as a { $message_type } ({ $ext_err_txt }): restore it, or add the upcaster it needs; it is never retried
ANGZARR_REASON_UNKNOWN_COMMAND_TYPE = no handler takes the command type { $type_url }, after upcasting: a bug in the sender
ANGZARR_REASON_NO_FACT_HANDLER = no handler takes the fact type { $type_url }: register one, or stop sending it
ANGZARR_REASON_NO_REFUSAL_HANDLER = the policy has no refusal callback for a { $command_type }: give it one
ANGZARR_REASON_NO_COMPONENT_OF_KIND = the business process hosts no component of the kind dispatched to
ANGZARR_REASON_NO_HANDLERS_REGISTERED = no component is registered: register one
ANGZARR_REASON_DUPLICATE_COMPONENT = component "{ $refused }" cannot be registered beside "{ $registered }": a router hosts one component, and a runtime one component of a name

## Raised by the component host.

ANGZARR_REASON_UPCASTER_WITH_COMPONENT = component "{ $component }" is hosted beside an upcaster: an upcaster is its own sidecar
ANGZARR_REASON_NO_COMPONENTS_REGISTERED = no component is registered with the host: register one
ANGZARR_REASON_UPCASTER_UNKNOWN_AGGREGATE = an upcaster is given for aggregate { $aggregate }, which no component here handles
ANGZARR_REASON_UPCASTER_OTHER_AGGREGATE = the upcaster registered for aggregate { $aggregate } upcasts { $upcaster }'s payloads
ANGZARR_REASON_REMOTE_SOURCE = { $component } reads the events of aggregate { $aggregate }, which a coordinator elsewhere handles: none of them can reach it here

## Raised by the coordinator.

ANGZARR_REASON_POLICY_COMMAND_NO_ROOT = an event handler sent a { $command_type } to aggregate { $aggregate } whose Cover lacks a root: a bug in the handler, which names the root of every output
ANGZARR_REASON_MISSING_RULES_VERSION = component "{ $component }": its descriptor has no rules version
ANGZARR_REASON_MISSING_STATE_TYPE = component "{ $component }": a { $component_kind } has no state type
ANGZARR_REASON_POLICY_NO_OUTPUT_AGGREGATE = component "{ $component }": a policy has no output aggregate
ANGZARR_REASON_RETRY_CAP_EXHAUSTED = gave up after { $attempts ->
        [one] one run
       *[other] { $attempts } runs
    }, each losing its write to another write to stream { $stream }, at the cap of { $cap }: nothing persisted
ANGZARR_REASON_POLICY_COMMAND_UNKNOWN_AGGREGATE = a policy sent a { $command_type } to aggregate { $aggregate }, which this coordinator cannot route: a bug in the deployment
ANGZARR_REASON_HANDLER_UNAVAILABLE = the handler of aggregate { $aggregate } could not be reached for { $stream }: run it again
ANGZARR_REASON_STORE_UNAVAILABLE = the event store did not answer: send it again
ANGZARR_REASON_UPCASTER_UNAVAILABLE = the upcaster sidecar of aggregate { $aggregate } is not serving: send it again
ANGZARR_REASON_RULES_VERSION_MISMATCH = component "{ $component }" answered as rules version "{ $reported }", not "{ $registered }", the version it is registered at, for { $stream }: a bug in the component; nothing was kept
ANGZARR_REASON_EDITION_NOT_FORKED = { $stream } is not forked into edition "{ $edition }": fork it with ForkStream, then send it again
ANGZARR_REASON_NO_INPUT_AGGREGATE = component "{ $component }": a { $component_kind } names no aggregate it reads
ANGZARR_REASON_DESCRIPTOR_NO_KIND = component "{ $component }": its descriptor names no kind, or one its coordinator does not take from what answered it
ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE = component "{ $component }": a { $component_kind } names no aggregate
ANGZARR_REASON_STATE_TYPE_MISMATCH = component "{ $component }" answered a state of type { $state_type }, not { $registered }, for { $stream }: a bug in the component; nothing was kept
ANGZARR_REASON_SYNC_HANDLER_FAILED = the decision at { $stream } is committed, and handler { $handler } did not handle it in time or failed on it: resend with the same command id
ANGZARR_REASON_SYNC_NO_HANDLERS = a synchronous call names no handler to wait for: name one, or make the call that does not wait
ANGZARR_REASON_SYNC_HANDLER_NOT_SUBSCRIBED = handler { $handler } does not follow aggregate { $aggregate }
ANGZARR_REASON_UNDECLARED_REFUSAL = a { $command_type } was refused with a { $refusal_type }, which it does not list: a bug in the component
ANGZARR_REASON_UNDECLARED_OUTPUT = component "{ $component }" sent a { $output_type }, which it does not list in its sends: a bug in the component
ANGZARR_REASON_SPLIT_INCOMPLETE = the book of { $stream } holds part 0 of the split event at { $sequence } but not all its { $sub_count } parts
ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH = the command expected sequence { $expected }, and the stream is at { $actual }: read it again and decide again
ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE = the command's { $command_event_types } do not commute with the { $window_event_types } written since it was decided: read it again and decide again
ANGZARR_REASON_STREAM_ENDED = { $stream } was ended: it keeps its events and takes no new command or fact
ANGZARR_REASON_EDITION_ENDED = { $stream } has ended in its edition "{ $edition }" (empty is main)

## Raised by the dead-letter admin.

ANGZARR_REASON_DEAD_LETTER_STORE_UNAVAILABLE = the dead-letter store could not be reached: try again
ANGZARR_REASON_DEAD_LETTER_NOT_FOUND = there is no dead letter { $id }
ANGZARR_REASON_DEAD_LETTER_QUERY_INVALID = the request's { $field } does not parse
ANGZARR_REASON_CAUSE_NOT_IN_BOOK = component "{ $component }" named the cause "{ $sequence }", which is not a page of the book it was handed from { $stream }: a bug in the component
ANGZARR_REASON_NOT_ITS_STREAM = a { $input_type } keyed "{ $key }" names another stream than { $stream }: send it to the stream its key names
ANGZARR_REASON_UNDECLARED_EVENT = component "{ $component }" answered a { $input_type } with a { $event_type }, which it does not declare: a bug in the component
ANGZARR_REASON_UPCASTER_NOT_ITS_COMPONENT = the upcaster sidecar of component "{ $component }" describes the upcaster of "{ $described_component }" for aggregate { $described_aggregate }, not of { $aggregate }: configure the component's own sidecar
ANGZARR_REASON_UPCAST_FROM_CURRENT_TYPE = the upcaster of component "{ $component }" upcasts { $from_type }, one of its current types: a bug in the upcaster
ANGZARR_REASON_UPCAST_RULE_DUPLICATE = the upcaster of component "{ $component }" has two rules taking { $from_type }: a bug in the upcaster
ANGZARR_REASON_UPCAST_CHAIN_NOT_CURRENT = the upcaster of component "{ $component }" upcasts { $from_type } along a chain that does not end in its current types: a bug in the upcaster
ANGZARR_REASON_COMPONENT_BUSY = { $component } is busy; try again
ANGZARR_REASON_COMPONENT_STOPPED = { $component } has stopped taking calls; try again
ANGZARR_REASON_DEADLINE_PASSED = the call's deadline, { $deadline }, passed before it was answered

## Raised for a misconfiguration (decision 14.157): the coordinator's
## registry, its bus, the runtime's host and its gRPC server, and
## `angzarr lint app` for the same condition before the build.

ANGZARR_REASON_COMPONENT_NOT_DECLARED = no generated descriptor declares component "{ $component }": declare it in its protos, or name it by its declared name
ANGZARR_REASON_DESCRIPTOR_UNDECODABLE = the generated descriptor of component "{ $component }" does not decode ({ $ext_err_txt }): generate it again
ANGZARR_REASON_DESCRIPTOR_NOT_ITS_COMPONENT = component "{ $component }", a { $component_kind }, is given the descriptor of another component: register it by its own
ANGZARR_REASON_POSITIONS_NOT_ATOMIC = component "{ $component }" sends, and its positions cannot be written with what it sends: keep them where its outputs are written
ANGZARR_REASON_AGGREGATE_NOT_REGISTERED = aggregate { $aggregate } is not registered here: register it
ANGZARR_REASON_NO_EXECUTOR = the runtime was given no executor to run its tasks on: give it one
ANGZARR_REASON_CONFIG_INVALID = the configuration at { $path } does not load
ANGZARR_REASON_CONFIGURED_NOT_REGISTERED = component "{ $component }", a { $component_kind } the configuration lists, is not registered: register it, or take it out of the configuration
ANGZARR_REASON_REGISTERED_NOT_CONFIGURED = component "{ $component }", a { $component_kind } of this application, is not listed in the configuration: list it
ANGZARR_REASON_EXPOSED_NOT_AGGREGATE = component "{ $component }", a { $component_kind }, is exposed to callers: only an aggregate takes calls
ANGZARR_REASON_LISTENER_NOT_LOOPBACK = a listener declared loopback is bound to { $address }, which is not a loopback address
ANGZARR_REASON_LISTENER_TLS_ON_UNIX_SOCKET = TLS is asked of the Unix socket listener at { $path }: a Unix socket is kept private by its directory, not by TLS
ANGZARR_REASON_LISTENER_TLS_INVALID = the listener's TLS configuration is refused ({ $ext_err_txt })
ANGZARR_REASON_LISTENER_AGE_GRACE_ZERO = a listener's maximum connection age has a grace of zero: give it a grace
ANGZARR_REASON_LISTENER_SOCKET_NO_DIRECTORY = the socket path { $path } names no directory to put the socket in
ANGZARR_REASON_BEARER_NOT_TEXT = a bearer secret that is not visible ASCII cannot be carried in a header
ANGZARR_REASON_INPUT_AGGREGATE_ABSENT = policy "{ $component }" reads the events of aggregate "{ $aggregate }", which no component of the application has, so it would never run: list that aggregate, or unlist the policy
ANGZARR_REASON_OUTPUT_AGGREGATE_ABSENT = policy "{ $component }" sends to aggregate "{ $aggregate }", which no component of the application has, here or declared elsewhere, so its outputs could never be routed: list that aggregate, or unlist the policy

## Raised by the generator for the protos' own declarations (decision
## 14.157): docs/design/component-options.md §14.

ANGZARR_REASON_TYPE_REFERENCE_UNRESOLVED = a declaration on { $message } names { $type_name }, which the protos do not declare as what that declaration takes
ANGZARR_REASON_ROOT_FIELD_UNUSABLE = field { $field } of { $message } is marked (root), but no root derives from it: mark one string or io.angzarr.v1.UUID field, singular and outside any oneof, of a command or a fact
ANGZARR_REASON_COMPONENT_NAME_INVALID = the component anchored on { $message } has component_name "{ $component_name }": a name is lower-case ASCII letters, digits and "-", starting with a letter
ANGZARR_REASON_EVENT_HANDLER_NO_EVENT = { $component_kind } "{ $component }" names no event, so it would handle nothing: name the events it handles
ANGZARR_REASON_OVERRIDE_ON_OWNED_EVENT = the (event) entry for { $event_type } on "{ $component }" overrides its source with aggregate "{ $aggregate }", but its owner is in the protos: remove the override
ANGZARR_REASON_EVENT_FOLDED_TWICE = event { $event_type } is folded by both "{ $first }" and "{ $second }": an event has one owner
ANGZARR_REASON_EVENT_SOURCE_UNKNOWN = "{ $component }" names event { $event_type }, which no component of the protos folds and no aggregate override sources
ANGZARR_REASON_COMMAND_AND_FACT = { $message } is declared both a command and a fact: declare it one or the other
ANGZARR_REASON_OUTSIDE_AGGREGATE_PACKAGE = { $message } is declared in package { $package }, not in its aggregate's package { $aggregate_package }
ANGZARR_REASON_SENDS_NOT_INPUT = "{ $component }" lists { $output_type } in its sends, which is no command or fact it may send
ANGZARR_REASON_COMMUTING_NOT_OWN_EVENT = event { $event_type } is declared to commute with { $other_type }, which is no event of its own aggregate
ANGZARR_REASON_GENERATED_NAME_TAKEN = { $first } and { $second } would both generate the name { $name }: rename one of them
ANGZARR_REASON_NAME_RESERVED = { $message } would generate the name { $name }, which the generated code gives one of the runtime's own types: rename it
ANGZARR_REASON_FLATTEN_FIELD_UNUSABLE = field { $field } of { $message } is marked to be flattened, but only a singular message field written as an object can be
ANGZARR_REASON_WELL_KNOWN_TYPE_UNMAPPED = field { $field } of { $message } has the well-known type { $type_name }, which the generated code does not map
ANGZARR_REASON_ENUM_ZERO_NOT_UNSPECIFIED = enum { $enum_name } has the zero value { $value }: zero is the wire's absence, so name it *_UNSPECIFIED
ANGZARR_REASON_STATE_NAME_WITHOUT_SUFFIX = state message { $message } does not end in State: name it { $suggested_name }
ANGZARR_REASON_HANDLER_KIND_MISMATCH = the handler of { $message }, a { $input_kind }, is routed as a { $handler_kind } handler: route it as its message's option says
ANGZARR_REASON_DEAD_LETTER_RECEIVER_UNKNOWN = no running component is the { $component_kind } "{ $component }" the letter is replayed to: nothing was delivered; replay it once that component runs, or delete it
ANGZARR_REASON_COMPONENT_NOT_FOUND = this runtime runs no component "{ $component }"
ANGZARR_REASON_READINESS_PAGE_TOKEN_INVALID = the page token does not parse: list again from the first page
ANGZARR_REASON_SUSPENSION_NOT_FOUND = no suspension of aggregate "{ $aggregate }" or stream "{ $stream }" for "{ $component }" is in place: there is nothing to resume
ANGZARR_REASON_SUSPENSION_SCOPE_UNREAD = "{ $component }" reads no "{ $aggregate }" events: there is nothing of it to suspend
ANGZARR_REASON_STORE_LOST = the event store's connection is lost for good: the runtime must be restarted; send it again once it is
ANGZARR_REASON_STORE_DAMAGED = the event store is damaged: an operator must repair or restore it
ANGZARR_REASON_COMPONENT_NOT_EVENT_HANDLER = the { $component_kind } "{ $component }" receives no events, so it holds no positions to compare or catch up
ANGZARR_REASON_CATCH_UP_SCOPE_UNREAD = "{ $component }" reads no "{ $aggregate }" events: there is nothing of it to compare or catch up
ANGZARR_REASON_CATCH_UP_REQUEST_INVALID = the request's { $field } is missing or malformed
ANGZARR_REASON_SUSPENSION_REQUEST_INVALID = the suspension request's { $field } is missing or malformed
ANGZARR_REASON_REPUBLISH_REQUEST_INVALID = the republish request's { $field } is missing or malformed
ANGZARR_REASON_REPUBLISH_AGGREGATE_NOT_OWNED = this runtime does not own the events of aggregate "{ $aggregate }": republish them at that aggregate's coordinator
ANGZARR_REASON_REPLAY_NOT_RESEQUENCEABLE = the letter's event on { $stream } is behind { $component }'s position and cannot be resequenced ({ $check }): the letter stays
ANGZARR_REASON_PROJECTOR_POSITION_UNANSWERED = { $component } keeps its own position and did not say where it is: nothing is handed to it until it does
ANGZARR_REASON_POSITION_MOVED = { $component } is at { $actual } on { $stream }, not at { $expected } where the ask expected it
ANGZARR_REASON_POSITION_DISCONTINUOUS = { $component } was handed sequence { $found } of { $stream } where { $expected } was due
ANGZARR_REASON_POSITION_CONFLICT = { $component } already holds { $stream } at { $actual }, past { $expected } where its commit expected it
ANGZARR_REASON_REACTOR_VERDICT_INVALID = { $component } answered the verdicts { $verdict }: not one DELIVER or SKIP per event, SKIPs first, or an output of an event not skipped; no effect was run
ANGZARR_REASON_TERMINAL_EVENT_NOT_LAST = component "{ $component }" answered a { $input_type } with an event after its { $event_type }, which ends the stream and must be the answer's last: a bug in the component
ANGZARR_REASON_STREAM_PURGED = { $stream } was deleted: its root takes no input again; a new life is a new root
ANGZARR_REASON_PURGE_NOT_ENABLED = deleting is not enabled in this build: { $stream } keeps its events
ANGZARR_REASON_REACTOR_STATE_UNSET = { $component } answered no { $registered } for { $stream }, though it declares one: a bug in the reactor; nothing was sent or kept, and an empty state is how it clears one
ANGZARR_REASON_REACTOR_STATE_UNREADABLE = the state kept for { $component } on { $stream }, a { $state_type }, does not read as the { $registered } it declares: read the old state, or add the upcaster it needs; { $ext_err_txt }
ANGZARR_REASON_PURGE_EDITIONS_EXIST = { $stream } is not purged while editions forked from it exist: purge { $editions } first; nothing was removed
ANGZARR_REASON_WRITE_TOO_LARGE = what { $component } answered for { $stream } is larger than the store takes: a bug in the component; nothing was written
ANGZARR_REASON_PURGE_REACH_REQUEST_INVALID = the purge reach request's { $field } is missing or malformed
ANGZARR_REASON_AGGREGATE_NO_STORE = aggregate "{ $aggregate }" was given no store: hand one in for it
ANGZARR_REASON_STORE_CONTENT_UNPLACED = the store holds tables that this release has no place for ({ $tables }): it was left as it was
ANGZARR_REASON_STORE_UPDATE_NEEDED = the store was written by an earlier release and has to be updated first: run the update, then start again
ANGZARR_REASON_STORE_BEFORE_FIRST_RELEASE = the store is from before the first release: move it by an export and an import, or begin with a new one
ANGZARR_REASON_STORE_FORMAT_CHANGED = another release changed the store's format while this program ran: nothing was written, and the program must be restarted
ANGZARR_REASON_EXPORT_REFUSED = the store cannot be exported now ({ $check }): no export was left behind
ANGZARR_REASON_IMPORT_REFUSED = the import could not give the whole store ({ $check }): the store holds what it held before
ANGZARR_REASON_ROOT_FIELD_EMPTY = field { $field } of { $message } names its stream and is empty: give it a value
ANGZARR_REASON_TWO_INPUT_AGGREGATES = { $component_kind } "{ $component }" names events of both "{ $first }" and "{ $second }": follow one, or join them in an aggregate of its own
