#!/usr/bin/env bash
set -euo pipefail
repo_root="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd -P)"
umask 077
work="$(mktemp -d "${TMPDIR:-/tmp}/shopstops-publisher-test.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work/bin" "$work/tmp" "$work/artifact" "$work/wrong-sha"
printf 'synthetic image archive\n' > "$work/artifact/runtime-images.tar"
cat > "$work/artifact/metadata.json" <<'JSON'
{"source_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","run_id":"54321","run_attempt":"1","archive_sha256":"0000000000000000000000000000000000000000000000000000000000000001","images":{"api":"sha256:1111111111111111111111111111111111111111111111111111111111111111","gateway":"sha256:1111111111111111111111111111111111111111111111111111111111111111","admin":"sha256:1111111111111111111111111111111111111111111111111111111111111111","osrm":"sha256:1111111111111111111111111111111111111111111111111111111111111111"}}
JSON
cp "$work/artifact/runtime-images.tar" "$work/wrong-sha/runtime-images.tar"
jq '.source_sha = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"' "$work/artifact/metadata.json" > "$work/wrong-sha/metadata.json"

cat > "$work/bin/git" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == 'rev-parse HEAD' ]] || exit 1
printf '%s\n' "${MOCK_HEAD:-$GITHUB_SHA}"
MOCK
cat > "$work/bin/aws" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf 'aws %s %s\n' "$1" "$2" >> "$MOCK_EVENTS"
case "$1 $2" in
  'sts get-caller-identity')
    case "$*" in
      *'--query Account'*) printf '%s\n' "${MOCK_ACCOUNT:-744135172317}" ;;
      *'--query Arn'*) printf 'arn:aws:sts::744135172317:assumed-role/%s/github-runtime-%s\n' "${MOCK_ROLE:-shopstops-staging-runtime-image-publisher}" "$GITHUB_RUN_ID" ;;
      *) exit 1 ;;
    esac ;;
  'ecr describe-repositories') printf '%s\n' "${MOCK_MUTABILITY:-IMMUTABLE}" ;;
  'ecr get-login-password') printf 'synthetic-password\n' ;;
  'ecr describe-images') printf 'sha256:%064d\n' 1 ;;
  *) exit 1 ;;
esac
MOCK
cat > "$work/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
printf 'docker %s\n' "$*" >> "$MOCK_EVENTS"
case "$1" in
  load|tag) : ;;
  image)
    if [[ "$*" == *'{{.Id}}'* ]]; then
      if [[ "${MOCK_BAD_IMAGE_ID:-0}" == 1 ]]; then printf 'sha256:%064d\n' 1; else printf 'sha256:%064d\n' 0 | tr '0' '1'; fi
    elif [[ "$*" == *'{{.Config.User}}'* ]]; then
      if [[ "${MOCK_BAD_USER:-0}" == 1 ]]; then echo '0:0'; elif [[ "$*" == *shopstops-admin:* ]]; then echo '101:101'; else echo '10001:10001'; fi
    else echo 'linux/amd64'; fi ;;
  create) echo 'fixture-container' ;;
  cp) : > "${@: -1}" ;;
  rm|run) : ;;
  push) [[ "${MOCK_PUSH_FAIL:-0}" == 0 ]] ;;
  login) cat >/dev/null ;;
  *) exit 1 ;;
esac
MOCK
cat > "$work/bin/govulncheck" <<'MOCK'
#!/usr/bin/env bash
printf 'scan %s\n' "${*: -1}" >> "$MOCK_EVENTS"
[[ "${MOCK_SCAN_FAIL:-0}" == 0 ]]
MOCK
cat > "$work/bin/sha256sum" <<'MOCK'
#!/usr/bin/env bash
if [[ "${1:-}" == --check ]]; then
  cat >/dev/null
  [[ "${MOCK_CA_FAIL:-0}" == 0 ]]
else
  printf '%064d  %s\n' "${MOCK_ARCHIVE_HASH:-1}" "$1"
fi
MOCK
chmod 700 "$work/bin/"*

