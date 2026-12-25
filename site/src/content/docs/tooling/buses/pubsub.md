---
title: Google Cloud Pub/Sub
---
Google Cloud Pub/Sub provides **managed messaging** for event sourcing on GCP with automatic scaling.

---

## Why Pub/Sub

| Strength | Benefit |
|----------|---------|
| **Fully managed** | No infrastructure to operate |
| **Global** | Multi-region by default |
| **Automatic scaling** | Handles traffic spikes |
| **GCP integration** | Dataflow, BigQuery, Cloud Functions |
| **At-least-once** | Guaranteed delivery |

---

## Trade-offs

| Concern | Consideration |
|---------|---------------|
| **GCP lock-in** | Not portable to other clouds |
| **Cost** | Pay per message/data |
| **Ordering** | Requires ordering keys |

---

## Configuration

```toml
[bus]
backend = "pubsub"

[bus.pubsub]
project_id = "my-gcp-project"
topic_prefix = "angzarr"
```

### Environment Variables

```bash
export PUBSUB_PROJECT_ID="my-gcp-project"
export PUBSUB_TOPIC_PREFIX="angzarr"
export BUS_BACKEND="pubsub"
export GOOGLE_APPLICATION_CREDENTIALS="/path/to/service-account.json"
```

---

## Topic/Subscription Layout

```mermaid
flowchart LR
    TP["Topic: angzarr-events-player"] --> PP[Subscription: player-projector]
    TP --> OP1[Subscription: output-projector]
    TH["Topic: angzarr-events-hand"] --> HS[Subscription: hand-policy]
    TH --> OP2[Subscription: output-projector]
```

### Message Ordering

Enable ordering with ordering keys:

```rust
// Publish with ordering key (aggregate root)
publisher.publish_with_ordering_key(
    event_bytes,
    &format!("{}#{}", aggregate, root),
).await?;
```

---

## Subscription Configuration

```yaml
# Terraform/gcloud configuration
subscription:
  name: player-projector
  topic: angzarr-events-player
  ack_deadline_seconds: 60
  message_retention_duration: 604800s  # 7 days
  enable_message_ordering: true
```

---

## Redelivery Limits

Give the subscription no dead letter policy: without one, Pub/Sub redelivers until the message is acknowledged. Angzarr tells the broker that an event is done only once it is handled. It asks for any other again: one that failed, one that waits behind a failed one, one whose handler is suspended, and one that a stop cut off. What happens past the broker's own limit is the broker's matter. Where one must be set, set it above any store outage you mean to survive.

Angzarr's dead letters are its own, kept by angzarr when a handler fails, and never the broker's. See [Error Recovery](/operations/error-recovery).

---

## Setup

```bash
# Create topics
gcloud pubsub topics create angzarr-events-player
gcloud pubsub topics create angzarr-events-hand

# Create subscriptions
gcloud pubsub subscriptions create player-projector \
  --topic=angzarr-events-player \
  --enable-message-ordering
```

---

## Helm Deployment

```yaml
# values.yaml
bus:
  backend: pubsub

pubsub:
  enabled: true
  projectId: my-gcp-project
  credentials:
    secretName: pubsub-credentials
    keyFile: service-account.json
```

---

## When to Use Pub/Sub

- **GCP native** — Already on Google Cloud
- **Serverless** — Cloud Functions/Run integration
- **Global reach** — Multi-region by default
- **Managed** — No operational overhead

---

## Next Steps

- **[SNS/SQS](/tooling/buses/sns-sqs)** — AWS equivalent
- **[Kafka](/tooling/buses/kafka)** — Self-managed alternative
