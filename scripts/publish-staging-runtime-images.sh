#!/usr/bin/env bash
set -euo pipefail
export AWS_PAGER='' AWS_CLI_AUTO_PROMPT=off AWS_IGNORE_CONFIGURED_ENDPOINT_URLS=true
export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 LC_ALL=C
unset AWS_PROFILE AWS_DEFAULT_PROFILE

die() { printf '%s\n' "$1" >&2; exit 1; }
[[ "${GITHUB_ACTIONS:-}" == true && "${GITHUB_EVENT_NAME:-}" == workflow_dispatch &&
   "${GITHUB_REPOSITORY:-}" == eve32as/ShopStops- && "${GITHUB_REF:-}" == refs/heads/main &&
   "${STAGING_RUNTIME_PUBLISH_APPROVED:-}" == true ]] || die 'Manual main-branch staging publication approval is required.'
[[ "${GITHUB_SHA:-}" =~ ^[0-9a-f]{40}$ && "${GITHUB_RUN_ID:-}" =~ ^[0-9]+$ &&
  "${GITHUB_RUN_ATTEMPT:-}" =~ ^[0-9]+$ && "${CI_BUILD_RUN_ID:-}" =~ ^[0-9]+$ &&
  "${CI_BUILD_RUN_ATTEMPT:-}" =~ ^[0-9]+$ && -n "${GITHUB_WORKSPACE:-}" &&
  -n "${CI_ARTIFACT_DIR:-}" ]] || die 'Invalid workflow identity or CI artifact.'
cd "$GITHUB_WORKSPACE"
[[ "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || die 'Checked-out commit differs from the approved workflow commit.'

account="$(aws sts get-caller-identity --query Account --output text)"
caller="$(aws sts get-caller-identity --query Arn --output text)"
[[ "$account" == 744135172317 && "$caller" == "arn:aws:sts::744135172317:assumed-role/shopstops-staging-runtime-image-publisher/github-runtime-${GITHUB_RUN_ID}" ]] || die 'Unexpected AWS account or publisher role.'

registry='744135172317.dkr.ecr.us-east-1.amazonaws.com'
tag="release-${GITHUB_SHA}-${GITHUB_RUN_ID}-${GITHUB_RUN_ATTEMPT}"
services=(api gateway admin osrm)
for service in "${services[@]}"; do
  mutability="$(aws ecr describe-repositories --repository-names "shopstops-${service}" --query 'repositories[0].imageTagMutability' --output text)"
  [[ "$mutability" == IMMUTABLE ]] || die "Repository shopstops-${service} must use immutable tags."
done

umask 077
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/shopstops-runtime-publish.XXXXXXXX")"
export DOCKER_CONFIG="$work_dir/docker"
mkdir -p "$DOCKER_CONFIG"
container_id=''
cleanup() {
  if [[ -n "$container_id" ]]; then docker rm "$container_id" >/dev/null 2>&1 || true; fi
  rm -rf -- "$work_dir"
}
trap cleanup EXIT

archive="$CI_ARTIFACT_DIR/runtime-images.tar"
metadata="$CI_ARTIFACT_DIR/metadata.json"
[[ -f "$archive" && ! -L "$archive" && -s "$archive" && -f "$metadata" && ! -L "$metadata" ]] || die 'CI image artifact is missing or unsafe.'
jq -e --arg sha "$GITHUB_SHA" --arg run "$CI_BUILD_RUN_ID" --arg attempt "$CI_BUILD_RUN_ATTEMPT" '
  .source_sha == $sha and .run_id == $run and .run_attempt == $attempt and
  (.archive_sha256 | type == "string" and test("^[0-9a-f]{64}$")) and
  (.images | type == "object" and (keys == ["admin", "api", "gateway", "osrm"]) and
    all(.[]; type == "string" and test("^sha256:[0-9a-f]{64}$")))
' "$metadata" >/dev/null || die 'CI image artifact metadata does not match the reviewed run.'
expected_archive_sha="$(jq -r '.archive_sha256' "$metadata")"
actual_archive_sha="$(sha256sum "$archive" | cut -d' ' -f1)"
[[ "$actual_archive_sha" == "$expected_archive_sha" ]] || die 'CI image archive checksum mismatch.'
docker load --input "$archive"

# Validate and tag the exact CI-built images before the first remote push.
for service in "${services[@]}"; do
  source_image="shopstops-${service}:ci"
  image="$registry/shopstops-${service}:$tag"
  expected_id="$(jq -r --arg service "$service" '.images[$service]' "$metadata")"
  [[ "$(docker image inspect --format '{{.Id}}' "$source_image")" == "$expected_id" ]] || die "CI image ID mismatch for $service."
  expected_user='10001:10001'
  [[ "$service" != admin ]] || expected_user='101:101'
  [[ "$(docker image inspect --format '{{.Config.User}}' "$source_image")" == "$expected_user" ]] || die "Unexpected user for $service image."
  [[ "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$source_image")" == linux/amd64 ]] || die "Unexpected platform for $service image."
  docker tag "$source_image" "$image"
done
docker run --rm --read-only --cap-drop ALL --security-opt no-new-privileges --tmpfs /tmp:rw,noexec,nosuid,size=16m "$registry/shopstops-admin:$tag" -t
for service in api gateway; do
  container_id="$(docker create "$registry/shopstops-${service}:$tag")"
  docker cp "${container_id}:/shopstops-${service}" "$work_dir/shopstops-${service}"
  if [[ "$service" == api ]]; then
    docker cp "${container_id}:/etc/shopstops/rds-us-east-1-bundle.pem" "$work_dir/rds-ca.pem"
    printf '%s  %s\n' 'b1711d12bae51838581281e23b6cb97b1074016873b4dafc80ed14002462dd77' "$work_dir/rds-ca.pem" | sha256sum --check --status || die 'API RDS CA bundle checksum mismatch; review the pinned trust bundle.'
  fi
  docker rm "$container_id" >/dev/null
  container_id=''
  govulncheck -mode=binary "$work_dir/shopstops-${service}"
done

aws ecr get-login-password | docker login --username AWS --password-stdin "$registry" >/dev/null
for service in "${services[@]}"; do
  repository="$registry/shopstops-${service}"
  docker push "$repository:$tag"
  digest="$(aws ecr describe-images --repository-name "shopstops-${service}" --image-ids "imageTag=$tag" --query 'imageDetails[0].imageDigest' --output text)"
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ && "$digest" != "sha256:0000000000000000000000000000000000000000000000000000000000000000" ]] || die "Unable to verify digest for $service; publication may be partial."
  printf 'Published staging image: %s@%s\n' "$repository" "$digest"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then printf '%s: `%s@%s`\n' "$service" "$repository" "$digest" >> "$GITHUB_STEP_SUMMARY"; fi
done
printf '%s\n' 'Image publication is not staging deployment or release approval.'