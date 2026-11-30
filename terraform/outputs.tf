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

output "port_forward" {
  description = "Forward the app on the instance's localhost:3000 to http://localhost:3000 on your Mac"
  value       = "aws ssm start-session --profile ${var.aws_profile} --region ${var.region} --target ${aws_instance.lab.id} --document-name AWS-StartPortForwardingSession --parameters portNumber=3000,localPortNumber=3000"
}

output "db_endpoint" {
  description = "RDS hostname the backend connects to (private DNS, resolves only inside the VPC)"
  value       = aws_db_instance.lab.address
}

output "db_master_secret_arn" {
  description = "Secrets Manager secret holding the RDS master password (never printed)"
  value       = aws_db_instance.lab.master_user_secret[0].secret_arn
}
