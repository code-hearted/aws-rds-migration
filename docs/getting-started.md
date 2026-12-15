# Getting started

The [README](../README.md) has the short version. This page covers everything you need to go from zero to a running migration.

Commands run on your machine from `infra/terraform` unless marked *on the host* (the Session Manager shell). Something failed? See [troubleshooting](troubleshooting.md).

## Prerequisites & setup

Before you start:

- An AWS account with permission to create VPC, EC2, RDS, IAM, SSM, CloudWatch and SNS resources. For a personal sandbox, `AdministratorAccess` is simplest; for shared accounts, scope a role to those services.
- Free Tier eligible by default: `t3.micro` (EC2) and `db.t4g.micro` (RDS), 1 VPC, 1 EC2 instance, 1 RDS instance.

### 1. Install tools

| Tool | Version | Used for |
|---|---|---|
| Terraform | ≥ 1.11 | Write-only arguments keep the DB password out of state |
| AWS CLI | v2 (2.32+ for `aws login`) | Sign-in, outputs, smoke test, Session Manager |
| Session Manager plugin | latest | `aws ssm start-session` |
| Bash | 4+ | `tests/smoke-test.sh` |

```bash
# macOS
brew install terraform awscli gh
brew install --cask session-manager-plugin

# Linux: see the official install pages
#   https://developer.hashicorp.com/terraform/install
#   https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html
#   https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html
```

Check versions:

```bash
terraform version          # >= 1.11
aws --version              # aws-cli/2.x (2.32+ for aws login)
session-manager-plugin     # prints a success message
```

### 2. Configure AWS credentials

```bash
# Option A: sign in with your console credentials (opens a browser, no stored keys)
aws login --profile <profile-name>

# Option B: access keys (asks for key, secret, region eu-west-2, output json)
aws configure --profile <profile-name>

export AWS_PROFILE=<profile-name>
aws sts get-caller-identity                    # confirm the Account and Arn are correct
```

- **Session length:** `aws login` lasts up to 12 hours. Run it again when it expires.
- **Terraform can't find credentials?** Export them once: `eval "$(aws configure export-credentials --profile <profile-name> --format env)"`.
- **IAM Identity Center?** Run `aws configure sso`, then `aws sso login --profile <profile-name>`.

### 3. Clone and configure

```bash
git clone https://github.com/code-hearted/rds-migration.git
cd rds-migration/infra/terraform
cp terraform.tfvars.example terraform.tfvars   # set region, optional alarm_email
```

See [configuration](configuration.md) for all available variables.

### Optional: remote state

```bash
cp backend.hcl.example backend.hcl             # set bucket and region
# uncomment `backend "s3" {}` in versions.tf
terraform init -backend-config=backend.hcl
```

---

## Deploy

### 1. Provision

```bash
cd infra/terraform
terraform init
terraform plan -out tfplan                     # review what will be created
terraform apply tfplan                         # creates 36 resources in 10–15 minutes
```

If you set `alarm_email`, confirm the AWS subscription email or alarm notifications won't arrive.

A few minutes after apply starts, the source host installs MariaDB, git, Apache, PHP and the RDS certificate bundle, creates `appdb` with sample data, and starts the web page. It's ready when `sudo tail -1 /var/log/user-data.log` (on the host) shows *User data finished*.

**If the apply stops with `ExpiredToken`**, your AWS sign-in expired while Terraform waited for RDS. RDS keeps building, so recover rather than start again:

```bash
aws login --profile <profile-name>
aws rds wait db-instance-available --region eu-west-2 --db-instance-identifier rds-migration-mysql
terraform plan                                 # check what Terraform thinks happened
```

- RDS shows as *tainted*: `terraform untaint module.database.aws_db_instance.this`
- RDS shows as *will be created*: `terraform import module.database.aws_db_instance.this rds-migration-mysql`

Then `terraform plan -out tfplan` and `terraform apply tfplan` to finish.

📸 `01-terraform-apply.png`: end of `terraform apply` — *Apply complete! Resources: 36 added*.

📸 `02-rds-instance.png`: RDS console showing `rds-migration-mysql`, *Available*, `db.t4g.micro`.

#### Validate

```bash
aws rds describe-db-instances --region eu-west-2 --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].[DBInstanceStatus,StorageEncrypted,PubliclyAccessible]' --output text
# available  True  False

aws ssm describe-instance-information --region eu-west-2 \
  --filters "Key=InstanceIds,Values=$(terraform output -raw source_instance_id)" \
  --query 'InstanceInformationList[0].PingStatus' --output text
# Online
```

Or run everything at once: `./tests/smoke-test.sh` from the repository root.

### 2. Migrate and cut over

#### Open the web page

In a second terminal, start the port forward and leave it running:

```bash
$(terraform output -raw web_command)           # then open http://localhost:8080
```

The page shows a grey box, **Local MariaDB on the source host**.

📸 `03-web-before.png`: the grey box with host `127.0.0.1`, MariaDB version, and the product table.

#### Migrate

