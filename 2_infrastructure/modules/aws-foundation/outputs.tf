# Values the root module wires into the shared-cluster-services and tenant modules
# and into the Kubernetes/Helm provider configuration.

output "region" {
  description = "AWS region the platform runs in."
  value       = data.aws_region.current.region
}

output "account_id" {
  description = "AWS account ID."
  value       = data.aws_caller_identity.current.account_id
}

output "vpc_id" {
  description = "VPC ID."
  value       = module.vpc.vpc_id
}

output "public_subnet_cidrs" {
  description = "Public subnet CIDRs (ALB source range for tenant ingress policies)."
  value       = module.vpc.public_subnets_cidr_blocks
}

output "database_subnet_cidrs" {
  description = "Database subnet CIDRs (allowed egress for tenant network policies)."
  value       = module.vpc.database_subnets_cidr_blocks
}

output "cluster_name" {
  description = "EKS cluster name."
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS API endpoint."
  value       = module.eks.cluster_endpoint
}

output "cluster_certificate_authority_data" {
  description = "Base64 cluster CA."
  value       = module.eks.cluster_certificate_authority_data
}

output "oidc_provider_arn" {
  description = "Cluster OIDC provider ARN, for IRSA trust policies."
  value       = module.eks.oidc_provider_arn
}

output "oidc_provider" {
  description = "Cluster OIDC issuer without https://, for IRSA conditions."
  value       = module.eks.oidc_provider
}

output "karpenter_node_role_name" {
  description = "IAM role name Karpenter nodes use (referenced by EC2NodeClass)."
  value       = module.karpenter.node_iam_role_name
}

output "karpenter_queue_name" {
  description = "SQS queue for Spot interruption and rebalance events."
  value       = module.karpenter.queue_name
}

output "artifacts_bucket_arn" {
  description = "Shared artifacts bucket ARN."
  value       = aws_s3_bucket.artifacts.arn
}

output "data_kms_key_arn" {
  description = "KMS key for platform data."
  value       = aws_kms_key.data.arn
}

output "rds_endpoint" {
  description = "Shared PostgreSQL endpoint."
  value       = aws_db_instance.shared.address
}

output "rds_master_secret_arn" {
  description = "Secrets Manager ARN of the RDS master credentials (managed by RDS)."
  value       = aws_db_instance.shared.master_user_secret[0].secret_arn
}

output "github_oidc_provider_arn" {
  description = "GitHub Actions OIDC provider ARN."
  value       = aws_iam_openid_connect_provider.github.arn
}
