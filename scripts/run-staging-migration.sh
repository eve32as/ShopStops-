#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER='' AWS_CLI_AUTO_PROMPT=off AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true
export LC_ALL=C

usage() {
  cat <<'EOF'
Usage:
  MIGRATION_IMAGE_URI=... MIGRATION_DATABASE_URL_SECRET_ARN=... bash scripts/run-staging-migration.sh plan
  MIGRATION_IMAGE_URI=... MIGRATION_DATABASE_URL_SECRET_ARN=... bash scripts/run-staging-migration.sh apply --backup-reference TICKET --restore-test-reference RESTORE

Runs a GitHub-published immutable shopstops-migrate executable as a one-shot private ECS Fargate task.
Plan reads the database without applying migrations, but registers an ECS task definition and runs a billable task.
Apply requires explicit evidence labels and exact database name shopstops; labels do not verify backups or restores.
The dedicated migration secret and its execution-role access must be provisioned and reviewed separately.
The secret name alone does not establish its target, username, privileges or TLS settings.
EOF
}

if [[ $# -lt 1 ]]; then usage >&2; exit 2; fi
mode="$1"; shift
[[ "$mode" == plan || "$mode" == apply ]] || { usage >&2; exit 2; }
backup_reference=''
restore_reference=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --backup-reference) [[ $# -ge 2 ]] || exit 2; backup_reference="$2"; shift 2 ;;
    --restore-test-reference) [[ $# -ge 2 ]] || exit 2; restore_reference="$2"; shift 2 ;;
    *) usage >&2; exit 2 ;;
  esac
done

if [[ "$mode" == apply ]]; then
  [[ -n "$backup_reference" && -n "$restore_reference" ]] || { echo 'Apply requires --backup-reference and --restore-test-reference.' >&2; exit 2; }
fi
for label in "$backup_reference" "$restore_reference"; do
  if [[ -n "$label" && ! "$label" =~ ^[A-Za-z0-9][A-Za-z0-9._:/-]{0,199}$ ]]; then
    echo 'Evidence labels contain unsupported characters or exceed 200 characters.' >&2; exit 2
  fi
done

AWS_PROFILE="${AWS_PROFILE:-Eva}"
AWS_REGION="${AWS_REGION:-us-east-1}"
account_id='744135172317'
cluster_name='shopstops-staging-migration'
MIGRATION_IMAGE_URI="${MIGRATION_IMAGE_URI:-}"
secret_arn="${MIGRATION_DATABASE_URL_SECRET_ARN:-}"

[[ "$secret_arn" =~ ^arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-[A-Za-z0-9]{6}$ ]] || {
  echo 'Set MIGRATION_DATABASE_URL_SECRET_ARN to the separately reviewed staging migration database URL secret.' >&2; exit 2
}

[[ -n "$MIGRATION_IMAGE_URI" ]] || { echo 'Set MIGRATION_IMAGE_URI to the immutable GitHub/ECR migration image digest.' >&2; exit 2; }
if [[ ! "$MIGRATION_IMAGE_URI" =~ @sha256:[0-9a-f]{64}$ ]]; then
  echo 'Migration image must be pinned to a lowercase SHA-256 digest.' >&2
  exit 2
fi
image_ref="$MIGRATION_IMAGE_URI"

[[ "$AWS_REGION" == us-east-1 ]] || { echo 'Migration region must be us-east-1.' >&2; exit 2; }
caller_account="$(AWS_PROFILE="$AWS_PROFILE" aws sts get-caller-identity --region "$AWS_REGION" --query Account --output text 2>/dev/null)" || {
  echo 'Unable to verify the AWS caller account.' >&2; exit 1
}
[[ "$caller_account" == "$account_id" ]] || { echo 'AWS caller is not in the staging account.' >&2; exit 1; }

repo_url="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -json ecr_repository_urls | python3 -c 'import json,sys; print(json.load(sys.stdin)["shopstops-migrate"])')"
[[ "$repo_url" == '744135172317.dkr.ecr.us-east-1.amazonaws.com/shopstops-migrate' ]] || { echo 'Invalid migration ECR repository output.' >&2; exit 1; }
[[ "$MIGRATION_IMAGE_URI" == "${repo_url}"@sha256:* ]] || { echo 'Migration image must come from the approved shopstops-migrate ECR repository.' >&2; exit 2; }

execution_role_arn="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_execution_role_arn)"
task_role_arn="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_task_role_arn)"
configured_secret_arn="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_database_url_secret_arn)"
log_group="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_log_group_name)"
security_group_id="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_security_group_id)"
private_subnet_ids="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -json private_subnet_ids)"

[[ "$execution_role_arn" == 'arn:aws:iam::744135172317:role/shopstops-staging-migration-execution' ]] || { echo 'Invalid migration execution role output.' >&2; exit 1; }
[[ "$task_role_arn" == 'arn:aws:iam::744135172317:role/shopstops-staging-migration-task' ]] || { echo 'Invalid migration task role output.' >&2; exit 1; }
[[ "$configured_secret_arn" == "$secret_arn" ]] || { echo 'Migration secret ARN does not match the Terraform execution-role policy input.' >&2; exit 1; }
[[ "$log_group" == '/ecs/shopstops-staging-migration' ]] || { echo 'Invalid migration log group output.' >&2; exit 1; }
[[ "$security_group_id" =~ ^sg-([a-f0-9]{8}|[a-f0-9]{17})$ ]] || { echo 'Invalid migration security group output.' >&2; exit 1; }
subnets="$(python3 -c '
import json, re, sys
try:
  ids = json.load(sys.stdin)
  if not isinstance(ids, list) or not 1 <= len(ids) <= 16 or any(
    not isinstance(item, str) or re.fullmatch(r"subnet-(?:[a-f0-9]{8}|[a-f0-9]{17})", item) is None
    for item in ids
  ) or len(set(ids)) != len(ids):
    raise ValueError("invalid subnet list")
except (ValueError, TypeError):
  sys.exit("Invalid private subnet IDs output.")
print(",".join(ids))
' <<<"$private_subnet_ids")"

container_args_json="$(python3 - "$mode" "$backup_reference" "$restore_reference" <<'PY'
import json, sys
mode, backup, restore = sys.argv[1:]
args=['--mode='+mode,'--migrations-dir=/db/migrations','--expected-database=shopstops','--timeout=15m']
if mode == 'apply':
    args += ['--backup-reference='+backup,'--restore-test-reference='+restore]
print(json.dumps(args))
PY
)"

umask 077
task_dir="$(mktemp -d "${TMPDIR:-/tmp}/shopstops-migration.XXXXXXXX")"
trap 'rm -rf -- "$task_dir"' EXIT
task_file="$task_dir/task.json"
cat >"$task_file" <<EOF
{
  "family": "shopstops-staging-migration",
  "networkMode": "awsvpc",
  "requiresCompatibilities": ["FARGATE"],
  "cpu": "512",
  "memory": "1024",
  "executionRoleArn": "$execution_role_arn",
  "taskRoleArn": "$task_role_arn",
  "runtimePlatform": {"operatingSystemFamily":"LINUX","cpuArchitecture":"X86_64"},
  "containerDefinitions": [{
    "name":"migration",
    "image":"$image_ref",
    "essential":true,
    "user":"10001:10001",
    "readonlyRootFilesystem":true,
    "command":$container_args_json,
    "environment":[{"name":"PGSSLROOTCERT","value":"/etc/shopstops/rds-us-east-1-bundle.pem"}],
    "secrets":[{"name":"DATABASE_URL","valueFrom":"$secret_arn"}],
    "linuxParameters":{"capabilities":{"drop":["ALL"]}},
    "logConfiguration":{"logDriver":"awslogs","options":{"awslogs-group":"$log_group","awslogs-region":"$AWS_REGION","awslogs-stream-prefix":"migration","mode":"non-blocking","max-buffer-size":"4m"}}
  }]
}
EOF

revision="$(AWS_PROFILE="$AWS_PROFILE" aws ecs register-task-definition --region "$AWS_REGION" --cli-input-json "file://$task_file" --query 'taskDefinition.taskDefinitionArn' --output text)"
task_arn="$(AWS_PROFILE="$AWS_PROFILE" aws ecs run-task --region "$AWS_REGION" --cluster "$cluster_name" --launch-type FARGATE --platform-version 1.4.0 --task-definition "$revision" --network-configuration "awsvpcConfiguration={subnets=[$subnets],securityGroups=[$security_group_id],assignPublicIp=DISABLED}" --count 1 --disable-execute-command --query 'tasks[0].taskArn' --output text)"
[[ -n "$task_arn" && "$task_arn" != None ]] || { echo 'Migration task was not accepted.' >&2; exit 1; }
printf 'Migration task: %s\n' "$task_arn"
AWS_PROFILE="$AWS_PROFILE" aws ecs wait tasks-stopped --region "$AWS_REGION" --cluster "$cluster_name" --tasks "$task_arn"
exit_code="$(AWS_PROFILE="$AWS_PROFILE" aws ecs describe-tasks --region "$AWS_REGION" --cluster "$cluster_name" --tasks "$task_arn" --query 'tasks[0].containers[0].exitCode' --output text)"
reason="$(AWS_PROFILE="$AWS_PROFILE" aws ecs describe-tasks --region "$AWS_REGION" --cluster "$cluster_name" --tasks "$task_arn" --query 'tasks[0].containers[0].reason' --output text)"
printf 'Migration exit code: %s\n' "$exit_code"
[[ "$reason" == None || -z "$reason" ]] || printf 'Migration stop reason: %s\n' "$reason"
[[ "$exit_code" =~ ^[0-9]+$ ]] && exit "$exit_code" || exit 1
