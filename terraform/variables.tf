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
  description = "ARM (Graviton) instance type. t4g.small = 2 vCPU, 2 GiB: enough for PostgreSQL + backend + a Vite build."
  type        = string
  default     = "t4g.small"
}

variable "allowed_http_cidr" {
  description = "Only this CIDR may reach port 80. Use your public IP as x.x.x.x/32 (check: curl https://checkip.amazonaws.com)"
  type        = string

  validation {
    condition     = can(cidrhost(var.allowed_http_cidr, 0)) && var.allowed_http_cidr != "0.0.0.0/0"
    error_message = "Must be a valid CIDR and not 0.0.0.0/0."
  }
}

variable "allowed_ssh_cidr" {
  description = "Who may reach port 22. 0.0.0.0/0 = the whole internet (learner's choice for the console Instance Connect button); tighten to x.x.x.x/32 when possible"
  type        = string
  default     = "0.0.0.0/0"

  validation {
    condition     = can(cidrhost(var.allowed_ssh_cidr, 0))
    error_message = "Must be a valid IPv4 CIDR."
  }
}

variable "root_volume_gb" {
  description = "Root disk size; Docker images and build cache need headroom"
  type        = number
  default     = 20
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