run_case() {
  env -i HOME="$work" PATH="$work/bin:$PATH" TMPDIR="$work/tmp" MOCK_EVENTS="$work/events" \
    GITHUB_ACTIONS=true GITHUB_EVENT_NAME=workflow_dispatch GITHUB_REPOSITORY=eve32as/ShopStops- \
    GITHUB_REF="${MOCK_REF:-refs/heads/main}" GITHUB_SHA=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa \
    GITHUB_RUN_ID=12345 GITHUB_RUN_ATTEMPT=1 GITHUB_WORKSPACE="$repo_root" \
    CI_ARTIFACT_DIR="${MOCK_ARTIFACT_DIR:-$work/artifact}" CI_BUILD_RUN_ID="${MOCK_CI_RUN_ID:-54321}" CI_BUILD_RUN_ATTEMPT="${MOCK_CI_RUN_ATTEMPT:-1}" \
    STAGING_RUNTIME_PUBLISH_APPROVED="${MOCK_APPROVED:-true}" MOCK_ACCOUNT="${MOCK_ACCOUNT:-744135172317}" \
    MOCK_MUTABILITY="${MOCK_MUTABILITY:-IMMUTABLE}" MOCK_SCAN_FAIL="${MOCK_SCAN_FAIL:-0}" \
    MOCK_HEAD="${MOCK_HEAD:-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa}" MOCK_ROLE="${MOCK_ROLE:-shopstops-staging-runtime-image-publisher}" \
    MOCK_BAD_USER="${MOCK_BAD_USER:-0}" MOCK_PUSH_FAIL="${MOCK_PUSH_FAIL:-0}" MOCK_CA_FAIL="${MOCK_CA_FAIL:-0}" \
    MOCK_BAD_IMAGE_ID="${MOCK_BAD_IMAGE_ID:-0}" MOCK_ARCHIVE_HASH="${MOCK_ARCHIVE_HASH:-1}" \
    bash "$repo_root/scripts/publish-staging-runtime-images.sh" > "$work/output" 2>&1
}
assert_no_push() { if grep -q '^docker push ' "$work/events"; then echo 'Unexpected image push' >&2; exit 1; fi; }
assert_clean() { if find "$work/tmp" -mindepth 1 -print -quit | grep -q .; then echo 'Temporary publisher files remain' >&2; exit 1; fi; }

: > "$work/events"
run_case || { echo 'Mock publication failed' >&2; cat "$work/output" >&2; exit 1; }
[[ "$(grep -c '^docker load ' "$work/events")" == 1 ]]
[[ "$(grep -c '^docker tag ' "$work/events")" == 4 ]]
if grep -q '^docker build ' "$work/events"; then echo 'Unexpected image rebuild' >&2; exit 1; fi
[[ "$(grep -c '^docker push ' "$work/events")" == 4 ]]
[[ "$(grep -c '^scan ' "$work/events")" == 2 ]]
[[ "$(grep -c '^Published staging image:' "$work/output")" == 4 ]]
[[ "$(grep -n '^scan ' "$work/events" | tail -1 | cut -d: -f1)" -lt "$(grep -n '^docker push ' "$work/events" | head -1 | cut -d: -f1)" ]]
assert_clean

for scenario in approval branch account role commit mutable artifact source-sha runid attempt archive image-id user ca scan; do
  : > "$work/events"
  unset MOCK_APPROVED MOCK_REF MOCK_ACCOUNT MOCK_MUTABILITY MOCK_SCAN_FAIL MOCK_HEAD MOCK_ROLE MOCK_BAD_USER MOCK_PUSH_FAIL MOCK_CA_FAIL MOCK_ARTIFACT_DIR MOCK_CI_RUN_ID MOCK_CI_RUN_ATTEMPT MOCK_ARCHIVE_HASH MOCK_BAD_IMAGE_ID
  case "$scenario" in
    approval) MOCK_APPROVED=false ;;
    branch) MOCK_REF=refs/heads/feature ;;
    account) MOCK_ACCOUNT=999999999999 ;;
    role) MOCK_ROLE=other-role ;;
    commit) MOCK_HEAD=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb ;;
    mutable) MOCK_MUTABILITY=MUTABLE ;;
    artifact) MOCK_ARTIFACT_DIR="$work/missing" ;;
    source-sha) MOCK_ARTIFACT_DIR="$work/wrong-sha" ;;
    runid) MOCK_CI_RUN_ID=99999 ;;
    attempt) MOCK_CI_RUN_ATTEMPT=2 ;;
    archive) MOCK_ARCHIVE_HASH=2 ;;
    image-id) MOCK_BAD_IMAGE_ID=1 ;;
    user) MOCK_BAD_USER=1 ;;
    ca) MOCK_CA_FAIL=1 ;;
    scan) MOCK_SCAN_FAIL=1 ;;
  esac
  if run_case; then echo "Expected $scenario to fail" >&2; exit 1; fi
  assert_no_push
  assert_clean
