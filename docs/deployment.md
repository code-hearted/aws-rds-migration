# Deployment guide

The full walkthrough: every command, what to expect, how to undo it, and when to take each 📸 [screenshot](../evidence/README.md). The [README](../README.md) has the short version.

Commands run on your machine from `infra/terraform` unless marked *on the host* (the Session Manager shell). Something failed? See [troubleshooting](troubleshooting.md).

## 1. Provision

Sign in first ([installation](installation.md#2-configure-aws-credentials)), then:

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars   # first time only: set region, optional alarm_email
terraform fmt -recursive                       # tidy the formatting
terraform init                                 # first time, or after changing a provider or module
terraform validate                             # check syntax and references, no AWS calls
terraform plan -out tfplan                     # review what will change, and save it
terraform apply tfplan                         # make exactly those changes
```

The first build creates 36 resources in 10–15 minutes, mostly RDS. If you set `alarm_email`, confirm the AWS email or alarm emails won't arrive.

A few minutes after it starts, the source host installs MariaDB, git, Apache, PHP and the RDS certificate bundle, creates `appdb` with sample data and an `appuser` account, and starts the web page. It is done when `sudo tail -1 /var/log/user-data.log` (on the host) shows *User data finished*.

**Changing the infrastructure later** uses the same steps. Before applying, read the last line of the plan: *Plan: N to add, N to change, N to destroy*. Stop if it destroys anything you didn't expect, above all the RDS instance: a `# forces replacement` line means it would be deleted and rebuilt, and its data lost. To roll back, revert the edit, then plan and apply again. Storage can't shrink and an engine upgrade can't be downgraded.

**If the apply stops with `ExpiredToken`**, your AWS sign-in ran out while Terraform waited for RDS. RDS keeps building in AWS, so recover rather than start again:

```bash
aws login --profile <profile-name>             # sign in again, then check with: aws sts get-caller-identity
aws rds wait db-instance-available --region eu-west-2 --db-instance-identifier rds-migration-mysql
terraform plan                                 # see what Terraform thinks happened
```

- RDS shows as *tainted, so must be replaced*: `terraform untaint module.database.aws_db_instance.this`
- RDS shows as *will be created*: `terraform import module.database.aws_db_instance.this rds-migration-mysql`

Then `terraform plan -out tfplan` and `terraform apply tfplan` to finish. Don't let Terraform replace the database: a new one gets a new password that won't match Parameter Store (see *If the import fails with error 1045*, below).

📸 `01-terraform-apply.png`: the end of `terraform apply`: *Apply complete! Resources: 36 added*.

📸 `02-rds-instance.png`: **RDS** → Databases: `rds-migration-mysql`, *Available*, `db.t4g.micro`.

### Validate

The four checks in the [README](../README.md#deployment-validation), plus, from `infra/terraform`:

```bash
aws ec2 describe-instances --region eu-west-2 --instance-ids "$(terraform output -raw source_instance_id)" \
  --query 'Reservations[0].Instances[0].MetadataOptions.HttpTokens' --output text
# required   (IMDSv2)
```

The same checks in one script, from any folder: `./tests/smoke-test.sh` (every line `PASS`, then *All checks passed*).

## 2. Migrate and cut over

### Open the web page

In a second terminal, start the port forward and leave it running:

```bash
$(terraform output -raw web_command)           # then open http://localhost:8080
```

The page shows a grey box, **Local MariaDB on the source host**.

📸 `03-web-before.png`: the grey box with host `127.0.0.1`, MariaDB version, and the product table.

### Migrate

Connect to the host and get the scripts. User data installs git but does not clone the repository, and the repository must be public for the host to clone it.

```bash
$(terraform output -raw connect_command)       # Session Manager shell on the source host, no SSH

# on the host
sudo su - ec2-user                             # optional: normal prompt and home folder
sudo git clone https://github.com/code-hearted/rds-migration.git /opt/rds-migration   # first time only
cd /opt/rds-migration/app/migration
```

📸 `04-session-manager.png`: the Session Manager shell on the source host (no SSH key used).

Before you migrate:

- [ ] RDS is `available` (the first check in [deployment validation](../README.md#deployment-validation)).
- [ ] On the host, `mysqldump --version` works and `ls /etc/pki/rds/global-bundle.pem` finds the certificate.
- [ ] `grep ^REGION migrate-mariadb-to-rds.sh` shows your region.
- [ ] `df -h /var/tmp` shows more free space than the database.
- [ ] RDS has more free space than the database (commands below, or the dashboard's *Free storage space* widget).
- [ ] Writes to the source are stopped. The dump is consistent either way (`--single-transaction`), but rows written afterwards won't be on RDS.

Checking sizes. On the host, the size of `appdb`:

```bash
sudo mysql -e "SELECT ROUND(SUM(data_length + index_length)/1024/1024, 1) AS size_mb
               FROM information_schema.tables WHERE table_schema = 'appdb';"
```

On your machine (the host's role can't read CloudWatch), RDS allocated storage in GiB, then free space now:

```bash
aws rds describe-db-instances --region eu-west-2 --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].AllocatedStorage' --output text
aws cloudwatch get-metric-statistics --region eu-west-2 --namespace AWS/RDS --metric-name FreeStorageSpace \
  --dimensions Name=DBInstanceIdentifier,Value=rds-migration-mysql \
  --start-time "$(date -u -d '-15 min' +%FT%TZ)" --end-time "$(date -u +%FT%TZ)" \
  --period 300 --statistics Minimum --query 'Datapoints[0].Minimum' --output text \
  | awk '{printf "%.1f GiB free\n", $1/1024/1024/1024}'
```

On a Mac, use `date -u -v-15M +%FT%TZ` for the start time.

📸 `04-checking-sizes.png`: the size of `appdb` and the allocated storage.

📸 `04-rds-free-space.png`: the free space, run on your machine.

```bash
# on the host
sudo git -C /opt/rds-migration pull            # repeat runs only: get the latest scripts
sudo ./migrate-mariadb-to-rds.sh               # steps 1–5, then "Done"
sudo ./verify-migration.sh                     # every table OK, "All tables match."
```

📸 `05-migrate.png`: `migrate-mariadb-to-rds.sh` printing steps 1–5.

Expected `verify-migration.sh` output:

```
TABLE              SOURCE      RDS  RESULT
customers             500      500  OK
daily_revenue          60       60  OK
orders               5000     5000  OK
products               50       50  OK
All tables match.
```

📸 `06-verify.png`: the `verify-migration.sh` table, every row `OK`.

[`migrate-mariadb-to-rds.sh`](../app/migration/migrate-mariadb-to-rds.sh) dumps, fixes the dump for MySQL, imports over TLS and creates `appuser`. [`verify-migration.sh`](../app/migration/verify-migration.sh) compares row counts; a `DIFFERENT` row means that table's counts differ, so stop and see [troubleshooting](troubleshooting.md) before the cutover.

The migration is safe to re-run: the dump drops and recreates each table, and stays in `/var/tmp/appdb.sql`. If it fails, it stops at the failing step (`set -e`): fix the cause and re-run. Nothing changes on the source, so there is nothing to roll back.

**If the import fails with error 1045** (`Access denied for user 'dbadmin'`), the password in `/rds-migration/rds/master-password` no longer matches RDS, usually after an interrupted `terraform apply` recreated the database. Confirm it on the host:

```bash
MYSQL_PWD=$(aws ssm get-parameter --region eu-west-2 --name /rds-migration/rds/master-password \
  --with-decryption --query Parameter.Value --output text) \
mysql --host="$(aws rds describe-db-instances --region eu-west-2 --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].Endpoint.Address' --output text)" \
  --user=dbadmin --ssl-ca=/etc/pki/rds/global-bundle.pem --ssl-verify-server-cert -e 'SELECT 1'
```

Still 1045? Resync both: on your machine, raise `db_password_version` in `terraform.tfvars` (for example to `2`), then `terraform plan -out tfplan`, `terraform apply tfplan` and `aws rds wait db-instance-available --region eu-west-2 --db-instance-identifier rds-migration-mysql`. RDS and the parameter get the same new password. Then re-run the migration.

To run it without opening a shell:

```bash
aws ssm send-command --region eu-west-2 --instance-ids "$(terraform output -raw source_instance_id)" \
  --document-name AWS-RunShellScript \
  --parameters 'commands=["/opt/rds-migration/app/migration/migrate-mariadb-to-rds.sh","/opt/rds-migration/app/migration/verify-migration.sh"]'
```

Read the output in the command history in Systems Manager, or with `aws ssm get-command-invocation`.

### Cut over and roll back

Point the page at RDS, then refresh it:

```bash
aws ssm put-parameter --region eu-west-2 --overwrite \
  --name /rds-migration/app/db-host --value "$(terraform output -raw rds_endpoint)"
```

📸 `07-cutover-command.png`: the `aws ssm put-parameter` command.

| When | Check | Expected |
|---|---|---|
| Straight away | Refresh the page | Green box, **Amazon RDS for MySQL**, same product table and revenue as before |
| Straight away | Optional, on the host: `sudo ./insert-test-order.sh` ([script](../app/migration/insert-test-order.sh)), then refresh | *Test product hh:mm:ss* is the top row, so writes reach RDS. Remove it with `sudo ./insert-test-order.sh remove` before running `verify-migration.sh` again |
| After 30 minutes | `describe-alarms` (the last check in [deployment validation](../README.md#deployment-validation)) | All four alarms `OK` |

📸 `07-web-after.png`: the green box with the RDS endpoint, MySQL 8.4, and the same product table as before.

**Roll back:**

```bash
aws ssm put-parameter --region eu-west-2 --overwrite \
  --name /rds-migration/app/db-host --value 127.0.0.1
```

Refresh: grey box again. Terraform ignores later changes to this parameter, so `terraform apply` never undoes a cutover or a rollback. Rollback is clean only until writes start on RDS: a test order written after the cutover disappears when you roll back, because it exists only on RDS.

## 3. Monitor

```bash
terraform output dashboard_url                 # open it in a browser: the graphs need the console

aws cloudwatch get-metric-statistics --region eu-west-2 --namespace AWS/RDS --metric-name DatabaseConnections \
  --dimensions Name=DBInstanceIdentifier,Value=rds-migration-mysql \
  --start-time "$(date -u -d '-15 min' +%FT%TZ)" --end-time "$(date -u +%FT%TZ)" \
  --period 60 --statistics Maximum             # a data point every minute

aws logs tail /aws/rds/instance/rds-migration-mysql/slowquery --region eu-west-2 --since 1h   # queries over 1 second
```

📸 `08-dashboard-before-load.png`: the dashboard before the load: alarms *OK*, flat lines.

📸 `08-connections-cli.png`: the `DatabaseConnections` data points, one a minute.

The slow query log group appears after the first entry. An idle database shows flat lines, so to fill the dashboard and the log, run [`generate-rds-load.sh`](../app/migration/generate-rds-load.sh) (optional, about 5 minutes):

```bash
# on the host
cd /opt/rds-migration/app/migration && sudo ./generate-rds-load.sh
```

📸 `08-dashboard.png`: the `rds-migration-rds` dashboard during the load (connections, IOPS and latency rising, slow queries listed).

📸 `09-slow-query-log.png`: `aws logs tail` of the slow query log, showing the `SLEEP(1.2)` queries.

Test the notification path:

```bash
aws cloudwatch set-alarm-state --region eu-west-2 --alarm-name rds-migration-rds-cpu-high \
  --state-value ALARM --state-reason "Notification test"
```

Expected: an *ALARM* email, then an *OK* email at the next evaluation. If nothing arrives, check the alarm history (it says why a send failed) and see *No alarm emails* in [troubleshooting](troubleshooting.md):

```bash
aws cloudwatch describe-alarm-history --region eu-west-2 --alarm-name rds-migration-rds-cpu-high \
  --history-item-type Action --max-items 5 --query 'AlarmHistoryItems[].[Timestamp,HistorySummary]' --output text
```

📸 `10-alarm-email.png`: an email from SNS (*ALARM*, or *OK* when it recovers).

### Final check

```bash
# on the host
sudo ./verify-migration.sh                     # still "All tables match."
```

Or everything at once from the repository root: `./tests/smoke-test.sh --data`.

📸 `11-smoke-test.png`: the final check passing.

## 4. Operations

### Respond to an alarm

An SNS email says *ALARM: "rds-migration-rds-…"*. Each alarm evaluates three 5-minute periods, so it fires after about 15 minutes of the condition.

1. List the alarms in `ALARM`, with when and why:
   ```bash
   aws cloudwatch describe-alarms --region eu-west-2 --alarm-name-prefix rds-migration-rds- --state-value ALARM \
     --query 'MetricAlarms[].[AlarmName,StateUpdatedTimestamp,StateReason]' --output table
   ```
2. Find the cause and fix in [troubleshooting: alarms](troubleshooting.md#alarms). To run `SHOW PROCESSLIST` or `KILL`, [open a SQL session on RDS](troubleshooting.md#open-a-sql-session-on-rds).
3. Wait for the *OK* email (about 15 minutes), then run step 1 again: it should list nothing.

### Rotate the master password

1. In `terraform.tfvars`, raise the version: `db_password_version = 2`.
2. `terraform plan -out tfplan`, then `terraform apply tfplan`. Expected: the RDS instance and the `/rds-migration/rds/master-password` parameter change in place, nothing replaced.
3. Check: a [SQL session](troubleshooting.md#open-a-sql-session-on-rds) connects with the new password. The web page's own user (`appuser`) is not affected.

### Restore from a backup

Automated backups are kept for 1 day, so you can restore to any second in that window. A restore builds a new instance, `rds-migration-mysql-restore`, next to the original. The original isn't touched.

1. Check how far back you can go:
   ```bash
   aws rds describe-db-instance-automated-backups --region eu-west-2 --db-instance-identifier rds-migration-mysql \
     --query 'DBInstanceAutomatedBackups[0].RestoreWindow.[EarliestTime,LatestTime]' --output text
   # earliest and latest UTC times; empty until the first backup, a few minutes after the build
   ```
2. Turn the restore on in `terraform.tfvars`:
   ```hcl
   db_restore      = true
   db_restore_time = "2026-12-04T10:00:00Z"   # optional, UTC; leave it out for the latest restorable time
   ```
3. Plan and apply. Expected: *1 to add* (`module.database.aws_db_instance.restore[0]`), nothing changed or destroyed. It takes about 10–15 minutes.
   ```bash
   terraform plan -out tfplan
   terraform apply tfplan
   terraform output -raw rds_restore_endpoint
   ```
4. Check the rows with a [SQL session](troubleshooting.md#open-a-sql-session-on-rds), using the restore endpoint as the host. The username and password are the ones the original had at the restore time.
5. Delete it when finished, because it costs the same as the original while it runs: set `db_restore = false`, then plan and apply. Expected: *1 to destroy*.

📸 `12-restore-creating.png` and `12-restore-available.png`: the restored copy next to the original, creating, then *Available*.

📸 `12-restore-deleting.png` and `12-restore-deleted.png`: the copy deleting, then only the original left.

Changing `db_restore_time` while the copy exists replaces it with a new restore.

## 5. Clean up

1. If `db_deletion_protection = true`, set it back to `false` and apply first. That also turns off the final snapshot, so take one first if you want it:
   ```bash
   aws rds create-db-snapshot --region eu-west-2 \
     --db-instance-identifier rds-migration-mysql --db-snapshot-identifier rds-migration-mysql-final
   ```
2. Copy out `/var/tmp/appdb.sql` if you want the dump. A restored copy is removed by the destroy too.
3. Destroy:
   ```bash
   terraform destroy                            # "Destroy complete! Resources: 36 destroyed." (37 with a restored copy)
   ```
4. Check nothing is left. Each command should print an empty list:
   ```bash
   aws rds describe-db-instances --region eu-west-2 --query 'DBInstances[].DBInstanceIdentifier'
   aws ec2 describe-instances --region eu-west-2 \
     --filters Name=tag:Name,Values=rds-migration-source Name=instance-state-name,Values=pending,running,stopping,stopped \
     --query 'Reservations[].Instances[].InstanceId'
   aws ssm get-parameters-by-path --region eu-west-2 --path /rds-migration --recursive --query 'Parameters[].Name'
   aws ec2 describe-vpcs --region eu-west-2 --filters Name=tag:Name,Values=rds-migration-vpc --query 'Vpcs[].VpcId'
   ```

A snapshot you took in step 1 still costs storage until you delete it.

📸 `13-terraform-destroy.png`: the end of `terraform destroy`.

📸 `13-cleanup-check.png`: the checks, each printing `[]`.