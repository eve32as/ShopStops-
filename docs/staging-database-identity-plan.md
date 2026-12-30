# Staging database identity separation — design for review

This is a proposal, not authorization to create roles, change secrets, connect
to RDS or run a task. No PostgreSQL connection, database catalog, SQL grants or
database role membership was inspected. A database operator must approve a
concrete, tested plan before any staging changes. Production needs its own
separate review.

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
  secret a deployed API uses or whether one is running. The updated migration
  runner requires an explicitly supplied, separately named migration URL secret
  ARN and no longer selects the shared secret. The current checked-in execution
  policy grants access only to the shared secret, not the new migration secret;
  creating the latter alone does not grant the task permission to retrieve it.
  The new secret and exact IAM change need separate review and authorization.
- A read-only AWS IAM policy inspection on 2026-12-24 confirmed the live migration
  execution role still has `secretsmanager:GetSecretValue` access to the shared
  `database-url` secret. A metadata-only Secrets Manager lookup and name-filtered
  list found no `migration-database-url` secret. No secret value was read. The
  merged Terraform code and fail-closed runner do not retroactively change the
  live role or provision the new secret. As a result, the current runner cannot
  yet be used successfully: there is no verified dedicated secret, and the live
  execution policy does not grant one.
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
  A correctly named secret is not proof of its username, target, privileges or
  TLS settings; recheck those privately before any live task.

## Draft API access inventory — not a grant policy

This source inventory is a starting point for the required privilege matrix,
not an exhaustive dependency graph or a set of approved grants. The gateway
route policy and backend queries must be reviewed together; route authorization
is not a substitute for database privileges. The API uses a shared repository
connection rather than a separate PostgreSQL role per HTTP actor.

The gateway enables customer nearby/catalog/order and priority-pricing routes;
merchant catalog/store/subscription routes; admin refund, finance, shopper,
overview and refund-status routes; and the Stripe webhook. The webhook is
unauthenticated by bearer token and relies on Stripe signature verification.
See the exact [gateway allowlist](../internal/gateway/routes.go) and
[backend handler wiring](../internal/httpapi/server.go). Some checkout,
payment, driver and dispatch handlers are still mounted in the backend but are
blocked by the gateway. This is safe only while clients cannot bypass the
gateway; a shared API database login cannot distinguish the HTTP actor or route.

| Area | Direct repository access to review | Source |
| --- | --- | --- |
| Customer nearby and catalog | Reads `store_locations`, `merchants`, `merchant_storefront_visibility`, `catalog_items`; calls `nearby_subscribed_merchants`. | [Repository queries](../internal/httpapi/server.go) |
| Customer order creation | Calls `create_customer_order`, then reads `orders`; inspect the function's nested operations and transaction behavior. | [Repository](../internal/httpapi/server.go), [order function](../db/migrations/006_catalog_orders.sql) |
| Merchant catalog and billing | Reads merchants, stores, catalog, subscriptions and visibility; calls catalog and billing routines. Billing uses `FOR UPDATE`; inspect lock-related privileges and all nested writes. | [Catalog repository](../internal/httpapi/server.go), [billing repository](../internal/httpapi/lifecycle.go) |
| Admin manual finance | Calls `record_finance_cost` and reads `finance_costs`. The disposable role rehearsal covers a limited insert and selected denials, not all admin workflows. | [Finance repository](../internal/httpapi/finance.go), [finance migration](../db/migrations/008_finance_costs.sql) |
| Admin shopper | Calls `assign_shopper_task` and `complete_shopper_task`, and reads `shopper_task_records`. Review nested `shopper_order_context`, row locks, view semantics, writes, sequences and deferred triggers. | [Shopper repository](../internal/httpapi/shopper.go), [shopper migration](../db/migrations/010_shopper_completion.sql) |
| Admin overview and refund status | Overview reads checkout, refund, finance and shopper records; refund status reads checkouts and refunds. | [Overview repository](../internal/httpapi/overview.go) |
| Refunds, billing events and webhooks | Review refund, billing, dispute and transfer-reversal routines and direct queries or updates; webhook reachability and Stripe configuration need separate security review. | [Lifecycle repository](../internal/httpapi/lifecycle.go), [payment repository](../internal/httpapi/payments.go) |
| Checkout, payment, driver and dispatch | Backend code contains database operations for these paths, but the current gateway marks those operations blocked. Do not treat this inventory as permission to enable them. | [Gateway policy](../internal/gateway/routes.go), [backend repository](../internal/httpapi/server.go) |

For each approved operation, trace function bodies, triggers, views, row locks,
sequences and any PostGIS calls to establish required privileges. PostgreSQL
functions ordinarily run as invoker unless declared otherwise; views and
extensions require their own ownership and privilege review. Check effective
PUBLIC/default privileges and memberships rather than assuming an absent REVOKE
means a particular table or sequence privilege exists. Rehearse positive and
negative cases with actual distinct logins before approving a grant matrix.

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
- The extension using separate disposable PostgreSQL login roles, validating
  their session identity/memberships, rejecting an incorrect password and
  checking selected API operations passed in [CI run 51530655416](https://github.com/eve32as/ShopStops-/actions/runs/51530655416).
  It does not test staging Secrets Manager values or IAM wiring, RDS, a complete
  API grant matrix, or a restored database.
- Verified staging backup and independently documented restore rehearsal,
  actual target and effective roles/privileges, reviewed migration image and
  provenance, and a live `verify-full` TLS check. A backup setting or an
  evidence label alone does not prove a successful restore.
- A reviewed change and rollback plan covering separate secret resources, IAM,
  task definition, credential lifecycle and any database role changes. Starting
  even a migration plan registers a task definition and runs a potentially
  billable Fargate task; obtain explicit approval before doing so. Apply requires
  separate approval after all migration gates are met.

## Temporary PITR restore check — 2026-12-24

With operator approval, a point-in-time restore of staging source
`shopstops-staging` to its latest reported recovery time
`2026-12-24T07:31:04Z` created a separate PostgreSQL 16.13 `db.t4g.micro` /
20-GiB gp3 instance.
RDS reported the restored copy `available`, encrypted, single-AZ and private.
Unlike the source security group, the clone used a temporary group with no
egress and PostgreSQL ingress only from the migration-task security group; no
CIDR ingress was configured.

This verifies the RDS control-plane PITR operation reached `available` for that
recovery point. No PostgreSQL connection, credential use, catalog/ledger query,
application check or migration ran, so it does **not** prove restored data
integrity, login usability, schema state or migration readiness. The temporary
clone's backup retention was set to zero; the clone was deleted without a final
snapshot, and the temporary security group was removed. A subsequent AWS
inventory found no matching clone, security group, DB snapshots or retained
automated backup records. The source instance and its security group were left
unchanged. This check is not a substitute for a reviewed database-level restore
validation and upgrade rehearsal.

References: [migration runner](production-migrations.md),
[staging TLS and publisher status](staging-publisher-plan.md),
[AWS RDS master user privileges](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/UsingWithRDS.MasterAccounts.html),
and [PostgreSQL extension creation](https://www.postgresql.org/docs/16/sql-createextension.html).
