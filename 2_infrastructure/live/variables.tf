# Root inputs. Values per environment live in envs/<env>/terraform.tfvars.

variable "environment" {
  description = "Environment name. Must match the envs/<env> folder used for backend and tfvars."
  type        = string

  validation {
    condition     = contains(["dev", "uat", "prod"], var.environment)
    error_message = "environment must be dev, uat or prod."
  }
}

variable "account_id" {
  description = "AWS account this environment lives in. Plans fail if the credentials point anywhere else (see guard.tf)."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be a 12-digit AWS account ID."
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "eu-central-1"
}

variable "vpc_cidr" {
  description = "VPC CIDR."
  type        = string
}

variable "azs" {
  description = "Three availability zones."
  type        = list(string)
  default     = ["eu-central-1a", "eu-central-1b", "eu-central-1c"]
}

variable "single_nat_gateway" {
  description = "Share one NAT gateway (dev cost saving)."
  type        = bool
  default     = false
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version."
  type        = string
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to the public EKS endpoint; empty = private only."
  type        = list(string)
  default     = []
}

variable "platform_admin_role_arn" {
  description = "SSO role of the platform team (cluster admin)."
  type        = string
}

variable "rds_instance_class" {
  description = "Shared PostgreSQL instance class."
  type        = string
}

variable "rds_multi_az" {
  description = "Multi-AZ shared database."
  type        = bool
  default     = true
}

variable "karpenter_capacity_types" {
  description = "Capacity types for the general NodePool."
  type        = list(string)
  default     = ["spot", "on-demand"]
}

variable "karpenter_cpu_limit" {
  description = "Max vCPU Karpenter may provision."
  type        = number
  default     = 400
}

variable "github_org" {
  description = "GitHub organisation that owns tenant repos."
  type        = string
}

variable "gitops_repo_url" {
  description = "GitOps repository URL Argo CD reads tenant manifests from."
  type        = string
}

# The tenant catalogue. Optional fields carry sensible defaults so a new team
# entry is 4-5 lines.
variable "tenants" {
  description = "Map of tenant name => settings."
  type = map(object({
    cost_center        = string
    admin_role_arn     = string
    github_repos       = list(string)
    ecr_repositories   = optional(list(string), ["app"])
    tier               = optional(string, "standard")
    allow_ingress_from = optional(list(string), [])
    quota = optional(object({
      requests_cpu    = string
      requests_memory = string
      limits_memory   = string
      pods            = number
      }), {
      requests_cpu    = "8"
      requests_memory = "32Gi"
      limits_memory   = "48Gi"
      pods            = 100
    })
  }))
}
