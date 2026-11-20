provider "aws" {
  region = "<Region>"
}

# Deploy a Gatling AI Server on AWS ECS Fargate, behind an HTTPS load balancer
# Reference: https://docs.gatling.io/ai/server/
module "ai_server" {
  # From the Terraform Registry: source = "gatling/ai-server/aws"
  source = "../"
  # name   = "gatling-ai-server"
  vpc_id = "<VpcId>"

  load_balancer = {
    subnets         = ["<PublicSubnetId1>", "<PublicSubnetId2>"]
    certificate_arn = "<CertificateARN>"
    # ingress_cidrs   = ["0.0.0.0/0"]
  }

  task = {
    subnets = ["<SubnetId1>", "<SubnetId2>"]
    # Pin the version you run in production
    # image            = "gatlingcorp/gatling-ai-server:latest"
    # security_groups  = []
    # assign_public_ip = true
    # cpu              = 1024
    # memory           = 2048
    # cpu_architecture = "X86_64"
    # Any other setting of the server
    # Reference: https://docs.gatling.io/ai/server/configuration/
    # environment = {
    #   GATLING_CONVERSIONS_HISTORY_ENABLED = "true"
    # }
    # cloudwatch_logs = {
    #   retention_in_days = 30
    # }
  }

  server = {
    public_base_url = "https://<Hostname>"
    # Secret ARNs: the full ARN create-secret prints, ending with the 6 random characters Secrets Manager adds to the name
    model = {
      base_url           = "<ModelEndpointBaseURL>"
      name               = "<ModelName>"
      api_key_secret_arn = "arn:aws:secretsmanager:<Region>:<AccountId>:secret:<ModelApiKeySecretName>-XXXXXX"
    }
    # request_state_key_secret_arn = "arn:aws:secretsmanager:<Region>:<AccountId>:secret:<RequestStateKeySecretName>-XXXXXX"
  }

  # tags = {}
}

output "load_balancer_dns_name" {
  value = module.ai_server.load_balancer_dns_name
}

output "load_balancer_zone_id" {
  value = module.ai_server.load_balancer_zone_id
}

output "url" {
  value = module.ai_server.url
}