```bash
$(terraform output -raw connect_command)       # Session Manager shell on the source host, no SSH

# on the host
sudo git clone https://github.com/code-hearted/rds-migration.git /opt/rds-migration   # first time only
cd /opt/rds-migration/app/scripts
sudo ./migrate-mariadb-to-rds.sh               # dump, fix, import over TLS, create appuser
sudo ./verify-migration.sh                     # every table OK, "All tables match."
```

📸 `04-session-manager.png`: the Session Manager shell (no SSH key used).

📸 `05-migrate.png`: `migrate-mariadb-to-rds.sh` printing steps 1–5.

📸 `06-verify.png`: `verify-migration.sh` with every row `OK`.

A `DIFFERENT` row in the verify output means counts don't match — stop and see [troubleshooting](troubleshooting.md) before cutting over.

**If the import fails with error 1045** (`Access denied for user 'dbadmin'`), the password in Parameter Store no longer matches RDS. Raise `db_password_version` in `terraform.tfvars` and re-apply to resync both, then re-run the migration.

#### Cut over and roll back

Point the page at RDS:

```bash
aws ssm put-parameter --region eu-west-2 --overwrite \
  --name /rds-migration/app/db-host --value "$(terraform output -raw rds_endpoint)"
```

Refresh the page — green box, **Amazon RDS for MySQL**, same data as before.

📸 `07-cutover-command.png`: the `aws ssm put-parameter` command.

📸 `07-web-after.png`: the green box with the RDS endpoint and MySQL 8.4.

**Roll back** at any point before writes accumulate on RDS:

```bash
aws ssm put-parameter --region eu-west-2 --overwrite \
  --name /rds-migration/app/db-host --value 127.0.0.1
```

### 3. Monitor

```bash
terraform output dashboard_url                 # open in a browser

aws logs tail /aws/rds/instance/rds-migration-mysql/slowquery --region eu-west-2 --since 1h
```

To generate activity on the dashboard, run the load script on the host (optional, ~5 minutes):

```bash
cd /opt/rds-migration/app/scripts && sudo ./generate-rds-load.sh
```

Test the alarm notification path:

```bash
aws cloudwatch set-alarm-state --region eu-west-2 --alarm-name rds-migration-rds-cpu-high \
  --state-value ALARM --state-reason "Notification test"
```

Expected: an *ALARM* email, then *OK* at the next evaluation.

📸 `08-dashboard.png`: the CloudWatch dashboard during the load.

📸 `09-slow-query-log.png`: slow query log entries from `aws logs tail`.

📸 `10-alarm-email.png`: the SNS alarm email.

### 4. Operations

#### Respond to an alarm

1. List active alarms:
   ```bash
   aws cloudwatch describe-alarms --region eu-west-2 --alarm-name-prefix rds-migration-rds- --state-value ALARM \
     --query 'MetricAlarms[].[AlarmName,StateUpdatedTimestamp,StateReason]' --output table
   ```
2. Diagnose and fix using [troubleshooting: alarms](troubleshooting.md#alarms).
3. Wait for the *OK* email (~15 minutes), then re-run step 1 to confirm it's clear.

#### Rotate the master password

1. Raise `db_password_version` in `terraform.tfvars` (e.g. `2`).
2. `terraform plan -out tfplan` then `terraform apply tfplan`. Expected: RDS instance and the parameter update in place, nothing replaced.

#### Restore from a backup

Automated backups are kept for 1 day. A restore creates a new instance `rds-migration-mysql-restore` alongside the original.

1. Check the restore window:
   ```bash
   aws rds describe-db-instance-automated-backups --region eu-west-2 --db-instance-identifier rds-migration-mysql \
     --query 'DBInstanceAutomatedBackups[0].RestoreWindow.[EarliestTime,LatestTime]' --output text
   ```
2. Enable in `terraform.tfvars`:
   ```hcl
   db_restore      = true
   db_restore_time = "2026-12-04T10:00:00Z"   # optional; omit for the latest restorable time
   ```
3. `terraform plan -out tfplan` then `terraform apply tfplan`. Takes 10–15 minutes.
4. When finished, set `db_restore = false` and re-apply to delete it.

📸 `12-restore-creating.png` / `12-restore-available.png`: the restored copy creating, then available.

📸 `12-restore-deleting.png` / `12-restore-deleted.png`: the copy deleting, then only the original remains.

### 5. Clean up

```bash
cd infra/terraform
terraform destroy                              # "Destroy complete! Resources: 36 destroyed."
```

Confirm nothing is left — each command should return an empty list:

```bash
aws rds describe-db-instances --region eu-west-2 --query 'DBInstances[].DBInstanceIdentifier'
aws ec2 describe-instances --region eu-west-2 \
  --filters Name=tag:Name,Values=rds-migration-source Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'Reservations[].Instances[].InstanceId'
aws ssm get-parameters-by-path --region eu-west-2 --path /rds-migration --recursive --query 'Parameters[].Name'
aws ec2 describe-vpcs --region eu-west-2 --filters Name=tag:Name,Values=rds-migration-vpc --query 'Vpcs[].VpcId'
```

📸 `13-terraform-destroy.png`: end of `terraform destroy`.

📸 `13-cleanup-check.png`: the checks, each printing `[]`.
