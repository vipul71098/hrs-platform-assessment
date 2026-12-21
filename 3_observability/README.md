# 3. Observability: OpenTelemetry + New Relic

Observability for the platform from Part 1/2: every tenant's traces, metrics and logs, the platform's resource usage, and CI/CD pipeline performance, all tagged with the owning tenant and exported over OTLP to New Relic. SLOs, alerts and dashboards are Terraform.

It runs for real on a local kind cluster that stands in for EKS (same namespaces, labels and network-policy ports as `2_infrastructure/modules/tenant`), sending to a live New Relic account.

## Requirement map

| Requirement | Where |
|---|---|
| OpenTelemetry + New Relic | `collector/` agent (DaemonSet) and gateway (Deployment), OTLP/gRPC to New Relic |
| Pipeline performance | `pipeline-telemetry/report_pipeline.py`, wired into `.github/workflows/terraform.yml` and the tenant pipeline template; dashboard page "CI/CD pipelines" |
| Resource utilisation | `kubelet_stats` + `k8s_cluster` receivers; dashboard page "Resource utilisation" |
| Tenant-specific metrics | `tenant.id`, `tenant.tier`, `tenant.cost_center` on every record, from namespace labels |
| Structured for analysis and alerting | OTel semantic conventions + `tenant.*` attributes, queryable in NRQL; alerts as code in `newrelic/alerts.tf` |
| Bonus: OTLP exporter configuration | `collector/gateway-values.yaml`: gzip, retry, queue with batching, memory limiter, region switch |
| Bonus: SLI/SLO dashboards | `newrelic/service_levels.tf` (New Relic Service Levels) and the "SLIs / SLOs" page |
| Bonus: tenant isolation in monitoring data | [Tenant isolation](#tenant-isolation-in-monitoring-data) |
| Bonus: strategy and KPIs | [Monitoring strategy](#monitoring-strategy), [KPIs](#kpis) |

## Architecture

```mermaid
flowchart LR
  subgraph tenant["Tenant namespace (team-*)"]
    app["orders-api<br/>OTel SDK auto-instrumentation"]
  end
  subgraph node["Each node"]
    agent["otel-agent (DaemonSet)<br/>kubelet_stats, file_log<br/>k8s_attributes: tenant.* from namespace labels"]
  end
  subgraph obs["observability namespace"]
    gw["otel-gateway (Deployment)<br/>k8s_cluster, k8s_events<br/>tenant normalisation, delta conversion<br/>routing by tenant.id"]
  end
  ci["GitHub Actions<br/>report_pipeline.py"]
  nr[("New Relic<br/>shared account")]
  nrp[("New Relic<br/>team-payments account")]
  app -- "OTLP :4318 (node-local Service)" --> agent
  agent -- "OTLP :4317" --> gw
  gw -- "OTLP + license key" --> nr
  gw -- "dedicated tier" --> nrp
  ci -- "OTLP/HTTP spans" --> nr
```

- Apps know one thing: `otel-agent.observability:4318`. The Service has `internalTrafficPolicy: Local`, so traffic never leaves the node, and Part 2's tenant NetworkPolicy already allows egress to the `observability` namespace on 4317/4318.
- The agent adds Kubernetes metadata and tenant labels close to the source. The gateway is the only component holding a New Relic key and the only one with internet egress.
- Two tiers let each scale differently: agents with node count, the gateway with data volume.

## Tenant isolation in monitoring data

| Layer | How |
|---|---|
| Identity cannot be spoofed | `tenant.id` comes from the namespace label `platform.hrs/tenant`, set by the platform's Terraform. Apps never set it; the `k8s_attributes` processor overwrites by pod. Cluster metrics and events are mapped from the namespace in the gateway; anything else is `platform`. |
| Data separation | Standard tier: shared account, every record carries `tenant.id`. Dedicated tier: the gateway's routing connector sends that tenant's data to a separate exporter and key, which in production is the tenant's own New Relic sub-account (shown with `team-payments`). |
| Access | Standard tier: teams use the dashboard's tenant variable. Hard separation of who can read what comes from sub-accounts plus New Relic roles per account, which the routing above makes possible without changing any app. |
| Cost | Ingest per tenant (`bytecountestimate()` by `tenant.id`) on the dashboard, for chargeback and noisy-tenant detection. |

Trade-off: one account with an attribute is cheap and keeps cross-tenant platform views simple, but anyone with account access can read all tenants. Sub-accounts give real read isolation at the cost of more keys and accounts to manage. The routing table makes moving a tenant between the two a one-line change.

## Monitoring strategy

| Scope | Method | Signals |
|---|---|---|
| Tenant services | RED + SLOs | Request rate, error rate, duration; availability and latency SLOs per tenant |
| Platform resources | USE | CPU and memory usage vs requests, restarts, readiness, network |
| Delivery | Pipeline performance + DORA | Run duration, queue time, success rate, deployment frequency, lead time |
| The telemetry pipeline itself | Loss of signal | Alert when the cluster stops sending |

Alerting principles:
- Page on symptoms users feel (SLO burn, error rate), not on causes; causes are on the dashboards for diagnosis.
- Every condition is faceted by `tenant.id`, so one definition covers all tenants and each incident names its owner. A new tenant is covered by adding it to `var.tenants`.
- SLO fast burn (2% of the 7-day budget in an hour) catches real outages quickly; the static error-rate condition is the backstop.

## SLIs / SLOs

| SLI | Good events | Valid events | Target (7 days) |
|---|---|---|---|
| Availability | Server spans without `otel.status_code = 'ERROR'` | All server spans of the service | 99.5% |
| Latency | Server spans with `duration.ms < 500` | All server spans of the service | 95% |

Defined once in `newrelic/service_levels.tf` for every tenant service.

## KPIs

| KPI | Definition | Target | Shown on |
|---|---|---|---|
| Availability | % server requests not failed | ≥ 99.5% | SLIs / SLOs |
| Error budget remaining | 1 - (error rate / allowed error rate) | > 25% (warning), > 0 (breach) | SLIs / SLOs |
| p95 latency | 95th percentile server span duration | < 500 ms (SLI), alert > 1 s | SLIs / SLOs |
| CPU / memory efficiency | Usage vs requested, per tenant | Usage 50-80% of requests | Resource utilisation |
| Container readiness | Containers not ready for 10 min | 0 | Alert |
| Pipeline success rate | % runs succeeded, 24h | ≥ 90% (warning < 90, critical < 80) | CI/CD pipelines |
| Pipeline duration | p50 / p95 run time | p95 < 15 min | CI/CD pipelines |
| Queue time | Job created to started | < 30 s (runner capacity) | CI/CD pipelines |
| Deployment frequency | Successful deploy runs per tenant per day | Trend up | CI/CD pipelines |
| Lead time for changes | Commit to pipeline finished (deploying runs) | < 1 h | CI/CD pipelines |
| Telemetry ingest | MB per tenant per day | Budget per tenant | Resource utilisation |

## Alerts (`newrelic/alerts.tf`)

| Condition | Threshold |
|---|---|
| `<tenant>`: availability SLO fast burn | New Relic burn-rate helper for 99.5% / 7 days |
| Tenant error rate | > 1% warning, > 2% critical for 10 min |
| Tenant p95 latency | > 1 s for 10 min |
| Container not ready | ready < 1 for 10 min, per pod |
| Tenant CI failure rate | > 20% over 1 h |
| No telemetry from cluster | No metrics for 5 min (loss of signal) |

Notifications: set `alert_email` to create an e-mail destination and workflow; in production, route by `tenant.id` to each team's channel.

## Run it

Prerequisites: Docker, kind, kubectl, helm, Terraform ≥ 1.10, Python 3, a New Relic account.

```bash
cp 3_observability/.env.example 3_observability/.env   # fill in keys (gitignored)

# 1. cluster, collectors, sample apps with load in three tenants
bash 3_observability/scripts/up.sh

# 2. SLOs, alerts, dashboard (after ~2 min of data, so the service entities exist)
set -a; . 3_observability/.env; set +a
terraform -chdir=3_observability/newrelic init
terraform -chdir=3_observability/newrelic apply
terraform -chdir=3_observability/newrelic output dashboard_url

# 3. sample CI history for the pipeline page (real runs come from GitHub Actions)
python 3_observability/pipeline-telemetry/report_pipeline.py --demo 15

# tear down
kind delete cluster --name hrs-obs
terraform -chdir=3_observability/newrelic destroy
```

The three tenants behave differently on purpose: `team-search` runs with a 4% error rate and 12% slow requests, so its SLO burns, its alerts fire and its CI runs fail more often. `team-booking` and `team-payments` stay within target.

For real CI telemetry, add the repository secret `NEW_RELIC_LICENSE_KEY` (and variable `NEW_RELIC_REGION` if not US). Without it, the job logs a skip and passes.

## Verified locally

- Both collector configs validated with the `otelcol-contrib` 0.167.0 binary (also in CI).
- Data in New Relic, per `tenant.id`: server spans, OTLP logs (with trace correlation), kubelet and cluster metrics, Kubernetes events, CI pipeline traces.
- Observed error rates matched the injected behaviour: team-search ~5% (breaches its SLO on purpose), team-booking and team-payments ~0.2% (within the 0.5% budget).
- Every dashboard and alert NRQL query was executed against the account before apply.
- `pipeline-telemetry/test_report_pipeline.py` covers failure propagation, lead time, queue time and span parenting.

## Screenshots

Taken from the local run. team-search misbehaves on purpose (SLO breach, failing pipelines); the other tenants stay within target.

SLIs / SLOs per tenant, with error budget:

![SLIs and SLOs](docs/dashboard-slos.png)

CI/CD pipelines: success rate, deployment frequency, lead time:

![CI/CD pipelines](docs/dashboard-pipelines.png)

Resource utilisation per tenant (CPU cores, memory working set):

![CPU per tenant](docs/cpu_core_per_tenant.png)
![Memory per tenant](docs/memory_per_tenant.png)

The kind cluster: collectors, tenant workloads, tenant labels the collector reads, Helm releases:

![Local cluster](docs/cluster.png)

## Production notes

| Topic | Choice in this repo | At scale |
|---|---|---|
| Collector deployment | Helm values | Same values, installed by `shared-cluster-services`; gateway HPA behind a `loadbalancing` exporter keyed by trace ID / metric series |
| Sampling | None (demo volume) | Tail sampling in the gateway: keep all errors and slow traces, sample the rest |
| Cost control | Ingest per tenant visible | Drop unused metrics in the gateway (`filter`), per-tenant ingest budgets alerting on `bytecountestimate()` |
| Agent to gateway | Plain gRPC inside the cluster | mTLS via service mesh or cert-manager |
| Secrets | Kubernetes Secret created from `.env` | External Secrets from AWS Secrets Manager, like tenant secrets in Part 2 |
| New Relic state | Local Terraform state | Same S3 backend as `2_infrastructure`, one state per account |
| kubelet TLS | `insecure_skip_verify` (kind) | Verify with the cluster CA on EKS |
