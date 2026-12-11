# terraform-aws-ai-server

Terraform module to deploy a [Gatling AI Server](https://docs.gatling.io/ai/server/) on AWS ECS Fargate, behind an
HTTPS Application Load Balancer. Gatling AI Server is the MCP server that converts JMeter test plans to Gatling
simulations for Gatling Enterprise users, from their AI assistant.

![Your users' AI assistant sends MCP over HTTPS to an Application Load Balancer in your VPC's public subnets, which ends TLS with your ACM certificate, keeps idle connections 630 s and forwards HTTP on port 8080 to Gatling AI Server, one Fargate task with no volume; the task reads the secrets you created in Secrets Manager at start and sends its logs to a CloudWatch log group kept 30 days; the server sends code snippets to your model endpoint and validates tokens against Gatling's sign-in service, where users sign in from their browser](https://github.com/gatling/terraform-aws-ai-server/raw/main/docs/architecture.png)

## Features

- Runs the Gatling AI Server as one ECS Fargate task, never two at once
- Serves it over HTTPS on an internet-facing Application Load Balancer, with your ACM certificate
- Reads the model API key and the MCP request state key from AWS Secrets Manager
- Passes any other setting of the server as an environment variable
- Sends the server's log to CloudWatch Logs, encrypted with your KMS key if you give one
- Writes the load balancer's access logs to your S3 bucket if you give one
- Creates the IAM roles and the security groups it needs

## Prerequisites

- Terraform `>= 1.5`
- AWS provider `>= 6.0`
- An AWS identity to run Terraform with, allowed the following actions, by service. They create, read, tag, update and
  delete what the module manages:
  - ECS: `ecs:CreateCluster`, `ecs:DescribeClusters`, `ecs:DeleteCluster`, `ecs:RegisterTaskDefinition`,
    `ecs:DescribeTaskDefinition`, `ecs:DeregisterTaskDefinition`, `ecs:CreateService`, `ecs:DescribeServices`,
    `ecs:UpdateService`, `ecs:DeleteService`, `ecs:TagResource`, `ecs:UntagResource`;
  - CloudWatch Logs: `logs:CreateLogGroup`, `logs:DescribeLogGroups`, `logs:PutRetentionPolicy`,
    `logs:DeleteRetentionPolicy`, `logs:DeleteLogGroup`, `logs:ListTagsForResource`, `logs:TagResource`,
    `logs:UntagResource`, and, to set, change or remove `task.cloudwatch_logs.kms_key_arn` on a log group the module
    already created, `logs:AssociateKmsKey` and `logs:DisassociateKmsKey`;
  - KMS, with `task.cloudwatch_logs.kms_key_arn`: `kms:DescribeKey` on that key, which CloudWatch Logs checks when it
    creates the log group with the key;
  - IAM: `iam:CreateRole`, `iam:GetRole`, `iam:ListRolePolicies`, `iam:ListAttachedRolePolicies`,
    `iam:ListInstanceProfilesForRole`, `iam:DeleteRole`, `iam:TagRole`, `iam:UntagRole`, `iam:CreatePolicy`,
    `iam:GetPolicy`, `iam:GetPolicyVersion`, `iam:ListPolicyVersions`, `iam:CreatePolicyVersion`,
    `iam:DeletePolicyVersion`, `iam:DeletePolicy`, `iam:TagPolicy`, `iam:UntagPolicy`, `iam:AttachRolePolicy`,
    `iam:DetachRolePolicy`, `iam:PassRole` on the two roles the module creates, `<name>-role` and
    `<name>-execution-role`, and, for each of `AWSServiceRoleForECS` and `AWSServiceRoleForElasticLoadBalancing` the
    account does not have yet, `iam:CreateServiceLinkedRole` for `ecs.amazonaws.com` or
    `elasticloadbalancing.amazonaws.com`: ECS and Elastic Load Balancing create these service-linked roles when the
    module creates its resources;
  - Elastic Load Balancing: `elasticloadbalancing:CreateLoadBalancer`, `elasticloadbalancing:DescribeLoadBalancers`,
    `elasticloadbalancing:DescribeLoadBalancerAttributes`, `elasticloadbalancing:ModifyLoadBalancerAttributes`,
    `elasticloadbalancing:DescribeCapacityReservation`, `elasticloadbalancing:SetSecurityGroups`,
    `elasticloadbalancing:SetSubnets`, `elasticloadbalancing:DeleteLoadBalancer`,
    `elasticloadbalancing:CreateTargetGroup`, `elasticloadbalancing:DescribeTargetGroups`,
    `elasticloadbalancing:DescribeTargetGroupAttributes`, `elasticloadbalancing:ModifyTargetGroup`,
    `elasticloadbalancing:ModifyTargetGroupAttributes`, `elasticloadbalancing:DeleteTargetGroup`,
    `elasticloadbalancing:CreateListener`, `elasticloadbalancing:DescribeListeners`,
    `elasticloadbalancing:DescribeListenerAttributes`, `elasticloadbalancing:ModifyListener`,
    `elasticloadbalancing:DeleteListener`, `elasticloadbalancing:DescribeTags`, `elasticloadbalancing:AddTags`,
    `elasticloadbalancing:RemoveTags`;
  - EC2: `ec2:CreateSecurityGroup`, `ec2:DescribeSecurityGroups`, `ec2:AuthorizeSecurityGroupIngress`,
    `ec2:AuthorizeSecurityGroupEgress`, `ec2:RevokeSecurityGroupIngress`, `ec2:RevokeSecurityGroupEgress`,
    `ec2:DeleteSecurityGroup`, `ec2:CreateTags`, `ec2:DeleteTags`, `ec2:DescribeSubnets`,
    `ec2:DescribeNetworkInterfaces`, and `ec2:DescribeAccountAttributes`, `ec2:DescribeAddresses`,
    `ec2:DescribeAvailabilityZones`, `ec2:DescribeInternetGateways`, `ec2:DescribeVpcs` and
    `ec2:ValidateSecurityGroupQuotasForInterface`, which Elastic Load Balancing also requires to create the load
    balancer and the target group.
- A VPC with:
  - at least two public subnets in different Availability Zones for the load balancer, each a `/27` or larger with at
    least eight free IP addresses;
  - subnets for the task, in Availability Zones of the load balancer's subnets: public subnets, where the task gets a
    public IP address (`task.assign_public_ip = true`, the default), or private subnets with a NAT gateway
    (`task.assign_public_ip = false`). The task connects out over HTTPS to Docker Hub, which serves its image, to
    `auth.gatling.io`, which signs users in, and to your model endpoint. Allow `api.gatling.io` too: it is the Gatling
    Enterprise API, which upcoming releases of the server call.
- A hostname for the server, such as `gatling-ai.example.com`, in a DNS zone you manage, and an ACM certificate for it
  in the region you deploy to.
- An OpenAI-compatible model endpoint, the model's name, and an API key.
- A Gatling Enterprise account for each user.

> [!IMPORTANT]
> This module does **not** create any networking resources (VPC, subnets, NAT gateway), the certificate, or the DNS
> record. The first ones must be provided as inputs; you create the DNS record once the module is applied.

## Install

### 1. Store the secrets in AWS Secrets Manager

```console
aws secretsmanager create-secret --name gatling-ai-server/model-api-key --secret-string '<ModelAPIKey>'
aws secretsmanager create-secret --name gatling-ai-server/request-state-key --secret-string "$(openssl rand -base64 32)"
```

Each command prints the secret's `ARN`: pass it whole, with the hyphen and 6 random characters Secrets Manager adds to
the name, since the module grants access to that exact ARN. The request state key signs the questions the server asks
stateless MCP clients: without it, those clients are asked no question, and the server logs a warning at startup.

A secret encrypted with a customer managed KMS key also needs `kms:Decrypt` on that key for the role
`<name>-execution-role` the module creates.

### 2. Add the module

```hcl
module "ai_server" {
  source  = "gatling/ai-server/aws"
  version = "~> 0.1"

  vpc_id = "<VpcId>"

  load_balancer = {
    subnets         = ["<PublicSubnetId1>", "<PublicSubnetId2>"]
    certificate_arn = "<CertificateARN>"
  }

  task = {
    subnets = ["<PublicSubnetId1>", "<PublicSubnetId2>"]
    image   = "gatlingcorp/gatling-ai-server:<Version>"
  }

  server = {
    public_base_url = "https://gatling-ai.example.com"
    model = {
      base_url           = "<ModelEndpointBaseURL>"
      name               = "<ModelName>"
      api_key_secret_arn = "<ModelApiKeySecretARN>"
    }
    request_state_key_secret_arn = "<RequestStateKeySecretARN>"
  }
}
```

> [!WARNING]
> Pin `task.image` to a release version in production, and upgrade on purpose. The default,
> `gatlingcorp/gatling-ai-server:latest`, points to the version Gatling published last, and every new task pulls it
> again: a restart can change the version.

The [complete example](example/) lists every input.

### 3. Apply it

```console
terraform init
terraform apply
```

### 4. Point the hostname at the load balancer

With Route 53, add an alias record:

```hcl
resource "aws_route53_record" "ai_server" {
  zone_id = "<HostedZoneId>"
  name    = "gatling-ai.example.com"
  type    = "A"

  alias {
    name                   = module.ai_server.load_balancer_dns_name
    zone_id                = module.ai_server.load_balancer_zone_id
    evaluate_target_health = false
  }
}
```

With another DNS provider, create a `CNAME` record from the hostname to the `load_balancer_dns_name` output.

### 5. Check the server

```console
curl -fsS https://gatling-ai.example.com/q/health/ready
curl -i https://gatling-ai.example.com/mcp
```

The first answers once the server is ready. The second answers `401 Unauthorized`, with a `WWW-Authenticate` header
whose `resource_metadata` URL starts with `server.public_base_url`: if it doesn't, fix that input.

The server's log is in the CloudWatch log group `/ecs/<name>-service`:

```console
aws logs tail /ecs/gatling-ai-server-service --follow
```

### 6. Convert a first plan

Add the server to your AI assistant, for example Claude Code:

```console
claude mcp add --transport http --scope user gatling-ai https://gatling-ai.example.com/mcp
```

Then run `/mcp` in Claude Code, choose `gatling-ai`, and sign in with your Gatling Enterprise account. The
[documentation](https://docs.gatling.io/ai/server/connect/) covers the other assistants.

From a clone of this repository, ask your assistant:

```text
Convert samples/EcommApp.zip to a Gatling simulation.
```

[`samples/EcommApp.zip`](samples/EcommApp.zip) holds the JMeter plan of an e-commerce site and the two CSV files it
reads.

## Inputs

| Name | Description | Default |
|---|---|---|
| `name` | Name of the deployment: the load balancer and its target group take it, the other resources start with it. 1 to 32 letters, digits and hyphens | `"gatling-ai-server"` |
| `vpc_id` | ID of the VPC of the subnets | required |
| `load_balancer.subnets` | At least two public subnets, in different Availability Zones | required |
| `load_balancer.certificate_arn` | ARN of the ACM certificate of the public base URL's hostname | required |
| `load_balancer.ingress_cidrs` | IPv4 CIDR blocks allowed to reach the load balancer on port 443 | `["0.0.0.0/0"]` |
| `load_balancer.access_logs.bucket` | Name of the S3 bucket the load balancer writes its [access logs](#write-the-load-balancers-access-logs-to-s3) to; without `load_balancer.access_logs`, it writes none | `null` |
| `load_balancer.access_logs.prefix` | Prefix of the access logs' keys in the bucket | `null` |
| `task.subnets` | Subnets of the task, in Availability Zones of `load_balancer.subnets` | required |
| `task.security_groups` | Up to four security groups added to the task's own | `[]` |
| `task.assign_public_ip` | Gives the task a public IP address, for public subnets | `true` |
| `task.cpu` | CPU units of the task, with `task.memory` a [size Fargate supports](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/fargate-tasks-services.html#fargate-tasks-size) | `1024` |
| `task.memory` | Memory of the task, in MiB | `2048` |
| `task.cpu_architecture` | `X86_64` or `ARM64` | `"X86_64"` |
| `task.image` | Image of the server | `"gatlingcorp/gatling-ai-server:latest"` |
| `task.environment` | Other settings of the server, as environment variables | `{}` |
| `task.cloudwatch_logs.retention_in_days` | Days the server's log is kept | `30` |
| `task.cloudwatch_logs.kms_key_arn` | ARN of the [KMS key the server's log is encrypted with](#encrypt-the-servers-log-with-your-kms-key); without it, CloudWatch Logs encrypts the log with a key AWS manages | `null` |
| `server.public_base_url` | The `https://` URL clients reach the server at, with no path | required |
| `server.model.base_url` | Root of the OpenAI-compatible model endpoint, such as `https://api.openai.com/v1` | required |
| `server.model.name` | Name of the model at the provider | required |
| `server.model.api_key_secret_arn` | Full ARN of the Secrets Manager secret holding the model API key | required |
| `server.request_state_key_secret_arn` | Full ARN of the Secrets Manager secret holding the MCP request state key | `null` |
| `tags` | Tags added to every resource | `{}` |

### Other settings of the server

`task.environment` passes any other setting the server reads, as listed in the
[configuration reference](https://docs.gatling.io/ai/server/configuration/):

```hcl
task = {
  subnets = ["<SubnetId>"]
  environment = {
    QUARKUS_LOG_CONSOLE_JSON_ENABLED = "true"
  }
}
```

- The load balancer closes a connection after 630 seconds of silence, and a tool call answers at its end: keep
  `GATLING_SERVER_SYNC_TIMEOUT` at or below its default, `PT9M30S`.
- Put no secret there: the environment is readable in the task definition and stored in the Terraform state. The module
  refuses the variables it sets from `server`.

### Encrypt the server's log with your KMS key

CloudWatch Logs encrypts the server's log with a key AWS manages. To encrypt it with a key of yours, give the key's ARN:

```hcl
task = {
  subnets = ["<SubnetId>"]
  cloudwatch_logs = {
    kms_key_arn = "arn:aws:kms:<Region>:<AccountId>:key/<KeyId>"
  }
}
```

The key must be a symmetric KMS key in the region you deploy to, and its key policy must let CloudWatch Logs use it for
the log group, as [AWS documents](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/encrypt-log-data-kms.html):

```json
{
  "Effect": "Allow",
  "Principal": { "Service": "logs.<Region>.amazonaws.com" },
  "Action": ["kms:Encrypt", "kms:Decrypt", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"],
  "Resource": "*",
  "Condition": {
    "ArnEquals": {
      "kms:EncryptionContext:aws:logs:arn": "arn:aws:logs:<Region>:<AccountId>:log-group:/ecs/<name>-service"
    }
  }
}
```

The module grants the role `<name>-execution-role`, which writes the log, the KMS actions on that key that CloudWatch
Logs needs, only through CloudWatch Logs (`kms:ViaService`). That grant takes effect when the key policy lets IAM
policies grant access to the key, as the default key policy does. Whoever reads the log needs the same actions.

### Write the load balancer's access logs to S3

The load balancer writes no access logs. To write them to an S3 bucket of yours, give its name:

```hcl
load_balancer = {
  subnets         = ["<PublicSubnetId1>", "<PublicSubnetId2>"]
  certificate_arn = "<CertificateARN>"
  access_logs = {
    bucket = "<AccessLogsBucketName>"
    prefix = "gatling-ai-server"
  }
}
```

As [AWS documents](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/enable-access-logging.html),
the bucket must be in the region you deploy to and encrypted with Amazon S3 managed keys (SSE-S3), the only server-side
encryption access logs support. Its bucket policy must let Elastic Load Balancing write to it:

```json
{
  "Effect": "Allow",
  "Principal": { "Service": "logdelivery.elasticloadbalancing.amazonaws.com" },
  "Action": "s3:PutObject",
  "Resource": "arn:aws:s3:::<AccessLogsBucketName>/gatling-ai-server/AWSLogs/<AccountId>/*"
}
```

Without a prefix, the resource is `arn:aws:s3:::<AccessLogsBucketName>/AWSLogs/<AccountId>/*`. The prefix must not
contain `AWSLogs`: Elastic Load Balancing adds `AWSLogs/<AccountId>/` after it. Setting `load_balancer.access_logs`
back to `null` turns the access logs off.

## Outputs

| Name | Description |
|---|---|
| `load_balancer_dns_name` | DNS name of the load balancer, which the public base URL's hostname points to |
| `load_balancer_zone_id` | Route 53 hosted zone ID of the load balancer, for an alias record |
| `url` | The server's public base URL, with no trailing slash: MCP clients connect to it followed by `/mcp` |

## Data and restarts

The server keeps nothing across a restart. As the Gatling Control Plane's module, this module gives the task no
persistent storage: every time the task stops, after an apply that changes it, a Fargate maintenance, or a crash, the
server loses:

- the conversions in progress, the uploads, and the download links, which it keeps in memory;
- the day's model token count, so the model token quota starts over.

ECS starts the new task once the old one has stopped, so the server is unavailable in between: two tasks never run at
once, since a second one would hold none of the first one's conversions.

ECS reads the secrets when a task starts. After you change a secret's value, start a new task:

```console
aws ecs update-service --cluster <name>-cluster --service <name>-service --force-new-deployment
```

## Upgrade

Set `task.image` to the new version and apply. The running task stops, with its conversions, before the new one
starts.

## Uninstall

```console
terraform destroy
```

The log group goes with the module; the access logs stay in your bucket, and your KMS key stays as it is. Then delete
the DNS record and the secrets:

```console
aws secretsmanager delete-secret --secret-id <SecretARN>
```

## Examples

- [Complete example](example/)

## Requirements

| Name                                                          | Version |
|---------------------------------------------------------------|---------|
| [terraform](https://www.terraform.io/)                        | >= 1.5  |
| [aws](https://registry.terraform.io/providers/hashicorp/aws/) | >= 6.0  |

## Providers

| Name                                                          |
|---------------------------------------------------------------|
| [aws](https://registry.terraform.io/providers/hashicorp/aws/) |

## Resources

| Name                             | Type        |
|----------------------------------|-------------|
| `aws_ecs_cluster`                | resource    |
| `aws_ecs_task_definition`        | resource    |
| `aws_ecs_service`                | resource    |
| `aws_cloudwatch_log_group`       | resource    |
| `aws_iam_role`                   | resource    |
| `aws_iam_policy`                 | resource    |
| `aws_iam_role_policy_attachment` | resource    |
| `aws_lb`                         | resource    |
| `aws_lb_target_group`            | resource    |
| `aws_lb_listener`                | resource    |
| `aws_security_group`             | resource    |
| `aws_partition`                  | data source |
| `aws_region`                     | data source |
| `aws_subnet`                     | data source |

## Documentation

- [Gatling AI Server](https://docs.gatling.io/ai/server/)

## License

Apache 2.0 — see [LICENSE](LICENSE) for details.
