# 2. Infrastructure as Code

Terraform for the platform in [1_platform_design](../1_platform_design): VPC, EKS, multi-tenant namespaces, CI/CD plumbing, storage, IAM/RBAC and network policy. Targets AWS `eu-central-1`.

Scope: this code is validated statically (`fmt`, `validate`, `tflint`, `checkov`) and unit-tested with mocked providers (`terraform test`) in [CI](../.github/workflows/terraform.yml). It has not been applied to a live account; account IDs, SSO role ARNs and the GitHub org in the tfvars are placeholders.

## Layout

```
2_infrastructure/
├─ environments/                  the root you run terraform in (shared code, written once)
│  ├─ main.tf                     aws-foundation -> shared-cluster-services -> tenant (one per team)
│  ├─ guard.tf                    stops a plan on wrong AWS account or wrong backend init
│  ├─ dev/                        backend.hcl (state: platform/dev/terraform.tfstate) + terraform.tfvars
│  ├─ uat/                        backend.hcl (state: platform/uat/terraform.tfstate) + terraform.tfvars
│  └─ prod/                       backend.hcl (state: platform/prod/terraform.tfstate) + terraform.tfvars
├─ modules/                       reusable building blocks
│  ├─ aws-foundation/             AWS resources: VPC, endpoints, EKS, Karpenter IAM, KMS, S3, RDS, GitHub OIDC
│  ├─ shared-cluster-services/    installed once per cluster: Karpenter, AWS LB Controller, Argo CD, Kyverno, External Secrets
│  │  └─ policies/                Kyverno ClusterPolicies (registry, tags, dedicated tier)
│  └─ tenant/                     one team: namespace, quota, network policies, RBAC, IRSA, ECR, CI role, Argo CD project
├─ sample-cicd-pipeline/
│  └─ tenant-app-ci.yml           GitHub Actions pipeline a team copies into its app repo
└─ gitops-demo/                   live Argo CD demo on the local kind cluster: sync, self-heal, AppProject guardrails
```

Why three modules: AWS resources (`aws-foundation`) must exist before the Kubernetes and Helm providers can connect, cluster-wide controllers (`shared-cluster-services`) are installed once, and `tenant` is stamped out per team. Providers are configured only in `environments/`.

## Requirement map

| Requirement | Where |
|---|---|
| VPC with container orchestration | `modules/aws-foundation/network.tf`, `eks.tf` |
| Multi-tenant namespaces with isolation | `modules/tenant/kubernetes.tf`, `network_policies.tf` |
| Sample CI/CD pipeline infrastructure | GitHub OIDC (`aws-foundation/cicd.tf`), per-tenant ECR + CI role (`tenant/iam.tf`), Argo CD + AppProject (`shared-cluster-services`, `tenant/gitops.tf`), pipeline (`sample-cicd-pipeline/`) |
| Storage (RDS, S3/artifacts) | `modules/aws-foundation/storage.tf` |
| RBAC and IAM roles | EKS access entries + RoleBinding (`tenant/kubernetes.tf`), IRSA/CI roles (`tenant/iam.tf`), Pod Identity for controllers (`aws-foundation/eks.tf`) |
| Network policies and security groups | `tenant/network_policies.tf`, RDS SG and VPC endpoint SG (`aws-foundation/`) |

## Setup and deployment

Prerequisites: Terraform >= 1.10, AWS CLI v2, kubectl, an S3 bucket for state, and credentials for a role that can create IAM, VPC and EKS resources (in CI: GitHub OIDC, no keys).

### Environments

| | dev | uat | prod |
|---|---|---|---|
| Purpose | Daily development, cheapest | Release testing, prod-like topology | Live traffic |
| VPC | 10.10.0.0/16 | 10.20.0.0/16 | 10.30.0.0/16 |
| NAT | 1 shared | 1 per AZ | 1 per AZ |
| RDS | db.t4g.medium, single-AZ | db.t4g.large, Multi-AZ | db.r7g.large, Multi-AZ, deletion protection |
| Karpenter | Spot only, 100 vCPU cap | Spot + On-Demand, 200 vCPU | Spot + On-Demand, 400 vCPU |
| Tenant quotas | Reduced | Default | Default or raised per team |
| CI trust | Any ref of the team's repos | Any ref | GitHub `prod` environment only (required reviewers) |
| State | `platform/dev/terraform.tfstate` | `platform/uat/terraform.tfstate` | `platform/prod/terraform.tfstate` |

Each environment is meant to live in its own AWS account (placeholder IDs 1111..., 2222..., 3333...), so state, IAM and quotas are separated too. Changes are promoted dev, then uat, then prod by applying the same commit with each environment's files.

### Deploy one environment

