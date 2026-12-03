# ---------- Application Load Balancer: the only public entry point ----------
#
# Browser --HTTP:80--> ALB (public subnets) --HTTP:80--> k3s server (private subnet, Traefik) --> frontend --> backend
#
# Lab choices: HTTP only (no domain, so no TLS certificate) and still limited to allowed_http_cidr.
# For production add a domain, an ACM certificate, an HTTPS listener with an HTTP-to-HTTPS redirect, and WAF.

resource "aws_security_group" "alb" {
  name        = "novabank-lab-alb"
  description = "NovaBank ALB - HTTP from the allowed CIDR only"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP from the learner IP only - no TLS, fictional data only"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = [var.allowed_http_cidr]
  }
}

# Separate rule (not inline) because the app SG also references the ALB SG: inline rules would be a dependency cycle.
resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Forward to the app server only"
  referenced_security_group_id = aws_security_group.lab.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
}

resource "aws_lb" "lab" {
  name                       = "novabank-lab"
  load_balancer_type         = "application"
  internal                   = false
  subnets                    = aws_subnet.public[*].id
  security_groups            = [aws_security_group.alb.id]
  drop_invalid_header_fields = true
  enable_deletion_protection = false # lab: allow terraform destroy
}

resource "aws_lb_target_group" "lab" {
  name                 = "novabank-lab"
  vpc_id               = aws_vpc.main.id
  target_type          = "instance"
  protocol             = "HTTP"
  port                 = 80 # Traefik on the k3s node listens on host port 80
  deregistration_delay = 30

  # "/" is served by the frontend through Traefik: healthy means Traefik and the frontend pod both answer.
  health_check {
    path                = "/"
    matcher             = "200-399"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }
}

resource "aws_lb_target_group_attachment" "lab" {
  target_group_arn = aws_lb_target_group.lab.arn
  target_id        = aws_instance.lab.id
  port             = 80
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.lab.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.lab.arn
  }
}
