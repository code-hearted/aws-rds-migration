# Screenshots

Evidence for each step, numbered in the order they were taken. Files with the same number belong to the same step. The 📸 markers in the [getting started guide](../docs/getting-started.md) show when each one is taken.

| File | Step | Shows |
|---|---|---|
| `01-terraform-apply.png` | 1. Provision | End of `terraform apply`: *Apply complete! Resources: 36 added* |
| `02-rds-instance.png` | 1. Provision | RDS console: `rds-migration-mysql`, *Available*, `db.t4g.micro` |
| `03-web-before.png` | 2. Migrate and cut over | Web page: grey box, *Local MariaDB on the source host* |
| `04-session-manager.png` | 2. Migrate and cut over | Session Manager shell on the source host, repository cloned (no SSH key used) |
| `04-checking-sizes.png` | 2. Migrate and cut over | Size of `appdb` (0.8 MB) and RDS allocated storage (20 GiB) |
| `04-rds-free-space.png` | 2. Migrate and cut over | RDS free storage from CloudWatch, run locally: *18.2 GiB free* |
| `05-migrate.png` | 2. Migrate and cut over | `migrate-mariadb-to-rds.sh` steps 1–5 |
| `06-verify.png` | 2. Migrate and cut over | `verify-migration.sh`: every table `OK`, *All tables match.* |
| `07-cutover-command.png` | 2. Migrate and cut over | `aws ssm put-parameter` pointing the page at RDS |
| `07-web-after.png` | 2. Migrate and cut over | Web page: green box, *Amazon RDS for MySQL*, same data |
| `08-alarms.png` | 3. Monitor | CloudWatch: the four `rds-migration-rds-*` alarms, all *OK* |
| `08-connections-cli.png` | 3. Monitor | `get-metric-statistics` for `DatabaseConnections`, one data point a minute |
| `08-dashboard-before-load.png` | 3. Monitor | CloudWatch dashboard before the load: alarms *OK*, flat lines |
| `08-generate-load-start.png` | 3. Monitor | `generate-rds-load.sh` starting |
| `08-generate-load-done.png` | 3. Monitor | `generate-rds-load.sh` finished: *Done. Check the CloudWatch dashboard.* |
| `08-dashboard.png` | 3. Monitor | CloudWatch dashboard during the load: connections, IOPS, latency and the slow query table |
| `08-connections-during-load.png` | 3. Monitor | *Database connections* rising to 1 while the load runs |
| `08-connections-after-load.png` | 3. Monitor | *Database connections* back to 0 when it finishes |
| `09-slow-query-log.png` | 3. Monitor | `aws logs tail` of the slow query log: the `SLEEP(1.2)` queries |
| `10-alarm-email.png` | 3. Monitor | SNS email after the `set-alarm-state` test: *ALARM -> OK* |
| `11-smoke-test.png` | 3. Monitor (final check) | *Not captured yet:* `tests/smoke-test.sh --data`, *All checks passed* |
| `12-restore-creating.png` | 4. Operations | Restored copy `rds-migration-mysql-restore` creating next to the original |
| `12-restore-available.png` | 4. Operations | Both instances *Available* |
| `12-restore-deleting.png` | 4. Operations | Restored copy deleting |
| `12-restore-deleted.png` | 4. Operations | Only the original left |
| `13-terraform-destroy.png` | 5. Clean up | End of `terraform destroy`: *Destroy complete! Resources: 36 destroyed.* |
| `13-cleanup-check.png` | 5. Clean up | The clean-up checks, each printing `[]` |
| `14-git-history.png` | Making changes | *Not captured yet:* `git log --oneline --graph --all` |