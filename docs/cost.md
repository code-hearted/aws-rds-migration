# Cost estimation

**Free Tier cost (November 2026): $0.** The defaults stay within the AWS Free Tier. Without Free Tier allowances or credits, the build costs the figures below.

## Free Tier settings

| Resource | Setting | Why |
|---|---|---|
| RDS instance | `db.t4g.micro`, Single-AZ | Smallest class; Free Tier eligible |
| RDS storage | 20 GiB gp3, autoscaling off | Matches the 20 GiB allowance, can't grow past it |
| RDS backups | 1 day | Within the backup allowance |
| EC2 instance | `t3.micro` | Free Tier eligible (check your region with the command below) |
| EBS volume | 8 GiB gp3 | Well within the 30 GiB allowance |
| Enhanced Monitoring | off | Avoids extra CloudWatch Logs usage |
| Multi-AZ, NAT gateway | not used | Not covered by the Free Tier |
| CloudWatch | 4 alarms, 1 dashboard | Within the free tier: 10 alarms and 3 dashboards (up to 50 metrics each) |
| Parameter Store, SNS email | standard parameters, email only | Free |

Check which EC2 types are Free Tier eligible in your region ([AWS docs](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/ec2-free-tier-usage.html)):

```bash
aws ec2 describe-instance-types --region eu-west-2 \
  --filters Name=free-tier-eligible,Values=true --query "InstanceTypes[*].[InstanceType]" --output text | sort
```

## Outside the Free Tier ([AWS Pricing Calculator](https://calculator.aws/#/estimate?id=31a0c6f852a9b6b90981f650a555aac75e0573f5), eu-west-2, November 2026)

| Item | Monthly |
|---|---|
| RDS `db.t4g.micro`, MySQL, Single-AZ, 20 GiB gp3 | $15.80 |
| EC2 `t3.micro` with 8 GiB gp3 EBS, On-Demand | $9.35 |
| Public IPv4 address | $3.65 |
| **Total** | **$28.80** (about $0.04 an hour) |

Prices change; check them with the steps below.

## Check the figures with the AWS Pricing Calculator

The calculator doesn't apply the Free Tier, so it shows the full price.

1. Open [calculator.aws](https://calculator.aws/) → **Create estimate**.
2. **Amazon RDS for MySQL** → **Configure**:
   - Region: **Europe (London)**
   - Nodes: **1**, instance type: **db.t4g.micro**, utilisation: **100%**
   - Deployment: **Single-AZ**, pricing model: **On-Demand**
   - Storage: **General Purpose SSD (gp3)**, **20 GB**
   - Database Insights, RDS Proxy and RDS Extended Support: **No** (MySQL 8.4 is in standard support)
   - Backup storage: **0 GB** (free up to the size of the database storage)
   - **Save and add service**
3. **Amazon EC2** → **Configure**:
   - Region: **Europe (London)**, operating system: **Linux**
   - Workload: **constant usage**, **1** instance, **t3.micro**
   - Pricing strategy: **On-Demand** (not a Savings Plan)
   - EBS: **General Purpose SSD (gp3)**, **8 GB**
   - **Save and add service**
4. **Amazon Virtual Private Cloud (VPC)** → **Configure** → in-use public IPv4 addresses: **1**.
5. Skip CloudWatch, Parameter Store and SNS: this project stays within their free tiers, and the calculator would count them at full price.
6. **View summary** to see the monthly total. **Save**, then **Share** → **Agree and continue** gives a public link.

## Staying free

- One session at a time, then `terraform destroy`: allowances are monthly and cover your whole account.
- Leave `db_multi_az` off, `db_allocated_storage` at 20 and the instance classes small.
- Set an AWS Budget (for example $1) for an email before anything is charged.
