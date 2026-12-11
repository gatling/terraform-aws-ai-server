locals {
  ecs_tasks_assume_role_policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Action = "sts:AssumeRole",
        Effect = "Allow",
        Principal = {
          Service = "ecs-tasks.amazonaws.com"
        }
      },
    ]
  })
}

# The task's own role: the server calls no AWS API
resource "aws_iam_role" "gatling_role" {
  name               = "${var.name}-role"
  assume_role_policy = local.ecs_tasks_assume_role_policy
  tags               = var.tags
}

resource "aws_iam_role" "gatling_execution_role" {
  name               = "${var.name}-execution-role"
  assume_role_policy = local.ecs_tasks_assume_role_policy
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "execution_policy_attachment" {
  role       = aws_iam_role.gatling_execution_role.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_policy" "asm_policy" {
  name = "${var.name}-asm-policy"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect   = "Allow",
        Action   = ["secretsmanager:GetSecretValue"],
        Resource = values(local.secrets)
      }
    ]
  })
  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "asm_policy_attachment" {
  role       = aws_iam_role.gatling_execution_role.name
  policy_arn = aws_iam_policy.asm_policy.arn
}

# The execution role writes the server's log, through the awslogs driver: on a log group encrypted with a customer
# managed key, CloudWatch Logs uses the key on behalf of the principal that writes
resource "aws_iam_policy" "logs_kms_policy" {
  count = var.task.cloudwatch_logs.kms_key_arn == null ? 0 : 1
  name  = "${var.name}-logs-kms-policy"
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect   = "Allow",
        Action   = ["kms:Encrypt", "kms:ReEncrypt*", "kms:Decrypt", "kms:GenerateDataKey*", "kms:Describe*"],
        Resource = var.task.cloudwatch_logs.kms_key_arn,
        Condition = {
          StringEquals = { "kms:ViaService" = "logs.${data.aws_region.current.region}.amazonaws.com" }
        }
      }
    ]
  })
  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "logs_kms_policy_attachment" {
  count      = length(aws_iam_policy.logs_kms_policy)
  role       = aws_iam_role.gatling_execution_role.name
  policy_arn = aws_iam_policy.logs_kms_policy[count.index].arn
}
