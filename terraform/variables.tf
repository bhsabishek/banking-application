variable "region" {
  description = "AWS region for the lab box"
  type        = string
  default     = "ap-south-1"
}

variable "aws_profile" {
  description = "AWS CLI profile Terraform authenticates with"
  type        = string
  default     = "novabank-lab"
}

variable "instance_type" {
  description = "Must match ami_architecture. t3a.medium (x86) = 2 vCPU, 4 GiB: k3s + Argo CD + PostgreSQL + the app. ARM option: t4g.medium (cheaper, but Mumbai had no capacity on 2026-12-02)."
  type        = string
  default     = "t3a.medium"
}

variable "ami_architecture" {
  description = "CPU architecture of the Ubuntu image: amd64 for t3/t3a/m6i, arm64 for t4g/m7g. All NovaBank images are built for both."
  type        = string
  default     = "amd64"

  validation {
    condition     = contains(["amd64", "arm64"], var.ami_architecture)
    error_message = "Must be amd64 or arm64."
  }
}

variable "allowed_http_cidr" {
  description = "Only this CIDR may reach port 80. Use your public IP as x.x.x.x/32 (check: curl https://checkip.amazonaws.com)"
  type        = string

  validation {
    condition     = can(cidrhost(var.allowed_http_cidr, 0)) && var.allowed_http_cidr != "0.0.0.0/0"
    error_message = "Must be a valid CIDR and not 0.0.0.0/0."
  }
}

variable "root_volume_gb" {
  description = "Root disk size; container images, k3s and the PostgreSQL volume (local-path) live here"
  type        = number
  default     = 30
}

variable "db_instance_class" {
  description = "RDS size. db.t4g.micro = 2 vCPU (burstable), 1 GiB, ARM: smallest PostgreSQL 16 option"
  type        = string
  default     = "db.t4g.micro"
}

variable "db_engine_version" {
  description = "PostgreSQL major version on RDS; matches the 16.x on the EC2 box so pg_dump/pg_restore are compatible"
  type        = string
  default     = "16"
}

variable "enable_rds" {
  description = "Create the private RDS PostgreSQL (rds.tf). false = PostgreSQL runs as a container on the EC2"
  type        = bool
  default     = false
}


variable "ssh_cidrs" {
  description = "CIDRs allowed to reach port 22 (default: none, SSH closed). Use your IP as x.x.x.x/32 and, for the console Connect button, the EC2 Instance Connect range of the region (ap-south-1: 13.233.177.0/29)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.ssh_cidrs : can(cidrhost(c, 0)) && c != "0.0.0.0/0" && !strcontains(c, ":")])
    error_message = "Every entry must be an IPv4 CIDR like 203.0.113.10/32, and not 0.0.0.0/0."
  }
}
