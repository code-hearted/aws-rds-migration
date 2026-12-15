# Deployment Guide

Complete deployment walkthrough from prerequisites to cleanup. The [README](../README.md) has the quick-start version.

All commands run from `infra/terraform` on your local machine unless marked *on the host* (Session Manager shell). Troubleshooting: [troubleshooting](troubleshooting.md).

## Prerequisites

- AWS account with permissions: VPC, EC2, RDS, IAM, Systems Manager, CloudWatch, SNS (or `AdministratorAccess`)
- Free Tier resources: `t3.micro` EC2, `db.t4g.micro` RDS, 1 VPC

### 1. Install tools

| Tool | Version | Purpose |
|---|---|---|
| Terraform | ≥ 1.11 | Ephemeral values for secrets management |
| AWS CLI | v2 (2.32+ for `aws login`) | Authentication, Session Manager, validation |
| Session Manager plugin | latest | SSH replacement (`aws ssm start-session`) |
| Bash | 4+ | Automation scripts |

**Linux installation:**

```bash
# Terraform (Ubuntu/Debian)
wget -O- https://apt.releases.hashicorp.com/gpg | sudo gpg --dearmor -o /usr/share/keyrings/hashicorp-archive-keyring.gpg
echo "deb [signed-by=/usr/share/keyrings/hashicorp-archive-keyring.gpg] https://apt.releases.hashicorp.com $(lsb_release -cs) main" | sudo tee /etc/apt/sources.list.d/hashicorp.list
sudo apt update && sudo apt install terraform

# AWS CLI v2
curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
unzip awscliv2.zip
sudo ./aws/install

# Session Manager plugin
curl "https://s3.amazonaws.com/session-manager-downloads/plugin/latest/ubuntu_64bit/session-manager-plugin.deb" -o "session-manager-plugin.deb"
sudo dpkg -i session-manager-plugin.deb
```

**Validation:**

```bash
terraform version          # >= 1.11.0
aws --version              # aws-cli/2.x
session-manager-plugin     # prints version and usage
```

### 2. Configure AWS credentials

```bash
# Option A: Federated sign-in (browser-based, no stored keys)
aws login --profile <profile-name>

# Option B: Access keys (interactive prompt: key, secret, region, output format)
aws configure --profile <profile-name>

export AWS_PROFILE=<profile-name>
aws sts get-caller-identity                    # verify Account and Arn
```

**Session length:** `aws login` expires after up to 12 hours. Re-authenticate when expired.

**Terraform credential resolution:** If Terraform can't find credentials, export them once:
```bash
eval "$(aws configure export-credentials --profile <profile-name> --format env)"
```

**IAM Identity Center users:**
```bash
aws configure sso
aws sso login --profile <profile-name>
```

### 3. Clone and configure

```bash
git clone https://github.com/code-hearted/aws-rds-migration.git
cd aws-rds-migration/infra/terraform
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars`: set `region`, optionally set `alarm_email`. Full configuration reference: [configuration](configuration.md).

### Remote state (optional)

```bash
cp backend.hcl.example backend.hcl             # configure S3 bucket and region
# uncomment `backend "s3" {}` in versions.tf
terraform init -backend-config=backend.hcl
```

---

## Provision Infrastructure

### 1. Deploy

```bash
cd infra/terraform
terraform init
terraform plan -out tfplan                     # review 36 resources
terraform apply tfplan                         # 10–15 minutes (RDS creation)
```

**SNS subscription:** If `alarm_email` is set, confirm the subscription email from AWS or notifications won't deliver.

**Instance initialization:** After `terraform apply` completes, the EC2 instance installs packages, provisions MariaDB, and starts the web server. Initialization completes when `sudo tail -1 /var/log/user-data.log` (on the host) shows *User data finished*.

**Token expiry during apply:** If AWS credentials expire while Terraform waits for RDS:

```bash
aws login --profile <profile-name>
aws rds wait db-instance-available --region eu-west-2 --db-instance-identifier rds-migration-mysql
terraform plan                                 # check resource state
```

If RDS shows as *tainted*:
```bash
terraform untaint module.database.aws_db_instance.this
```

If RDS shows as *will be created*:
```bash
terraform import module.database.aws_db_instance.this rds-migration-mysql
```

Then `terraform plan -out tfplan && terraform apply tfplan` to reconcile.

**Evidence:**
- 📸 `01-terraform-apply.png`: *Apply complete! Resources: 36 added*
- 📸 `02-rds-instance.png`: RDS console — `rds-migration-mysql`, *Available*, `db.t4g.micro`

#### Validation

```bash
# RDS status check
aws rds describe-db-instances --region eu-west-2 --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].[DBInstanceStatus,StorageEncrypted,PubliclyAccessible]' --output text
# Expected: available  True  False

# SSM agent status
aws ssm describe-instance-information --region eu-west-2 \
  --filters "Key=InstanceIds,Values=$(terraform output -raw source_instance_id)" \
  --query 'InstanceInformationList[0].PingStatus' --output text
# Expected: Online

# Parameter Store entries
aws ssm get-parameters-by-path --region eu-west-2 --path /rds-migration --recursive \
  --query 'Parameters[].[Name,Type]' --output table
# Expected: 4 parameters (db-host, db-user, db-password, master-password)

# CloudWatch alarms
aws cloudwatch describe-alarms --region eu-west-2 --alarm-name-prefix rds-migration-rds- \
  --query 'MetricAlarms[].[AlarmName,StateValue]' --output table
# Expected: 4 alarms, all OK
```

