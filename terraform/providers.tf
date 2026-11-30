provider "aws" {
  region = var.region
  # Named profile with short-term `aws login` credentials.
  # Deliberately NOT [default], which still holds long-lived root keys.
  profile = var.aws_profile

  default_tags {
    tags = {
      Project     = "novabank"
      Ticket      = "DEVOPS-001"
      Environment = "lab"
      ManagedBy   = "terraform"
    }
  }
}
