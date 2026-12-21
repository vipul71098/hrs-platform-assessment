# Values a team needs after onboarding (role ARNs for CI, ECR URLs, secrets path).

output "namespace" {
  description = "Tenant namespace."
  value       = kubernetes_namespace_v1.this.metadata[0].name
}

output "workload_role_arn" {
  description = "IRSA role for the tenant's workloads."
  value       = aws_iam_role.workload.arn
}

output "ci_role_arn" {
  description = "Role GitHub Actions assumes (set as AWS_CI_ROLE_ARN in the team's repos)."
  value       = aws_iam_role.ci.arn
}

output "ecr_repository_urls" {
  description = "ECR repository URLs keyed by repo name."
  value       = { for k, r in aws_ecr_repository.this : k => r.repository_url }
}

output "secrets_path" {
  description = "Secrets Manager prefix this tenant can read."
  value       = local.secrets_path
}
