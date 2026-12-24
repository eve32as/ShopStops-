#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
source_script="$repo_root/scripts/run-staging-migration.sh"
python_bin="$(command -v python3)"
umask 077
temp_dir="$(mktemp -d "${TMPDIR:-/tmp}/shopstops-migration-test.XXXXXXXX")"
trap 'rm -rf -- "$temp_dir"' EXIT
mkdir "$temp_dir/bin" "$temp_dir/home" "$temp_dir/tmp"
ln -s "$python_bin" "$temp_dir/bin/python3"
ln -s "$(command -v mktemp)" "$temp_dir/bin/mktemp"
ln -s /bin/cat "$temp_dir/bin/cat"
ln -s /bin/rm "$temp_dir/bin/rm"

# Refuse to execute a regression that could touch the old shared task file.
if grep -Fq '/tmp/shopstops-migration-task.json' "$source_script"; then
  echo 'Unsafe fixed task file reference; refusing to run.' >&2; exit 1
fi
printf 'user file\n' > "$temp_dir/tmp/shopstops-migration-task.json"

cat > "$temp_dir/bin/terraform" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$AWS_IGNORE_CONFIGURED_ENDPOINT_URLS" == true && "$AWS_PROFILE" == offline-test ]] || exit 89
IFS= read -r first < "$MOCK_DIR/events"
[[ "$first" == 'sts get-caller-identity' ]] || exit 90
[[ $# == 4 && "$1" == '-chdir=infra/aws/staging-prerequisites' && "$2" == output ]] || exit 91
printf 'terraform %s %s\n' "$3" "$4" >> "$MOCK_DIR/events"
[[ "$4" != "$MISSING_OUTPUT" ]] || { printf 'mock output unavailable: %s\n' "$4" >&2; exit 1; }
if [[ "$4" == "$EMPTY_OUTPUT" ]]; then printf '%s' "$EMPTY_VALUE"; exit 0; fi
case "$3 $4" in
  '-json ecr_repository_urls') printf '%s\n' '{"shopstops-migrate":"744135172317.dkr.ecr.us-east-1.amazonaws.com/shopstops-migrate"}' ;;
  '-raw migration_execution_role_arn') printf '%s\n' 'arn:aws:iam::744135172317:role/shopstops-staging-migration-execution' ;;
  '-raw migration_task_role_arn') printf '%s\n' 'arn:aws:iam::744135172317:role/shopstops-staging-migration-task' ;;
  '-raw migration_database_url_secret_arn') printf '%s\n' "$MOCK_MIGRATION_SECRET" ;;
  '-raw migration_log_group_name') printf '%s\n' '/ecs/shopstops-staging-migration' ;;
  '-raw migration_security_group_id') printf '%s\n' 'sg-1234abcd' ;;
  '-json private_subnet_ids') printf '%s\n' '["subnet-1234abcd"]' ;;
  *) printf 'Unexpected mock Terraform request\n' >&2; exit 92 ;;
esac
MOCK

cat > "$temp_dir/bin/aws" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$AWS_IGNORE_CONFIGURED_ENDPOINT_URLS" == true && "$AWS_PROFILE" == offline-test ]] || exit 93
[[ " $* " == *' --region us-east-1 '* && " $* " != *' --endpoint-url '* ]] || exit 94
printf '%s %s\n' "${1:-}" "${2:-}" >> "$MOCK_DIR/events"
case "${1:-} ${2:-}" in
  'sts get-caller-identity')
    [[ "$*" == 'sts get-caller-identity --region us-east-1 --query Account --output text' ]] || exit 95
    [[ "$STS_FAIL" == 0 ]] || { echo 'mock-sensitive-credential' >&2; exit 1; }
    printf '%s\n' "$MOCK_ACCOUNT" ;;
  'ecs register-task-definition')
    [[ "${3:-}" == --region && "${4:-}" == us-east-1 && "${5:-}" == --cli-input-json ]] || exit 96
    task_file="${6#file://}"
    [[ "$6" == "file://$task_file" && "$task_file" == "$TMPDIR"/shopstops-migration.*/task.json && -f "$task_file" ]] || exit 97
    python3 - "$task_file" <<'PY'
