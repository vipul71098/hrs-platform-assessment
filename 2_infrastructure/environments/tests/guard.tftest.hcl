# Tests for the wrong-environment guard (guard.tf) on the full dev root.
# Every provider is mocked; the caller identity is overridden per run and the
# recorded backend comes from tests/fixtures, so no AWS access is needed:
#   cd 2_infrastructure/environments && terraform init -backend=false && terraform test

# Realistic defaults where the provider validates values even in a plan.
mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111111111111", arn = "arn:aws:iam::111111111111:role/ci" }
  }
  mock_data "aws_region" {
    defaults = { region = "eu-central-1", name = "eu-central-1" }
  }
  mock_data "aws_iam_session_context" {
    defaults = { issuer_arn = "arn:aws:iam::111111111111:role/ci" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws", dns_suffix = "amazonaws.com" }
  }
}
mock_provider "kubernetes" {}
mock_provider "helm" {}
mock_provider "kubectl" {}
mock_provider "tls" {}
mock_provider "time" {}
mock_provider "null" {}
mock_provider "cloudinit" {}

# dev inputs (as in dev/terraform.tfvars), one tenant to keep the plan small.
variables {
  environment             = "dev"
  account_id              = "111111111111"
  vpc_cidr                = "10.10.0.0/16"
  single_nat_gateway      = true
  kubernetes_version      = "1.34"
  platform_admin_role_arn = "arn:aws:iam::111111111111:role/PlatformAdmin"
  rds_instance_class      = "db.t4g.medium"
  rds_multi_az            = false
  github_org              = "hrs-example"
  gitops_repo_url         = "https://github.com/hrs-example/platform-gitops"
  backend_state_file      = "tests/fixtures/backend-dev.json"
  tenants = {
    team-booking = {
      cost_center    = "cc-1001"
      admin_role_arn = "arn:aws:iam::111111111111:role/TeamBooking"
      github_repos   = ["booking-api"]
      quota          = { requests_cpu = "4", requests_memory = "16Gi", limits_memory = "24Gi", pods = 50 }
    }
  }
}

run "right_account_and_backend_passes" {
  command = plan

  override_data {
    target = data.aws_caller_identity.guard
    values = { account_id = "111111111111" }
  }

  assert {
    condition     = output.verified_account_id == "111111111111"
    error_message = "Guard should report the verified account."
  }
}

run "credentials_for_another_account_are_rejected" {
  command = plan

  override_data {
    target = data.aws_caller_identity.guard
    values = { account_id = "333333333333" } # e.g. prod credentials with dev tfvars
  }

  expect_failures = [data.aws_caller_identity.guard]
}

run "init_with_another_environments_backend_is_rejected" {
  command = plan

  variables {
    backend_state_file = "tests/fixtures/backend-prod.json" # init used prod/backend.hcl
  }

  override_data {
    target = data.aws_caller_identity.guard
    values = { account_id = "111111111111" }
  }

  expect_failures = [data.aws_caller_identity.guard]
}

run "no_initialised_backend_skips_the_backend_check" {
  command = plan

  variables {
    backend_state_file = "tests/fixtures/does-not-exist.json" # like CI validate with -backend=false
  }

  override_data {
    target = data.aws_caller_identity.guard
    values = { account_id = "111111111111" }
  }

  assert {
    condition     = local.initialised_backend == null
    error_message = "Without an initialised backend the check must be skipped, not fail."
  }
}
