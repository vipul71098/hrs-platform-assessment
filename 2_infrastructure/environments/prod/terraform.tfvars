# prod: full HA. NAT per AZ, Multi-AZ DB with deletion protection, Spot +
# On-Demand, CI gated by a GitHub "prod" environment.
# Account ID 333333333333 and org names are placeholders.

environment        = "prod"
account_id         = "333333333333"
vpc_cidr           = "10.30.0.0/16"
single_nat_gateway = false # NAT per AZ: an AZ outage does not cut egress
kubernetes_version = "1.34"

platform_admin_role_arn = "arn:aws:iam::333333333333:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_PlatformAdmin_0000000000000000"

rds_instance_class = "db.r7g.large"
rds_multi_az       = true

karpenter_capacity_types = ["spot", "on-demand"]
karpenter_cpu_limit      = 400

github_org      = "hrs-example"
gitops_repo_url = "https://github.com/hrs-example/platform-gitops"

# Three sample teams. Scaling 20 -> 50 teams = adding entries here.
tenants = {
  team-booking = {
    cost_center      = "cc-1001"
    admin_role_arn   = "arn:aws:iam::333333333333:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamBooking_0000000000000000"
    github_repos     = ["booking-api", "booking-worker"]
    ecr_repositories = ["booking-api", "booking-worker"]
  }

  team-search = {
    cost_center        = "cc-1002"
    admin_role_arn     = "arn:aws:iam::333333333333:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamSearch_0000000000000000"
    github_repos       = ["search-api"]
    ecr_repositories   = ["search-api"]
    allow_ingress_from = ["team-booking"] # booking calls search
    quota = {
      requests_cpu    = "16"
      requests_memory = "64Gi"
      limits_memory   = "96Gi"
      pods            = 200
    }
  }

  team-payments = {
    cost_center      = "cc-2001"
    admin_role_arn   = "arn:aws:iam::333333333333:role/aws-reserved/sso.amazonaws.com/eu-central-1/AWSReservedSSO_TeamPayments_0000000000000000"
    github_repos     = ["payments-api"]
    ecr_repositories = ["payments-api"]
    tier             = "dedicated" # PCI scope: own nodes
  }
}
