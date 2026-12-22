# 1. Platform Design

A multi-tenant application platform on AWS for 20+ engineering teams (250+ engineers) that scales to 50+ teams without a redesign.

Contents: [Goals](#goals-and-assumptions) | [Architecture](#architecture) | [Multi-tenancy and security](#multi-tenancy-isolation-and-security-model) | [CI/CD](#cicd) | [Scalability](#scalability-20-to-50-teams) | [Cost](#cost-estimate-eu-central-1) | [Trade-offs](#key-design-trade-offs) | [DR](#disaster-recovery)

## Goals and assumptions

- Teams ship independently: a new team is onboarded with one pull request, a new service with no platform ticket.
- One team can't read, break or starve another team's workloads, data or pipelines.
- Platform team of 4 to 6 engineers. Managed services are preferred over self-run ones.
- Workloads are stateless containerised services, with state in RDS and S3. Region eu-central-1 (data residency: EU).
- Three environments, each its own AWS account, cluster and Terraform state: `dev` (cheapest), `uat` (prod-like topology for release testing) and `prod`. The same Terraform code with a tfvars file per environment.

## Architecture

![Architecture](diagrams/architecture.svg)

Source: [diagrams/architecture.mmd](diagrams/architecture.mmd) (Mermaid, rendered to SVG/PNG in the repo).

| Layer | Choice | Why |
|---|---|---|
| Network | VPC /16 across 3 AZs: public (ALB, NAT), private /19 per AZ (nodes, pods), isolated (RDS) | Pod IPs come from the VPC (VPC CNI); /19s leave room for 50+ teams |
| Compute | EKS, a small managed node group for system pods, Karpenter for everything else | Fast and cost-aware bin-packing; Graviton and Spot by default |
| Ingress | AWS Load Balancer Controller, one shared ALB per environment (IngressGroup), WAF | One ALB per team would cost about 50 x $20/month and fragment WAF rules |
| Delivery | GitHub Actions (CI) + Argo CD (CD, GitOps) | CI never holds cluster credentials; Git is the audit log |
| Data | RDS PostgreSQL Multi-AZ, one database and user per tenant; S3 bucket with a prefix per tenant; ECR repo per tenant | Shared instances keep cost flat; isolation is enforced by credentials and IAM |
| Policy | Pod Security Admission `restricted` + Kyverno | Guardrails enforced at admission, not by review |
| Secrets | AWS Secrets Manager + External Secrets Operator | No secrets in Git; per-tenant IAM path scoping |
| Observability | OTel Collector (agent DaemonSet + gateway) to New Relic over OTLP | Vendor-neutral instrumentation; see [3_observability](../3_observability) |

## Multi-tenancy isolation and security model

Model: a shared cluster with soft multi-tenancy, a namespace per team per environment, and defence in depth across seven layers. Teams that need hard isolation (PCI scope, noisy batch jobs) move up a tier without changing their manifests.

![Tenancy layers](diagrams/tenancy.svg)

| Layer | Control | Enforced by |
|---|---|---|
| 1. Identity | IAM Identity Center group to EKS access entry to `RoleBinding` in the team's namespaces only. No cluster-scoped rights. | EKS access entries, Kubernetes RBAC |
| 2. Admission | PSA `restricted` (non-root, no privilege escalation, dropped capabilities). Kyverno: images only from the tenant's own ECR prefix, no `hostPath`/`hostNetwork`, required `tenant` and `cost-center` labels, `latest` tags disallowed. | API server, Kyverno |
| 3. Resources | `ResourceQuota` (CPU, memory, pods, PVCs, LoadBalancer Services = 0), `LimitRange` defaults so unbounded pods can't starve neighbours | API server |
| 4. Network | `NetworkPolicy` default-deny ingress and egress; allow same namespace, ingress controller, kube-dns and the OTel collector. Cross-team calls need an explicit allow in both namespaces. RDS reachable only from node and pod security groups. | VPC CNI network policy agent, security groups |
| 5. Cloud | IRSA role per tenant: S3 `team-x/*` prefix, Secrets Manager `team-x/*` path, own KMS grant. CI role per tenant, trusted only for `repo:org/team-x-*`, can push only to ECR `team-x/*`. | IAM conditions, OIDC subject claims |
| 6. Delivery | Argo CD `AppProject` per tenant: allowed source repos, destination namespaces = own only, cluster-scoped kinds blocked | Argo CD |
| 7. Observability | Every span, metric and log carries `tenant`, set by the collector from namespace labels, not by the app (can't be spoofed). Dashboards and alerts are filtered per tenant. | OTel `k8sattributes` processor |

Isolation tiers:

| Tier | What changes | Use for |
|---|---|---|
| Standard (default) | Shared nodes, the controls above | Most teams |
| Dedicated nodes | Karpenter NodePool with taint `tenant=x` and a matching toleration and nodeSelector injected by Kyverno | Noisy, GPU or compliance-sensitive workloads |
| Dedicated cluster | Same Terraform modules, new cluster | Regulated scope, or a team over about 20% of capacity |

Platform security baseline:
- No public API endpoint in prod (private endpoint, access through SSO and VPN or a bastion via SSM). Secrets encrypted with a KMS envelope.
- IMDSv2 required, hop limit 1, so pods can't borrow the node role.
- All data encrypted at rest with KMS (EBS, RDS, S3, ECR, Secrets Manager); TLS in transit, `rds.force_ssl=1`.
- ECR scan on push plus immutable tags; Kyverno can require Cosign signatures (in audit mode first).
- CloudTrail, EKS audit logs and VPC flow logs go to a log archive bucket with Object Lock.
- Account-level controls come from the organisation landing zone, not this repo: GuardDuty (including EKS runtime monitoring), Security Hub, and SCPs (deny region drift, deny disabling CloudTrail or GuardDuty).
- Terraform checked in CI with tflint and checkov; no long-lived AWS keys anywhere (OIDC only).

## CI/CD

![CI/CD flow](diagrams/cicd.svg)

- CI (GitHub Actions, per team repo): test, lint, SAST, build, scan, push an image tagged with the git SHA. AWS access comes only from OIDC with a per-tenant role.
- CD (Argo CD): CI opens a PR to the GitOps repo to bump the tag. Dev auto-merges; uat promotes the same image after dev checks pass; prod needs approval from a CODEOWNERS member of the owning team. Argo syncs only inside the team's `AppProject`.
- Golden path: a reusable workflow (`org/.github/workflows/build.yml`) and a Helm chart template, so teams inherit scanning, SBOM and OTel instrumentation by default.
- The platform's own infrastructure goes through the same model: Terraform plans in PRs and applies on merge.

## Scalability (20 to 50+ teams)

| Concern | At 20 teams | Path to 50+ |
|---|---|---|
| Onboarding | A team is one entry in the `tenants` map (Terraform) and one folder in GitOps | Same PR, generated from a Backstage template; no platform-team work |
| Compute | Karpenter, Graviton, consolidation | Same; NodePool limits per tier stop runaway scale |
| IP space | /19 per AZ = 8k IPs per AZ | Enable prefix delegation, or add a secondary CIDR (100.64.0.0/16) for pods |
| API server | EKS scales the control plane automatically | Watch APF throttling; shard Argo CD application controllers |
| Blast radius | One prod cluster | Split into 2+ prod clusters by business domain at about 40 teams or about 1,500 nodes; modules already support N clusters |
| RDS | One Multi-AZ instance, about 20 DBs | Second instance per domain or Aurora; noisy tenants get their own instance |
| Platform team load | Self-service by default | Quotas raised through a PR with CODEOWNERS, not tickets |

Fixed costs (control plane, NAT, endpoints, ALB, WAF) stay roughly flat, so cost per engineer falls as teams join.

## Cost estimate (eu-central-1)

Monthly, USD, on-demand list prices as published at the time of writing; Savings Plans and Spot are applied in the optimised column. Verify with the [AWS Pricing Calculator](https://calculator.aws/) before committing budget.

Sizing assumptions for 20 teams: an average of 4 vCPU and 16 GiB requested per team in prod, plus platform components and 25% headroom, comes to about 110 vCPU, or 28 x `m7g.xlarge`. Dev and uat together are half that size, mostly Spot, and scaled down outside business hours.

| Item | Basis | On-demand | Optimised |
|---|---|---:|---:|
| EKS control plane x3 | $0.10/hr each (dev, uat, prod) | 220 | 220 |
| Prod compute | 28 x m7g.xlarge | 4,000 | 2,550 (1-yr Compute SP on 20 baseline nodes, Spot for 8 burst nodes) |
| Dev + uat compute | 14 x m7g.xlarge combined | 2,000 | 650 (Spot + off-hours scale-down) |
| EBS gp3 node volumes | 42 x 50 GB | 200 | 200 |
| NAT Gateway | 3 prod + 3 uat + 1 dev, about 2.5 TB processed | 365 | 295 (VPC endpoints take ECR/S3 traffic off NAT) |
| VPC interface endpoints | 6 endpoints x 3 AZ x 3 environments | 475 | 475 |
| ALB + WAF | 1 shared ALB per environment | 210 | 210 |
| RDS PostgreSQL | prod db.r7g.large Multi-AZ, uat db.t4g.large Multi-AZ, dev db.t4g.medium | 700 | 580 (1-yr RI on prod) |
| S3 + ECR | 1 TB artifacts, 500 GB images, lifecycle rules | 90 | 70 |
| Secrets Manager + KMS | 100 secrets, 9 keys | 60 | 60 |
| CloudWatch / CloudTrail / flow logs | Control plane logs, flow logs | 200 | 150 |
| New Relic | About 600 GB/month ingest, 100 GB free, about $0.40/GB; user seats excluded | 200 | 200 |
| Total (20 teams) | | about $8,700 | about $5,650 |
| Per engineer (250) | | about $35 | about $23 |
| Projection, 50 teams | compute x2.5, larger RDS, more ingest | about $18,500 | about $11,300 (about $18 per engineer) |

Cost controls built in:
- Graviton (m7g) by default: about 20% cheaper than equivalent x86.
- Karpenter consolidation and Spot for dev, uat and stateless prod burst; a mix of instance types to reduce Spot interruptions.
- Dev and uat scaled down 19:00 to 07:00 and at weekends (KEDA cron or a Karpenter NodePool `disruption` budget).
- VPC gateway endpoint for S3 (free) and interface endpoints for ECR and STS, so image pulls skip NAT data charges.
- ECR and S3 lifecycle rules (keep the last N images, move old artifacts to IA and then expire them).
- Showback: required `cost-center` labels plus EKS split cost allocation data in CUR, giving a monthly cost per team.
- Telemetry cost: the OTel gateway drops debug logs and tail-samples traces (keeps all errors and slow traces, 10% of the rest).

## Key design trade-offs

| Decision | Chosen | Alternative | Rationale |
|---|---|---|---|
| Orchestrator | EKS | ECS | Namespaces, RBAC, NetworkPolicy and the CNCF ecosystem (Argo, Kyverno, OTel) give native multi-tenancy primitives. ECS is simpler but has no namespace or quota model, so isolation would need an account per team. Cost: more platform expertise needed. |
| Tenancy | Shared cluster, namespace per team | Cluster or account per team | 50 clusters would mean 50 sets of upgrades and about $3.6k/month in control planes alone. Soft tenancy with seven layers is enough for internal teams; a dedicated tier covers the exceptions. |
| CD | Argo CD pull model | `kubectl apply` / Helm from CI | CI never holds cluster credentials; drift is detected and reverted; `AppProject` enforces tenant boundaries. |
| Policy engine | Kyverno | OPA Gatekeeper | Policies are YAML that teams can read; mutation support for injecting tolerations. Gatekeeper's Rego is more powerful but harder to maintain. |
| Database | Shared RDS, DB per tenant | RDS instance per tenant | About $380 vs about $7,500/month at 20 teams. Risks: noisy neighbour and shared maintenance windows; mitigated with Performance Insights per DB user and promotion to a dedicated instance. |
| Node scaling | Karpenter | Cluster Autoscaler + managed node groups | Faster, picks instance types per pod, consolidation saves 15 to 30%. |
| Network policy | VPC CNI native policies | Calico / Cilium | Built in, no extra CNI to run. Cilium would add L7 policy and Hubble, an upgrade path if needed. |
| IaC | Terraform | CloudFormation / CDK | Multi-provider (AWS, Kubernetes, Helm, New Relic) in one tool and one state model. |

## Disaster recovery

| Scenario | Mechanism | RPO | RTO |
|---|---|---|---|
| Node or pod loss | Replicas spread across AZs (topology spread constraints, PDBs) | 0 | seconds |
| AZ loss | 3-AZ subnets, NAT per AZ, RDS Multi-AZ failover, Karpenter relaunches in healthy AZs | 0 | under 5 min |
| Bad deploy | Argo CD rollback to the previous Git commit; Argo Rollouts canary for prod (optional) | 0 | minutes |
| Data corruption | RDS PITR (14 days), S3 versioning, AWS Backup vault with Vault Lock | 5 min | under 1 h |
| Cluster loss | Clusters are cattle: Terraform rebuild, then Argo CD resyncs every tenant from Git; Velero for the few PVs | 0 for stateless | about 1 h |
| Region loss | Cross-region RDS snapshot copy and S3 CRR to eu-west-1, ECR replication; Terraform is parameterised by region | under 1 h | 4 h (warm-standby data, cold compute) |

DR runbooks are tested twice a year with a game day in a recovery account, and the measured RTO is recorded.
