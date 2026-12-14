---
title: Observability
---
Angzarr provides full observability through OpenTelemetry, exporting traces, metrics, and logs via OTLP.

---

## Architecture

```mermaid
flowchart LR
    subgraph Sidecars[Angzarr Sidecars]
        Coord[Coordinator]
        Proj[Projector]
        Policy[Policy]
    end
    subgraph Collector[OTel Collector]
        OTLP[OTLP Receiver]
        Proc[Processors:<br/>batch, memory_limit]
    end
    subgraph Backends
        Tempo[Tempo<br/>traces]
        Prom[Prometheus]
        Loki[Loki<br/>logs]
    end
    Grafana[Grafana<br/>Dashboards<br/>Trace viewer<br/>Log explorer]

    Sidecars --> Collector --> Backends --> Grafana
```

---

## Feature Flag

Enable OpenTelemetry with the `otel` feature:

```bash title="illustrative - enabling OTel"
cargo build --features otel
```

Without this flag, only console logging via `tracing` is available.

---

## Environment Variables

| Variable | Description | Default |
|----------|-------------|---------|
| `OTEL_SERVICE_NAME` | Service name in traces/metrics | `angzarr` |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | Collector endpoint | `http://localhost:4317` |
| `OTEL_RESOURCE_ATTRIBUTES` | Additional resource attributes | - |
| `RUST_LOG` | Log level filter | `info` |

```bash title="illustrative - environment variables"
export OTEL_SERVICE_NAME=angzarr-order
export OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector:4317
export OTEL_RESOURCE_ATTRIBUTES=deployment.environment=prod,service.version=1.0.0
```

---

## Metrics

### Command Pipeline

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `angzarr.command.duration` | Histogram | aggregate, outcome | Command handling latency |
| `angzarr.command.total` | Counter | aggregate, outcome | Total commands processed |

### Event Bus

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `angzarr.bus.publish.duration` | Histogram | bus_type, aggregate | Publish operation latency |
| `angzarr.bus.publish.total` | Counter | bus_type, aggregate | Total publish operations |
| `angzarr.publish_failed` | Counter | aggregate, reason | Publishes of committed events given up after their retries; each is also logged at error |

### Orchestration

| Metric | Type | Labels | Description |
|--------|------|--------|-------------|
| `angzarr.policy.duration` | Histogram | name | Policy execution time |
| `angzarr.policy.retry.total` | Counter | name | Policy retry attempts |
| `angzarr.pm.duration` | Histogram | name | Process manager execution time |
| `angzarr.projector.duration` | Histogram | name | Projector handling time |

### Labels

| Label | Values |
|-------|--------|
| `aggregate` | Aggregate name (e.g., `player`, `table`) |
| `outcome` | `success`, `rejected`, `error` |
| `reason` | Why a publish was given up: the broker error's code |
| `bus_type` | `amqp`, `kafka`, `channel`, `ipc` |
| `component` | `aggregate`, `policy`, `projector`, `process_manager` |
| `name` | Component instance name |

---

## Traces

Angzarr propagates W3C TraceContext headers across gRPC boundaries, enabling distributed tracing through:

- Client → Coordinator → Business Logic
- Event Bus → Projector/Policy → Business Logic
- Policy → Target Aggregate

Each span includes:
- `aggregate` attribute
- `correlation_id` (if present)
- Event/command type URLs

---

## Kubernetes Deployment

### Deploy Observability Stack

```bash title="illustrative - deploying observability stack"
# Add Helm repos
helm repo add grafana https://grafana.github.io/helm-charts
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add open-telemetry https://open-telemetry.github.io/opentelemetry-helm-charts
helm repo update

# Deploy observability stack
helm install angzarr-otel ./deploy/helm/observability -n monitoring --create-namespace
```

This deploys:
- **OTel Collector** — OTLP receiver on port 4317 (gRPC) and 4318 (HTTP)
- **Tempo** — Distributed tracing backend
- **Prometheus** — Metrics via remote write
- **Loki** — Log aggregation
- **Grafana** — Visualization (NodePort 30300)

### Enable OTel on Angzarr

```bash title="illustrative - enabling OTel on Angzarr"
helm install angzarr ./deploy/helm/angzarr \
  -f values-local.yaml \
  -f values-observability.yaml \
  -n angzarr
```

---

## Grafana Dashboards

Pre-built dashboards are deployed automatically:

- **Command Pipeline** — Throughput, latency percentiles, error rates
- **Event Bus** — Publish throughput, latency distribution
- **Orchestration** — Policy execution, retry rates

---

## Alerting Examples

```yaml title="illustrative - Prometheus alerting rules"
groups:
  - name: angzarr
    rules:
      - alert: HighCommandLatency
        expr: histogram_quantile(0.99, rate(angzarr_command_duration_bucket[5m])) > 1
        for: 5m
        labels:
          severity: warning
        annotations:
          summary: "High command latency on {{ $labels.aggregate }}"

      - alert: PolicyRetrySpike
        expr: rate(angzarr_policy_retry_total[5m]) > 0.1
        for: 2m
        labels:
          severity: critical
        annotations:
          summary: "Policy retries increasing"
```

---

## Next Steps

- **[Infrastructure](/operations/infrastructure)** — Helm chart deployment
- **[Testing](/operations/testing)** — Integration tests with observability
