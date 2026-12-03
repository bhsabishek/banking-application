# ---------- Lookups ----------

# Latest Ubuntu 24.04 LTS AMI (amd64 or arm64, see var.ami_architecture), published by Canonical in SSM Parameter Store.
# Ubuntu ships the SSM agent.
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/${var.ami_architecture}/hvm/ebs-gp3/ami-id"
}

data "aws_vpc" "default" {
  default = true
}

# ---------- IAM: lets the SSM agent register the instance (admin shell + kubectl, no SSH) ----------

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "lab" {
  name               = "novabank-lab-ec2"
  description        = "NovaBank lab box: Session Manager access only"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.lab.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "lab" {
  name = "novabank-lab-ec2"
  role = aws_iam_role.lab.name
}

# ---------- Network: HTTP from your IP only. SSH only from ssh_cidrs (default none); admin also via SSM ----------

resource "aws_security_group" "lab" {
  name        = "novabank-lab"
  description = "NovaBank lab box - HTTP from allowed CIDR only; admin via SSM"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "HTTP to Nginx from the learner IP only - no TLS, fictional data only"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.allowed_http_cidr]
  }

  # SSH is OFF unless ssh_cidrs is set. Login is key-only through EC2 Instance Connect
  # (a temporary key is pushed for 60 seconds); the instance has no password and no key pair.
  dynamic "ingress" {
    for_each = var.ssh_cidrs
    content {
      description = "SSH key-only via EC2 Instance Connect - restricted sources"
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = [ingress.value]
    }
  }

  egress {
    description = "Outbound for packages, container images, GitHub (Argo CD pulls manifests) and the SSM endpoints"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------- The instance ----------

resource "aws_instance" "lab" {
  ami                    = data.aws_ssm_parameter.ubuntu.value
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.lab.id]
  iam_instance_profile   = aws_iam_instance_profile.lab.name

  # Needed for outbound internet (packages, images, GitHub, SSM) in the default VPC without a NAT gateway.
  associate_public_ip_address = true

  # Installs k3s + Argo CD, creates the app's database user on RDS and stores its credentials
  # in the cluster (see user_data.sh). The RDS endpoint is known only after RDS exists, so the
  # server is created after the database.
  user_data = templatefile("${path.module}/user_data.sh", {
    db_host       = aws_db_instance.lab.address
    db_secret_arn = aws_db_instance.lab.master_user_secret[0].secret_arn
    region        = var.region
  })

  # The first-boot script reads the RDS master secret: make sure the permission exists first.
  depends_on = [aws_iam_role_policy.read_db_master_secret]

  # user_data only runs at first boot. Ignore later edits so changing the script can never
  # replace (and wipe) the cluster by accident. To rebuild on purpose:
  #   terraform apply -replace=aws_instance.lab
  lifecycle {
    ignore_changes = [user_data]
  }

  credit_specification {
    cpu_credits = "standard" # throttle instead of billing for extra burst
  }

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1          # pods can't reach the instance's IAM credentials
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.root_volume_gb
    encrypted             = true
    delete_on_termination = true
  }

  tags = {
    Name = "novabank-lab"
  }
}
