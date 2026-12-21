# Unit tests for the tenant module: the isolation guarantees a team relies on.
# All providers are mocked, so this needs no AWS account and no cluster:
#   cd 2_infrastructure/modules/tenant && terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "eu-central-1" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
}
mock_provider "kubernetes" {}
mock_provider "kubectl" {}

variables {
  name                     = "team-booking"
  environment              = "dev"
  cost_center              = "cc-booking"
  quota                    = { requests_cpu = "10", requests_memory = "20Gi", limits_memory = "40Gi", pods = 50 }
  admin_role_arn           = "arn:aws:iam::111111111111:role/team-booking-admins"
  github_org               = "hrs-example"
  github_repos             = ["booking-api"]
  gitops_repo_url          = "https://github.com/hrs-example/platform-gitops"
  cluster_name             = "hrs-dev"
  oidc_provider_arn        = "arn:aws:iam::111111111111:oidc-provider/oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLE"
  oidc_provider            = "oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLE"
  github_oidc_provider_arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com"
  artifacts_bucket_arn     = "arn:aws:s3:::hrs-dev-artifacts"
  data_kms_key_arn         = "arn:aws:kms:eu-central-1:111111111111:key/example"
  public_subnet_cidrs      = ["10.10.96.0/24"]
  database_subnet_cidrs    = ["10.10.100.0/24"]
}

run "namespace_is_labelled_and_pod_security_restricted" {
  command = plan

  assert {
    condition     = kubernetes_namespace_v1.this.metadata[0].labels["platform.hrs/tenant"] == "team-booking"
    error_message = "Namespace must carry the tenant label (observability derives tenant.id from it)."
  }
  assert {
    condition     = kubernetes_namespace_v1.this.metadata[0].labels["pod-security.kubernetes.io/enforce"] == "restricted"
    error_message = "Pod Security Admission must enforce 'restricted'."
  }
  assert {
    condition     = kubernetes_namespace_v1.this.metadata[0].labels["platform.hrs/tier"] == "standard"
    error_message = "Default tier must be standard."
  }
}

run "quota_blocks_load_balancers_and_node_ports" {
  command = plan

  assert {
    condition     = tostring(kubernetes_resource_quota_v1.this.spec[0].hard["services.loadbalancers"]) == "0"
    error_message = "Tenants must use the shared ALB, not their own load balancers."
  }
  assert {
    condition     = tostring(kubernetes_resource_quota_v1.this.spec[0].hard["services.nodeports"]) == "0"
    error_message = "NodePort services must be blocked."
  }
}

run "network_is_default_deny_and_metadata_endpoint_blocked" {
  command = plan

  assert {
    condition     = toset(kubernetes_network_policy_v1.default_deny.spec[0].policy_types) == toset(["Ingress", "Egress"])
    error_message = "default-deny must cover both directions."
  }
  assert {
    condition = anytrue(flatten([
      for e in kubernetes_network_policy_v1.to_platform.spec[0].egress : [
        for t in e.to : [for b in t.ip_block : contains(b.except == null ? [] : b.except, "169.254.169.254/32")]
      ]
    ]))
    error_message = "Egress to the internet must exclude the instance metadata endpoint."
  }
  assert {
    condition     = length(kubernetes_network_policy_v1.from_tenants) == 0
    error_message = "Cross-tenant ingress must be off unless explicitly requested."
  }
}

run "cross_tenant_ingress_is_explicit_opt_in" {
  command = plan

  variables {
    allow_ingress_from = ["team-search"]
  }

  assert {
    condition     = length(kubernetes_network_policy_v1.from_tenants) == 1
    error_message = "allow_ingress_from must create the opt-in policy."
  }
}

run "workload_role_reaches_only_own_s3_prefix_and_secrets" {
  command = plan

  assert {
    condition     = contains(tolist(data.aws_iam_policy_document.workload.statement[0].resources), "arn:aws:s3:::hrs-dev-artifacts/team-booking/*")
    error_message = "Object access must be limited to the tenant's own prefix."
  }
  assert {
    condition     = contains(tolist(data.aws_iam_policy_document.workload.statement[2].resources), "arn:aws:secretsmanager:eu-central-1:111111111111:secret:tenants/dev/team-booking/*")
    error_message = "Secrets access must be limited to the tenant's own path."
  }
}

run "dev_ci_role_trusts_any_ref_of_own_repos" {
  command = plan

  assert {
    condition     = local.ci_subjects == ["repo:hrs-example/booking-api:*"]
    error_message = "Dev CI trust must be scoped to the tenant's repos."
  }
}

run "prod_ci_role_trusts_only_the_prod_environment" {
  command = plan

  variables {
    environment = "prod"
  }

  assert {
    condition     = local.ci_subjects == ["repo:hrs-example/booking-api:environment:prod"]
    error_message = "Prod CI must only be assumable from the GitHub 'prod' environment (required reviewers)."
  }
}

run "dedicated_tier_is_labelled" {
  command = plan

  variables {
    tier = "dedicated"
  }

  assert {
    condition     = kubernetes_namespace_v1.this.metadata[0].labels["platform.hrs/tier"] == "dedicated"
    error_message = "Dedicated tier label drives the Kyverno node-pool mutation."
  }
}

run "rejects_invalid_tenant_name" {
  command = plan

  variables {
    name = "Team_Booking"
  }

  expect_failures = [var.name]
}

run "rejects_unknown_tier" {
  command = plan

  variables {
    tier = "gold"
  }

  expect_failures = [var.tier]
}
