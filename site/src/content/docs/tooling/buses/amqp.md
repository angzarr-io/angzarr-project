---
title: AMQP (RabbitMQ)
---
AMQP via RabbitMQ is the **production default** for distributed deployments. Mature, widely deployed, with excellent tooling.

---

## Why AMQP

| Strength | Benefit |
|----------|---------|
| **Mature** | 15+ years of production use |
| **Durable queues** | Messages survive broker restarts |
| **Flexible routing** | Topic exchanges, headers, fanout |
| **Management UI** | Built-in web console |

---

## Configuration

```toml
[bus]
backend = "amqp"

[bus.amqp]
url = "amqp://guest:guest@localhost:5672"
exchange = "angzarr.events"
prefetch_count = 10
```

### Environment Variables

```bash
export AMQP_URL="amqp://guest:guest@localhost:5672"
export BUS_BACKEND="amqp"
```

---

## Exchange Topology

Angzarr creates a topic exchange for event routing:

```mermaid
flowchart LR
    EX["Exchange: angzarr.events<br/>(topic)"]
    EX -->|"player.#"| PP[queue: player-projector]
    EX -->|"player.#"| OP[queue: output-projector]
    EX -->|"hand.#"| HS[queue: hand-policy]
```

### Routing Keys

Events are published with routing keys: `{aggregate}.{event_type}`

```text
player.PlayerRegistered
player.FundsDeposited
hand.CardsDealt
hand.HandComplete
```

---

## Queue Configuration

Each handler gets a dedicated queue with configurable durability:

```yaml
# Handler queue settings
queues:
  player-projector:
    durable: true
    auto_delete: false
    exclusive: false
```

---

## Redelivery Limits

Give a handler's queue no dead letter exchange. Angzarr tells the broker that an event is done only once it is handled. It asks for any other again: one that failed, one that waits behind a failed one, one whose handler is suspended, and one that a stop cut off. From RabbitMQ 4.3 on, asking again does not count towards a queue's `delivery-limit`, so an event may wait as long as it takes. What counts is an event that a copy held when it ended or lost its connection.

Angzarr's dead letters are its own, kept by angzarr when a handler fails, and never the broker's. See [Error Recovery](/operations/error-recovery).

---

## Helm Deployment

```yaml
# values.yaml
bus:
  backend: amqp

amqp:
  enabled: true
  host: rabbitmq.messaging.svc.cluster.local
  port: 5672
  credentials:
    secretName: rabbitmq-credentials
    usernameKey: username
    passwordKey: password
```

---

## Testing

```bash
# Run AMQP tests (requires testcontainers)
cargo test --test bus_amqp --features amqp

# Requires podman socket
systemctl --user start podman.socket
```

---

## Management Console

RabbitMQ includes a web management interface:

```text
http://localhost:15672
Default credentials: guest/guest
```

Monitor:
- Queue depths
- Message rates
- Consumer connections
- Exchange bindings

---

## When to Use AMQP

- **Production default** — Most deployments
- **Existing RabbitMQ** — Already in infrastructure
- **Complex routing** — Headers, topics, fanout
- **Operational maturity** — Team familiarity

---

## Next Steps

- **[Kafka](/tooling/buses/kafka)** — High-throughput alternative
- **[Testcontainers](/tooling/testcontainers)** — Container-based testing
