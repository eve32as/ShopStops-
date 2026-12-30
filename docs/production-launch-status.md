# Production launch status — 2026-11-15

## Current update — 2026-12-28

- A metadata-only check in account `744135172317`, `us-east-1`, found no
  load balancers and only the staging migration ECS cluster. This does not
  rule out gateways in other accounts, regions or providers; no public gateway
  URL has been verified.
- The API, gateway, admin and OSRM ECR repositories each reported zero images;
  the migration repository reported four. An S3 listing returned no immediate
  prefixes under `datasets/new-york/`; it does not prove the bucket is empty.
  Reviewed runtime image digests and an OSRM release remain deployment gates.
- The dedicated staging migration URL secret exists, and the migration
  execution role's inspected inline policy names that secret for
  `secretsmanager:GetSecretValue`. No secret value was read. Other effective
  permissions, PostgreSQL login/grants, RDS TLS and a database-level restore
  rehearsal remain unverified. RDS reported available, private and encrypted,
  with seven-day retention and CA `rds-ca-rsa2048-g1`.
- Prior clone bootstrap diagnostics reached a SQL statement that failed; that
  is not a successful migration or proof of a complete restore rehearsal.
  The earlier 2026-12-26 update below is historical and its description of an
  absent dedicated secret and shared inline grant is superseded by this check.
- No AWS resources were modified, no database was accessed and no task or
  deployment was started by this metadata check. Production remains blocked.

## Current update — 2026-12-26

- A read-only AWS IAM and Secrets Manager check on 2026-12-26 found the live
  `shopstops-staging-migration-execution` role still grants
  `secretsmanager:GetSecretValue` on the shared `shopstops/staging/database-url`
  secret. No dedicated `migration-database-url` secret was listed. No secret
  values or database credentials were read, and no AWS resources were changed.
- The migration runner now fails closed unless a dedicated migration secret ARN
  exactly matches the Terraform policy input. This code safeguard is merged, but
  the live IAM policy, dedicated secret and PostgreSQL migration identity have
  not been provisioned or applied. Database credentials, effective grants, RDS
  TLS, backups and a restore rehearsal remain unresolved staging gates.
- No ECS migration task, migration apply, image publication or production
  deployment occurred during this update. Production launch remains blocked.

## Current update — 2026-12-23

- The operator selected AWS account `744135172317` for production and reports
  owning `shopsstops.com`. This supersedes the earlier account and domain
  selection recorded below; ownership and production DNS still need verification.
- The operator subsequently set a $659/month planning target for production and
  staging combined. This is not an enforced cap or approval to provision.
- The `Eva` AWS profile authenticated to that account. A read-only inventory in
  `us-east-1` found an existing staging migration cluster, a private staging
  PostgreSQL instance, five image repositories, a public
  `staging.shopsstops.com` hosted zone, and an issued certificate for that staging
  hostname. The inventory did not establish production DNS, certificate coverage,
  deployment readiness, or that staging resources are suitable for production.
- Public DNS returned `domaincontrol.com` nameservers and IPv4 records for
  `shopsstops.com`, and AWS nameservers for `staging.shopsstops.com`. This does
  not verify domain ownership, application routing, or the absence of DNS hosted
  outside the inspected AWS account. Avoid changing existing records until the
  DNS owner reviews the production plan.
- A later read-only staging check found no ECS services in the existing
  `shopstops-staging-migration` cluster, no ELBv2 load balancers in `us-east-1`,
  and zero images in each of the five existing ShopStops ECR repositories.
  Listing `datasets/new-york/` in the staging routing bucket returned no version
  prefixes; this alone does not establish whether other keys or releases exist.
  These observations are not proof that the database is empty or that migrations
  have or have not run. The cluster is a migration cluster, not evidence that a
  staging application service exists.
- The staging migration-image workflow references the IAM role
  `shopstops-staging-image-publisher`, but a read-only IAM lookup found no such
  role in the selected account. The proposed staging-images IAM policy grants
  image upload actions but does not grant `ecr:DescribeImages`, which the
  workflow calls after pushing. Do not apply that Terraform root as a shortcut:
  its resources and state must first be reconciled with existing staging resources.
  The migration runner also had two missing Terraform output assignments; local
  fixes and mocked tests now cover those outputs, account and region checks, and
  private temporary-file cleanup. A real plan still registers an ECS task
  definition and runs a potentially billable task, and the runner requires further
  security and operational review before any real task is run.
- A separate migration-image-only publisher root is now implemented locally at
  [infra/aws/migration-publisher](../infra/aws/migration-publisher/README.md).
  Its role name matches the updated workflow and its policy includes the required
  describe permission. Three mocked Terraform tests passed. A real AWS plan
  using a separate publisher state key now shows only two IAM additions and no
  updates or deletions. The operator approved that saved plan, which created
  the role and policy successfully; live IAM read-back and a no-change Terraform
  plan verified the result. The workflow update remains local, and live GitHub
  OIDC authentication and image publication have not been tested.
