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
   "${GITHUB_RUN_ATTEMPT:-}" =~ ^[0-9]+$ && -n "${GITHUB_WORKSPACE:-}" ]] || die 'Invalid workflow identity.'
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

# Build and validate every image before the first remote push.
for service in "${services[@]}"; do
  dockerfile="docker/${service}/Dockerfile"
  [[ "$service" != osrm ]] || dockerfile='docker/osrm-runtime/Dockerfile'
  image="$registry/shopstops-${service}:$tag"
  docker build --pull --platform linux/amd64 --file "$dockerfile" --tag "$image" .
  expected_user='10001:10001'
  [[ "$service" != admin ]] || expected_user='101:101'
  [[ "$(docker image inspect --format '{{.Config.User}}' "$image")" == "$expected_user" ]] || die "Unexpected user for $service image."
  [[ "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" == linux/amd64 ]] || die "Unexpected platform for $service image."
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