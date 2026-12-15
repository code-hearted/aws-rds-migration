# Requirements

## Tools

| Tool | Version | Used for |
|---|---|---|
| Terraform | ≥ 1.11 | Write-only arguments keep the DB password out of state |
| AWS CLI | v2 (2.32+ for `aws login`) | Sign-in, outputs, smoke test, Session Manager |
| Session Manager plugin | latest | `aws ssm start-session` |
| Bash | 4+ | `tests/smoke-test.sh` |
| Git, GitHub CLI (`gh`) | latest | Branches and the GitHub repository |

## AWS

- An account where you can create VPC, EC2, RDS, IAM, SSM, CloudWatch and SNS resources.
- Credentials configured locally: `aws login`, `aws configure` or SSO, with `AWS_PROFILE` set. See [getting started](getting-started.md#2-configure-aws-credentials).
- Defaults are Free Tier eligible: `t3.micro` (EC2) and `db.t4g.micro` (RDS).
- Service quotas: 1 VPC, 1 EC2 instance, 1 RDS instance (defaults are enough).

## Minimum IAM permissions for the deployer

Full access to `ec2`, `rds`, `ssm`, `cloudwatch`, `logs`, `sns`, plus `iam:*Role*`, `iam:*InstanceProfile*`, `iam:PassRole`. For a personal sandbox, `AdministratorAccess` is simplest; for shared accounts, scope a role to these services.
