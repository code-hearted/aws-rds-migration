Self-managed databases on EC2 require manual patching, backups, and scaling. This project shows you how to migrate one to Amazon RDS, which handles all of that automatically — using only Terraform and a shell script, with zero downtime for a small database.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/assets/images/github-rds-migration-banner.png">
    <img src=".github/assets/images/github-rds-migration-banner.png" alt="Database migration: MariaDB on EC2 to Amazon RDS for MySQL">
  </picture>
</p>

## Overview

You migrate a local MariaDB database on EC2 to Amazon RDS for MySQL, with all infrastructure built as code in Terraform.

### What this demonstrates

| # | Skill | How | Where |
|---|-------|-----|-------|
| 1 | Infrastructure as Code (IaC) | Terraform modules: network (VPC, subnets, internet gateway, security groups), compute (EC2 source host, IAM role), database (RDS for MySQL, Parameter Store), monitoring (CloudWatch, SNS). User data installs MariaDB and loads the sample data. Repeatable deployments with version-controlled infrastructure | [`infra/terraform`](infra/terraform) |
| 2 | Database migration and cutover | `mysqldump` → compatibility fixes → TLS import → verification → zero-downtime cutover via Parameter Store. Blue-green migration pattern with instant rollback capability | [`app/scripts`](app/scripts) |
| 3 | Observability and incident response | CloudWatch dashboard with 8 metrics, 4 proactive alarms → SNS notifications, centralized logging (error and slow query logs). Includes runbook procedures for alarm response | [`monitoring`](monitoring) |

**Services:** Amazon RDS, Amazon EC2, Amazon CloudWatch · Amazon VPC, AWS Systems Manager (Parameter Store, Session Manager), IAM, Amazon SNS

**Tools**: Terraform, AWS CLI, Bash, mysqldump, Git

**DevOps/CloudOps practices:** Infrastructure as Code, automated provisioning, zero-downtime deployment, blue-green migration, observability, proactive alerting, incident response runbooks, secrets management, automated backups

![Architecture](architecture/architecture-diagram.png)

### How it works

1. Terraform builds the VPC, the EC2 source host and RDS for MySQL 8.4 in private subnets, and stores the master password in Parameter Store (`/rds-migration/rds/master-password`).
2. On first boot, the host installs MariaDB, loads the sample `appdb` and starts a web page that reads its database host from Parameter Store on every request.
3. Over Session Manager, you run `mysqldump` to copy `appdb` to RDS over TLS; a row count check confirms the two match.
4. You change one parameter, `/rds-migration/app/db-host`, from `127.0.0.1` to the RDS endpoint — the web page switches to RDS. Setting it back rolls back.
5. CloudWatch collects RDS metrics and logs; four alarms (such as `rds-migration-rds-cpu-high`) notify the SNS topic `rds-migration-alarms`, which emails you.

Components and design decisions: [architecture](docs/architecture.md).  
Data flow: [data flow](architecture/data-flow.md).

### Key concepts

| Pattern | Implementation | Benefit |
|---|---|---|
| **Infrastructure as Code** | All infrastructure defined in Terraform, version-controlled, repeatable. Build with `terraform apply`, destroy with `terraform destroy`. No manual console clicking | Consistent environments, disaster recovery, audit trail, easy rollback to previous versions |
| **Zero-downtime deployment** | Parameter Store decouples configuration from code. Web page reads database host on every request. Cutover is a single parameter change—no restart, no downtime | Business continuity during migrations, instant rollback capability |
| **Blue-green migration** | Both databases run during migration. Source (blue) handles traffic until verification completes, then cutover to RDS (green). Can switch back if issues arise | Risk mitigation, safe migrations, easy rollback |
| **Secrets management** | Passwords in Parameter Store (encrypted), never in code. Terraform ephemeral values keep secrets out of state. Rotation is a version bump | Security, compliance, audit trails, no credentials in git |
| **Observability** | CloudWatch metrics every 60s, centralized logs, custom dashboard, Logs Insights queries | Real-time visibility, performance analysis, capacity planning |
| **Proactive monitoring** | 4 CloudWatch alarms (CPU, storage, memory, connections) with SNS notifications. Alert before incidents, not after | Incident prevention, reduced MTTR (mean time to recovery), SLA compliance |
| **Zero-trust network** | RDS in private subnets, security groups allow only necessary traffic, Session Manager instead of SSH, TLS required | Defense in depth, reduced attack surface, compliance (PCI-DSS, HIPAA) |
| **Automated operations** | Runbook procedures for password rotation, backup restore, alarm response. Validation scripts (`smoke-test.sh`, `verify-migration.sh`) | Reduced human error, faster incident response, standardized procedures |

