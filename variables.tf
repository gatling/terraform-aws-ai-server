variable "name" {
  description = "Name of the Gatling AI Server deployment: the load balancer and its target group are named after it, the other resources start with it."
  type        = string
  default     = "gatling-ai-server"

  validation {
    condition     = can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,30}[a-zA-Z0-9])?$", var.name))
    error_message = "Name must be 1 to 32 letters, digits and hyphens, and must not start or end with a hyphen: the load balancer and its target group take it as their name."
  }
}

variable "vpc-id" {
  description = "ID of the VPC that holds the load balancer's and the task's subnets."
  type        = string
}

variable "load-balancer" {
  description = "The internet-facing HTTPS load balancer in front of the server."
  type = object({
    subnets         = list(string)
    certificate-arn = string
    ingress-cidrs   = optional(list(string), ["0.0.0.0/0"])
  })

  validation {
    condition     = length(var.load-balancer.subnets) >= 2
    error_message = "load-balancer.subnets must hold at least two public subnets, in different Availability Zones."
  }

  validation {
    condition = (
      length(var.load-balancer.ingress-cidrs) > 0 &&
      alltrue([for cidr in var.load-balancer.ingress-cidrs : can(cidrnetmask(cidr))])
    )
    error_message = "load-balancer.ingress-cidrs must hold at least one IPv4 CIDR block, such as 0.0.0.0/0."
  }
}

variable "task" {
  description = "The ECS Fargate task that runs the server."
  type = object({
    subnets          = list(string)
    security-groups  = optional(list(string), [])
    assign-public-ip = optional(bool, true)
    cpu              = optional(number, 1024)
    memory           = optional(number, 2048)
    cpu-architecture = optional(string, "X86_64")
    image            = optional(string, "gatlingcorp/gatling-ai-server:latest")
    environment      = optional(map(string), {})
    cloudwatch-logs = optional(object({
      retention-in-days = optional(number, 30)
    }), {})
  })

  validation {
    condition     = length(var.task.subnets) > 0
    error_message = "task.subnets must not be empty."
  }

  validation {
    condition     = length(var.task.security-groups) <= 4
    error_message = "task.security-groups takes at most 4 security groups: a Fargate task has at most 5, one of which is the module's."
  }

  # The task sizes Fargate runs on Linux: ECS refuses any other pair, at apply, when it registers the task definition
  validation {
    condition = contains(lookup({
      256   = [512, 1024, 2048]
      512   = [1024, 2048, 3072, 4096]
      1024  = [for gb in range(2, 9) : gb * 1024]
      2048  = [for gb in range(4, 17) : gb * 1024]
      4096  = [for gb in range(8, 31) : gb * 1024]
      8192  = [for gb in range(16, 61, 4) : gb * 1024]
      16384 = [for gb in range(32, 121, 8) : gb * 1024]
      32768 = [61440, 122880, 249856]
    }, var.task.cpu, []), var.task.memory)
    error_message = "task.cpu and task.memory must be a size Fargate supports, such as 1024 and 2048: https://docs.aws.amazon.com/AmazonECS/latest/developerguide/fargate-tasks-services.html#fargate-tasks-size."
  }

  validation {
    condition     = contains(["X86_64", "ARM64"], var.task.cpu-architecture)
    error_message = "task.cpu-architecture must be X86_64 or ARM64."
  }

  validation {
    condition = length(setintersection(keys(var.task.environment), [
      "GATLING_SERVER_PUBLIC_BASE_URL",
      "GATLING_MODEL_ENDPOINT_BASE_URL",
      "GATLING_MODEL_ENDPOINT_MODEL",
      "GATLING_MODEL_ENDPOINT_API_KEY",
      "GATLING_MCP_REQUEST_STATE_KEY",
    ])) == 0
    error_message = "task.environment must not set the variables the module sets from server: set them there, and pass the secrets as AWS Secrets Manager ARNs."
  }
}

variable "server" {
  description = "The Gatling AI Server's settings."
  type = object({
    public-base-url = string
    model = object({
      base-url           = string
      name               = string
      api-key-secret-arn = string
    })
    request-state-key-secret-arn = optional(string)
  })

  validation {
    condition     = can(regex("^https://[^/?#@]+/?$", var.server.public-base-url))
    error_message = "server.public-base-url must be the https URL MCP clients reach the server at, with a host and no path, such as https://gatling-ai.example.com."
  }

  validation {
    condition = alltrue([
      for arn in compact([var.server.model.api-key-secret-arn, var.server.request-state-key-secret-arn]) :
      # A full ARN ends with the hyphen and 6 random characters Secrets Manager adds to the name: the IAM policy names
      # the ARN as given, and a partial one matches no secret
      can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+-[a-zA-Z0-9]{6}$", arn))
    ])
    error_message = "server.model.api-key-secret-arn and server.request-state-key-secret-arn must be full ARNs of AWS Secrets Manager secrets, as create-secret prints them (ending with a hyphen and 6 random characters), with no JSON key."
  }
}

variable "tags" {
  description = "Tags added to every resource the module creates."
  type        = map(string)
  default     = {}
}
