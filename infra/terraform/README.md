# infra/terraform

Terraform root module for the RDS migration project.

For the full project README, architecture, deployment guide and documentation, see the [repository root](../../README.md).

## Structure

```
infra/terraform/
├── main.tf            wires the modules together
├── variables.tf       inputs (all have safe defaults)
├── outputs.tf         connect command, endpoint
├── app.tf             web page settings in Parameter Store
├── monitoring.tf      monitoring module, dashboard URL
├── locals.tf / providers.tf / versions.tf
└── modules/
    ├── network/       VPC, subnets, routes, security groups
    ├── compute/       source EC2 host, instance role and profile
    ├── database/      RDS instance, subnet and parameter groups, Parameter Store entries
    └── monitoring/    alarms, dashboard, SNS topic
```

## Quick start

```bash
cp terraform.tfvars.example terraform.tfvars   # set region, optional alarm_email
terraform init
terraform plan -out tfplan
terraform apply tfplan
```

Full deployment steps: [docs/getting-started.md](../../docs/getting-started.md).
