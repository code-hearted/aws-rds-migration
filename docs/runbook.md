# Runbook

Procedures for responding to CloudWatch alarms and operational incidents. For configuration issues and errors, see [troubleshooting](troubleshooting.md).

## Alarm Response

### Monitor active alarms

List all alarms currently in ALARM state:
```bash
aws cloudwatch describe-alarms --region eu-west-2 --alarm-name-prefix rds-migration-rds- \
  --state-value ALARM --query 'MetricAlarms[].[AlarmName,StateUpdatedTimestamp,StateReason]' --output table
```

Each alarm evaluates three consecutive 5-minute periods, so it fires after approximately 15 minutes of the threshold condition.

### Response procedures

| Alarm | Threshold | Diagnosis | Mitigation |
|---|---|---|---|
| `rds-migration-rds-cpu-high` | CPU > 80% for 15 min | Check *Slow queries* widget in dashboard; connect to RDS and run `SHOW FULL PROCESSLIST;` | Stop [`generate-rds-load.sh`](../app/scripts/generate-rds-load.sh) if running; identify and terminate expensive queries with `KILL <id>;`; only scale to larger instance class if high CPU persists under normal load |
| `rds-migration-rds-connections-high` | Connections > 70 for 15 min | Run `SHOW PROCESSLIST;` and look for many idle or leaked connections | Stop the client creating excessive connections; terminate idle connections with `KILL <id>;` |
| `rds-migration-rds-memory-low` | Freeable memory < 128 MiB for 15 min | Review *Freeable memory* and *Database connections* widgets; check for connection count spikes or large query sort buffers | Reduce connection count; review query memory usage; consider scaling to larger instance class |
| `rds-migration-rds-storage-low` | Free storage < 2 GiB for 15 min | Review *Free storage space* widget; check for unexpected data growth or large temporary tables | Remove unnecessary data; increase `db_allocated_storage` in `terraform.tfvars` and apply (note: exceeding 20 GiB leaves Free Tier eligibility) |

### Connect to RDS for diagnosis

On the EC2 host (via Session Manager), retrieve connection details:

```bash
aws rds describe-db-instances --region eu-west-2 --db-instance-identifier rds-migration-mysql \
  --query 'DBInstances[0].[Endpoint.Address,MasterUsername]' --output text

aws ssm get-parameter --region eu-west-2 --name /rds-migration/rds/master-password \
  --with-decryption --query Parameter.Value --output text
```

Connect (password prompt prevents it from appearing in shell history):
```bash
mysql --host=<endpoint> --user=<username> --password \
  --ssl-ca=/etc/pki/rds/global-bundle.pem --ssl-verify-server-cert appdb
```

Useful diagnostic queries:
```sql
SHOW FULL PROCESSLIST;              -- active connections and queries
SHOW STATUS LIKE 'Threads_connected';  -- current connection count
SHOW VARIABLES LIKE 'max_connections'; -- connection limit
SELECT * FROM information_schema.processlist WHERE command != 'Sleep';  -- active queries only
KILL <process_id>;                   -- terminate a connection or query
```

### Verify resolution

After mitigation, wait for the *OK* notification email from SNS, then confirm alarm clearance:
```bash
aws cloudwatch describe-alarms --region eu-west-2 --alarm-name-prefix rds-migration-rds- \
  --state-value ALARM --query 'MetricAlarms[].[AlarmName,StateUpdatedTimestamp]' --output table
```

Expected: no results (all alarms in OK state).

## Escalation

If an alarm persists after following the response procedure:

1. **Review CloudWatch Logs Insights** for patterns in error or slow query logs ([monitoring README](../monitoring/README.md#logs-insights))
2. **Check AWS Health Dashboard** for regional service issues: https://health.aws.amazon.com/health/status
3. **Consider scaling** if the workload legitimately exceeds current capacity (note Free Tier limits)
4. **Engage AWS Support** if the issue appears infrastructure-related

## Notification Configuration

Alarms send notifications to the SNS topic `rds-migration-alarms`. Subscription is configured in `terraform.tfvars` via `alarm_email`.

**Verify subscription status:**
```bash
aws sns list-subscriptions-by-topic --region eu-west-2 \
  --topic-arn $(terraform output -raw alarm_topic_arn)
```

Expected: `SubscriptionArn` with a full ARN (not "PendingConfirmation"). If pending, check email for the AWS confirmation link.

**Add additional subscribers:**
```bash
aws sns subscribe --region eu-west-2 \
  --topic-arn $(terraform output -raw alarm_topic_arn) \
  --protocol email --notification-endpoint <email@example.com>
```

## Related Procedures

- **Troubleshooting errors and configuration issues**: [troubleshooting.md](troubleshooting.md)
- **Password rotation**: [deployment.md](deployment.md#password-rotation)
- **Backup restore**: [deployment.md](deployment.md#backup-restore)
- **Monitoring reference**: [../monitoring/README.md](../monitoring/README.md)
