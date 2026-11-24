locals {
  container_name = "gatling-ai-server"
  # The port the image listens on, over plain HTTP
  container_port = 8080

  environment = merge(var.task.environment, {
    GATLING_SERVER_PUBLIC_BASE_URL  = var.server.public_base_url
    GATLING_MODEL_ENDPOINT_BASE_URL = var.server.model.base_url
    GATLING_MODEL_ENDPOINT_MODEL    = var.server.model.name
  })

  secrets = {
    for name, arn in {
      GATLING_MODEL_ENDPOINT_API_KEY = var.server.model.api_key_secret_arn
      GATLING_MCP_REQUEST_STATE_KEY  = var.server.request_state_key_secret_arn
    } : name => arn if arn != null
  }
}

data "aws_region" "current" {}

data "aws_partition" "current" {}

# count, not for_each: a subnet created in the same apply has no ID until then, and for_each needs its keys at plan
data "aws_subnet" "load_balancer" {
  count = length(var.load_balancer.subnets)
  id    = var.load_balancer.subnets[count.index]
}

data "aws_subnet" "task" {
  count = length(var.task.subnets)
  id    = var.task.subnets[count.index]
}
