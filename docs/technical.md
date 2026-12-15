# Cloud Services & Technologies

Reference documentation for AWS services and infrastructure used in this project.

## Network Architecture (VPC)

**Virtual Private Cloud (VPC):** Isolated `10.0.0.0/16` network with one public subnet (`.0.0/24`) and two private subnets (`.10.0/24`, `.11.0/24`) in separate Availability Zones. Public subnet routes `0.0.0.0/0` traffic through an Internet Gateway for outbound access. Private subnets have no internet route—database is isolated from public internet access.

**Security Groups:** Stateful firewalls controlling network access. `app-sg` allows outbound 443 (HTTPS) and 3306 (MySQL) to `db-sg`. `db-sg` accepts inbound 3306 only from `app-sg`. This creates network segmentation where only the application can reach the database.

**Multi-AZ Design:** Database requires subnets in at least two Availability Zones for the subnet group. These are physically separate data centers in the same region. If one zone fails, Multi-AZ database deployments can automatically fail over to the standby in the other zone.

## Compute & Access (EC2)

**EC2 Instance:** Virtual server running Amazon Linux 2023, `t3.micro` instance type. Placed in the public subnet with IMDSv2 required (Instance Metadata Service version 2 enforces session tokens). User data script runs on first boot to install MariaDB, Apache, PHP, and provision the source database.

**Session Manager:** AWS Systems Manager Session Manager provides shell access without SSH. No port 22, no key pairs. The SSM agent on the instance connects outbound to Systems Manager over HTTPS. Access is controlled through IAM policies instead of SSH keys.

**Port Forwarding:** Session Manager can tunnel a port on the remote instance to localhost. This lets you access the web server at `localhost:8080` without exposing port 80 to the internet.

## Identity & Permissions (IAM)

**Identity and Access Management (IAM):** Manages permissions across AWS resources. This project uses a role attached to the EC2 instance.

**IAM Role:** Defines permissions that AWS resources can use. The instance role grants `ssm:GetParameter` on `/rds-migration/*` and `rds:DescribeDBInstances` on the specific RDS instance. No long-term credentials—AWS issues temporary credentials automatically.

**Instance Profile:** Attaches an IAM role to an EC2 instance. When the instance needs to call AWS APIs (like Parameter Store), it uses the role's permissions.

**Principle of Least Privilege:** Each resource gets only the minimum permissions it needs. The instance can read parameters under `/rds-migration/*` but nothing else.

## Database (RDS)

**Amazon RDS (Relational Database Service):** Fully managed MySQL database. AWS handles patching, backups, and maintenance. This project uses MySQL 8.4 on `db.t4g.micro` instance with 20 GiB storage.

**DB Subnet Group:** Defines which subnets RDS can use. Must include at least two subnets in different Availability Zones for high availability.

**DB Parameter Group:** Database engine configuration settings. This project sets `require_secure_transport = 1` (force TLS), `slow_query_log = 1`, and `long_query_time = 1` (log queries over 1 second).

**Multi-AZ Deployment:** RDS maintains a standby copy in a different Availability Zone. If the primary fails, RDS automatically promotes the standby. The endpoint stays the same—applications don't need to change connection strings.

**Automated Backups:** Daily snapshots and transaction log capture. You can restore to any point in time within the retention period (1 day in this project, up to 35 days in production).

**Storage Encryption:** Database volumes encrypted at rest using AWS-managed encryption keys (AWS KMS). Even if someone accessed the physical disk, the data would be unreadable.

## Configuration & Secrets (Parameter Store)

**AWS Systems Manager Parameter Store:** Key-value store for application configuration and secrets. Free tier available.

**Parameters in this project:**
- `/rds-migration/app/db-host`: Which database the web page connects to (`127.0.0.1` or RDS endpoint)
- `/rds-migration/app/db-user` and `db-password`: Application credentials
- `/rds-migration/rds/master-password`: Database admin password

