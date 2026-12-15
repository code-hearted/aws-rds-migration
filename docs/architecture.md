# Architecture

![Architecture](../architecture/architecture-diagram.png)

Edit the diagram in [draw.io](https://app.diagrams.net) with [`architecture.drawio`](../architecture/architecture.drawio). Icons: official AWS Architecture Icons (07/2026).

## Components

| Component | What it does |
|---|---|
| **VPC** (`10.0.0.0/16`) | One public subnet for the source host; two private subnets in different AZs for RDS. |
| **Internet gateway** | Lets the source host reach AWS services, packages and GitHub. Your own computer doesn't use it: it reaches AWS over your internet connection. The private subnets have no route to it. |
| **EC2 source host** | Amazon Linux 2023 with MariaDB 10.5 and the sample `appdb`. Runs the web page and the migration scripts. |
| **Web page** | Apache + PHP. Reads its database host from Parameter Store on every request, so the cutover (switching the app to the new database) is one parameter change. |
| **RDS for MySQL 8.4** | The target: private, encrypted, TLS only, daily backups. |
| **Parameter Store** | Four parameters: the web page's settings (`/app/db-host`, `db-user`, `db-password`) and the RDS master password (`/rds/master-password`). Passwords are encrypted. |
| **Session Manager** | Shell and port forward to the host. No SSH, no open ports. |
| **IAM** | A role that lets the host use Session Manager, read this project's parameters and look up its RDS instance. IAM is global, so the diagram draws it outside the Region. |
| **CloudWatch** | Dashboard, 4 alarms, RDS error and slow query logs. |
| **SNS** | Sends the alarm emails. |

## Terraform structure

```
infra/terraform/
├── main.tf            wires the modules together
├── variables.tf       inputs (all have safe defaults)
├── outputs.tf         connect command, endpoint
├── app.tf             web page settings in Parameter Store, web_command
├── monitoring.tf      monitoring module, dashboard URL
├── locals.tf / providers.tf / versions.tf
└── modules/
    ├── network/       VPC, subnets, routes, security groups
    ├── compute/       source EC2 host, instance role and profile
    ├── database/      RDS instance, subnet and parameter groups, Parameter Store entries
    └── monitoring/    alarms, dashboard, SNS topic
```

Terraform also reads `infra/scripts/user-data.sh` (the host's first-boot script) and `monitoring/dashboard.json.tftpl` (the dashboard layout). The scripts in `app/` aren't infrastructure: they're cloned onto the host, so changing them never rebuilds anything.

## Design decisions

| Decision | Why | Trade-off |
|---|---|---|
| Terraform, not the CLI or console | Reviewable and repeatable; one command to destroy | Needs Terraform ≥ 1.11; the state file must be protected |
| Public subnet, no inbound rules | No NAT gateway to pay for | Needs a public IP. Production: private subnet with VPC endpoints |
| Session Manager, not SSH | No open ports, no keys | Needs the Session Manager plugin |
| Write-only password | Never in the plan or state file | Needs Terraform ≥ 1.11. Rotating it: [getting started](getting-started.md#rotate-the-master-password) |
| Parameter Store, not Secrets Manager | Free; the cutover is one value | No automatic rotation |
| TLS required | Every connection to RDS is encrypted | Clients need the RDS certificate bundle |
| `mysqldump`, not AWS Database Migration Service (DMS) | Simple; no extra service | Needs a short write freeze. Near-zero downtime needs DMS with change data capture (CDC) |
| MySQL 8.4 target | Current long-term support release | MariaDB dumps need two small fixes |
| No AWS Schema Conversion Tool (SCT) | Only needed between different engines | Oracle → PostgreSQL, for example, would need it |

## Build order

Terraform works out the order from the references between resources and builds independent ones in parallel. `terraform destroy` runs in reverse.

```mermaid
flowchart LR
  VPC --> Subnets & IGW & SG[Security groups]
  Subnets --> DBSG[DB subnet group] --> RDS
  SG --> RDS
  PG[Parameter group] --> RDS
  RDS --> MON[Alarms + dashboard]
  SNS[SNS topic] --> MON
  IAM[Role + instance profile] --> EC2
  APP["/app/* parameters"] --> EC2
  Subnets & SG --> EC2[EC2 source host]
```

RDS is the slowest resource (10–15 minutes) and builds alongside EC2. One order is set by hand: EC2 waits for the `/app/*` parameters (`depends_on`), because the host reads the app password on first boot. The master password parameter depends on nothing, so it's created straight away.

## Scope

| In scope | Out of scope |
|---|---|
| One region, Free Tier sizes | Multi-region, production sizing |
| `mysqldump` | DMS, near-zero downtime |
| Session Manager, Parameter Store | VPN, bastion hosts, secret rotation |
| Git branches merged into `trunk` | CI/CD pipeline |

## Risks

| Risk | Mitigation |
|---|---|
| Resources left running cost money | `terraform destroy` after each session; an AWS Budget alert |
| Writes during the dump are missed | Stop writes first; `verify-migration.sh` catches differences |
| The dump won't import | The script removes the sandbox line and `DEFINER` clauses |
| The cutover breaks the page | Roll back: set `db-host` to `127.0.0.1` |