### Results

| Before: local MariaDB | After: Amazon RDS for MySQL |
|---|---|
| ![Web page reading the local MariaDB](evidence/03-web-before.png) | ![Web page reading RDS after the cutover](evidence/07-web-after.png) |

Every step: [evidence](evidence/README.md).

### Cost

**Free Tier cost (November 2026): $0.** Every resource is Free Tier eligible. Without Free Tier allowances or credits, it costs about $28.80 for a full month in `eu-west-2` ([AWS Pricing Calculator estimate](https://calculator.aws/#/estimate?id=31a0c6f852a9b6b90981f650a555aac75e0573f5), November 2026):

| Service | Size | Cost per month |
|---|---|---|
| RDS for MySQL | `db.t4g.micro`, Single-AZ, 20 GiB gp3 | $15.80 |
| EC2 | `t3.micro`, 8 GiB gp3 | $9.35 |
| Public IPv4 address | 1 | $3.65 |
| CloudWatch, Parameter Store, SNS | 4 alarms, 1 dashboard, standard parameters, email | Free |
| **Total** | | **$28.80** |

A 3-hour run costs about $0.12. Run `terraform destroy` when done. Details: [cost](docs/cost.md).

## Prerequisites

- An AWS account, and an IAM identity that can create VPC, EC2, RDS, IAM, Systems Manager, CloudWatch and SNS resources
- Terraform ≥ 1.11
- AWS CLI v2 with the Session Manager plugin, signed in (`aws sts get-caller-identity` shows your account)
- Region: `eu-west-2` (change it in `terraform.tfvars`)

Installation and deployment: [deployment guide](docs/deployment.md). Technical deep-dive: [technical reference](docs/technical.md).

## Deployment steps

```bash
git clone https://github.com/code-hearted/aws-rds-migration.git
cd aws-rds-migration/infra/terraform
cp terraform.tfvars.example terraform.tfvars   # set region, optional alarm_email
terraform init
terraform plan -out tfplan                     # review what will be created
terraform apply tfplan
```

Creates 36 resources in 10–15 minutes, mostly RDS. If you set `alarm_email`, confirm the AWS subscription email or alarm notifications won't arrive.

## Deployment validation

From `infra/terraform`:

```bash
aws rds describe-db-instances --region eu-west-2 --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].[DBInstanceStatus,StorageEncrypted,PubliclyAccessible]' --output text
# available  True  False

aws ssm describe-instance-information --region eu-west-2 \
  --filters "Key=InstanceIds,Values=$(terraform output -raw source_instance_id)" \
  --query 'InstanceInformationList[0].PingStatus' --output text
# Online

aws ssm get-parameters-by-path --region eu-west-2 --path /rds-migration --recursive \
  --query 'Parameters[].[Name,Type]' --output table
# 4 parameters: app/db-host, app/db-user, app/db-password, rds/master-password (the passwords are SecureString)

aws cloudwatch describe-alarms --region eu-west-2 --alarm-name-prefix rds-migration-rds- \
  --query 'MetricAlarms[].[AlarmName,StateValue]' --output table
# 4 alarms, OK
```

## Running the project

### 1. Access web interface

In a second terminal, from `infra/terraform`, start the port forward and leave it running:

```bash
$(terraform output -raw web_command)           # then open http://localhost:8080
```

The page shows a grey box, **Local MariaDB on the source host**.

### 2. Execute database migration

```bash
$(terraform output -raw connect_command)       # Session Manager shell on the source host, no SSH

# on the host
sudo git clone https://github.com/code-hearted/aws-rds-migration.git /opt/rds-migration
cd /opt/rds-migration/app/scripts
sudo ./migrate-mariadb-to-rds.sh               # dump, fix for MySQL, import over TLS, create appuser
sudo ./verify-migration.sh                     # every table OK, "All tables match."
```

### 3. Zero-downtime cutover (blue-green deployment)

On your machine, point the page at RDS, then refresh it:

```bash
aws ssm put-parameter --region eu-west-2 --overwrite \
  --name /rds-migration/app/db-host --value "$(terraform output -raw rds_endpoint)"   # RDS endpoint from Terraform, written to Parameter Store
```

The page shows a green box, **Amazon RDS for MySQL**, with the same data. 

**Rollback procedure:** Run the same command with `--value 127.0.0.1` to instantly switch back to the source database.

### 4. Observability and incident response

```bash
terraform output dashboard_url                               # open CloudWatch dashboard

aws cloudwatch set-alarm-state --region eu-west-2 --alarm-name rds-migration-rds-cpu-high \
  --state-value ALARM --state-reason "Notification test"     # test alert notification path
```

Full walkthrough with operational procedures (password rotation, backup/restore, alarm response): [deployment guide](docs/deployment.md).

## Next steps

- **Near-zero downtime:** replace `mysqldump` with DMS and CDC, so writes continue during the migration.
- **Different engine:** for a move such as Oracle → PostgreSQL, convert the schema first with AWS Schema Conversion Tool (SCT). It isn't needed for MariaDB → MySQL.
- **High availability:** Multi-AZ (`db_multi_az = true`). Leaves the Free Tier.
- **Secrets rotation:** move passwords to AWS Secrets Manager with automatic rotation.
- **Public website:** an Application Load Balancer with HTTPS (ACM certificate) across two public subnets in different AZs, and the instance in a private subnet.

## What I learned

- **MariaDB → MySQL isn't a straight copy.** Newer MariaDB dumps include a sandbox-mode command that MySQL clients don't understand, and RDS rejects `DEFINER` clauses (error 1227). I expected the two engines to be nearly identical and they mostly are — but those two edge cases would have broken an unscripted migration silently. It taught me to always test the import on a throwaway instance before the real cutover.

- **A migration creates two independent databases the moment you cut over.** Any write to RDS after that point is gone if you roll back. I'd assumed rollback was always safe, but it's only safe if you haven't written new data to the target yet. For a database with active writes, `mysqldump` isn't enough — you'd need DMS with change data capture so both sides stay in sync up to the last second.

- **CloudWatch alarms silently drop notifications if the SNS topic uses the AWS managed KMS key.** There's no error — the alarm fires, the publish just disappears. I only found it by checking the alarm action history. The fix (use a customer managed key with the right key policy) is straightforward once you know the cause, but it's the kind of thing that would go unnoticed in production until an incident happened and nobody got the email.

- **Terraform write-only arguments keep secrets out of state.** The RDS master password is never written to the plan or state file — Terraform sends it directly to AWS and forgets it. Rotating it is a one-line version bump. I'd previously assumed the only way to avoid secrets in state was to manage them outside Terraform entirely, so this changed how I'd approach secrets in future projects.

- **Small assumptions break automation in hard-to-diagnose ways.** `$(terraform output -raw …)` silently drops output if the value contains quotes. The web page fails to connect if the host is `localhost` instead of `127.0.0.1` because the MySQL client treats them differently (socket vs TCP). Neither failure gives you an obvious error message pointing at the real cause. I now treat every string that crosses a tool boundary as something that needs explicit testing.

## Clean-up

```bash
cd infra/terraform
terraform destroy                              # "Destroy complete! Resources: 36 destroyed."
```

This also removes a restored copy if you made one. Snapshot verification and cleanup procedure: [deployment guide, cleanup](docs/deployment.md#5-cleanup).

## Repository layout

```
.
├── app/scripts/          migration, verification and optional test scripts
├── architecture/         diagram (.drawio + .png) and data flow
├── docs/                 deployment guide, configuration, architecture, ...
├── infra/
│   ├── scripts/          user-data.sh: MariaDB, sample data, web page
│   └── terraform/        root module + modules/{network,compute,database,monitoring}
├── monitoring/           dashboard template and alarm reference
├── evidence/             evidence of each step (screenshots)
└── tests/                post-deploy checks in one script
```

## Documentation

| Topic | |
|---|---|
| **Technical reference** | [Technical reference](docs/technical.md) — VPC design, security groups, IAM, RDS, CloudWatch, and IaC patterns. Covers key concepts from AWS Certified Cloud Practitioner and Solutions Architect Associate |
| Design | [architecture](docs/architecture.md) · [data flow](architecture/data-flow.md) · [security](docs/security.md) · [cost](docs/cost.md) |
| Setup | [deployment guide](docs/deployment.md) · [configuration](docs/configuration.md) |
| Using it | [troubleshooting](docs/troubleshooting.md) · [monitoring reference](monitoring/README.md) |

## Licence

[MIT](LICENSE)