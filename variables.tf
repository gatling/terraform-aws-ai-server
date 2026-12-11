variable "name" {
  description = "Name of the Gatling AI Server deployment: the load balancer and its target group are named after it, the other resources start with it."
  type        = string
  default     = "gatling-ai-server"

  validation {
    condition     = can(regex("^[a-zA-Z0-9]([a-zA-Z0-9-]{0,30}[a-zA-Z0-9])?$", var.name))
    error_message = "Name must be 1 to 32 letters, digits and hyphens, and must not start or end with a hyphen: the load balancer and its target group take it as their name."
  }
}

variable "vpc_id" {
  description = "ID of the VPC that holds the load balancer's and the task's subnets."
  type        = string
}

variable "load_balancer" {
  description = "The internet-facing HTTPS load balancer in front of the server."
  type = object({
    subnets         = list(string)
    certificate_arn = string
    ingress_cidrs   = optional(list(string), ["0.0.0.0/0"])
    access_logs = optional(object({
      bucket = string
      prefix = optional(string)
    }))
  })

  validation {
    condition     = length(var.load_balancer.subnets) >= 2
    error_message = "load_balancer.subnets must hold at least two public subnets, in different Availability Zones."
  }

  validation {
    condition = (
      length(var.load_balancer.ingress_cidrs) > 0 &&
      alltrue([for cidr in var.load_balancer.ingress_cidrs : can(cidrnetmask(cidr))])
    )
    error_message = "load_balancer.ingress_cidrs must hold at least one IPv4 CIDR block, such as 0.0.0.0/0."
  }

  validation {
    condition = (
      var.load_balancer.access_logs == null ? true :
      can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.load_balancer.access_logs.bucket))
    )
    error_message = "load_balancer.access_logs.bucket must be the name of an S3 bucket, such as my-access-logs, not its ARN or its s3:// URL."
  }

  validation {
    condition = (
      var.load_balancer.access_logs == null ? true :
      var.load_balancer.access_logs.prefix == null ? true :
      !strcontains(var.load_balancer.access_logs.prefix, "AWSLogs")
    )
    error_message = "load_balancer.access_logs.prefix must not contain AWSLogs: Elastic Load Balancing adds AWSLogs/<AccountId>/ after the prefix itself."
  }
}

variable "task" {
  description = "The ECS Fargate task that runs the server."
  type = object({
    subnets          = list(string)
    security_groups  = optional(list(string), [])
    assign_public_ip = optional(bool, true)
    cpu              = optional(number, 1024)
    memory           = optional(number, 2048)
    cpu_architecture = optional(string, "X86_64")
    image            = optional(string, "gatlingcorp/gatling-ai-server:latest")
    environment      = optional(map(string), {})
    cloudwatch_logs = optional(object({
      retention_in_days = optional(number, 30)
      kms_key_arn       = optional(string)
    }), {})
  })

  validation {
    condition     = length(var.task.subnets) > 0
    error_message = "task.subnets must not be empty."
  }

  validation {
    condition = (
      var.task.cloudwatch_logs.kms_key_arn == null ? true :
      # CloudWatch Logs takes the key's ARN only: neither its ID nor an alias
      can(regex("^arn:[^:]+:kms:[^:]+:[0-9]{12}:key/[a-zA-Z0-9-]+$", var.task.cloudwatch_logs.kms_key_arn))
    )
    error_message = "task.cloudwatch_logs.kms_key_arn must be the ARN of a KMS key, such as arn:aws:kms:<Region>:<AccountId>:key/<KeyId>, not its ID or an alias."
  }

  validation {
    condition     = length(var.task.security_groups) <= 4
    error_message = "task.security_groups takes at most 4 security groups: a Fargate task has at most 5, one of which is the module's."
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
    condition     = contains(["X86_64", "ARM64"], var.task.cpu_architecture)
    error_message = "task.cpu_architecture must be X86_64 or ARM64."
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
    public_base_url = string
    model = object({
      base_url           = string
      name               = string
      api_key_secret_arn = string
    })
    request_state_key_secret_arn = optional(string)
  })

  validation {
    condition     = can(regex("^https://[^/?#@]+/?$", var.server.public_base_url))
    error_message = "server.public_base_url must be the https URL MCP clients reach the server at, with a host and no path, such as https://gatling-ai.example.com."
  }

  validation {
    condition = alltrue([
      for arn in compact([var.server.model.api_key_secret_arn, var.server.request_state_key_secret_arn]) :
      # A full ARN ends with the hyphen and 6 random characters Secrets Manager adds to the name: the IAM policy names
      # the ARN as given, and a partial one matches no secret
      can(regex("^arn:[^:]+:secretsmanager:[^:]+:[^:]+:secret:[^:]+-[a-zA-Z0-9]{6}$", arn))
    ])
    error_message = "server.model.api_key_secret_arn and server.request_state_key_secret_arn must be full ARNs of AWS Secrets Manager secrets, as create-secret prints them (ending with a hyphen and 6 random characters), with no JSON key."
  }
}

variable "tags" {
  description = "Tags added to every resource the module creates."
  type        = map(string)
  default     = {}
}
