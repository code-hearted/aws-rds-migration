# Architecture flow

The numbers match the badges on the [diagram](architecture-diagram.png).

## 1. Provision

1. The operator runs `terraform apply`.
2. Terraform creates the network, then RDS and the EC2 host in parallel, then monitoring.
3. The RDS master password is written to Parameter Store (`/<project>/rds/master-password`), and the web page's settings to `/<project>/app/*`.
4. On first boot the EC2 host runs `user-data.sh`: installs MariaDB and git, downloads the RDS certificate bundle, and creates the source database `appdb` with sample data.
5. For the migration, the operator clones the repository onto the host to get the scripts.

## 2. Migrate

On the source host, over Session Manager, `migrate-mariadb-to-rds.sh` runs five steps:

1. **Dump** `appdb` from the local MariaDB with `mysqldump --single-transaction`: a consistent copy, taken without locking the tables.
2. **Fix the dump for MySQL.** MariaDB writes two things that MySQL or RDS won't accept, so the script removes them:
   - the first line, a MariaDB-only command that switches the importing client into "sandbox mode". MySQL clients and older MariaDB clients don't understand it and stop with `Unknown command '\-'`;
   - `DEFINER=` clauses on views, which record the user who created them. RDS doesn't let you set that (error 1227).
3. **Find RDS:** the endpoint and master username from the RDS API (`describe-db-instances`), the password from Parameter Store.
4. **Import** into RDS for MySQL over TLS on port 3306.
5. **Create `appuser`** on RDS, so the web page can log in after the cutover. Users aren't part of the dump.

Then `verify-migration.sh` compares the row counts of every table on both sides.

- The password is passed through the `MYSQL_PWD` environment variable, never on the command line.
- Traffic to RDS is allowed only from `app-sg`, and only on 3306.

## 3. Monitor

```
RDS ──metrics (60 s)──▶ CloudWatch metrics ──▶ dashboard
    ──error / slowquery logs──▶ CloudWatch Logs ──▶ dashboard (slow query table)
    ──Enhanced Monitoring (optional)──▶ RDSOSMetrics log group
CloudWatch alarm ──ALARM / OK──▶ SNS topic ──▶ email
```

## Cutover

The web page on the source host reads `/<project>/app/db-host`, `db-user` and `db-password` from Parameter Store on every request.

```
before:  browser ──port forward──▶ web page ──▶ 127.0.0.1 (MariaDB)
after:   browser ──port forward──▶ web page ──TLS──▶ RDS for MySQL
```

The cutover is one parameter change: set `db-host` to the RDS endpoint and the next page load uses RDS, with nothing restarted. Rolling back is setting it back to `127.0.0.1`. Steps and checks: [getting started](../docs/getting-started.md#cut-over-and-roll-back).
