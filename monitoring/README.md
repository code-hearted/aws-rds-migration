# Monitoring & Observability

Operational monitoring configuration managed by `infra/terraform/modules/monitoring`. Dashboard layout in [`dashboard.json.tftpl`](dashboard.json.tftpl) enables GitOps workflow—edit in source control, not the console.

## Dashboard `rds-migration-rds`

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

## Alarms (Proactive Monitoring)

All alarms evaluate 3 consecutive 5-minute periods (15 minutes total) before triggering, reducing false positives. Notifications sent via SNS on state transitions (*OK* ↔ *ALARM*).

| Alarm | Condition | Default Threshold | MTTR Impact |
|---|---|---|---|
| `rds-migration-rds-cpu-high` | Average CPU > threshold | 80% | High CPU indicates query inefficiency or undersized instance |
| `rds-migration-rds-storage-low` | Minimum free storage < threshold | 2 GiB | Prevents out-of-space failures, data loss |
| `rds-migration-rds-memory-low` | Minimum freeable memory < threshold | 100 MiB | Low memory causes swap, degrades performance |
| `rds-migration-rds-connections-high` | Maximum connections > threshold | 50 | Connection leaks or traffic spike, may exhaust connection pool |

Incident response runbook: [deployment guide, alarm response](../docs/deployment.md#alarm-response).

## Logs

| Log group | Source |
|---|---|
| `/aws/rds/instance/<id>/error` | MySQL error log |
| `/aws/rds/instance/<id>/slowquery` | Queries over `long_query_time` (1 s) |
| `RDSOSMetrics` | Enhanced Monitoring, only if `enhanced_monitoring_interval` > 0 |

## Generate activity

[`generate-rds-load.sh`](../app/scripts/generate-rds-load.sh) is optional and takes about 5 minutes ([how to run it](../docs/getting-started.md#3-monitor)). Each round runs an aggregate query, an insert into a separate `load_test` table and a 1.2 s `SLEEP` (so it lands in the slow query log). Run it in two Session Manager windows to see more connections.
