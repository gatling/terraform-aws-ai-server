resource "aws_security_group" "load_balancer" {
  name        = "${var.name}-load-balancer"
  description = "Gatling AI Server load balancer: HTTPS from the clients"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTPS from the clients"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = var.load_balancer.ingress_cidrs
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = var.tags
}

resource "aws_security_group" "task" {
  name        = "${var.name}-task"
  description = "Gatling AI Server task: HTTP from its load balancer only"
  vpc_id      = var.vpc_id

  ingress {
    description     = "HTTP from the load balancer"
    from_port       = local.container_port
    to_port         = local.container_port
    protocol        = "tcp"
    security_groups = [aws_security_group.load_balancer.id]
  }

  # Docker Hub, auth.gatling.io, the model endpoint, and api.gatling.io: the Gatling Enterprise API, which upcoming
  # releases of the server call
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = var.tags
}

resource "aws_lb" "gatling_load_balancer" {
  name               = var.name
  internal           = false
  load_balancer_type = "application"
  subnets            = var.load_balancer.subnets
  security_groups    = [aws_security_group.load_balancer.id]

  # A tool call answers at its end, up to 9 min 30 s after it starts (GATLING_SERVER_SYNC_TIMEOUT): the connection stays
  # open 60 s longer
  idle_timeout = 630

  # Always written, and off unless load_balancer.access_logs is set: the AWS provider ignores a removed access_logs block,
  # so removing it would leave the access logs on
  access_logs {
    enabled = var.load_balancer.access_logs != null
    bucket  = try(var.load_balancer.access_logs.bucket, "")
    prefix  = try(var.load_balancer.access_logs.prefix, null)
  }

  lifecycle {
    precondition {
      condition     = length(distinct(data.aws_subnet.load_balancer[*].availability_zone)) == length(var.load_balancer.subnets)
      error_message = "Every subnet of load_balancer.subnets must be in a different Availability Zone: a load balancer takes one subnet per zone."
    }
  }

  tags = var.tags
}

resource "aws_lb_target_group" "gatling_target_group" {
  name        = var.name
  vpc_id      = var.vpc_id
  target_type = "ip"
  protocol    = "HTTP"
  port        = local.container_port

  # A restart loses the server's in-memory state anyway, and the one task drains before the next one starts: a long
  # delay would make every deployment a long outage
  deregistration_delay = 30

  health_check {
    path                = "/q/health/ready"
    matcher             = "200"
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  }

  tags = var.tags
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.gatling_load_balancer.arn
  port              = 443
  protocol          = "HTTPS"
  # TLS 1.3 and 1.2 only
  ssl_policy      = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  certificate_arn = var.load_balancer.certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.gatling_target_group.arn
  }

  tags = var.tags
}
