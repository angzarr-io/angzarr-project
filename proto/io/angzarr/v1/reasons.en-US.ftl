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
ANGZARR_REASON_PERSISTED_EVENT_CORRUPT = a stored event or snapshot of type { $type_url } does not decode: restore it, or add the upcaster it needs
ANGZARR_REASON_ANY_DECODE_FAILED = a payload did not decode as a { $message_type } ({ $ext_err_txt }): send a payload of its type
ANGZARR_REASON_UNKNOWN_COMMAND_TYPE = no handler takes the command type { $type_url }, after upcasting: a bug in the sender
ANGZARR_REASON_NO_FACT_HANDLER = no handler takes the fact type { $type_url }: register one, or stop sending it
ANGZARR_REASON_NO_REFUSAL_HANDLER = the policy has no refusal callback for a { $command_type }: give it one
ANGZARR_REASON_NO_COMPONENT_OF_KIND = the business process hosts no component of the kind dispatched to
ANGZARR_REASON_NO_HANDLERS_REGISTERED = no component is registered: register one
ANGZARR_REASON_DUPLICATE_COMPONENT = a router hosts one component: register the other in its own

## Raised by the component host.

ANGZARR_REASON_UPCASTER_WITH_COMPONENT = component "{ $component }" is hosted beside an upcaster: an upcaster is its own sidecar
ANGZARR_REASON_NO_COMPONENTS_REGISTERED = no component is registered with the host: register one
ANGZARR_REASON_UPCASTER_UNKNOWN_AGGREGATE = an upcaster is given for aggregate { $aggregate }, which no component here handles
ANGZARR_REASON_UPCASTER_OTHER_AGGREGATE = the upcaster registered for aggregate { $aggregate } upcasts { $upcaster }'s payloads
ANGZARR_REASON_REMOTE_SOURCE = { $component } reads the events of aggregate { $aggregate }, which a coordinator elsewhere handles: they are never written or read here

## Raised by the coordinator.

ANGZARR_REASON_PM_NO_INSTANCE = the process manager has no instance at { $stream }, and a { $type_url } does not start one: start it first
ANGZARR_REASON_POLICY_COMMAND_NO_ROOT = a policy sent a { $command_type } to aggregate { $aggregate } naming no root: a bug in the policy, which names the root of every command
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
ANGZARR_REASON_POLICY_TARGETS_ITS_TRIGGER = a policy sent a { $command_type } to { $stream }, the stream whose event triggered it: a bug in the policy
ANGZARR_REASON_NO_INPUT_AGGREGATE = component "{ $component }": a { $component_kind } names no aggregate it reads
ANGZARR_REASON_DESCRIPTOR_NO_KIND = component "{ $component }": its descriptor names no kind, or one its coordinator does not take from what answered it
ANGZARR_REASON_DESCRIPTOR_NO_AGGREGATE = component "{ $component }": a { $component_kind } names no aggregate
ANGZARR_REASON_STATE_TYPE_MISMATCH = component "{ $component }" answered a state of type { $state_type }, not { $registered }, for { $stream }: a bug in the component; nothing was kept
ANGZARR_REASON_SYNC_PROJECTION_FAILED = the decision at { $stream } is committed, and projector { $projector } failed to project it: resend with the same command id
ANGZARR_REASON_SYNC_NO_PROJECTORS = a synchronous call names no projector to wait for: name one, or call Handle
ANGZARR_REASON_SYNC_PROJECTOR_NOT_SUBSCRIBED = projector { $projector } is not subscribed to aggregate { $aggregate }
ANGZARR_REASON_UNDECLARED_REFUSAL = a { $command_type } was refused with a { $refusal_type }, which it does not list: a bug in the component
ANGZARR_REASON_UNDECLARED_OUTPUT = component "{ $component }" sent a { $output_type }, which it does not list in its sends: a bug in the component
ANGZARR_REASON_SPLIT_INCOMPLETE = the book of { $stream } holds part 0 of the split event at { $sequence } but not all its { $sub_count } parts
ANGZARR_REASON_EXPECTED_SEQUENCE_MISMATCH = the command expected sequence { $expected }, and the stream is at { $actual }: read it again and decide again
ANGZARR_REASON_CONFLICT_NOT_COMMUTATIVE = the command's { $command_event_types } do not commute with the { $window_event_types } written since it was decided: read it again and decide again
ANGZARR_REASON_EDITION_ENDED = { $stream } is in edition "{ $edition }", which has ended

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
