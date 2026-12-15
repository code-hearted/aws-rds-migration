# Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Unsupported argument "password_wo"` or `ephemeral` errors | Terraform or provider too old | Terraform ≥ 1.11, run `terraform init -upgrade` |
| `ExpiredToken: The security token included in the request is expired` during `terraform apply` | AWS sign-in expired while Terraform waited for RDS | Sign in again, wait for `aws rds wait db-instance-available`, then `terraform plan`: if RDS shows as tainted, `terraform untaint module.database.aws_db_instance.this`; if it shows as new, `terraform import module.database.aws_db_instance.this rds-migration-mysql`. Then plan and apply |
| `start-session` fails: *TargetNotConnected* | SSM agent not registered yet, or no outbound HTTPS | Wait 2–3 minutes; check the instance has a public IP and `app-sg` allows 443 out |
| `mysqldump: command not found` or missing `global-bundle.pem` | User data still running | `sudo tail -f /var/log/user-data.log` |
| `./migrate-mariadb-to-rds.sh: Permission denied` after cloning | Scripts committed without the execute permission | Quick fix on the host: `sudo chmod +x *.sh`. Lasting fix on your machine: `git update-index --chmod=+x app/scripts/*.sh tests/smoke-test.sh`, commit, merge and push |
| `git clone` asks for credentials | Repository is private | Make it public, or clone with a token / `gh auth login` |
| `ERROR at line 1: Unknown command '\-'` during import | The MariaDB *sandbox mode* line at the top of the dump, read by a MySQL client or an older MariaDB client | Handled by `migrate-mariadb-to-rds.sh`; if importing by hand: `sed -i '1{/999999/d}' dump.sql` |
| `ERROR 1227 ... SUPER or SET_USER_ID privilege` | `DEFINER` clauses in views/routines | Handled by `migrate-mariadb-to-rds.sh`; by hand: `sed -i 's/DEFINER=\`[^\`]*\`@\`[^\`]*\`//g' dump.sql` |
| `ERROR 1045 (28000): Access denied for user 'dbadmin'` during import | The password in `/rds-migration/rds/master-password` doesn't match RDS (for example after an interrupted `terraform apply` recreated the database) | Raise `db_password_version` in `terraform.tfvars`, `terraform apply`, wait for `aws rds wait db-instance-available`, then re-run `migrate-mariadb-to-rds.sh` |
| `Connections using insecure transport are prohibited` | Client not using TLS | Use `--ssl-ca=/etc/pki/rds/global-bundle.pem --ssl-verify-server-cert` |
| `SSL certificate validation failure` | Missing/wrong CA bundle | Re-download: `sudo curl -o /etc/pki/rds/global-bundle.pem https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem` |
| `Authentication plugin 'caching_sha2_password' cannot be loaded` | Client lacks the plugin | `sudo dnf install -y mariadb-connector-c` and retry |
| `ERROR 2003 Can't connect` / timeout | Security group or wrong endpoint | `db-sg` must allow 3306 from `app-sg`; compare endpoint with `terraform output rds_endpoint` |
| `AccessDeniedException` on `ssm:GetParameter` | Script `PREFIX`/`REGION` don't match the deployment | Edit the settings at the top of the script |
| `verify-migration.sh` shows `DIFFERENT` | Writes to the source during the dump, or partial import | Stop writes, re-run `migrate-mariadb-to-rds.sh`, then `verify-migration.sh` |
| No alarm emails | Subscription not confirmed, or the topic is encrypted with `alias/aws/sns` (CloudWatch can't publish to it) | Click the link in the AWS confirmation email; check `aws sns list-subscriptions-by-topic` (the topic ARN is `terraform output alarm_topic_arn`); the topic must have no `KmsMasterKeyId` unless it is a customer managed key that allows `cloudwatch.amazonaws.com` |
| Slow query widget empty | No slow queries yet, or log group not created | Run `generate-rds-load.sh`; the log group appears after the first entry |
| Dashboard shows no data | Wrong region in the console | Use `terraform output dashboard_url` |
| `http://localhost:8080` doesn't load | Port forward not running, or port 8080 in use | Keep the `web_command` terminal open; change `localPortNumber` if 8080 is taken |
| Page shows *Cannot connect* after the cutover | `appuser` not created on RDS, or wrong endpoint | Re-run `migrate-mariadb-to-rds.sh` (step 5 creates the user); check `db-host` matches `terraform output rds_endpoint` |
| Page shows *Cannot connect to* with an empty host | Page can't read Parameter Store | `REGION` at the top of `/var/www/html/index.php` must match your deployment |

## Alarms

Each alarm evaluates three 5-minute periods, so it fires after about 15 minutes of the condition. Thresholds are in the [alarm reference](../monitoring/README.md#alarms). Steps to follow: [respond to an alarm](getting-started.md#respond-to-an-alarm).

| Alarm | Likely cause | Diagnose | Mitigate |
|---|---|---|---|
| `…-cpu-high` | Expensive queries, or [`generate-rds-load.sh`](../app/scripts/generate-rds-load.sh) still running | *Slow queries* widget; `SHOW FULL PROCESSLIST;` | Stop the load script; end the query (`KILL <id>;`); move to a larger class only if it stays high |
| `…-connections-high` | Connection leak, or the load script | `SHOW PROCESSLIST;` and look for many idle clients | Stop the offending client; `KILL <id>;` |
| `…-memory-low` | Too many connections, large sort buffers | *Freeable memory* and *Database connections* widgets | Reduce connections; consider a larger class |
| `…-storage-low` | Data growth, large temporary tables | *Free storage space* widget | Remove data, or raise `db_allocated_storage` and apply (beyond 20 GiB leaves the Free Tier) |

## Open a SQL session on RDS

On the host, for the `SHOW` and `KILL` commands above. Look up the endpoint and master username, then read the password:

```bash
aws rds describe-db-instances --region eu-west-2 --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].[Endpoint.Address,MasterUsername]' --output text
aws ssm get-parameter --region eu-west-2 --name /rds-migration/rds/master-password --with-decryption --query Parameter.Value --output text
```

Then connect, replacing `<endpoint>` and `<username>`. `--password` with no value asks for it, so paste the password when prompted and it stays out of your shell history:

```bash
mysql --host=<endpoint> --user=<username> --password \
  --ssl-ca=/etc/pki/rds/global-bundle.pem --ssl-verify-server-cert appdb
```

## Escalation

One owner, so escalation is a sequence, not a team:

1. This page, for known errors.
2. Rebuild from code: everything except the data is Terraform ([clean up](getting-started.md#5-clean-up), then [provision](getting-started.md#1-provision)). Bring the data back from a backup ([restore](getting-started.md#restore-from-a-backup)) or by re-running the migration ([migrate](getting-started.md#migrate)).
3. AWS: check the [AWS Health Dashboard](https://health.aws.amazon.com/health/status) for a regional problem. Technical support cases need a paid AWS Support plan; Basic covers account and billing only.

Note the start time, the alarm or error text and the last step completed.

## Useful commands

```bash
# on the source host
sudo tail -n 50 /var/log/user-data.log
sudo systemctl status mariadb
aws ssm get-parameter --region eu-west-2 --name /rds-migration/app/db-host --query Parameter.Value --output text   # which database the page uses

# locally
aws rds describe-db-instances --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].[DBInstanceStatus,Endpoint.Address]'
aws rds download-db-log-file-portion --db-instance-identifier rds-migration-mysql \
  --log-file-name error/mysql-error-running.log --output text
```
