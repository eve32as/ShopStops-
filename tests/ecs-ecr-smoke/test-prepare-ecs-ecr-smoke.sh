#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
source_script="$repo_root/scripts/prepare-ecs-ecr-smoke.sh"

bash -n "$source_script"
if grep -Eq 'aws .*ecs (register-task-definition|run-task)|\becs register-task-definition|\becs run-task' "$source_script"; then
  echo 'FAIL: prepare script may execute ECS registration or startup' >&2
  exit 1
fi

python3 - "$source_script" <<'PY'
import sys
p=sys.argv[1]
s=open(p,encoding='utf-8').read()
assert 'ecs run-task' not in s
assert 'register-task-definition' not in s
assert 'MIGRATION_IMAGE_URI' in s
PY

echo 'PASS: ECS ECR smoke prepare script is syntax-valid and fail-safe'
