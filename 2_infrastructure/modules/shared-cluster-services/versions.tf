# Provider requirements. Providers are configured in the root module
# (environments/providers.tf) against the cluster created by modules/aws-foundation.
terraform {
  required_version = ">= 1.10"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    # kubectl applies CRD-based manifests (NodePool, ClusterPolicy) without
    # needing the CRD at plan time, unlike kubernetes_manifest.
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 3.0"
    }
  }
}
