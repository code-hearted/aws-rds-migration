# Security

## Controls in place

| Area | Control |
|---|---|
| Network | RDS in private subnets, `publicly_accessible = false`. `db-sg` allows 3306 from `app-sg` only. |
| Network | Source host: no inbound rules; outbound only HTTPS and 3306 to `db-sg`. Default security group stripped of all rules. |
| Access | Session Manager only: no SSH, no key pairs, no bastion. The web page uses a Session Manager port forward, so port 80 is never opened. |
| Public access | **Deliberately not public.** A real site would allow HTTP/HTTPS: ports 80 and 443 in a security group (simple, but exposes the instance), or an Application Load Balancer with HTTPS, where only the load balancer's security group faces the internet and the instance accepts port 80 from it alone. Skipped here: the page shows internal details over plain HTTP with no login. |
| Access | IMDSv2 required on EC2. |
| Identity | Instance role limited to Session Manager, `ssm:GetParameter` on `/<project>/*`, and `rds:DescribeDBInstances` on this project's RDS instance only. |
| Database access | The web page uses `appuser`: read and write rows in `appdb` only, no schema changes, no other databases. On the source it connects from the host itself only. |
| Secrets | Master password is an ephemeral value sent through write-only arguments: never in plan or state. |
| Secrets | User data holds no secrets (package installs only); scripts fetch the password from Parameter Store at run time. |
| Secrets | SecureString in Parameter Store; scripts pass it via `MYSQL_PWD`, never on the command line. |
| Encryption in transit | `require_secure_transport = 1`; clients verify the server certificate against the RDS CA bundle. |
| Encryption at rest | RDS storage and the EBS root volume, with AWS managed keys. The SNS topic is not encrypted: CloudWatch alarms can't publish to a topic that uses the AWS managed key. |
| Resilience | Automated backups (1 day); optional Multi-AZ; optional deletion protection with final snapshot. |
| Observability | Error and slow query logs in CloudWatch Logs; alarms fire on breach and recovery. |

## Hardening for production

- Private subnet for the source host, with VPC endpoints for SSM (`ssm`, `ssmmessages`, `ec2messages`).
- Customer managed KMS keys for RDS, Parameter Store and SNS. An encrypted alarm topic needs a key policy that allows `cloudwatch.amazonaws.com` to use it.
- RDS-managed master credentials in Secrets Manager with rotation; a least-privilege application user, not the master user.
- Session Manager logging to S3 or CloudWatch Logs.
- `deletion_protection = true`, longer backup retention, Multi-AZ.
- VPC Flow Logs and AWS CloudTrail.
- Remote, encrypted, locked Terraform state.
