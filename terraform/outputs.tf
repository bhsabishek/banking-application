output "instance_id" {
  value = aws_instance.lab.id
}

output "app_url" {
  description = "NovaBank over plain HTTP through the load balancer (reachable only from allowed_http_cidr)"
  value       = "http://${aws_lb.lab.dns_name}"
}

output "connect" {
  description = "Open a shell on the instance (needs the Session Manager plugin)"
  value       = "aws ssm start-session --profile ${var.aws_profile} --region ${var.region} --target ${aws_instance.lab.id}"
}

output "db_endpoint" {
  description = "RDS hostname the backend connects to (private DNS, resolves only inside the VPC)"
  value       = aws_db_instance.lab.address
}

output "argocd_ui" {
  description = "Argo CD UI on https://localhost:8443: run the 2 commands in order (needs the Session Manager plugin). Initial admin password: kubectl -n argocd get secret argocd-initial-admin-secret on the node."
  value       = "1) ${aws_instance.lab.id} shell: aws ssm start-session --profile ${var.aws_profile} --region ${var.region} --target ${aws_instance.lab.id}  then: sudo k3s kubectl -n argocd port-forward svc/argocd-server 8443:443   2) second terminal: aws ssm start-session --profile ${var.aws_profile} --region ${var.region} --target ${aws_instance.lab.id} --document-name AWS-StartPortForwardingSession --parameters portNumber=8443,localPortNumber=8443"
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "queue_url" {
  description = "Notifications queue (the backend pod sends here, the notify Lambda reads from here)"
  value       = aws_sqs_queue.notifications.url
}

output "dlq_url" {
  description = "Dead-letter queue: messages that failed 5 times end up here"
  value       = aws_sqs_queue.dlq.url
}

output "notify_email" {
  description = "Click the AWS verification link sent to this address, or SES refuses to send"
  value       = var.notify_email
}
