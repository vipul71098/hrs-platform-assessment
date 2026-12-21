# uat: prod-like topology (NAT per AZ, Multi-AZ DB, dedicated tier) at smaller
# size, so releases are tested against the same failure modes as prod.
# Account ID 222222222222 and org names are placeholders.

environment        = "uat"
account_id         = "222222222222"
vpc_cidr           = "10.20.0.0/16"
single_nat_gateway = false
kubernetes_version = "1.34"

platform_admin_role_arn = "arn:aws:iam::222222222222:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_PlatformAdmin_0000000000000000"

rds_instance_class = "db.t4g.large"
rds_multi_az       = true

karpenter_capacity_types = ["spot", "on-demand"]
karpenter_cpu_limit      = 200

github_org      = "hrs-example"
gitops_repo_url = "https://github.com/hrs-example/platform-gitops"

tenants = {
  team-booking = {
    cost_center      = "cc-1001"
    admin_role_arn   = "arn:aws:iam::222222222222:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamBooking_0000000000000000"
    github_repos     = ["booking-api", "booking-worker"]
    ecr_repositories = ["booking-api", "booking-worker"]
  }

  team-search = {
    cost_center        = "cc-1002"
    admin_role_arn     = "arn:aws:iam::222222222222:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamSearch_0000000000000000"
    github_repos       = ["search-api"]
    ecr_repositories   = ["search-api"]
    allow_ingress_from = ["team-booking"]
  }

  team-payments = {
    cost_center      = "cc-2001"
    admin_role_arn   = "arn:aws:iam::222222222222:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamPayments_0000000000000000"
    github_repos     = ["payments-api"]
    ecr_repositories = ["payments-api"]
    tier             = "dedicated" # same tier as prod so scheduling is tested
  }
}
