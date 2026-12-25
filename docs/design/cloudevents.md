# CloudEvents publishing

**Status:** normative (decision 14.108). Moved from the comments of `proto/io/angzarr/transport/distributed/v1/cloudevents.proto` (decision 14.109). The message is `io.angzarr.transport.distributed.v1.CloudEventsResponse`, a list of the official CloudEvents Protobuf Format's `io.cloudevents.v1.CloudEvent` (vendored at `proto/io/cloudevents/v1/cloudevents.proto`).

What a projector answers, in ProjectResponse.publish, to publish
CloudEvents to the configured sinks (HTTP webhook, Kafka): the official
CloudEvents Protobuf Format's events (decision 14.108; angzarr
defines no CloudEvent of its own).

## 1. The exact type match

A projector's messages for the outside stand in `publish`, apart from its entry,
and the coordinator hands each to the publisher that the platform supplies. One
is read as CloudEvents only when its type_url names exactly
the message io.angzarr.transport.distributed.v1.CloudEventsResponse: its
full name after the last "/", as every type URL is read
([identity-and-streams.md](identity-and-streams.md) §1). A message of any other
type, a bare "CloudEventsResponse" or the same name in another package among
them, is handed over as it is, and nothing of §3 is filled in.

## 2. How many events, and what goes in them

A projector may return 0 events (skip), 1 (typical) or N (fan-out, e.g.
multi-tenant notifications). No raw domain event leaves the system: the
projector's business code maps the events it handles to the system's own
versioned integration-event types, and packs one in each CloudEvent's
data. Each carries resulting state plus a version (the stream sequence it
reflects), never a bare change, and omits private and sensitive fields
(the owner's rulings P1 and P4, 2026-12-10). CloudEvents is one transport
for integration events, not the only one: a projector's business code
may publish them however, and through whatever systems, it needs.

## 3. The attributes the framework fills

The framework fills these attributes when the projector leaves them
empty, from the projected event:

```text
  id                 {aggregate}:{root}:{sequence}, root the root's
                     canonical UUID text (lowercase, hyphenated). The id
                     is a string, as the CloudEvents spec makes it; it is
                     not a UUID.
  source             angzarr/{aggregate}.
  subject            the stream's root, as canonical UUID text (an
                     optional attribute, so in attributes, as ce_string).
  type               the projected event's fully-qualified message name
                     (the text after the last "/" of its type URL).
  spec_version       "1.0".
  correlationid      an extension attribute (in attributes, ce_string):
                     the event's EventMeta.correlation_id, always set,
                     as canonical UUID text (36 lowercase characters,
                     hyphenated; [identity-and-streams.md](identity-and-streams.md) §2).
  time               EventMeta.recorded_at (in attributes, ce_timestamp).
```
