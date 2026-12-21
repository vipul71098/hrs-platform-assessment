# Root module: Terraform and provider versions, and the remote state backend.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 3.0"
    }
  }

  # S3 state with native locking (use_lockfile, no DynamoDB table needed).
  # Each environment has its own state file; bucket/key come from envs/<env>/backend.hcl:
  #   terraform init -reconfigure -backend-config=envs/uat/backend.hcl
  backend "s3" {}
}
