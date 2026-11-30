# ---------- Lookups ----------

# Latest Amazon Linux 2023 AMI for ARM64, published by AWS in SSM Parameter Store
data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

data "aws_vpc" "default" {
  default = true
}

# ---------- IAM: lets the SSM agent register the instance (no SSH needed) ----------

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

# ---------- Network: HTTP from your IP only; SSH from allowed_ssh_cidr; admin also via SSM ----------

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

  ingress {
    description = "SSH - key-only login via EC2 Instance Connect, passwords disabled"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.allowed_ssh_cidr]
  }

  egress {
    description = "Outbound for packages, images, GitHub and the SSM endpoints"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------- The instance ----------

resource "aws_instance" "lab" {
  ami                    = data.aws_ssm_parameter.al2023_arm64.value
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.lab.id]
  iam_instance_profile   = aws_iam_instance_profile.lab.name

  # Needed for outbound internet (packages, SSM) in the default VPC without a NAT gateway.
  # Safe because the security group allows no inbound traffic.
  associate_public_ip_address = true

  user_data                   = file("${path.module}/user_data.sh")
  user_data_replace_on_change = true

  credit_specification {
    cpu_credits = "standard" # throttle instead of billing for extra burst
  }

  metadata_options {
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1          # containers on the Docker bridge can't reach instance credentials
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
