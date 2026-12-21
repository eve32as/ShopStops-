#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER='' AWS_CLI_AUTO_PROMPT=off AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true

usage() {
  cat <<'EOF'
Usage:
  MIGRATION_IMAGE_URI=744135172317.dkr.ecr.us-east-1.amazonaws.com/shopstops-migrate@sha256:DIGEST bash scripts/run-staging-migration.sh plan
  MIGRATION_IMAGE_URI=... bash scripts/run-staging-migration.sh apply --backup-reference TICKET --restore-test-reference RESTORE

Runs a GitHub-published immutable shopstops-migrate executable as a one-shot private ECS Fargate task.
Plan is read-only. Apply requires explicit evidence labels and exact database name shopstops.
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
  if [[ ! "$backup_reference" =~ ^[A-Za-z0-9._:/-]{1,200}$ || ! "$restore_reference" =~ ^[A-Za-z0-9._:/-]{1,200}$ ]]; then
    echo 'Evidence labels contain unsupported characters or exceed 200 characters.' >&2; exit 2
  fi
fi

AWS_PROFILE="${AWS_PROFILE:-Eva}"
AWS_REGION="${AWS_REGION:-us-east-1}"
account_id='744135172317'
cluster_name='shopstops-staging-migration'
MIGRATION_IMAGE_URI="${MIGRATION_IMAGE_URI:-}"

[[ -n "$MIGRATION_IMAGE_URI" ]] || { echo 'Set MIGRATION_IMAGE_URI to the immutable GitHub/ECR migration image digest.' >&2; exit 2; }
if [[ ! "$MIGRATION_IMAGE_URI" =~ @sha256:[0-9a-f]{64}$ ]]; then
  echo 'Migration image must be pinned to a lowercase SHA-256 digest.' >&2
  exit 2
fi
image_ref="$MIGRATION_IMAGE_URI"

repo_url="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -json ecr_repository_urls | python3 -c 'import json,sys; print(json.load(sys.stdin)["shopstops-migrate"])')"
[[ "$MIGRATION_IMAGE_URI" == "${repo_url}"@sha256:* ]] || { echo 'Migration image must come from the approved shopstops-migrate ECR repository.' >&2; exit 2; }

execution_role_arn="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_execution_role_arn)"
task_role_arn="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_task_role_arn)"
security_group_id="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -raw migration_security_group_id)"
private_subnet_ids="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -json private_subnet_ids)"
repo_url="$(AWS_PROFILE="$AWS_PROFILE" terraform -chdir=infra/aws/staging-prerequisites output -json ecr_repository_urls | python3 -c 'import json,sys; print(json.load(sys.stdin)["shopstops-migrate"])')"

container_args=(--mode="$mode" --migrations-dir=/db/migrations --expected-database=shopstops --timeout=15m)
if [[ "$mode" == apply ]]; then
  container_args+=(--backup-reference="$backup_reference" --restore-test-reference="$restore_reference")
fi

container_args_json="$(python3 - "$mode" "$backup_reference" "$restore_reference" <<'PY'
import json, sys
mode, backup, restore = sys.argv[1:]
args=['--mode='+mode,'--migrations-dir=/db/migrations','--expected-database=shopstops','--timeout=15m']
if mode == 'apply':
    args += ['--backup-reference='+backup,'--restore-test-reference='+restore]
print(json.dumps(args))
PY
)"

cat >/tmp/shopstops-migration-task.json <<EOF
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
    "secrets":[{"name":"DATABASE_URL","valueFrom":"$secret_arn"}],
    "linuxParameters":{"capabilities":{"drop":["ALL"]}},
    "logConfiguration":{"logDriver":"awslogs","options":{"awslogs-group":"$log_group","awslogs-region":"$AWS_REGION","awslogs-stream-prefix":"migration","mode":"non-blocking","max-buffer-size":"4m"}}
  }]
}
EOF

revision="$(AWS_PROFILE="$AWS_PROFILE" aws ecs register-task-definition --region "$AWS_REGION" --cli-input-json file:///tmp/shopstops-migration-task.json --query 'taskDefinition.taskDefinitionArn' --output text)"
subnets="$(python3 -c 'import json,sys; print(",".join(json.load(sys.stdin)))' <<<"$private_subnet_ids")"
task_arn="$(AWS_PROFILE="$AWS_PROFILE" aws ecs run-task --region "$AWS_REGION" --cluster "$cluster_name" --launch-type FARGATE --platform-version 1.4.0 --task-definition "$revision" --network-configuration "awsvpcConfiguration={subnets=[$subnets],securityGroups=[$security_group_id],assignPublicIp=DISABLED}" --count 1 --enable-execute-command=false --query 'tasks[0].taskArn' --output text)"
[[ -n "$task_arn" && "$task_arn" != None ]] || { echo 'Migration task was not accepted.' >&2; exit 1; }
printf 'Migration task: %s\n' "$task_arn"
AWS_PROFILE="$AWS_PROFILE" aws ecs wait tasks-stopped --region "$AWS_REGION" --cluster "$cluster_name" --tasks "$task_arn"
exit_code="$(AWS_PROFILE="$AWS_PROFILE" aws ecs describe-tasks --region "$AWS_REGION" --cluster "$cluster_name" --tasks "$task_arn" --query 'tasks[0].containers[0].exitCode' --output text)"
reason="$(AWS_PROFILE="$AWS_PROFILE" aws ecs describe-tasks --region "$AWS_REGION" --cluster "$cluster_name" --tasks "$task_arn" --query 'tasks[0].containers[0].reason' --output text)"
printf 'Migration exit code: %s\n' "$exit_code"
[[ "$reason" == None || -z "$reason" ]] || printf 'Migration stop reason: %s\n' "$reason"
[[ "$exit_code" =~ ^[0-9]+$ ]] && exit "$exit_code" || exit 1
