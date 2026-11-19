resource "aws_cloudwatch_log_group" "gatling_log_group" {
  name              = "/ecs/${var.name}-service"
  retention_in_days = var.task.cloudwatch-logs.retention-in-days
  tags              = var.tags
}

resource "aws_ecs_cluster" "gatling_cluster" {
  name = "${var.name}-cluster"
  tags = var.tags
}

resource "aws_ecs_task_definition" "gatling_task" {
  family                   = "${var.name}-task"
  network_mode             = "awsvpc"
  requires_compatibilities = ["FARGATE"]
  task_role_arn            = aws_iam_role.gatling_role.arn
  execution_role_arn       = aws_iam_role.gatling_execution_role.arn
  cpu                      = var.task.cpu
  memory                   = var.task.memory

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = var.task.cpu-architecture
  }

  # No volume and no read-only root file system: the server writes to /tmp and to /deployments/data, and a Fargate
  # bind volume on /tmp is root:root 0755, which the image's user, 1001, cannot write to.
  container_definitions = jsonencode([
    {
      name         = local.container_name
      image        = var.task.image
      essential    = true
      portMappings = [{ containerPort = local.container_port, protocol = "tcp" }]
      environment  = [for name, value in local.environment : { name = name, value = value }]
      secrets      = [for name, arn in local.secrets : { name = name, valueFrom = arn }]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.gatling_log_group.name
          "awslogs-region"        = data.aws_region.current.region
          "awslogs-stream-prefix" = "main"
        }
      }
    }
  ])

  tags = var.tags
}

resource "aws_ecs_service" "gatling_service" {
  name            = "${var.name}-service"
  cluster         = aws_ecs_cluster.gatling_cluster.id
  task_definition = aws_ecs_task_definition.gatling_task.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  # One task, never two: the server keeps its state in memory, so a deployment stops the running task before it starts
  # the next one
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100
  availability_zone_rebalancing      = "DISABLED"

  # The time the server has to start before the load balancer's health checks count
  health_check_grace_period_seconds = 300

  network_configuration {
    subnets          = var.task.subnets
    security_groups  = concat([aws_security_group.task.id], var.task.security-groups)
    assign_public_ip = var.task.assign-public-ip
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.gatling_target_group.arn
    container_name   = local.container_name
    container_port   = local.container_port
  }

  # ECS refuses a target group no listener forwards to, and a task starts only once its execution role can read the
  # secrets
  depends_on = [
    aws_lb_listener.https,
    aws_iam_role_policy_attachment.execution_policy_attachment,
    aws_iam_role_policy_attachment.asm_policy_attachment,
  ]

  lifecycle {
    precondition {
      condition = length(setsubtract(
        data.aws_subnet.task[*].availability_zone,
        data.aws_subnet.load_balancer[*].availability_zone,
      )) == 0
      error_message = "Every subnet of task.subnets must be in an Availability Zone of load-balancer.subnets: the load balancer sends no traffic to a task in another zone."
    }
  }

  tags = var.tags
}
