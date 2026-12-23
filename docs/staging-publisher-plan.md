# Staging migration-image publisher — review draft

**The operator separately approved and applied the two IAM additions described
below. Image publishing and database execution remain unauthorized by this document.**
Account `744135172317` is also the selected production account, so staging access
must be strictly scoped and independently reviewed.

## Observed prerequisites

- The existing GitHub OIDC provider in this account reports URL
  `token.actions.githubusercontent.com` and audience `sts.amazonaws.com`.
- An IAM lookup found no `shopstops-staging-image-publisher` role. The
  `shopstops-migrate` ECR repository exists with immutable tags, scan-on-push
  configured, AES256 encryption, and no images at the time checked.
- The workflow in [.github/workflows/publish-migration-image.yml](../.github/workflows/publish-migration-image.yml)
  builds and pushes a migration image; it does not execute migrations. It
  requires `ecr:DescribeImages` after the push to retrieve the image digest.
- The existing [staging-images Terraform root](../infra/aws/staging-images/main.tf)
  proposes a broader publisher and creates additional repositories and a bucket.
  Its IAM policy lacks that describe permission, and applying it without reconciling
  existing resources and state could cause collisions or unexpected changes.

## Proposed least-privilege boundary

Consider a **separate migration-image-only role**, named distinctly from the
broader publisher. Its trust policy should allow only the existing GitHub OIDC
provider with `aud` exactly `sts.amazonaws.com` and `sub` exactly
`repo:eve32as@221094284/ShopStops-@1425234537:ref:refs/heads/main`.
This repository uses immutable OIDC subjects with owner and repository IDs.
Security review must cover
repository branch protection and who can modify or dispatch the workflow:
main-branch trust does not establish that the source is safe.

The role should allow `ecr:GetAuthorizationToken` on `*` as required by ECR,
and the upload actions plus `ecr:DescribeImages` only on the exact
`shopstops-migrate` repository ARN. It should have no access to deployment,
database, secrets, Terraform state, other repositories, or S3. Review any
existing policies, permission boundaries, SCPs and repository policies before
assuming this is the effective permission set. Update the workflow's role ARN
only after an approved infrastructure plan creates the intended role.

## Before any apply or publish

1. Select and verify a separately managed Terraform state/backend and reconcile
   any existing role and policies. Produce a reviewed plan limited to the intended
   IAM resources; never apply the broader staging-images root merely to obtain
   this role.
2. Review immutable builder digests, dependency provenance, image scans, GitHub
   workflow permissions, operational ownership and storage/scan charges. The
   builder currently uses a mutable tag; CI success is not a production image
   approval. Ensure the source revision is reviewed and CI passes.
3. Test the trust and exact-repository permissions, including denial of other
   repositories and sensitive services, with an appropriate isolated process.
   An IAM policy simulation does not establish end-to-end OIDC trust.
4. Obtain explicit approval before applying IAM or publishing. Publishing does
   not authorize database access or a migration task; migration planning itself
   registers an ECS task definition and runs a potentially billable task.

The design is implemented locally in the isolated
[migration-publisher root](../infra/aws/migration-publisher/README.md), with the
matching workflow role ARN and offline CI checks. Three mocked Terraform tests
passed. A real plan was subsequently generated against account `744135172317`
using the existing KMS-encrypted, versioned state bucket and the distinct
`shopstops/migration-publisher/terraform.tfstate` key. The saved plan contains
exactly two managed additions: the publisher IAM role and its inline policy,
with no updates or deletions. The existing provider was read successfully.

Backend inspection verified account ownership, region, versioning, KMS key
status, public-access blocks and an owner-only ACL. No bucket policy exists, so
bucket-policy HTTPS enforcement is not established; the client uses HTTPS.
The installed Terraform rejected `expected_bucket_owner` as a backend argument;
ownership was checked independently with S3's owner constraint and backend
`allowed_account_ids` was set explicitly. No existing state was reused.

## Applied result — 2026-12-23

After explicit operator approval, the saved plan applied successfully: **two
resources added, zero changed, zero destroyed**. The resulting role ARN is
`arn:aws:iam::744135172317:role/shopstops-staging-migration-publisher`.
Read-back verified the exact GitHub provider/main-branch/audience trust, a
one-hour maximum session, no attached managed policies, and only the intended
inline ECR login and migration-repository upload/describe policy. A subsequent
Terraform plan reported no changes.

After PR #10 merged, all nine post-merge CI jobs passed. The operator approved
a staging migration-image publication. Run `51306420459` failed at
`AssumeRoleWithWebIdentity` with access denied; image build and push were skipped.
Repository OIDC configuration reports `use_immutable_subject=true`, with prefix
`repo:eve32as@221094284/ShopStops-@1425234537`, but the applied trust used the
older name-only subject. A correction and exact-match test now use the immutable
main-branch subject above. The operator approved the saved correction plan:
**zero added, one role updated, zero destroyed**. The update changed only the
exact subject, not ECR permissions, audience, issuer or branch scope; no wildcard
or legacy-subject acceptance was added. Live IAM read-back and a subsequent
no-change Terraform plan verified the result. The source correction remains
local and must be submitted through Git to prevent configuration regression.

## Published staging artifact — not executed

Attempt 2 of [run 51306420459](https://github.com/eve32as/ShopStops-/actions/runs/51306420459)
succeeded, including GitHub OIDC authentication and ECR build/push. Source was
commit `f2b0aff085763e455000be230762b0d5306ceec7`. ECR read-back confirmed tag
`release-f2b0aff085763e455000be230762b0d5306ceec7-20261223102149`
and the immutable migration image reference:

`744135172317.dkr.ecr.us-east-1.amazonaws.com/shopstops-migrate@sha256:2180acd83a45d5b2037307d6151d1c96eb0c7915302423a7a0b6c98f60c335ec`

ECR scan findings returned `FAILED` with `UnsupportedImageError` for the operating
system/package manager. This scratch-based image therefore has **no clean ECR
vulnerability assessment**; do not treat absent finding counts as zero findings.
Obtain compatible binary/dependency scanning, provenance and release review
before use. The builder still uses a mutable tag. Publication does not establish
database compatibility, backup/restore evidence, or production approval.
No ECS migration task, database migration, or application deployment ran.

A subsequent compatible binary-mode scan using `govulncheck v1.11.0` flagged
seven known-vulnerability matches in the published ELF's Go standard library
and `golang.org/x/text` dependency. See the [binary scan report](staging-migration-image-scan.md)
for the artifact, database timestamp, fixed-version guidance and limitations.
The artifact remains unapproved for execution; it was extracted but not run.