import os, stat, sys
p = sys.argv[1]
assert stat.S_IMODE(os.stat(os.path.dirname(p)).st_mode) == 0o700
assert stat.S_IMODE(os.stat(p).st_mode) == 0o600
PY
    printf '%s\n' "$task_file" >> "$MOCK_DIR/task-paths"
    /bin/cp "$task_file" "$MOCK_DIR/task-capture.json"
    [[ "$REGISTER_FAIL" == 0 ]] || exit 98
    printf '%s\n' 'arn:aws:ecs:us-east-1:744135172317:task-definition/mock:1' ;;
  'ecs run-task')
    [[ " $* " == *' --disable-execute-command '* && " $* " != *' --enable-execute-command=false '* ]] || exit 102
    printf '%s\n' 'arn:aws:ecs:us-east-1:744135172317:task/mock' ;;
  'ecs wait') [[ "${3:-}" == tasks-stopped ]] || exit 99 ;;
  'ecs describe-tasks')
    case " $* " in
      *' tasks[0].containers[0].exitCode '*) printf '%s\n' "$MOCK_EXIT_CODE" ;;
      *' tasks[0].containers[0].reason '*) printf 'None\n' ;;
      *) exit 100 ;;
    esac ;;
  *) printf 'Unexpected mock AWS request\n' >&2; exit 101 ;;
esac
MOCK
chmod 700 "$temp_dir/bin/terraform" "$temp_dir/bin/aws"

reset_case() {
  : > "$temp_dir/events"
  : > "$temp_dir/task-paths"
  rm -f -- "$temp_dir/task-capture.json"
  MOCK_ACCOUNT=744135172317 STS_FAIL=0 MOCK_REGION=us-east-1
  MISSING_OUTPUT='' EMPTY_OUTPUT='' EMPTY_VALUE='' REGISTER_FAIL=0 MOCK_EXIT_CODE=0
  MOCK_MIGRATION_SECRET='arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Ab1234'
}

run_migration() {
  # PATH contains only the mock CLIs and the explicitly selected utilities.
  env -i HOME="$temp_dir/home" PATH="$temp_dir/bin" TMPDIR="$temp_dir/tmp" \
    PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 AWS_PROFILE=offline-test AWS_REGION="$MOCK_REGION" \
    AWS_ENDPOINT_URL=https://invalid.example AWS_ENDPOINT_URL_STS=https://invalid.example \
    AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=false MOCK_DIR="$temp_dir" MOCK_ACCOUNT="$MOCK_ACCOUNT" \
    STS_FAIL="$STS_FAIL" MISSING_OUTPUT="$MISSING_OUTPUT" EMPTY_OUTPUT="$EMPTY_OUTPUT" \
    EMPTY_VALUE="$EMPTY_VALUE" REGISTER_FAIL="$REGISTER_FAIL" MOCK_EXIT_CODE="$MOCK_EXIT_CODE" \
    MOCK_MIGRATION_SECRET="$MOCK_MIGRATION_SECRET" \
    MIGRATION_DATABASE_URL_SECRET_ARN="$MOCK_MIGRATION_SECRET" \
    MIGRATION_IMAGE_URI='744135172317.dkr.ecr.us-east-1.amazonaws.com/shopstops-migrate@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' \
    /bin/bash "$source_script" "$@" > "$temp_dir/output" 2>&1
}

assert_clean() {
  local entry
  for entry in "$temp_dir/tmp"/shopstops-migration.*/task.json "$temp_dir/tmp"/shopstops-migration.*; do
    [[ ! -e "$entry" ]] || { echo 'FAIL: temporary task artifact remains' >&2; exit 1; }
  done
  [[ "$(<"$temp_dir/tmp/shopstops-migration-task.json")" == 'user file' ]] || {
    echo 'FAIL: user file changed' >&2; exit 1
  }
}

