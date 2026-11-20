# Working in this repository

`terraform-aws-ai-server` is the Terraform module `gatling/ai-server/aws`: it runs the Gatling AI Server, the MCP
server Gatling Enterprise customers host to convert JMeter plans to Gatling, as one ECS Fargate task behind an HTTPS
Application Load Balancer. It is modelled on `gatling/terraform-aws-control-plane` and kept to the bare minimum that
works.

Its design is recorded in the vault task
[Deploy gatling-ai-server on AWS with a Terraform module (2026-11-19)](https://github.com/gatling/gatling-agent-vault/blob/main/Tasks/2026/11/Deploy%20gatling-ai-server%20on%20AWS%20with%20a%20Terraform%20module%20%282026-11-19%29.md),
in `gatling/gatling-agent-vault`, and its journal. The server's settings are listed in `gatling/gatling-agent-poc`, in
`gatling-mcp-quarkus/application/gatling-ai-server/src/main/docker/README.md`: check a setting's name there before
using it. The customer documentation is https://docs.gatling.io/ai/server/.

## Layout

| Path | What it holds |
|---|---|
| `versions.tf` | Terraform and AWS provider versions |
| `variables.tf` | The inputs, kebab-case, as objects with `optional()` defaults and `validation` blocks |
| `main.tf` | The locals (the container's environment and secrets) and the data sources |
| `ecs.tf`, `iam.tf`, `alb.tf` | The service, task and log group; the two roles; the load balancer and security groups |
| `outputs.tf` | The outputs, kebab-case |
| `example/main.tf` | A complete example with placeholders; its `source = "../"` stands for `gatling/ai-server/aws` |
| `samples/EcommApp.zip` | A JMeter plan to try a first conversion with |

## Check a change

```bash
terraform fmt -check -recursive
terraform init -backend=false && terraform validate
(cd example && terraform init -backend=false && terraform validate)
rm -rf .terraform .terraform.lock.hcl example/.terraform example/.terraform.lock.hcl
```

The `Build` workflow runs the first three on every pull request, as the check `build`. A change to an input or an
output updates the README's tables and `example/main.tf` in the same commit.

## Conventions

- Commit subjects are conventional, `type: summary` (`feat`, `fix`, `chore`, `docs`), with no scope.
- Every user-visible change adds one bullet to `CHANGELOG.md`: one sentence, starting with a verb, as the existing
  bullets. The file holds `No changes` when nothing is pending; the release publishes it as the release's notes.
- Pull request bodies follow the template of `gatling-agent-poc`'s `pr` skill: one `Closes:` or `Task:` line naming
  the vault task, then the sections Merge Danger, TL;DR, Why, Sketch and Evidence, in that order.
- Dependabot's pull requests are squashed and merged by the `Auto Merge` workflow once their `Build` passes.
- `main` requires signed commits: the `Release` workflow makes its commits through GitHub's API, which signs them
  (`.github/scripts/commit-via-api.sh`), never with `git push`.

## Release

A person runs the `Release` workflow by hand, from the Actions tab, on `main`, and picks the bump. It tags `vX.Y.Z`,
publishes `CHANGELOG.md` as the GitHub release's notes, then resets `CHANGELOG.md` to `No changes`. The Terraform
Registry publishes each `v*` tag. Versions are semver: the first release, `0.1.0`, is the bump `minor`, since the
action starts from `0.0.0` when no tag exists. A `*-milestone` bump only pushes a tag, with no release and no reset.

## Invariants

A change keeps every one of them:

- **One task, never two.** `desired_count` 1, `deployment_minimum_healthy_percent` 0, `deployment_maximum_percent`
  100: the server keeps its state in memory and in one SQLite file, so a second task would split it.
- **The load balancer's idle timeout is at least 630 s.** A tool call answers at its end, up to 9 min 30 s after it
  starts (`GATLING_SERVER_SYNC_TIMEOUT`), and the timeout stays 60 s above that.
- **Secrets only as Secrets Manager ARNs.** The model API key and the request state key reach the container as ECS
  `secrets`; never a secret value in an input, the environment or the state.
- **A writable root file system.** No `readonlyRootFilesystem` and no volume on `/tmp`: a Fargate bind volume is
  `root:root 0755`, which the image's user, `1001`, cannot write to.
- **Ephemeral data.** No EFS and no persistent volume: the server's data resets at each restart, and the README says
  so.
