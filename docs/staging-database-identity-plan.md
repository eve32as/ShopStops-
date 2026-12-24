# Staging database identity separation — design for review

This is a proposal, not authorization to create roles, change secrets, connect
to RDS or run a task. No database state, grants or role memberships were read
for this review. A database operator must approve a concrete, tested plan before
any staging changes. Production needs its own separate review.

## Observed configuration and limits

- The staging prerequisites configure the RDS master username and construct a
  database URL from that same username and password. On 2026-12-23, a private
  metadata comparison found that the staging URL username matched the RDS
  master username. The secret may have changed since then. RDS PostgreSQL's
  master has the managed `rds_superuser` role; do not assume it is a PostgreSQL
  superuser or infer actual grants without checking the database.
- The migration execution IAM role can retrieve the current database URL
  secret. The service-runtime configuration accepts a database URL secret ARN
  for the API, but the reviewed configuration alone does not establish which
  secret a deployed API uses or whether one is running. The migration runner
  currently reads and validates the specific shared secret ARN; simply creating
  a different secret would not route the runner to it.
- The migration task role and execution role have different purposes: the ECS
  agent uses the execution role for image, secret and log access, while the
  task role is attached to the container. The checked-in task role has no
  attached permissions in that Terraform root; effective live IAM permissions
  were not assessed here.
- Migration 001 uses `CREATE EXTENSION IF NOT EXISTS postgis`, creates tables,
  indexes and functions; later migrations alter existing objects and define
  additional functions. The runner creates and writes its own ledger. A role
  that can only read and insert ledger rows is therefore insufficient for
  applying the migration set. Extension availability, ownership, schema CREATE
  privileges, object ownership and role membership must be tested together on
  the target PostgreSQL version. `IF NOT EXISTS` does not verify an existing
  extension's configuration or version.
- Some later objects explicitly revoke PUBLIC access; this is not a complete
  application grant policy. Other routines may still have default PUBLIC
  privileges. Effective privileges include ownership, memberships, PUBLIC,
  default privileges and indirect access through routines; inspect all of them.

## Proposed boundaries

1. Retain an administrative identity for controlled bootstrap and recovery,
   not for ordinary API or migration tasks. Use a distinct migration login
   with only the reviewed ownership and privileges needed for this schema and
   migration set; avoid assuming a generic grant list is sufficient. Decide
   whether PostGIS must be installed by an administrator before migration,
   and validate the chosen approach without broadening the migration role to
   `rds_superuser` as a shortcut.
2. Use a separate API login with only explicitly reviewed application grants.
   It must not own the schema, migration-created objects or ledger, or inherit
   the migration/administrative roles. Do not grant ledger access by default;
   any operational read access needs its own justification. Verify that API
   requests work with the intended permissions and that unauthorized DDL,
   ledger writes and other out-of-scope operations fail.
3. Use distinct secrets and narrowly scoped execution-role permissions. Plan
   provisioning, injection and rotation without printing credentials or putting
   passwords into shell history, logs, tickets or source control. Review where
   generated secrets would be stored, including Terraform state and backups.
   Changing a secret value alone does not create a PostgreSQL login or grants.
4. Update and test the staging runner's secret selection, ARN validation and
   IAM policy together, retaining account, region and target checks. Update
   the API wiring independently. Do not point either role at a new secret until
   the associated identity, access policy and rotation process are verified.

## Evidence required before a live task

- An operator-approved identity/grant matrix covering all 001–011 objects,
  extensions, sequences, functions and API queries, including negative tests
  for ownership, membership, PUBLIC and default privileges.
- A disposable PostgreSQL/PostGIS rehearsal using distinct admin, migration and
  API identities: fresh plan and apply, subsequent no-op plan, API integration
  and negative privilege tests. On 2026-12-24, [CI run 51526960139](https://github.com/eve32as/ShopStops-/actions/runs/51526960139)
  passed a limited rehearsal against a fresh disposable PostgreSQL/PostGIS
  service. It switched to separate `NOLOGIN` roles and tested migrations 001–011,
  one finance operation and selected privilege denials. This does not test
  authentication, other API operations, a complete grant matrix, AWS RDS
  permissions or restoration. An approved complete rehearsal against a restored
  copy remains required; do not bypass no-adoption and ledger checks.
- Verified staging backup and independently documented restore rehearsal,
  actual target and effective roles/privileges, reviewed migration image and
  provenance, and a live `verify-full` TLS check. A backup setting or an
  evidence label alone does not prove a successful restore.
- A reviewed change and rollback plan covering separate secret resources, IAM,
  task definition, credential lifecycle and any database role changes. Starting
  even a migration plan registers a task definition and runs a potentially
  billable Fargate task; obtain explicit approval before doing so. Apply requires
  separate approval after all migration gates are met.

References: [migration runner](production-migrations.md),
[staging TLS and publisher status](staging-publisher-plan.md),
[AWS RDS master user privileges](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/UsingWithRDS.MasterAccounts.html),
and [PostgreSQL extension creation](https://www.postgresql.org/docs/16/sql-createextension.html).
