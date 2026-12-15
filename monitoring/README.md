# Monitoring

Managed by `infra/terraform/modules/monitoring`. The dashboard layout lives here in [`dashboard.json.tftpl`](dashboard.json.tftpl), so it can be edited (or pasted from the console's *View/edit source*) without touching Terraform code.

## Dashboard `<project>-rds`

| Widget | Metric(s) | Statistic |
|---|---|---|
| Alarm status | all 4 alarms | — |
| CPU utilization | `CPUUtilization` | Average |
| Database connections | `DatabaseConnections` | Maximum |
| Freeable memory | `FreeableMemory` | Minimum |
| Free storage space | `FreeStorageSpace` | Minimum |
| Read / write IOPS | `ReadIOPS`, `WriteIOPS` | Average |
| Read / write latency | `ReadLatency`, `WriteLatency` | Average |
| Network throughput | `NetworkReceiveThroughput`, `NetworkTransmitThroughput` | Average |
| Slow queries | Logs Insights on `/aws/rds/instance/<id>/slowquery` | latest 20 |

## Alarms

All evaluate 3 consecutive 5-minute periods and notify the SNS topic on *ALARM* and *OK*.

| Alarm | Condition | Default |
|---|---|---|
| `<project>-rds-cpu-high` | Average CPU > threshold | 80 % |
| `<project>-rds-storage-low` | Minimum free storage < threshold | 2 GiB |
| `<project>-rds-memory-low` | Minimum freeable memory < threshold | 100 MiB |
| `<project>-rds-connections-high` | Maximum connections > threshold | 50 |

Response steps are in the [getting started guide](../docs/getting-started.md#respond-to-an-alarm).

## Logs

| Log group | Source |
|---|---|
| `/aws/rds/instance/<id>/error` | MySQL error log |
| `/aws/rds/instance/<id>/slowquery` | Queries over `long_query_time` (1 s) |
| `RDSOSMetrics` | Enhanced Monitoring, only if `enhanced_monitoring_interval` > 0 |

## Generate activity

[`generate-rds-load.sh`](../app/scripts/generate-rds-load.sh) is optional and takes about 5 minutes ([how to run it](../docs/getting-started.md#3-monitor)). Each round runs an aggregate query, an insert into a separate `load_test` table and a 1.2 s `SLEEP` (so it lands in the slow query log). Run it in two Session Manager windows to see more connections.
