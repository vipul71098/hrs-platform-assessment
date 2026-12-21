# Provider configuration lives only in the root module (child modules inherit it).
# The Kubernetes-facing providers authenticate to the cluster created by
# module.aws_foundation with short-lived tokens from `aws eks get-token`.

locals {
  # Applied to every AWS resource via default_tags: drives cost allocation.
  tags = {
    Project     = "hrs-platform"
    Environment = var.environment
    ManagedBy   = "terraform"
    Repository  = "hrs-platform-assessment"
  }

  cluster_auth = {
    host                   = module.aws_foundation.cluster_endpoint
    cluster_ca_certificate = base64decode(module.aws_foundation.cluster_certificate_authority_data)
    exec_args              = ["eks", "get-token", "--cluster-name", module.aws_foundation.cluster_name, "--region", var.region]
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = local.tags
  }
}

provider "kubernetes" {
  host                   = local.cluster_auth.host
  cluster_ca_certificate = local.cluster_auth.cluster_ca_certificate

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = local.cluster_auth.exec_args
  }
}

provider "helm" {
  kubernetes = {
    host                   = local.cluster_auth.host
    cluster_ca_certificate = local.cluster_auth.cluster_ca_certificate
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = local.cluster_auth.exec_args
    }
  }
}

provider "kubectl" {
  host                   = local.cluster_auth.host
  cluster_ca_certificate = local.cluster_auth.cluster_ca_certificate
  load_config_file       = false

  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = local.cluster_auth.exec_args
  }
}