`ENV` is `dev`, `uat` or `prod`. `-reconfigure` makes sure the working directory points at that environment's state and never the previous one.

```bash
cd 2_infrastructure/environments
ENV=uat

# 1. Point at this environment's state file
terraform init -reconfigure -backend-config=$ENV/backend.hcl

# 2. Review
terraform plan -var-file=$ENV/terraform.tfvars -out=$ENV.tfplan

# 3. Apply
terraform apply $ENV.tfplan

# 4. Connect
aws eks update-kubeconfig --name hrs-$ENV --region eu-central-1
kubectl get nodepools,clusterpolicies,appprojects -A
```

First apply on an empty account: the Kubernetes/Helm providers need the cluster endpoint, so create the AWS layer first, then the rest:

```bash
terraform apply -var-file=$ENV/terraform.tfvars -target=module.aws_foundation
terraform apply -var-file=$ENV/terraform.tfvars
```

Local static checks (what CI runs):

```bash
terraform fmt -recursive -check
for d in modules/aws-foundation modules/shared-cluster-services modules/tenant environments; do
  terraform -chdir=$d init -backend=false && terraform -chdir=$d validate
done
# unit tests, providers mocked: tenant isolation (10 runs) and the env guard (4 runs)
terraform -chdir=modules/tenant test && terraform -chdir=environments test
tflint --init && tflint --recursive
checkov -d . --config-file .checkov.yaml
```

## Onboarding a team

Add one entry to `environments/<env>/terraform.tfvars` (dev first, then uat and prod) and open a PR:

```hcl
team-loyalty = {
  cost_center    = "cc-3001"
  admin_role_arn = "arn:aws:iam::111111111111:role/.../AWSReservedSSO_TeamLoyalty_..."
  github_repos   = ["loyalty-api"]
}
```

The apply creates the namespace with quota, limits and default-deny network policies; the team's RBAC; IRSA and CI roles; ECR repos; a Secrets Manager path; and the Argo CD project plus a root Application that syncs `tenants/<env>/team-loyalty/` from the GitOps repo. `terraform output tenants` returns the values the team puts in its repo settings.

## Design decisions

| Decision | Reason |
|---|---|
| Community modules for VPC and EKS (`terraform-aws-modules`) | Battle-tested, widely reviewed; our code focuses on tenancy, not re-implementing subnets |
| Access entries (`authentication_mode = "API"`) instead of `aws-auth` | IAM-to-Kubernetes mapping managed by the EKS API, no fragile ConfigMap edits |
| IRSA for tenant workloads, Pod Identity for platform controllers | IRSA conditions (`sub = system:serviceaccount:<ns>:*`) give a hard namespace-to-role boundary per tenant; Pod Identity is simpler for a fixed set of controllers |
| `alekc/kubectl` for CRD objects | `kubernetes_manifest` needs CRDs at plan time, which breaks a single apply on a new cluster |
| One S3 bucket, prefix per tenant | Bucket count limits and one lifecycle/encryption policy; IAM prefix conditions isolate tenants |
| One RDS instance, DB per tenant | About 20x cheaper than an instance each; promote noisy tenants to their own instance |
| Shared root + `<env>/` folders (dev, uat, prod) | One copy of the wiring code, no drift between environments; each environment has its own tfvars and its own state file, so an apply can only touch one environment |
| S3 native locking (`use_lockfile`) | No DynamoDB table to manage (Terraform >= 1.10) |

## Security best practices implemented

- No long-lived credentials: GitHub OIDC for CI, IRSA/Pod Identity for pods, SSO roles for humans.
- Least privilege: tenant roles are scoped to their S3 prefix, secrets path, ECR repos and KMS via-service; CI roles cannot touch the cluster; prod CI requires a GitHub `prod` environment.
- Private by default: private EKS endpoint, nodes and pods in private subnets, RDS in isolated subnets, VPC endpoints for AWS APIs.
- Encryption: KMS for Kubernetes secrets, EBS, RDS, Performance Insights, S3, ECR and Secrets Manager; TLS-only S3 policy; `rds.force_ssl`.
- Hardened nodes: IMDSv2 with hop limit 1, SSM instead of SSH, AL2023 AMIs recycled every 30 days.
- Admission control: Pod Security `restricted`, Kyverno registry and tag policies, quotas forbid LoadBalancer/NodePort services.
- Network: default-deny NetworkPolicies, metadata endpoint blocked, explicit cross-tenant allow list.
- Audit: EKS API/audit logs, VPC flow logs, RDS logs to CloudWatch; immutable image tags with scan on push.
- Guardrails tenants cannot edit: quotas, network policies and RBAC are outside the `edit` role and blacklisted in their Argo CD AppProject.
