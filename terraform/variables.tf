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
  description = "ARM (Graviton) instance type. t4g.medium = 2 vCPU, 4 GiB: k3s + Argo CD + PostgreSQL + the app. (t4g.small's 2 GiB is too tight.)"
  type        = string
  default     = "t4g.medium"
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