Automated validation: `./tests/smoke-test.sh` from repository root.

### 2. Execute Migration

#### Access web interface

Open a second terminal and start port forwarding (leave running):

```bash
$(terraform output -raw web_command)           # tunnels localhost:8080 → instance:80
```

Navigate to `http://localhost:8080`. Expected: grey box showing **Local MariaDB on the source host**.

📸 `03-web-before.png`: grey box, host `127.0.0.1`, MariaDB version, product table data

#### Run migration scripts

```bash
$(terraform output -raw connect_command)       # Session Manager shell, no SSH
```

On the host:
```bash
sudo git clone https://github.com/code-hearted/aws-rds-migration.git /opt/rds-migration
cd /opt/rds-migration/app/scripts
sudo ./migrate-mariadb-to-rds.sh               # 5 steps: dump, fix, import, create user
sudo ./verify-migration.sh                     # row count verification
```

📸 `04-session-manager.png`: Session Manager shell (no SSH key)  
📸 `05-migrate.png`: Migration script steps 1–5  
📸 `06-verify.png`: Verification output — all tables `OK`

**Verification failure:** If `verify-migration.sh` shows `DIFFERENT`, do not proceed. See [troubleshooting](troubleshooting.md).

**Import error 1045** (`Access denied for user 'dbadmin'`): Password mismatch between Parameter Store and RDS. Fix: increment `db_password_version` in `terraform.tfvars`, re-apply, then re-run migration.

#### Cutover

Execute cutover to RDS:

```bash
aws ssm put-parameter --region eu-west-2 --overwrite \
  --name /rds-migration/app/db-host --value "$(terraform output -raw rds_endpoint)"
```

Refresh `http://localhost:8080`. Expected: green box showing **Amazon RDS for MySQL**, same data.

📸 `07-cutover-command.png`: Parameter update command  
📸 `07-web-after.png`: Green box with RDS endpoint, MySQL 8.4

**Rollback:** Execute before writes accumulate on RDS:
```bash
aws ssm put-parameter --region eu-west-2 --overwrite \
  --name /rds-migration/app/db-host --value 127.0.0.1
```

### 3. Monitoring

#### Dashboard access

```bash
terraform output dashboard_url                 # open in browser
```

#### Log access

```bash
aws logs tail /aws/rds/instance/rds-migration-mysql/slowquery --region eu-west-2 --since 1h
```

#### Load generation (optional, ~5 minutes)

On the host:
```bash
cd /opt/rds-migration/app/scripts
sudo ./generate-rds-load.sh
```

#### Alarm testing

```bash
aws cloudwatch set-alarm-state --region eu-west-2 --alarm-name rds-migration-rds-cpu-high \
  --state-value ALARM --state-reason "Notification test"
```

Expected: *ALARM* email, then *OK* at next evaluation (~5 minutes).

📸 `08-dashboard.png`: Dashboard during load  
📸 `09-slow-query-log.png`: Slow query log entries  
📸 `10-alarm-email.png`: SNS alarm notification

### 4. Operational Procedures

#### Alarm response

List active alarms:
```bash
aws cloudwatch describe-alarms --region eu-west-2 --alarm-name-prefix rds-migration-rds- \
  --state-value ALARM --query 'MetricAlarms[].[AlarmName,StateUpdatedTimestamp,StateReason]' --output table
```

Diagnose and resolve per [troubleshooting: alarms](troubleshooting.md#alarms). Wait for *OK* notification, then verify clearance with the command above.

#### Password rotation

1. Edit `terraform.tfvars`: increment `db_password_version` (e.g., `2`)
2. Execute: `terraform plan -out tfplan && terraform apply tfplan`
3. Expected: RDS instance and parameter update in-place, no resource replacement

#### Backup restore

Automated backups retained for 1 day. Restore creates new instance `rds-migration-mysql-restore` alongside primary.

Check restore window:
```bash
aws rds describe-db-instance-automated-backups --region eu-west-2 \
  --db-instance-identifier rds-migration-mysql \
  --query 'DBInstanceAutomatedBackups[0].RestoreWindow.[EarliestTime,LatestTime]' --output text
```

Enable restore in `terraform.tfvars`:
```hcl
db_restore      = true
db_restore_time = "2026-12-04T10:00:00Z"   # optional; omit for latest restorable time
```

Execute:
```bash
terraform plan -out tfplan && terraform apply tfplan  # 10–15 minutes
```

Delete restored instance: set `db_restore = false`, re-apply.

📸 `12-restore-creating.png` / `12-restore-available.png`: Restore lifecycle  
📸 `12-restore-deleting.png` / `12-restore-deleted.png`: Cleanup

### 5. Cleanup

Destroy all resources:
```bash
cd infra/terraform
terraform destroy                              # removes 36 resources
```

Verification (each command should return empty list):
```bash
aws rds describe-db-instances --region eu-west-2 \
  --query 'DBInstances[].DBInstanceIdentifier'

aws ec2 describe-instances --region eu-west-2 \
  --filters Name=tag:Name,Values=rds-migration-source \
            Name=instance-state-name,Values=pending,running,stopping,stopped \
  --query 'Reservations[].Instances[].InstanceId'

aws ssm get-parameters-by-path --region eu-west-2 --path /rds-migration --recursive \
  --query 'Parameters[].Name'

aws ec2 describe-vpcs --region eu-west-2 \
  --filters Name=tag:Name,Values=rds-migration-vpc \
  --query 'Vpcs[].VpcId'
```

📸 `13-terraform-destroy.png`: Destroy completion  
📸 `13-cleanup-check.png`: Verification output
