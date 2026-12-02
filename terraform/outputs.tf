output "instance_id" {
  value = aws_instance.lab.id
}

output "app_url" {
  description = "NovaBank over plain HTTP (reachable only from allowed_http_cidr)"
  value       = "http://${aws_instance.lab.public_ip}"
}

output "connect" {
  description = "Open a shell on the instance (needs the Session Manager plugin)"
  value       = "aws ssm start-session --profile ${var.aws_profile} --region ${var.region} --target ${aws_instance.lab.id}"
}

output "github_deploy_role_arn" {
  description = "Put this in the GitHub repo variable AWS_DEPLOY_ROLE_ARN (not a secret)"
  value       = aws_iam_role.github_deploy.arn
}

output "db_endpoint" {
  description = "RDS hostname (only when enable_rds = true)"
  value       = var.enable_rds ? aws_db_instance.lab[0].address : null
}
