# ---------- Lookups ----------

# Latest Ubuntu 24.04 LTS AMI (amd64 or arm64, see var.ami_architecture), published by Canonical in SSM Parameter Store.
# Ubuntu ships the SSM agent.
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/${var.ami_architecture}/hvm/ebs-gp3/ami-id"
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

# ---------- Network: HTTP from the load balancer only. No SSH, no public IP; admin through SSM ----------

resource "aws_security_group" "lab" {
  name        = "novabank-lab"
  description = "NovaBank app server - HTTP from the load balancer only; admin via SSM"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "HTTP to Traefik from the load balancer only"
    from_port       = 80
    to_port         = 80
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    description = "Outbound (through the NAT gateway) for packages, container images, GitHub (Argo CD pulls manifests), RDS and the SSM endpoints"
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

  # Private subnet, no public IP: the only way in is the load balancer (port 80) or SSM; the only way out is the NAT gateway.
  subnet_id                   = aws_subnet.app[0].id
  associate_public_ip_address = false

  # Installs k3s + Argo CD, creates the app's database user on RDS and stores its credentials
  # in the cluster (see user_data.sh). The RDS endpoint is known only after RDS exists, so the
  # server is created after the database.
  user_data = templatefile("${path.module}/user_data.sh", {
    db_host       = aws_db_instance.lab.address
    db_secret_arn = aws_db_instance.lab.master_user_secret[0].secret_arn
    region        = var.region

    # IRSA + notifications (see notifications.tf)
    oidc_issuer        = local.oidc_issuer
    oidc_bucket        = aws_s3_bucket.oidc.bucket
    queue_url          = aws_sqs_queue.notifications.url
    publisher_role_arn = aws_iam_role.pod["publisher"].arn
    worker_role_arn    = aws_iam_role.pod["worker"].arn
    notify_email       = var.notify_email
  })

  # The first-boot script reads the RDS master secret and downloads k3s: the permission and the
  # internet route (NAT gateway) must exist before the instance boots.
  depends_on = [
    aws_iam_role_policy.read_db_master_secret,
    aws_iam_role_policy.publish_oidc_docs,
    aws_s3_bucket_policy.oidc,
    aws_iam_openid_connect_provider.k3s,
    aws_route_table_association.app,
  ]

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
