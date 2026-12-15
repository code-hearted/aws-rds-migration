#!/usr/bin/env bash
# Post-deploy checks, run from your machine after `terraform apply`.
# Confirms the security-relevant settings and that every piece is in place.
# Usage: ./tests/smoke-test.sh          (needs: aws CLI v2, terraform)
#        ./tests/smoke-test.sh --data   (also runs verify-migration.sh on the host via Run Command)

set -euo pipefail
cd "$(dirname "$0")/../infra/terraform"

failures=0
expect() {  # expect <description> <actual> <expected>
  if [[ "$2" == "$3" ]]; then
    printf '  \033[32mPASS\033[0m  %s\n' "$1"
  else
    printf '  \033[31mFAIL\033[0m  %s (got: %s)\n' "$1" "$2"
    failures=$((failures + 1))
  fi
}

db_id=$(terraform output -raw rds_instance_identifier)
instance_id=$(terraform output -raw source_instance_id)
prefix=$(terraform output -raw ssm_parameter_prefix)
project=${db_id%-mysql}
AWS_REGION=$(terraform output -raw connect_command | awk '{print $NF}')
export AWS_REGION

rds() { aws rds describe-db-instances --db-instance-identifier "$db_id" --query "DBInstances[0].$1" --output text; }

echo "RDS instance ($db_id)"
expect "is available"             "$(rds DBInstanceStatus)"   "available"
expect "engine is MySQL"          "$(rds Engine)"             "mysql"
expect "not publicly accessible"  "$(rds PubliclyAccessible)" "False"
expect "storage encrypted"        "$(rds StorageEncrypted)"   "True"
expect "slow query log exported"  "$(rds "contains(EnabledCloudwatchLogsExports, 'slowquery')")" "True"

echo "Source host ($instance_id)"
expect "online in Systems Manager" \
  "$(aws ssm describe-instance-information --filters "Key=InstanceIds,Values=$instance_id" \
      --query 'InstanceInformationList[0].PingStatus' --output text)" "Online"
expect "IMDSv2 required" \
  "$(aws ec2 describe-instances --instance-ids "$instance_id" \
      --query 'Reservations[0].Instances[0].MetadataOptions.HttpTokens' --output text)" "required"

echo "Parameter Store ($prefix)"
for p in app/db-host app/db-user app/db-password rds/master-password; do
  type=$(aws ssm get-parameter --name "$prefix/$p" --query Parameter.Type --output text 2>/dev/null || echo missing)
  [[ $p == *password ]] && want=SecureString || want=String
  expect "$p is a $want" "$type" "$want"
done

echo "Monitoring"
expect "4 alarms defined" \
  "$(aws cloudwatch describe-alarms --alarm-name-prefix "$project-rds-" --query 'length(MetricAlarms)' --output text)" "4"
expect "dashboard exists" \
  "$(aws cloudwatch get-dashboard --dashboard-name "$project-rds" --query DashboardName --output text 2>/dev/null || echo missing)" "$project-rds"

if [[ "${1:-}" == "--data" ]]; then
  echo "Data (verify-migration.sh on the source host)"
  cmd_id=$(aws ssm send-command --instance-ids "$instance_id" --document-name AWS-RunShellScript \
    --parameters 'commands=["/opt/rds-migration/app/scripts/verify-migration.sh"]' --query Command.CommandId --output text)
  aws ssm wait command-executed --command-id "$cmd_id" --instance-id "$instance_id" 2>/dev/null || true
  expect "source and target match" \
    "$(aws ssm get-command-invocation --command-id "$cmd_id" --instance-id "$instance_id" --query Status --output text)" "Success"
fi

echo
if (( failures == 0 )); then echo "All checks passed."; else echo "$failures check(s) failed."; exit 1; fi