done
unset MOCK_APPROVED MOCK_REF MOCK_ACCOUNT MOCK_MUTABILITY MOCK_SCAN_FAIL MOCK_HEAD MOCK_ROLE MOCK_BAD_USER MOCK_CA_FAIL MOCK_ARTIFACT_DIR MOCK_CI_RUN_ID MOCK_CI_RUN_ATTEMPT MOCK_ARCHIVE_HASH MOCK_BAD_IMAGE_ID
: > "$work/events"
MOCK_PUSH_FAIL=1
if run_case; then echo 'Expected push failure' >&2; exit 1; fi
assert_clean
workflow="$repo_root/.github/workflows/publish-runtime-images.yml"
grep -q '^  workflow_dispatch:' "$workflow"
if grep -Eq '^  (push|pull_request|schedule):' "$workflow"; then echo 'Publication must be manual only' >&2; exit 1; fi
grep -Fq 'inputs.confirm_publish' "$workflow"
grep -Fq 'actions/workflows/ci.yml/runs' "$workflow"
grep -Fq 'head_sha="$GITHUB_SHA"' "$workflow"
grep -Fq 'shopstops-staging-runtime-image-publisher' "$workflow"
grep -Fq 'actions/download-artifact@' "$workflow"
grep -Fq 'steps.ci.outputs.run_attempt' "$workflow"
grep -Fq 'docker save -o "$artifact_dir/runtime-images.tar"' "$repo_root/.github/workflows/ci.yml"
grep -Fq 'actions/upload-artifact@' "$repo_root/.github/workflows/ci.yml"
grep -Fq 'docker load --input "$archive"' "$repo_root/scripts/publish-staging-runtime-images.sh"
gate="$repo_root/scripts/check-runtime-publisher-ci.jq"
sha=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
run_gate() { jq -r --arg sha "$sha" -f "$gate"; }
good='{"id":1,"created_at":"2026-01-01T00:00:00Z","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","head_branch":"main","event":"push","status":"completed","conclusion":"success"}'
failed='{"id":2,"created_at":"2026-01-02T00:00:00Z","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","head_branch":"main","event":"push","status":"completed","conclusion":"failure"}'
pending='{"id":2,"created_at":"2026-01-02T00:00:00Z","head_sha":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","head_branch":"main","event":"push","status":"in_progress","conclusion":null}'
[[ "$(printf '[{"total_count":1,"workflow_runs":[%s]}]' "$good" | run_gate)" == true ]]
[[ "$(printf '[{"total_count":2,"workflow_runs":[%s,%s]}]' "$good" "$failed" | run_gate)" == false ]]
[[ "$(printf '[{"total_count":2,"workflow_runs":[%s,%s]}]' "$good" "$pending" | run_gate)" == false ]]
[[ "$(printf '[{"total_count":0,"workflow_runs":[]}]' | run_gate)" == false ]]
[[ "$(printf '[{"total_count":1001,"workflow_runs":[%s]}]' "$good" | run_gate)" == false ]]
[[ "$(printf '[{"total_count":1,"workflow_runs":[%s]}]' "$good" | jq -r --arg sha bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb -f "$gate")" == false ]]
echo 'PASS: staging publisher validates scope, builds/scans before push, and cleans temporary files'