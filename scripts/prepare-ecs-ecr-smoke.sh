#!/usr/bin/env bash
set -euo pipefail

export AWS_PAGER='' AWS_CLI_AUTO_PROMPT=off AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true
export LC_ALL=C

AWS_PROFILE="${AWS_PROFILE:-Eva}"
AWS_REGION="${AWS_REGION:-us-east-1}"
account_id='744135172317'
image_uri="${MIGRATION_IMAGE_URI:-}"

[[ "$AWS_REGION" == us-east-1 ]] || { echo 'Region must be us-east-1.' >&2; exit 2; }
caller_account="$(AWS_PROFILE="$AWS_PROFILE" aws sts get-caller-identity --region "$AWS_REGION" --query Account --output text 2>/dev/null)" || { echo 'Unable to verify AWS account.' >&2; exit 1; }
[[ "$caller_account" == "$account_id" ]] || { echo 'Caller is not the staging account.' >&2; exit 1; }

if [[ -z "$image_uri" ]]; then
  echo 'Set MIGRATION_IMAGE_URI to an immutable repository@sha256 digest for the private smoke review.' >&2
  exit 2
fi
[[ "$image_uri" =~ ^744135172317\.dkr\.ecr\.us-east-1\.amazonaws\.com/shopstops-migrate@sha256:[0-9a-f]{64}$ ]] || { echo 'Image URI must be a pinned staging migration image digest.' >&2; exit 2; }

execution_role="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_execution_role_arn)"
task_role="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_task_role_arn)"
log_group="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_log_group_name)"
security_group="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_security_group_id)"
private_subnets="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -json private_subnet_ids)"

subnets="$(python3 - "$private_subnets" <<'PY'
import json, re, sys
ids=json.loads(sys.argv[1])
if not isinstance(ids,list) or not ids or any(not isinstance(i,str) or not re.fullmatch(r'subnet-[0-9a-f]+',i) for i in ids):
    raise SystemExit('Invalid private subnet output')
print(','.join(ids))
PY
)"

[[ "$execution_role" == 'arn:aws:iam::744135172317:role/shopstops-staging-migration-execution' ]] || { echo 'Invalid execution role.' >&2; exit 1; }
[[ "$task_role" == 'arn:aws:iam::744135172317:role/shopstops-staging-migration-task' ]] || { echo 'Invalid task role.' >&2; exit 1; }
[[ "$log_group" == '/ecs/shopstops-staging-migration' ]] || { echo 'Invalid log group.' >&2; exit 1; }
[[ "$security_group" =~ ^sg-[0-9a-f]+$ ]] || { echo 'Invalid migration security group.' >&2; exit 1; }

umask 077
task_dir="$(mktemp -d "${TMPDIR:-/tmp}/shopstops-ecr-smoke.XXXXXXXX")"
trap 'rm -rf -- "$task_dir"' EXIT
cat >"$task_dir/task.json" <<EOF
{
  "family":"shopstops-staging-ecr-smoke",
  "networkMode":"awsvpc",
  "requiresCompatibilities":["FARGATE"],
  "cpu":"256",
  "memory":"512",
  "executionRoleArn":"$execution_role",
  "taskRoleArn":"$task_role",
  "runtimePlatform":{"operatingSystemFamily":"LINUX","cpuArchitecture":"X86_64"},
  "containerDefinitions":[{
    "name":"ecr-smoke",
    "image":"$image_uri",
    "essential":true,
    "user":"10001:10001",
    "readonlyRootFilesystem":true,
    "command":["--mode=plan","--migrations-dir=/db/migrations","--timeout=15m"],
    "environment":[{"name":"PGSSLROOTCERT","value":"/etc/shopstops/rds-us-east-1-bundle.pem"}],
    "linuxParameters":{"capabilities":{"drop":["ALL"]}},
    "logConfiguration":{"logDriver":"awslogs","options":{"awslogs-group":"$log_group","awslogs-region":"$AWS_REGION","awslogs-stream-prefix":"ecr-smoke","mode":"non-blocking","max-buffer-size":"4m"}}
  }]
}
EOF

printf 'Prepared ECS ECR smoke task definition: %s\n' "$task_dir/task.json"
printf 'No ECS task will be registered or started.\n'
printf 'Migration security group: %s\nPrivate subnets: %s\nImage: %s\n' "$security_group" "$subnets" "$image_uri"
