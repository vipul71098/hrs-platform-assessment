# Inputs for cluster-wide add-ons: cluster wiring, Karpenter limits and
# pinned chart versions.

variable "cluster_name" {
  description = "EKS cluster name."
  type        = string
}

variable "region" {
  description = "AWS region."
  type        = string
}

variable "account_id" {
  description = "AWS account ID (builds the allowed ECR registry for image policy)."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID for the AWS Load Balancer Controller."
  type        = string
}

variable "karpenter_node_role_name" {
  description = "IAM role for Karpenter-launched nodes."
  type        = string
}

variable "karpenter_queue_name" {
  description = "SQS interruption queue."
  type        = string
}

variable "capacity_types" {
  description = "Karpenter capacity types for the general NodePool. Spot first where allowed."
  type        = list(string)
  default     = ["spot", "on-demand"]

  validation {
    condition     = alltrue([for c in var.capacity_types : contains(["spot", "on-demand"], c)])
    error_message = "Allowed values: spot, on-demand."
  }
}

variable "cpu_limit" {
  description = "Hard cap on total vCPU Karpenter may provision (cost guardrail)."
  type        = number
  default     = 400
}

variable "chart_versions" {
  description = "Pinned Helm chart versions. Bump through a PR, never float."
  type = object({
    karpenter        = string
    aws_lbc          = string
    argo_cd          = string
    kyverno          = string
    external_secrets = string
  })
  default = {
    karpenter        = "1.15.5"
    aws_lbc          = "3.8.0"
    argo_cd          = "10.20.12"
    kyverno          = "3.10.0"
    external_secrets = "3.0.0"
  }
}