reset_case
run_migration plan || { echo 'FAIL: mocked plan failed' >&2; cat "$temp_dir/output" >&2; exit 1; }
[[ "$(head -n 1 "$temp_dir/events")" == 'sts get-caller-identity' ]]
if grep -Fxq -- 'terraform -raw database_url_secret_arn' "$temp_dir/events"; then echo 'FAIL: shared database secret was requested' >&2; exit 1; fi
grep -Fxq -- 'terraform -raw migration_log_group_name' "$temp_dir/events"
grep -Fxq -- 'terraform -raw migration_database_url_secret_arn' "$temp_dir/events"
grep -Fxq 'ecs register-task-definition' "$temp_dir/events"
grep -Fxq 'ecs run-task' "$temp_dir/events"
grep -Fxq 'ecs wait' "$temp_dir/events"
[[ "$(grep -c '^ecs describe-tasks$' "$temp_dir/events")" == 2 ]]
env -i HOME="$temp_dir/home" PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 "$python_bin" - "$temp_dir/task-capture.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    task = json.load(f)
container = task['containerDefinitions'][0]
assert container['secrets'] == [{
    'name': 'DATABASE_URL',
    'valueFrom': 'arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Ab1234',
}]
assert container['logConfiguration']['options']['awslogs-group'] == '/ecs/shopstops-staging-migration'
assert container['environment'] == [{'name': 'PGSSLROOTCERT', 'value': '/etc/shopstops/rds-us-east-1-bundle.pem'}]
assert container['command'] == ['--mode=plan', '--migrations-dir=/db/migrations',
                                '--expected-database=shopstops', '--timeout=15m']
assert not any(item.get('name') == 'DATABASE_URL' for item in container.get('environment', []))
assert 'postgres://' not in json.dumps(task) and 'postgresql://' not in json.dumps(task)
PY
first_task="$(<"$temp_dir/task-paths")"
assert_clean
run_migration plan || { echo 'FAIL: second mocked plan failed' >&2; exit 1; }
second_task="$(tail -n 1 "$temp_dir/task-paths")"
[[ "$first_task" != "$second_task" ]]
assert_clean
echo 'PASS: correct account, unchanged plan, private unique files and cleanup'

for scenario in wrong-account sts-failure wrong-region; do
  reset_case
  case "$scenario" in
    wrong-account) MOCK_ACCOUNT=123456789012 ;;
    sts-failure) STS_FAIL=1 ;;
    wrong-region) MOCK_REGION=us-west-2 ;;
  esac
  if run_migration plan; then echo "FAIL: $scenario accepted" >&2; exit 1; fi
  if [[ "$scenario" == wrong-region ]]; then
    [[ ! -s "$temp_dir/events" ]]
  else
    [[ "$(<"$temp_dir/events")" == 'sts get-caller-identity' ]]
  fi
  if grep -Fq 'mock-sensitive-credential' "$temp_dir/output"; then
    echo 'FAIL: STS error exposed credential text' >&2; exit 1
  fi
  assert_clean
  printf 'PASS: %s fails before Terraform and ECS\n' "$scenario"
done

for output in migration_log_group_name migration_database_url_secret_arn; do
  for kind in missing empty whitespace; do
    reset_case
    case "$kind" in
      missing) MISSING_OUTPUT="$output" ;;
      empty) EMPTY_OUTPUT="$output" ;;
      whitespace) EMPTY_OUTPUT="$output"; EMPTY_VALUE='   ' ;;
    esac
    if run_migration plan; then echo "FAIL: $kind $output accepted" >&2; exit 1; fi
    grep -Fxq -- "terraform -raw $output" "$temp_dir/events"
    if grep -q '^ecs ' "$temp_dir/events"; then
      echo "FAIL: $kind $output reached ECS" >&2; exit 1
    fi
    [[ ! -s "$temp_dir/task-paths" && ! -e "$temp_dir/task-capture.json" ]]
    assert_clean
    printf 'PASS: %s %s fails before task construction and ECS\n' "$kind" "$output"
  done
done

for output in migration_execution_role_arn migration_task_role_arn migration_database_url_secret_arn migration_log_group_name migration_security_group_id private_subnet_ids ecr_repository_urls; do
  reset_case
  EMPTY_OUTPUT="$output"
  case "$output" in
    private_subnet_ids) EMPTY_VALUE='["subnet-1234abcd", "subnet-1234abcd"]' ;;
    ecr_repository_urls) EMPTY_VALUE='{"shopstops-migrate":"other.invalid/migrate"}' ;;
    *) EMPTY_VALUE='invalid"value' ;;
  esac
  if run_migration plan; then echo "FAIL: malformed $output accepted" >&2; exit 1; fi
  if grep -q '^ecs ' "$temp_dir/events"; then echo "FAIL: malformed $output reached ECS" >&2; exit 1; fi
  assert_clean
  printf 'PASS: malformed %s fails before ECS\n' "$output"
