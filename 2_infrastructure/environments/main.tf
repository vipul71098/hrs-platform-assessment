# Composition: one platform per environment, its add-ons, and N tenants.
# The same code serves dev, uat and prod; only <env>/terraform.tfvars differs.
# Onboarding a team = adding one entry to var.tenants in that file.

# 1. AWS foundation: VPC, EKS, IAM for controllers, KMS, S3, RDS, GitHub OIDC.
module "aws_foundation" {
  source = "../modules/aws-foundation"

  name                         = "hrs-${var.environment}"
  vpc_cidr                     = var.vpc_cidr
  azs                          = var.azs
  single_nat_gateway           = var.single_nat_gateway
  kubernetes_version           = var.kubernetes_version
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs
  platform_admin_role_arn      = var.platform_admin_role_arn
  rds_instance_class           = var.rds_instance_class
  rds_multi_az                 = var.rds_multi_az
  rds_deletion_protection      = var.environment == "prod"
  tags                         = local.tags
}

# 2. Cluster-wide controllers and guardrails, shared by every tenant.
module "shared_cluster_services" {
  source = "../modules/shared-cluster-services"

  cluster_name             = module.aws_foundation.cluster_name
  region                   = var.region
  account_id               = module.aws_foundation.account_id
  vpc_id                   = module.aws_foundation.vpc_id
  karpenter_node_role_name = module.aws_foundation.karpenter_node_role_name
  karpenter_queue_name     = module.aws_foundation.karpenter_queue_name
  capacity_types           = var.karpenter_capacity_types
  cpu_limit                = var.karpenter_cpu_limit
}

# 3. One isolated slice per team. Waits for add-ons so CRDs
#    (AppProject, SecretStore) and admission policies exist first.
module "tenant" {
  source   = "../modules/tenant"
  for_each = var.tenants

  name               = each.key
  environment        = var.environment
  cost_center        = each.value.cost_center
  tier               = each.value.tier
  quota              = each.value.quota
  admin_role_arn     = each.value.admin_role_arn
  github_org         = var.github_org
  github_repos       = each.value.github_repos
  ecr_repositories   = each.value.ecr_repositories
  allow_ingress_from = each.value.allow_ingress_from
  gitops_repo_url    = var.gitops_repo_url

  cluster_name             = module.aws_foundation.cluster_name
  oidc_provider_arn        = module.aws_foundation.oidc_provider_arn
  oidc_provider            = module.aws_foundation.oidc_provider
  github_oidc_provider_arn = module.aws_foundation.github_oidc_provider_arn
  artifacts_bucket_arn     = module.aws_foundation.artifacts_bucket_arn
  data_kms_key_arn         = module.aws_foundation.data_kms_key_arn
  public_subnet_cidrs      = module.aws_foundation.public_subnet_cidrs
  database_subnet_cidrs    = module.aws_foundation.database_subnet_cidrs

  depends_on = [module.shared_cluster_services]
}
