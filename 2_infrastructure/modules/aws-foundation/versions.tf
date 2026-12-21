# Provider requirements. This module only creates AWS resources; everything
# inside Kubernetes lives in shared-cluster-services and tenant modules.
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}
