# Inputs for one tenant (team). The first block is what a team asks for in
# its tfvars entry; the second is platform wiring passed by the root module.

variable "name" {
  description = "Tenant (team) name. Becomes the namespace, ECR prefix, S3 prefix and secrets path."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}[a-z0-9]$", var.name))
    error_message = "Lowercase DNS label, 3-32 chars."
  }
}

variable "environment" {
  description = "Environment name (dev, uat, prod)."
  type        = string
}

variable "cost_center" {
  description = "Cost center label used for showback."
  type        = string
}

variable "tier" {
  description = "Isolation tier: standard (shared nodes) or dedicated (own tainted nodes)."
  type        = string
  default     = "standard"

  validation {
    condition     = contains(["standard", "dedicated"], var.tier)
    error_message = "tier must be standard or dedicated."
  }
}

variable "quota" {
  description = "Namespace ResourceQuota."
  type = object({
    requests_cpu    = string
    requests_memory = string
    limits_memory   = string
    pods            = number
  })
}

variable "admin_role_arn" {
  description = "IAM role (SSO permission set) of the team. Gets edit rights in its namespace only."
  type        = string
}

variable "github_org" {
  description = "GitHub organisation."
  type        = string
}

variable "github_repos" {
  description = "Repos whose Actions workflows may push this tenant's images."
  type        = list(string)
}

variable "ecr_repositories" {
  description = "ECR repositories to create under <tenant>/."
  type        = list(string)
  default     = ["app"]
}

variable "allow_ingress_from" {
  description = "Other tenant namespaces allowed to call this tenant's pods (east-west, explicit opt-in)."
  type        = list(string)
  default     = []
}

variable "gitops_repo_url" {
  description = "GitOps repository Argo CD pulls tenant manifests from."
  type        = string
}

# --- Platform wiring (from modules/aws-foundation) ---

variable "cluster_name" {
  description = "EKS cluster name."
  type        = string
}

variable "oidc_provider_arn" {
  description = "Cluster OIDC provider ARN (IRSA)."
  type        = string
}

variable "oidc_provider" {
  description = "Cluster OIDC issuer without https:// (IRSA conditions)."
  type        = string
}

variable "github_oidc_provider_arn" {
  description = "GitHub Actions OIDC provider ARN."
  type        = string
}

variable "artifacts_bucket_arn" {
  description = "Shared artifacts bucket ARN."
  type        = string
}

variable "data_kms_key_arn" {
  description = "Platform data KMS key ARN."
  type        = string
}

variable "public_subnet_cidrs" {
  description = "ALB subnets: source of north-south traffic."
  type        = list(string)
}

variable "database_subnet_cidrs" {
  description = "RDS subnets: allowed egress on 5432."
  type        = list(string)
}

variable "observability_namespace" {
  description = "Namespace of the OpenTelemetry collector (allowed egress for telemetry)."
  type        = string
  default     = "observability"
}
