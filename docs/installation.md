# Installation

## 1. Install tools

```bash
# macOS
brew install terraform awscli gh
brew install --cask session-manager-plugin

# Linux: see the official install pages
#   https://developer.hashicorp.com/terraform/install
#   https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html
#   https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html
```

Check:

```bash
terraform version          # >= 1.11
aws --version              # aws-cli/2.x (2.32+ for aws login)
gh --version               # GitHub CLI
session-manager-plugin     # prints a success message
```

## 2. Configure AWS credentials

```bash
# Option A: sign in with your console credentials (opens a browser, no stored keys)
aws login --profile <profile-name>

# Option B: access keys, first use only (asks for key, secret, region eu-west-2, output json)
aws configure --profile <profile-name>

export AWS_PROFILE=<profile-name>                       # Terraform and every aws command use this profile
aws sts get-caller-identity --profile <profile-name>    # check the Account and Arn are the ones you expect
```

- **Option A permissions:** IAM users need the `SignInLocalDevelopmentAccess` managed policy; the root user needs nothing extra. Using IAM Identity Center? Run `aws configure sso`, then `aws sso login --profile <profile-name>`.
- **Session length:** `aws login` lasts up to 12 hours. Run it again when it expires; `aws logout` ends it.
- **Terraform can't find credentials?** Export them once: `eval "$(aws configure export-credentials --profile <profile-name> --format env)"`.

## 3. Clone and configure

```bash
git clone <your-repo-url> rds-migration
cd rds-migration/infra/terraform
cp terraform.tfvars.example terraform.tfvars
```

Edit `terraform.tfvars` (see [configuration](configuration.md)), then continue with the [deployment guide](deployment.md).

## Optional: remote state

```bash
cp backend.hcl.example backend.hcl     # set bucket and region
# uncomment `backend "s3" {}` in versions.tf
terraform init -backend-config=backend.hcl
```
