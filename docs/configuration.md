# Configuration

Set values in `infra/terraform/terraform.tfvars`. Every variable has a low-cost default.

## Variables

| Variable | Default | Notes |
|---|---|---|
| `region` | `eu-west-2` | |
| `project` | `rds-migration` | Prefix for resource names and the Parameter Store path |
| `vpc_cidr` | `10.0.0.0/16` | Subnets: `.0.0/24` public, `.10.0/24` and `.11.0/24` private |
| `source_instance_type` | `t3.micro` | Free Tier on all accounts; AMI architecture picked automatically |
| `db_instance_class` | `db.t4g.micro` | Smallest class, Free Tier eligible |
| `db_engine_version` | `8.4` | major.minor; RDS picks the latest minor |
| `db_allocated_storage` | `20` | GiB; the Free Tier allowance, autoscaling off |
| `db_multi_az` | `false` | `true` adds a standby in AZ B |
| `db_deletion_protection` | `false` | `true` also keeps a final snapshot on delete |
| `db_password_version` | `1` | Increment to rotate the master password |
| `enhanced_monitoring_interval` | `0` | Off; `60` turns on OS metrics (extra CloudWatch Logs usage) |
| `alarm_email` | `null` | Confirm the AWS subscription email |
| `tags` | `{}` | Added to every resource |

Alarm thresholds are monitoring module inputs: `cpu_threshold_percent`, `free_storage_threshold_gib`, `freeable_memory_threshold_mib`, `connections_threshold`.

## Parameter Store layout

| Name | Type | Read by |
|---|---|---|
| `/<project>/app/db-host` | String: `127.0.0.1` until the cutover (switching the app to RDS), then the RDS endpoint. Terraform ignores later changes | Web page |
| `/<project>/app/db-user` | String: `appuser` | Web page, `insert-test-order.sh` |
| `/<project>/app/db-password` | SecureString: `appuser`'s password, the same on both databases | Web page, `insert-test-order.sh`, `migrate-mariadb-to-rds.sh` (creates `appuser` on RDS) |
| `/<project>/rds/master-password` | SecureString (aws/ssm key): the RDS master password | Migration scripts |

The scripts look up the RDS endpoint and master username with `aws rds describe-db-instances`, so they aren't stored. The database name, `appdb`, is set at the top of each script.

The web page keeps its own `REGION` and path at the top of `/var/www/html/index.php` (written by `user-data.sh`).

## RDS parameter group

| Parameter | Value | Why |
|---|---|---|
| `require_secure_transport` | `1` | Reject unencrypted connections |
| `slow_query_log` | `1` | Feed the slow query log to CloudWatch |
| `long_query_time` | `1` | Log queries over 1 second |

## On the source host

Each script in `app/migration/` opens with a settings block (`REGION`, `PREFIX`, `DB`, `CA`). If you change `region` or `project` in Terraform, change them there too. Connection details and the password come from Parameter Store.
