# HRS Platform Engineer Assessment

Multi-tenant application platform on AWS EKS (eu-central-1) for 20 to 50+ engineering teams, with GitOps CI/CD and OpenTelemetry / New Relic observability.

| Part | Folder | Contents |
|------|--------|----------|
| 1. Platform design | [1_platform_design](1_platform_design) | Architecture, tenancy and security model, scaling, cost, trade-offs, DR |
| 2. Infrastructure | [2_infrastructure](2_infrastructure) | Terraform: VPC, EKS, tenants, CI/CD, storage, IAM/RBAC, network policy |
| 3. Observability | [3_observability](3_observability) | OTel Collector, New Relic export, pipeline telemetry, dashboards, SLOs, alerts |

Scope note: the Terraform is validated statically (fmt, validate, tflint, checkov in CI) and is not applied to a live AWS account. Observability runs live on a local kind cluster exporting to New Relic.
