# English for the distributed transport's reason keys
# (io/angzarr/transport/distributed/v1/reasons.proto; decisions 14.60 and
# 14.64). Each message id is a live key, verbatim: DistributedReason's
# values but the zero. Its variables are that key's args, from the value's
# (reason) option, and only args every answer of the key gives. A wrapped
# `cause` renders as its own key's message, so no message names it.
# Messages are lowercase fragments, so a key reads well inside another
# message. `just check-reason-keys` holds this file to its reasons.proto;
# every runtime of the transport embeds it.

## Raised by a distributed coordinator.

DISTRIBUTED_REASON_COMPONENT_NOT_REGISTERED = no component of aggregate { $aggregate } is registered yet: send it again
DISTRIBUTED_REASON_COMMANDS_NOT_SERVED = the query server of aggregate { $aggregate } takes no commands: send it to the aggregate's coordinator
DISTRIBUTED_REASON_PAYLOAD_UNAVAILABLE = the payload at { $uri } could not be read: its event waits, and is asked for again later
DISTRIBUTED_REASON_SUBSCRIBER_TOO_SLOW = the subscriber stopped reading and was dropped: subscribe again, and read what was missed

## Raised by the admin application.

DISTRIBUTED_REASON_ADMIN_TARGET_MISSING = the admin call names no component: name one in its angzarr-admin-component metadata
DISTRIBUTED_REASON_ADMIN_TARGET_UNREGISTERED = no instance of "{ $component }" is registered with the admin application
DISTRIBUTED_REASON_ADMIN_SERVICE_NOT_SERVED = "{ $component }" serves no { $service }
DISTRIBUTED_REASON_ADMIN_TARGET_UNREACHABLE = no instance of "{ $component }" answered at its admin address: the call was not delivered; send it again
DISTRIBUTED_REASON_ADMIN_REGISTRATION_INVALID = the admin registration's { $field } is missing or malformed
DISTRIBUTED_REASON_ADMIN_REFLECTION_FAILED = "{ $component }" did not answer reflection at { $admin_address }: nothing was registered; register again
