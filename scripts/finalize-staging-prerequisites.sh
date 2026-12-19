#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash scripts/finalize-staging-prerequisites.sh [--once]

Automates finalization of infra/aws/staging-prerequisites by:
1) Waiting for public DNS delegation or direct ACM validation CNAME visibility
2) Waiting for ACM certificate status ISSUED
3) Running terraform apply for the remaining drift

Options:
  --once    Run checks once and exit with non-zero if not ready.

Environment overrides:
  AWS_PROFILE                   AWS CLI profile (default: Eva)
  AWS_REGION                    AWS region (default: us-east-1)
  EXPECTED_AWS_ACCOUNT_ID       Account ID (default: 744135172317)
  TF_VAR_DOMAIN                 Domain variable (default: staging.shopsstops.com)
  ACM_CERT_ARN                  Certificate ARN to wait for
  DNS_CHECK_INTERVAL_SECONDS    Poll interval (default: 30)
  DNS_MAX_WAIT_SECONDS          Max wait timeout (default: 7200)
EOF
}

log() {
  printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "Missing required command: $1" >&2
    exit 2
  }
}

ONCE_MODE=false
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi
if [[ "${1:-}" == "--once" ]]; then
  ONCE_MODE=true
elif [[ $# -gt 0 ]]; then
  usage
  exit 2
fi

require_cmd aws
require_cmd terraform
require_cmd dig

AWS_PROFILE="${AWS_PROFILE:-Eva}"
AWS_REGION="${AWS_REGION:-us-east-1}"
EXPECTED_AWS_ACCOUNT_ID="${EXPECTED_AWS_ACCOUNT_ID:-744135172317}"
TF_VAR_DOMAIN="${TF_VAR_DOMAIN:-staging.shopsstops.com}"
DNS_CHECK_INTERVAL_SECONDS="${DNS_CHECK_INTERVAL_SECONDS:-30}"
DNS_MAX_WAIT_SECONDS="${DNS_MAX_WAIT_SECONDS:-7200}"

expected_ns=(
  "ns-381.awsdns-47.com"
  "ns-574.awsdns-07.net"
  "ns-1870.awsdns-41.co.uk"
  "ns-1468.awsdns-55.org"
)

if [[ -z "${ACM_CERT_ARN:-}" ]]; then
  cert_arns_raw="$(AWS_PROFILE="$AWS_PROFILE" aws acm list-certificates \
    --region "$AWS_REGION" \
    --certificate-statuses PENDING_VALIDATION ISSUED INACTIVE EXPIRED VALIDATION_TIMED_OUT REVOKED FAILED \
    --query "CertificateSummaryList[?DomainName=='${TF_VAR_DOMAIN}'].CertificateArn" \
    --output text)"

  if [[ -z "$cert_arns_raw" || "$cert_arns_raw" == "None" ]]; then
    echo "Could not determine ACM certificate ARN for domain $TF_VAR_DOMAIN. Set ACM_CERT_ARN." >&2
    exit 2
  fi

  read -r -a cert_arns <<<"$cert_arns_raw"
  if [[ ${#cert_arns[@]} -gt 1 ]]; then
    echo "Multiple ACM certificates found for $TF_VAR_DOMAIN. Set ACM_CERT_ARN explicitly." >&2
    printf 'Candidate ARNs:\n' >&2
    for arn in "${cert_arns[@]}"; do
      echo "  $arn" >&2
    done
    exit 2
  fi
  ACM_CERT_ARN="${cert_arns[0]}"
fi

validation_name="$(AWS_PROFILE="$AWS_PROFILE" aws acm describe-certificate \
  --region "$AWS_REGION" \
  --certificate-arn "$ACM_CERT_ARN" \
  --query 'Certificate.DomainValidationOptions[0].ResourceRecord.Name' \
  --output text)"
validation_target="$(AWS_PROFILE="$AWS_PROFILE" aws acm describe-certificate \
  --region "$AWS_REGION" \
  --certificate-arn "$ACM_CERT_ARN" \
  --query 'Certificate.DomainValidationOptions[0].ResourceRecord.Value' \
  --output text)"
validation_name="${validation_name%.}"
validation_target="${validation_target%.}"

repo_root="$(cd "${BASH_SOURCE[0]%/*}/.." && pwd -P)"
module_dir="$repo_root/infra/aws/staging-prerequisites"

has_expected_ns() {
  local ns_list
  ns_list="$(dig +short NS "$TF_VAR_DOMAIN" @8.8.8.8 | sed 's/\.$//' | tr '[:upper:]' '[:lower:]')"
  local count=0
  local ns
  for ns in "${expected_ns[@]}"; do
    if grep -qx "${ns}" <<<"$ns_list"; then
      count=$((count + 1))
    fi
  done
  [[ $count -eq 4 ]]
}

has_validation_cname() {
  local cname
  cname="$(dig +short CNAME "$validation_name" @8.8.8.8 | sed 's/\.$//' | tr '[:upper:]' '[:lower:]')"
  [[ "$cname" == "$validation_target" ]]
}

check_dns_ready() {
  if has_expected_ns; then
    log "Public NS delegation for $TF_VAR_DOMAIN points to Route53 child zone."
    return 0
  fi
  if has_validation_cname; then
    log "Validation CNAME is publicly visible (fallback path)."
    return 0
  fi
  return 1
}

wait_for_dns() {
  local elapsed=0
  while true; do
    if check_dns_ready; then
      return 0
    fi

    if $ONCE_MODE; then
      echo "DNS not ready yet." >&2
      return 1
    fi

    if (( elapsed >= DNS_MAX_WAIT_SECONDS )); then
      echo "Timed out waiting for DNS delegation/CNAME propagation." >&2
      return 1
    fi

    log "Waiting for DNS propagation... (${elapsed}s elapsed)"
    sleep "$DNS_CHECK_INTERVAL_SECONDS"
    elapsed=$((elapsed + DNS_CHECK_INTERVAL_SECONDS))
  done
}

wait_for_acm_issued() {
  local elapsed=0
  while true; do
    local status
    status="$(AWS_PROFILE="$AWS_PROFILE" aws acm describe-certificate \
      --region "$AWS_REGION" \
      --certificate-arn "$ACM_CERT_ARN" \
      --query 'Certificate.Status' --output text)"

    if [[ "$status" == "ISSUED" ]]; then
      log "ACM certificate is ISSUED: $ACM_CERT_ARN"
      return 0
    fi

    if [[ "$status" == "FAILED" || "$status" == "VALIDATION_TIMED_OUT" || "$status" == "REVOKED" ]]; then
      echo "ACM certificate entered terminal status: $status" >&2
      return 1
    fi

    if $ONCE_MODE; then
      echo "ACM not ready yet (status=$status)." >&2
      return 1
    fi

    if (( elapsed >= DNS_MAX_WAIT_SECONDS )); then
      echo "Timed out waiting for ACM issuance (last status=$status)." >&2
      return 1
    fi

    log "ACM status is $status; waiting... (${elapsed}s elapsed)"
    sleep "$DNS_CHECK_INTERVAL_SECONDS"
    elapsed=$((elapsed + DNS_CHECK_INTERVAL_SECONDS))
  done
}

log "Using profile=$AWS_PROFILE region=$AWS_REGION account=$EXPECTED_AWS_ACCOUNT_ID domain=$TF_VAR_DOMAIN"
log "Target ACM certificate ARN: $ACM_CERT_ARN"

wait_for_dns
wait_for_acm_issued

log "Running final Terraform apply for staging-prerequisites"
AWS_PROFILE="$AWS_PROFILE" terraform -chdir="$module_dir" apply -input=false \
  -var="expected_aws_account_id=$EXPECTED_AWS_ACCOUNT_ID" \
  -var="aws_region=$AWS_REGION" \
  -var="domain=$TF_VAR_DOMAIN"

log "Finalization complete."