**SecureString Parameters:** Parameter Store type that encrypts values using AWS KMS. When you read with decryption enabled, Parameter Store decrypts it automatically.

**Cutover Pattern:** The web application reads `db-host` from Parameter Store on every request. Changing this one parameter switches the application from the source database to RDS instantly, with no restart needed.

## Monitoring & Notifications (CloudWatch & SNS)

**Amazon CloudWatch:** AWS native monitoring service with three main components:

1. **Metrics:** Time-series data points like CPU usage, disk I/O, database connections. RDS publishes metrics automatically (60-second intervals in this project).
2. **Logs:** Text logs from services. RDS sends error logs and slow query logs to CloudWatch Logs.
3. **Alarms:** Monitor metrics and trigger actions when thresholds are crossed. Example: notify when CPU > 80% for 15 minutes.

**CloudWatch Dashboard:** Custom view showing metrics, alarms, and log queries in one place. This project's dashboard shows 8 metric widgets and a slow query log table.

**CloudWatch Logs Insights:** Query language for searching logs. Used to analyze slow query logs and error patterns.

**Amazon SNS (Simple Notification Service):** Pub/sub messaging service. CloudWatch alarms publish to an SNS topic, which delivers to subscribers (email, SMS, webhooks, etc.).

## Security

**Encryption in Transit:** Data encrypted while moving between services. This project requires TLS for all database connections. Clients verify the server certificate using the RDS certificate authority bundle.

**Encryption at Rest:** Data encrypted on disk. RDS storage and EC2 EBS volumes use AWS-managed encryption keys by default.

**Network Isolation:** Database in private subnets with no public IP. Only specific security group rules allow necessary traffic. No direct internet access.

**Secrets Management:** Database passwords never appear in Terraform code or state files. Stored encrypted in Parameter Store. Scripts read passwords at runtime and pass via environment variables to avoid command-line exposure.

**Least Privilege Access:** 
- Application user can only `SELECT, INSERT, UPDATE, DELETE` on specific database—no schema changes, no other databases
- Instance role limited to specific Parameter Store paths and RDS instances
- No wildcard `*` permissions

## Infrastructure as Code (Terraform)

**Terraform:** Declarative infrastructure tool. Write `.tf` files describing desired state; Terraform creates resources in AWS.

**AWS Provider:** Terraform uses the AWS provider to create resources like VPCs, EC2 instances, and RDS databases.

**Resources:** Things Terraform creates: `aws_vpc`, `aws_instance`, `aws_db_instance`, etc.

**Modules:** Reusable groups of resources. This project has four modules:
- `network`: VPC/VNet, subnets, security groups/NSGs
- `compute`: EC2/VM/Compute Engine instance, IAM role/managed identity
- `database`: RDS/Azure Database/Cloud SQL instance, parameter groups
- `monitoring`: CloudWatch/Azure Monitor/Cloud Monitoring alarms and dashboard

**State:** Terraform's record of what it built, stored in `terraform.tfstate`. Never edit manually. Can be stored locally or remotely (S3 for team environments).

**Outputs:** Values Terraform prints after deployment, like the RDS endpoint or the command to connect via Session Manager.

**Ephemeral Values (Terraform 1.11+):** Values that exist only during `terraform apply` and never get written to state. Used for database master password—it goes directly to AWS and Terraform forgets it immediately.

**Dependency Management:** Terraform determines build order automatically from resource references. Some dependencies are explicit (`depends_on`)—the EC2 instance waits for Parameter Store entries because initialization scripts read them on boot.

## Migration Process

**Data Transfer:** Uses `mysqldump --single-transaction` to create a consistent snapshot without locking tables. The dump is modified to remove database-specific syntax incompatibilities.

**TLS Connection:** Import to RDS happens over encrypted connection with certificate verification.

**Verification:** Compare row counts for every table on source and RDS. Any mismatch means the migration wasn't complete.

