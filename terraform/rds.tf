# ---------- RDS PostgreSQL: single primary, private, encrypted ----------
#
# EC2 [Nginx -> backend] --5432/TLS--> RDS PostgreSQL 16 (no public IP)
#
# OFF by default (enable_rds = false): the Docker deployment runs PostgreSQL as a
# container on the EC2 with a persistent volume. Set enable_rds = true to bring RDS back.
#
# Lab-only choices (flip them for production):
#   multi_az = false, deletion_protection = false, skip_final_snapshot = true,
#   backup_retention_period = 1

# All default-VPC subnets (one per AZ). RDS needs a subnet group spanning >= 2 AZs,
# even for a single-AZ instance, so it has somewhere to fail over / move to.
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

resource "aws_db_subnet_group" "lab" {
  count = var.enable_rds ? 1 : 0

  name        = "novabank-lab"
  description = "NovaBank lab DB - default VPC subnets"
  subnet_ids  = data.aws_subnets.default.ids
}

# The database firewall: port 5432 ONLY from instances in the EC2 security group.
# Referencing a security group (not an IP) means it keeps working if the EC2 IP changes.
resource "aws_security_group" "db" {
  count = var.enable_rds ? 1 : 0

  name        = "novabank-lab-db"
  description = "NovaBank lab DB - PostgreSQL from the app security group only"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description     = "PostgreSQL from the NovaBank EC2 app server"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.lab.id]
  }
  # No egress rules: the database never needs to start outbound connections.
}

resource "aws_db_instance" "lab" {
  count = var.enable_rds ? 1 : 0

  identifier     = "novabank-lab-db"
  engine         = "postgres"
  engine_version = var.db_engine_version
  instance_class = var.db_instance_class

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true # at-rest encryption with the AWS-managed RDS KMS key

  db_name  = "novabank"
  username = "novabank_admin"
  # AWS generates the master password and keeps it in Secrets Manager (and rotates it).
  # It is never in this code, the tfvars, or the Terraform state.
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.lab[0].name
  vpc_security_group_ids = [aws_security_group.db[0].id]
  publicly_accessible    = false # no public IP: reachable only inside the VPC
  multi_az               = false # "only primary": no standby replica (lab)

  backup_retention_period    = 1 # daily automated backup + point-in-time restore, 1 day
  copy_tags_to_snapshot      = true
  auto_minor_version_upgrade = true
  apply_immediately          = true

  deletion_protection = false # lab: allow terraform destroy
  skip_final_snapshot = true  # lab: no snapshot on destroy (we keep a pg_dump instead)

  tags = {
    Name = "novabank-lab-db"
  }
}

# Let the EC2 instance read ONLY the master-password secret (used for admin/migration).
# The app itself logs in with its own, separate least-privilege user.
data "aws_iam_policy_document" "read_db_master_secret" {
  count = var.enable_rds ? 1 : 0

  statement {
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_db_instance.lab[0].master_user_secret[0].secret_arn]
  }
}

resource "aws_iam_role_policy" "read_db_master_secret" {
  count = var.enable_rds ? 1 : 0

  name   = "read-novabank-db-master-secret"
  role   = aws_iam_role.lab.id
  policy = data.aws_iam_policy_document.read_db_master_secret[0].json
}
