# Inputs for the shared platform: network, EKS cluster and shared database.
# Environment differences (dev, uat, prod) are expressed only through these.

variable "name" {
  description = "Platform name, used as prefix for every resource (e.g. hrs-prod)."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR. A /16 gives three /19 private subnets for pods plus room to grow."
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = tonumber(split("/", var.vpc_cidr)[1]) <= 16
    error_message = "Use a /16 or larger: pods take VPC IPs (VPC CNI)."
  }
}

variable "azs" {
  description = "Exactly three availability zones."
  type        = list(string)

  validation {
    condition     = length(var.azs) == 3
    error_message = "The subnet layout assumes three AZs."
  }
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway (cheap, dev) instead of one per AZ (HA, prod)."
  type        = bool
  default     = false
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version."
  type        = string
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint. Empty list = private endpoint only."
  type        = list(string)
  default     = []
}

variable "platform_admin_role_arn" {
  description = "IAM role (SSO permission set) granted cluster-admin for the platform team."
  type        = string
}

variable "system_node_instance_types" {
  description = "Instance types for the small managed node group that runs Karpenter and core add-ons."
  type        = list(string)
  default     = ["m7g.large"]
}

variable "rds_instance_class" {
  description = "Shared PostgreSQL instance class."
  type        = string
}

variable "rds_multi_az" {
  description = "Multi-AZ standby for the shared database."
  type        = bool
  default     = true
}

variable "rds_deletion_protection" {
  description = "Block deletion of the shared database."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Extra tags for resources created by community modules (provider default_tags cover the rest)."
  type        = map(string)
  default     = {}
}
