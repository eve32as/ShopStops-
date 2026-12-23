# Staging migration-image publisher

This isolated root manages **only one IAM role and its inline policy** for
account `744135172317`. It does not create repositories, OIDC providers, buckets,
networking, secrets, database resources, or application services.

The role is `shopstops-staging-migration-publisher`. Trust requires the existing
GitHub OIDC provider, the exact `sts.amazonaws.com` audience and
`repo:eve32as@221094284/ShopStops-@1425234537:ref:refs/heads/main` subject,
matching the repository's immutable OIDC settings. Permissions allow ECR login
and upload/describe operations only for the existing `shopstops-migrate`
repository. It cannot run migrations or deploy services under this policy.
Effective permissions also depend on other IAM policies and account controls.

## Validation and release boundary

CI initializes without a backend, validates, and runs mocked Terraform tests.
These tests verify exact trust, action/resource allowlists and rejected provider
URL/audience. They do not verify live OIDC exchange or effective AWS permissions.
The lockfile reuses the repository's existing AWS provider version and checksums.

Before a real plan/apply, verify the AWS identity, repository and provider, and
use a separately approved encrypted/versioned S3 backend with native locking.
Proposed distinct state key: `shopstops/migration-publisher/terraform.tfstate`.
Never reuse the staging-images, staging-prerequisites, service-runtime or legacy
state. Do not initialize with local state for AWS operations. If a role with this
name already exists, stop and reconcile ownership rather than replacing it.

Review a saved plan expecting only the IAM role and inline policy, then obtain
explicit approval before applying it. The matching workflow change cannot
authenticate until the role is applied. Publish only reviewed source after its
CI passes; no image publication, migration task, or production launch follows
automatically from a role apply. Never apply the broader staging-images root as
a shortcut to create this publisher.
