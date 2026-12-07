# ---------- Custom VPC: 3 subnet tiers across 2 availability zones ----------
#
#   public  (10.0.0.0/24, 10.0.1.0/24)   load balancer + NAT gateway; route to the internet gateway
#   app     (10.0.10.0/24, 10.0.11.0/24) the k3s server; no public IP; outbound only through the NAT gateway
#   data    (3 x /25 inside 10.0.20.0/23, 3 AZs) RDS; no route to the internet at all
#
# The NetworkPolicy in k8s/base/networkpolicies.yaml allows the backend to reach 10.0.20.0/23 (the two data subnets).

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 3)
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # RDS and the ALB are reached by DNS name
  tags                 = { Name = "novabank-lab" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "novabank-lab" }
}

resource "aws_subnet" "public" {
  count             = 2 # the ALB needs 2 AZs
  vpc_id            = aws_vpc.main.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index)
  tags              = { Name = "novabank-lab-public-${local.azs[count.index]}" }
}

resource "aws_subnet" "app" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, 10 + count.index)
  tags              = { Name = "novabank-lab-app-${local.azs[count.index]}" }
}

# 3 AZs: RDS picks an AZ with capacity for its instance type (db.t4g.micro had none in 2 of Mumbai's 3 AZs on 2026-12-07).
# The three /25 subnets all sit inside 10.0.20.0/23, the range the backend NetworkPolicy allows.
resource "aws_subnet" "data" {
  count             = 3
  vpc_id            = aws_vpc.main.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, 9, 40 + count.index)
  tags              = { Name = "novabank-lab-data-${local.azs[count.index]}" }
}

# One NAT gateway for the lab (a second one in the other zone is the production setup).
# The server needs it to pull packages, container images and manifests from GitHub, and to reach SSM.
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "novabank-lab-nat" }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id
  tags          = { Name = "novabank-lab" }
  depends_on    = [aws_internet_gateway.main]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
  tags = { Name = "novabank-lab-public" }
}

resource "aws_route_table" "app" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }
  tags = { Name = "novabank-lab-app" }
}

# No routes besides the VPC-local one: the database tier cannot reach or be reached from the internet.
resource "aws_route_table" "data" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "novabank-lab-data" }
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "app" {
  count          = 2
  subnet_id      = aws_subnet.app[count.index].id
  route_table_id = aws_route_table.app.id
}

resource "aws_route_table_association" "data" {
  count          = 3
  subnet_id      = aws_subnet.data[count.index].id
  route_table_id = aws_route_table.data.id
}