done

for secret in '' 'arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/database-url-Ab1234' 'arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/database-password-Ab1234' 'arn:aws:secretsmanager:us-east-1:999999999999:secret:shopstops/staging/migration-database-url-Ab1234' 'arn:aws:secretsmanager:us-west-2:744135172317:secret:shopstops/staging/migration-database-url-Ab1234' 'arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Ab1234:version'; do
  reset_case
  MOCK_MIGRATION_SECRET="$secret"
  if run_migration plan; then echo 'FAIL: missing or incorrect migration secret accepted' >&2; exit 1; fi
  [[ ! -s "$temp_dir/events" && ! -s "$temp_dir/task-paths" ]] || { echo 'FAIL: invalid secret reached AWS or task construction' >&2; exit 1; }
  assert_clean
  echo 'PASS: missing or incorrect migration secret rejected before AWS'
done

reset_case
MOCK_MIGRATION_SECRET='arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/database-url-Ab1234'
if run_migration apply --backup-reference backup-1 --restore-test-reference restore-1; then echo 'FAIL: apply accepted shared database secret' >&2; exit 1; fi
[[ ! -s "$temp_dir/events" && ! -s "$temp_dir/task-paths" ]] || { echo 'FAIL: apply with shared secret reached AWS' >&2; exit 1; }
assert_clean
echo 'PASS: apply rejects shared database secret before AWS'

reset_case
EMPTY_OUTPUT=migration_database_url_secret_arn
EMPTY_VALUE='arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Zz9999'
if run_migration plan; then echo 'FAIL: IAM/runner secret mismatch accepted' >&2; exit 1; fi
if grep -q '^ecs ' "$temp_dir/events" || [[ -s "$temp_dir/task-paths" ]]; then echo 'FAIL: secret mismatch reached ECS' >&2; exit 1; fi
assert_clean
echo 'PASS: runner secret must match Terraform IAM policy input'

for label in '.invalid' '/invalid' ':invalid' '-invalid'; do
  reset_case
  if run_migration apply --backup-reference "$label" --restore-test-reference restore-1; then echo 'FAIL: invalid label accepted' >&2; exit 1; fi
  [[ ! -s "$temp_dir/events" ]] || { echo 'FAIL: invalid label reached AWS' >&2; exit 1; }
  printf 'PASS: invalid evidence label %s rejected before AWS\n' "$label"
done

reset_case
REGISTER_FAIL=1
if run_migration plan; then echo 'FAIL: registration failure accepted' >&2; exit 1; fi
[[ -s "$temp_dir/task-paths" ]]
if grep -q '^ecs run-task$' "$temp_dir/events"; then
  echo 'FAIL: registration failure reached run-task' >&2; exit 1
fi
assert_clean
echo 'PASS: registration failure cleans the private task file'

reset_case
MOCK_EXIT_CODE=17
if run_migration plan; then result=0; else result=$?; fi
[[ "$result" == 17 ]]
assert_clean
echo 'PASS: nonzero migration exit propagates and cleans up'

reset_case
run_migration apply --backup-reference backup-1 --restore-test-reference restore-1 || {
  echo 'FAIL: mocked apply failed' >&2; cat "$temp_dir/output" >&2; exit 1
}
env -i HOME="$temp_dir/home" PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1 "$python_bin" - "$temp_dir/task-capture.json" <<'PY'
import json, sys
with open(sys.argv[1], encoding='utf-8') as f:
    args = json.load(f)['containerDefinitions'][0]['command']
assert args == ['--mode=apply', '--migrations-dir=/db/migrations', '--expected-database=shopstops',
                '--timeout=15m', '--backup-reference=backup-1', '--restore-test-reference=restore-1']
PY
assert_clean
echo 'PASS: mocked apply retains evidence arguments'