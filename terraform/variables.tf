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
  description = "ARM (Graviton) instance type. t4g.small = 2 vCPU, 2 GiB: enough for the PostgreSQL, backend and Nginx containers."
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

variable "root_volume_gb" {
  description = "Root disk size; Docker images and the PostgreSQL volume live here"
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

variable "enable_rds" {
  description = "Create the private RDS PostgreSQL (rds.tf). false = PostgreSQL runs as a container on the EC2"
  type        = bool
  default     = false
}

variable "github_repository" {
  description = "GitHub repo as it appears in OIDC tokens: OWNER@OWNER_ID/REPO@REPO_ID. GitHub now puts the numeric IDs in the token subject; they also survive renames (check a failed login in CloudTrail to read it)"
  type        = string
  default     = "bhsabishek@152068260/banking-application@1477479567"
}
