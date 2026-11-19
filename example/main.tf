provider "aws" {
  region = "<Region>"
}

# Deploy a Gatling AI Server on AWS ECS Fargate, behind an HTTPS load balancer
# Reference: https://docs.gatling.io/ai/server/
module "ai-server" {
  # From the Terraform Registry: source = "gatling/ai-server/aws"
  source = "../"
  # name   = "gatling-ai-server"
  vpc-id = "<VpcId>"

  load-balancer = {
    subnets         = ["<PublicSubnetId1>", "<PublicSubnetId2>"]
    certificate-arn = "<CertificateARN>"
    # ingress-cidrs   = ["0.0.0.0/0"]
  }

  task = {
    subnets = ["<SubnetId1>", "<SubnetId2>"]
    # Pin the version you run in production
    # image            = "gatlingcorp/gatling-ai-server:latest"
    # security-groups  = []
    # assign-public-ip = true
    # cpu              = 1024
    # memory           = 2048
    # cpu-architecture = "X86_64"
    # Any other setting of the server
    # Reference: https://docs.gatling.io/ai/server/configuration/
    # environment = {
    #   GATLING_CONVERSIONS_HISTORY_ENABLED = "true"
    # }
    # cloudwatch-logs = {
    #   retention-in-days = 30
    # }
  }

  server = {
    public-base-url = "https://<Hostname>"
    # Secret ARNs: the full ARN create-secret prints, ending with the 6 random characters Secrets Manager adds to the name
    model = {
      base-url           = "<ModelEndpointBaseURL>"
      name               = "<ModelName>"
      api-key-secret-arn = "arn:aws:secretsmanager:<Region>:<AccountId>:secret:<ModelApiKeySecretName>-XXXXXX"
    }
    # request-state-key-secret-arn = "arn:aws:secretsmanager:<Region>:<AccountId>:secret:<RequestStateKeySecretName>-XXXXXX"
  }

  # tags = {}
}

output "load-balancer-dns-name" {
  value = module.ai-server.load-balancer-dns-name
}

output "load-balancer-zone-id" {
  value = module.ai-server.load-balancer-zone-id
}

output "url" {
  value = module.ai-server.url
}