**Cutover:** Update Parameter Store entry from source database IP to RDS endpoint. Web application switches databases on the next request.

**Rollback:** Revert the Parameter Store parameter. Only safe if no new data has been written to RDS after cutover.

**Limitations:** `mysqldump` requires a brief write freeze. Any writes after the dump but before cutover are lost. For production databases with continuous writes, AWS Database Migration Service (DMS) would be used for continuous replication.

## Key Design Decisions

| Choice | Reason |
|--------|--------|
| Terraform | Infrastructure as code, version control, repeatable deployments |
| Session Manager instead of SSH | No exposed ports, identity-based authentication, audit trails |
| Parameter Store | Runtime changes without redeployment, centralized secrets, zero-downtime updates |
| Ephemeral password values | Secrets never stored in Terraform state |
| RDS instead of self-hosted | Automated patching, backups, high availability, reduced operational burden |
| Single-AZ database | Cost optimization for non-production; Multi-AZ adds ~50-100% cost for automatic failover |
| Required TLS | Credentials never transit unencrypted even on private networks |
| Two AZs for subnet groups | Required by RDS, enables Multi-AZ option |

## AWS Certification Topics

**Cloud Practitioner:**
- VPC, subnets, security groups, Availability Zones
- EC2 instance types, pricing (Free Tier)
- RDS managed database service
- IAM roles, policies, least privilege
- CloudWatch monitoring basics
- Encryption at rest and in transit
- AWS Systems Manager
- Cost optimization (Free Tier usage)

**Solutions Architect Associate:**
- Multi-AZ architecture patterns
- Network design (public/private subnets, routing)
- Security group chaining
- IAM role design for EC2
- RDS parameter groups, backup strategies
- Parameter Store vs Secrets Manager
- CloudWatch Logs, metrics, alarms, dashboards
- Infrastructure as Code concepts
- Database migration strategies
- High availability and fault tolerance

## CloudOps & DevOps Practices

This project demonstrates key operational practices used in cloud engineering teams:

**Infrastructure as Code (IaC):**
- Declarative infrastructure definition in Terraform
- Version-controlled configuration
- Repeatable deployments (`terraform apply`)
- Environment parity (dev/staging/prod use same code)
- Immutable infrastructure pattern

**Continuous Deployment:**
- Automated provisioning (10-15 minutes from code to running infrastructure)
- Zero-downtime cutover using feature flags (Parameter Store)
- Instant rollback capability (parameter revert)
- Blue-green deployment pattern (run both databases during migration)

**Observability:**
- Metrics collection (60-second intervals)
- Centralized logging (CloudWatch Logs)
- Dashboard for real-time monitoring
- Log aggregation and query (Logs Insights)
- Performance analysis (slow query log)

**Incident Response:**
- Proactive alerting (4 CloudWatch alarms)
- Alert routing (SNS → email)
- Alarm thresholds based on operational baselines
- Runbook procedures in troubleshooting guide
- Alert testing workflow (`set-alarm-state`)

**Reliability Engineering:**
- Automated backups with point-in-time recovery
- Multi-AZ failover capability (optional)
- Health checks and validation scripts
- Graceful degradation (rollback to source database)
- Disaster recovery procedures (restore from backup)

**Security Operations:**
- Secrets management (Parameter Store SecureString)
- Secret rotation procedures (increment version, apply)
- Audit trails (IAM policies, Session Manager logs)
- Least privilege access control
- Encryption at rest and in transit

**Operational Excellence:**
- Runbooks for common operations (password rotation, backup restore, alarm response)
- Automated validation (`smoke-test.sh`)
- Self-service troubleshooting guide
- Standardized naming conventions
- Tagged resources for cost allocation

**Configuration Management:**
- Centralized configuration (Parameter Store)
- Environment-specific settings (terraform.tfvars)
- Runtime configuration reload (no restart required)
- Configuration validation before deployment
