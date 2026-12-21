# Network: one VPC across 3 AZs with public, private and isolated database
# subnets, NAT for outbound traffic, flow logs, and VPC endpoints.
#
# Subnet layout for a /16 (example 10.0.0.0/16):
#   private  /19 x3  10.0.0.0  - 10.0.95.255   nodes + pods (8k IPs per AZ)
#   public   /24 x3  10.0.96.0 - 10.0.98.255   ALB, NAT
#   database /24 x3  10.0.100.0 - 10.0.102.255 RDS only, no route to internet
#   10.0.128.0/17 left free for growth (e.g. a second cluster).
locals {
  private_subnets  = [for i in range(3) : cidrsubnet(var.vpc_cidr, 3, i)]
  public_subnets   = [for i in range(3) : cidrsubnet(var.vpc_cidr, 8, 96 + i)]
  database_subnets = [for i in range(3) : cidrsubnet(var.vpc_cidr, 8, 100 + i)]
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.9"

  name = var.name
  cidr = var.vpc_cidr
  azs  = var.azs

  private_subnets  = local.private_subnets
  public_subnets   = local.public_subnets
  database_subnets = local.database_subnets

  create_database_subnet_group       = true
  create_database_subnet_route_table = true # isolated: no NAT route

  enable_nat_gateway     = true
  single_nat_gateway     = var.single_nat_gateway
  one_nat_gateway_per_az = !var.single_nat_gateway

  enable_dns_hostnames = true
  enable_dns_support   = true

  # Lock down the default SG so nothing lands in it by accident.
  manage_default_security_group = true

  enable_flow_log                                 = true
  create_flow_log_cloudwatch_log_group            = true
  create_flow_log_cloudwatch_iam_role             = true
  flow_log_max_aggregation_interval               = 60
  flow_log_cloudwatch_log_group_retention_in_days = 90

  public_subnet_tags = {
    "kubernetes.io/role/elb" = 1
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = 1
    "karpenter.sh/discovery"          = var.name
  }

  tags = var.tags
}

# Keep AWS API and image-pull traffic off the NAT gateways: cheaper and private.
module "vpc_endpoints" {
  source  = "terraform-aws-modules/vpc/aws//modules/vpc-endpoints"
  version = "~> 6.9"

  vpc_id     = module.vpc.vpc_id
  subnet_ids = module.vpc.private_subnets

  create_security_group      = true
  security_group_name_prefix = "${var.name}-vpce-"
  security_group_description = "HTTPS from inside the VPC to interface endpoints"
  security_group_rules = {
    ingress_https = {
      description = "HTTPS from VPC"
      cidr_blocks = [module.vpc.vpc_cidr_block]
    }
  }

  endpoints = merge(
    {
      s3 = {
        service         = "s3"
        service_type    = "Gateway"
        route_table_ids = module.vpc.private_route_table_ids
        tags            = { Name = "${var.name}-s3" }
      }
    },
    { for svc in ["ecr.api", "ecr.dkr", "sts", "secretsmanager", "logs", "ec2"] :
      replace(svc, ".", "_") => {
        service             = svc
        private_dns_enabled = true
        tags                = { Name = "${var.name}-${svc}" }
      }
    }
  )

  tags = var.tags
}
