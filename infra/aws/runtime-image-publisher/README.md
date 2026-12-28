# Staging runtime image publisher — proposal only

This isolated root proposes one GitHub OIDC role and inline ECR upload policy.
It does not create repositories, publish images, deploy services, access database
secrets, or change DNS. The separately reviewed manual workflow can publish only
after this role is approved and provisioned; adding these files does not run it.

The role is restricted to account `744135172317`, region `us-east-1`, the
existing GitHub OIDC provider, `sts.amazonaws.com`, and this repository's exact
immutable-ID main-branch subject. Upload/describe permissions are limited to
`shopstops-api`, `shopstops-gateway`, `shopstops-admin`, and `shopstops-osrm`.
The role may describe these repositories so the publisher can reject mutable
image-tag settings. ECR authorization requires `Resource = "*"`; migration, IAM, ECS, state,
Secrets Manager, and S3 actions are not granted by this inline policy. Other
policies, boundaries and organization controls must be independently reviewed.

Before a real plan, independently verify account, repository ownership and
settings, OIDC provider/subject, effective permissions, and a private encrypted
versioned S3 backend with native locking and the distinct state key
`shopstops/runtime-image-publisher/terraform.tfstate`. Do not reuse the
staging-images, staging-prerequisites, service-runtime or migration-publisher
state. Stop if the role already exists until ownership is reconciled. Review a
saved plan and obtain separate approval before applying it.

The manual `Publish staging runtime images` workflow accepts an explicit
confirmation and runs on main only. It requires the latest push CI for the exact
commit to succeed, builds all four images, verifies users/platform and the API's RDS CA,
and scans the API and gateway Go binaries before any push. Repositories must
have immutable tags. A failure during the push loop can leave a partial release;
record the run and review all tags before retrying. It never deploys services.

Go binary scanning is not a comprehensive vulnerability scan of the admin,
OSRM, base images, or non-Go dependencies. Some base tags/package downloads are
not digest-pinned; review image provenance and scan coverage separately before
deployment. The admin image currently builds without a configured gateway URL;
frontend release configuration must be reviewed independently. OSRM dataset
publication, database roles/migrations, certificate/DNS, OIDC, and deployment
remain separate gates. Explicit publication approval is still required.
