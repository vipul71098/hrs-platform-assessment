# What operators and teams need after an apply.

output "cluster_name" {
  description = "EKS cluster name (aws eks update-kubeconfig --name <this>)."
  value       = module.aws_foundation.cluster_name
}

output "artifacts_bucket_arn" {
  description = "Shared artifacts bucket."
  value       = module.aws_foundation.artifacts_bucket_arn
}

output "rds_endpoint" {
  description = "Shared PostgreSQL endpoint."
  value       = module.aws_foundation.rds_endpoint
}

output "tenants" {
  description = "Per-tenant handover: namespace, CI role, workload role, ECR URLs, secrets path."
  value = {
    for name, t in module.tenant : name => {
      namespace           = t.namespace
      ci_role_arn         = t.ci_role_arn
      workload_role_arn   = t.workload_role_arn
      ecr_repository_urls = t.ecr_repository_urls
      secrets_path        = t.secrets_path
    }
  }
}
