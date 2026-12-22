data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  availability_zones = slice(data.aws_availability_zones.available.names, 0, var.eks_availability_zone_count)
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.9"

  name = "${var.eks_cluster_name}-vpc"
  cidr = var.vpc_cidr

  azs = local.availability_zones
  # /24 private subnets for nodes and pods, /24 public subnets for NAT gateways.
  private_subnets = [for index, _ in local.availability_zones : cidrsubnet(var.vpc_cidr, 8, index + 1)]
  public_subnets  = [for index, _ in local.availability_zones : cidrsubnet(var.vpc_cidr, 8, index + 101)]

  enable_nat_gateway = true
  single_nat_gateway = true

  enable_dns_hostnames = true
  enable_dns_support   = true

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb"               = "1"
    "kubernetes.io/cluster/${var.eks_cluster_name}" = "shared"
  }

  public_subnet_tags = {
    "kubernetes.io/role/elb"                        = "1"
    "kubernetes.io/cluster/${var.eks_cluster_name}" = "shared"
  }
}
