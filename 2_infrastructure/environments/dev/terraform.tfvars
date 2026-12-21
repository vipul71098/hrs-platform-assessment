# dev: cheapest settings. One NAT, single-AZ database, Spot only, small CPU cap.
# Account ID 111111111111 and org names are placeholders.

environment        = "dev"
account_id         = "111111111111"
vpc_cidr           = "10.10.0.0/16"
single_nat_gateway = true
kubernetes_version = "1.34"

platform_admin_role_arn = "arn:aws:iam::111111111111:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_PlatformAdmin_0000000000000000"

rds_instance_class = "db.t4g.medium"
rds_multi_az       = false

karpenter_capacity_types = ["spot"]
karpenter_cpu_limit      = 100

github_org      = "hrs-example"
gitops_repo_url = "https://github.com/hrs-example/platform-gitops"

# Smaller quotas than prod: dev runs one replica of everything.
tenants = {
  team-booking = {
    cost_center      = "cc-1001"
    admin_role_arn   = "arn:aws:iam::111111111111:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamBooking_0000000000000000"
    github_repos     = ["booking-api", "booking-worker"]
    ecr_repositories = ["booking-api", "booking-worker"]
    quota            = { requests_cpu = "4", requests_memory = "16Gi", limits_memory = "24Gi", pods = 50 }
  }

  team-search = {
    cost_center        = "cc-1002"
    admin_role_arn     = "arn:aws:iam::111111111111:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamSearch_0000000000000000"
    github_repos       = ["search-api"]
    ecr_repositories   = ["search-api"]
    allow_ingress_from = ["team-booking"]
    quota              = { requests_cpu = "4", requests_memory = "16Gi", limits_memory = "24Gi", pods = 50 }
  }

  team-payments = {
    cost_center      = "cc-2001"
    admin_role_arn   = "arn:aws:iam::111111111111:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamPayments_0000000000000000"
    github_repos     = ["payments-api"]
    ecr_repositories = ["payments-api"]
    quota            = { requests_cpu = "4", requests_memory = "16Gi", limits_memory = "24Gi", pods = 50 }
  }
}
