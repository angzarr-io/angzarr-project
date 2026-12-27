# CloudEvents publishing

**Status:** planned, not built (the message: decision 14.108). It is parked until somebody needs it; that a broker is built does not revive it. Until then an application that must tell the outside something does it from a reactor ([reactors.md](reactors.md)). The scenarios, C-0841 and C-2261 (`projector_delivery.feature`), are `@parked`. The message is the official CloudEvents Protobuf Format's `io.cloudevents.v1.CloudEvent` (vendored at `proto/io/cloudevents/v1/cloudevents.proto`); angzarr defines none of its own.

A projector publishes CloudEvents to the configured sinks (HTTP webhook, Kafka)
by answering them in `ProjectResponse.publish`, each as a message of its own.

## 1. The exact type match

A projector's messages for the outside stand in `publish`, and the coordinator hands each to the publisher that the platform supplies. One
is read as a CloudEvent only when its type_url names exactly
the message io.cloudevents.v1.CloudEvent: its
full name after the last "/", as every type URL is read
([identity-and-streams.md](identity-and-streams.md) §1). A message of any other
type, a bare "CloudEvent" or the same name in another package among
them, is handed over as it is, and nothing of §3 is filled in.

## 2. How many events, and what goes in them

A projector may return 0 events (skip), 1 (typical) or N (fan-out, e.g.
multi-tenant notifications). They have no order among them. No raw domain event leaves the system: the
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