- After PR #10 merged and all nine main-branch CI jobs passed, the approved
  staging migration-image publication run `51306420459` failed during the OIDC
  exchange, before build or push. GitHub's repository settings use immutable
  owner/repository IDs in the subject, unlike the initially applied name-only
  trust. A local exact-match correction passed three mocked tests; a saved AWS
  plan shows one in-place trust-policy update and no additions or deletions.
  The operator approved the correction, which updated one role in place without
  changing ECR permissions or branch scope. Retry attempt 2 published the staging
  migration image; its digest and source are recorded in the
  [publisher report](staging-publisher-plan.md#published-staging-artifact--not-executed).
  ECR vulnerability scanning failed with an unsupported operating system/package
  manager error; absent findings are not a clean scan. The image has not been run,
  and compatible scanning and release review remain required.
- A compatible binary-mode `govulncheck v1.11.0` scan subsequently flagged seven
  known-vulnerability matches in that image's Go standard library and `x/text`.
  The [scan report](staging-migration-image-scan.md) records the artifact and
  limitations. Remediation and a rebuilt/rescanned image are required before use.
- Main-branch CI passed at commit `8b248138fe4d8f88f121c1dd955a2aee0ff3323e`,
  including disposable PostGIS integration, browser acceptance, Terraform
  validation and image builds. This is not a production deployment or end-to-end
  verification.
- Production requires a separately reviewed account/resource and state plan,
  DNS and TLS for the approved hostname, identity and ownership checks, a database
  migration and restore rehearsal, Stripe test-mode verification, and the other
  release evidence below. Checkout, payment, driver and dispatch remain blocked
  by the gateway. No production infrastructure has been provisioned by this update.

## Historical assessment — 2026-11-15

## Requested launch

- Full customer launch (not a restricted pilot).
- AWS account: 310746022857; region: us-east-1.
- Domain: shopstops.com; operator reports controlling DNS.
- Infrastructure planning target: $600/month, pay-as-you-go. This is not an
  enforced cap or approval of an unreviewed resource plan.
- Operator subsequently chose to reuse the existing account and
  `my_app_admin` profile rather than create a separate account.
- No production resources or paid transactions were created by this assessment.

## Verified observations

- AWS profile `my_app_admin` authenticates as IAM user `Jess` in the intended account.
- RDS DescribeDBInstances, ECS ListClusters, ECR DescribeRepositories, and
  Route53 ListHostedZonesByName were denied. Existing resources are therefore
  unknown, not proven absent. Use an authorized deployment role; do not grant
  broad administrator access merely to bypass these checks.
- ACM ListCertificates returned no certificates in us-east-1. Domain control
  still needs DNS validation and an issued certificate before HTTPS launch.
- Organizations DescribeOrganization was denied. IAM role discovery was
  permitted. The existing role named `admin` trusts only the API Gateway
  service, not the operator; STS AssumeRole was denied. Do not change this
  service role's trust or permissions to repurpose it for deployment.
- Recent GitHub runs inspected were successful **Copilot cloud agent** runs.
  They do not establish success of the release CI or disposable PostGIS tests.
- Local Docker engine was unavailable and PostgreSQL tools were absent.
  The four PostgreSQL integration tests skipped without disposable DSNs.
- All 23 offline SQL-runner safeguard tests passed; these use mock psql and
  do not establish SQL correctness against PostgreSQL.

## Release gates — do not bypass

1. Inspect account resources using an authorized role and prepare a costed,
   reviewed Terraform plan. Include persistent charges for database, routing,
   load balancer, networking, logs, backups, secrets, and storage. Configure
   budget alerts; alerts do not stop billing.
2. Publish the reviewed source and pass the actual release CI, including all
   eighteen migrations, SQL fixtures, concurrency checks, and image builds on a
   disposable PostGIS database. Do not use the disposable runner on production.
3. Configure a real OIDC issuer/audience and verified customer/order ownership.
   Checkout, payment, driver, and dispatch-execution routes remain blocked at
   the gateway. Route optimization is limited to verified dispatch/admin roles;
   do not expose the backend directly.
4. Rehearse production migrations with backup/restore evidence and use a
   separate, serialized migration process and least-privilege application role.
5. Publish and verify the OSRM dataset and immutable container digests; test a
   real route, startup memory, private service networking, and readiness.
6. Issue TLS for the approved hostname, configure DNS, and verify HTTPS,
   authentication, monitoring, rollback, and operational ownership.
7. Complete Stripe test-mode checkout/webhook/refund/reconciliation testing
   before live credentials. Priority and extra-pickup features are test-only;
   do not remove those guards merely to deploy.
8. Shopper completion records are pending review, not transfers. Teen worker
   eligibility, compensation compliance, and payroll must be separately
   verified before enabling work or payouts.

## Immediate blocker

An authorized AWS role/profile is needed for resource discovery and deployment
planning. Supply a profile or role name, not access keys or passwords. Paid
provisioning must follow review of the actual plan and costs; a full launch
cannot be claimed while the release gates above remain open.
