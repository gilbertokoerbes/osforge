---
name: stack-aws-terraform
description: Conventions for projects on AWS provisioned with Terraform - Lambda, API Gateway, Cognito, Aurora PostgreSQL, S3 and CloudFront, deployed by GitHub Actions with OIDC. Use in those projects when writing or reviewing .tf files, planning or running a deploy, changing a Lambda API, or hosting a frontend. Not for Vercel, Supabase, CDK, SAM or Amplify projects.
license: MIT
metadata:
  source: "osforge"
---

# Stack: AWS with Terraform

Part of the `aws-terraform` pack. The project's own rules and existing `.tf` files win over it.

**Iron Law:** `READ THE PLAN BEFORE ANY APPLY, AND A HUMAN APPROVES THE APPLY`

## Reference architecture

| Layer | Choice |
|---|---|
| Frontend | React + Vite build in a private S3 bucket, served by CloudFront |
| API | API Gateway → Lambda (Node.js + TypeScript, one bundle per service, built with esbuild) |
| Sign-in | Cognito user pool, authorizer on API Gateway |
| Database | Aurora PostgreSQL Serverless v2 in private subnets, Prisma migrations |
| Infrastructure | Terraform, state in S3 |
| CI/CD | GitHub Actions, AWS role assumed through OIDC |

## Terraform

- **Versions**: pin `required_version` and the providers. Commit `.terraform.lock.hcl` in each root module.
- **State**: S3 backend with versioning, encryption and `use_lockfile = true`. Split states by blast radius: shared
  platform, databases, and one state per tenant or environment. Never edit a state by hand.
- **One owner per resource**: Terraform, or CloudFormation / Serverless Framework, never both. To move one, import it
  and check for an empty plan before removing the old owner.
- **Offline checks** (no credentials): `terraform fmt -check -recursive`, then `terraform init -backend=false` and
  `terraform validate` in each root.
- **Plan**: `terraform plan -out=tfplan`, then `terraform show -json tfplan`. Stop on any `delete` or `replace` of
  something that holds data or identity: Aurora, Cognito, S3, CloudFront, API Gateway, VPC. Give these
  `prevent_destroy` or deletion protection.
- **Apply** only the saved plan file, from CI, after approval. Never `-auto-approve`, and never `-target` as a routine.
- **Secrets**: SSM Parameter Store or Secrets Manager. Values in variables and outputs end up in the state, so treat the
  state as a secret.

## Application

- **Build once**: publish each Lambda bundle as a versioned artifact. Terraform points to the version.
- **Connections**: every concurrent Lambda opens its own pool. Keep the pool small and check it against the database limit.
- **Migrations**: run them from inside the VPC, before the code that needs them. Expand first, contract in a later deploy.
- **Tenants**: use the project's isolation model. With one database per tenant, choose the connection from the verified
  token, never from client input. Row-level policies are then not required.
- **Frontend deploy**: upload hashed assets first and `index.html` last with a short cache, then invalidate `index.html`.
- **Rollback**: previous Lambda artifact and previous frontend build. A migration is rolled forward, not back.

## After a deploy

Run a read-only smoke test of the real path (Cognito → API Gateway → Lambda → database). A clean plan does not prove the
authorizer, CORS or the bundle. Then check errors and duration in CloudWatch.

## AWS skills

The pack also installs skills of the official AWS toolkit. Read the whole file of the one that fits: Antigravity loads
only the first 24,000 bytes of a skill by itself.

| Need | Skill |
|---|---|
| Lambda, API Gateway, events | `aws-serverless` |
| Cognito, authorizers | `aws-auth` |
| Roles and policies | `aws-iam` |
| Aurora and other databases | `aws-database` |
| CloudFront, Route 53, WAF | `aws-networking` |
| Alarms, logs, traces | `aws-observability` |
| Find the cause of an incident | `aws-investigation` |
| SDK calls in code | `aws-sdk-usage` |

Others are installed one at a time with `install-skill <name>`; `install-skill --list aws` shows them.

They know nothing about this project. When one recommends the console, `aws` commands that create or change resources,
CDK, SAM, CloudFormation or Amplify, **write the change in Terraform instead**. Use the AWS CLI for reading.
