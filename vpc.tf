module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "6.9.0"

  name = "${var.cluster_name}-vpc"
  cidr = local.vpc_cidr
  azs  = local.azs

  public_subnets  = local.public_subnet_cidrs
  private_subnets = local.private_subnet_cidrs

  public_subnet_names     = ["${var.cluster_name}-public-a", "${var.cluster_name}-public-b"]
  private_subnet_names    = ["${var.cluster_name}-private-a", "${var.cluster_name}-private-b"]
  map_public_ip_on_launch = false

  enable_dns_hostnames = true
  enable_dns_support   = true

  enable_nat_gateway = true
  single_nat_gateway = true

  manage_default_network_acl    = false
  manage_default_route_table    = false
  manage_default_security_group = false

  igw_tags = {
    Name = "${var.cluster_name}-igw"
  }

  public_subnet_tags = {
    "kubernetes.io/role/elb"                    = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }

  private_subnet_tags = {
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }

  nat_eip_tags = {
    Name = "${var.cluster_name}-nat-eip"
  }

  nat_gateway_tags = {
    Name = "${var.cluster_name}-nat-gw"
  }

  public_route_table_tags = {
    Name = "${var.cluster_name}-public-rt"
  }

  private_route_table_tags = {
    Name = "${var.cluster_name}-private-rt"
  }
}

# Keep existing VPC resources in state when switching ownership to the module.
moved {
  from = aws_vpc.eks_vpc
  to   = module.vpc.aws_vpc.this[0]
}

moved {
  from = aws_internet_gateway.igw
  to   = module.vpc.aws_internet_gateway.this[0]
}

moved {
  from = aws_subnet.public[0]
  to   = module.vpc.aws_subnet.public[0]
}

moved {
  from = aws_subnet.public[1]
  to   = module.vpc.aws_subnet.public[1]
}

moved {
  from = aws_subnet.private[0]
  to   = module.vpc.aws_subnet.private[0]
}

moved {
  from = aws_subnet.private[1]
  to   = module.vpc.aws_subnet.private[1]
}

moved {
  from = aws_eip.nat
  to   = module.vpc.aws_eip.nat[0]
}

moved {
  from = aws_nat_gateway.nat
  to   = module.vpc.aws_nat_gateway.this[0]
}

moved {
  from = aws_route_table.public_rt
  to   = module.vpc.aws_route_table.public[0]
}

moved {
  from = aws_route.public_internet
  to   = module.vpc.aws_route.public_internet_gateway[0]
}

moved {
  from = aws_route_table_association.public[0]
  to   = module.vpc.aws_route_table_association.public[0]
}

moved {
  from = aws_route_table_association.public[1]
  to   = module.vpc.aws_route_table_association.public[1]
}

moved {
  from = aws_route_table.private_rt
  to   = module.vpc.aws_route_table.private[0]
}

moved {
  from = aws_route.private_nat
  to   = module.vpc.aws_route.private_nat_gateway[0]
}

moved {
  from = aws_route_table_association.private[0]
  to   = module.vpc.aws_route_table_association.private[0]
}

moved {
  from = aws_route_table_association.private[1]
  to   = module.vpc.aws_route_table_association.private[1]
}

# S3 VPC Gateway Endpoint (free private routing for S3 & ECR image layers)
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = module.vpc.vpc_id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = module.vpc.private_route_table_ids

  tags = {
    Name = "${var.cluster_name}-s3-endpoint"
  }
}
