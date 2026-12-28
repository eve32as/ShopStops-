# Staging runtime image publisher — proposal only

This isolated root proposes one GitHub OIDC role and inline ECR upload policy.
It does not create repositories, publish images, deploy services, access database
secrets, or change DNS. No image-publishing workflow is supplied here; this is
not a functional end-to-end publishing pipeline yet.

The role is restricted to account `744135172317`, region `us-east-1`, the
existing GitHub OIDC provider, `sts.amazonaws.com`, and this repository's exact
immutable-ID main-branch subject. Upload/describe permissions are limited to
`shopstops-api`, `shopstops-gateway`, `shopstops-admin`, and `shopstops-osrm`.
ECR authorization requires `Resource = "*"`; migration, IAM, ECS, state,
Secrets Manager, and S3 actions are not granted by this inline policy. Other
policies, boundaries and organization controls must be independently reviewed.

Before a real plan, independently verify account, repository ownership and
settings, OIDC provider/subject, effective permissions, and a private encrypted
versioned S3 backend with native locking and the distinct state key
`shopstops/runtime-image-publisher/terraform.tfstate`. Do not reuse the
staging-images, staging-prerequisites, service-runtime or migration-publisher
state. Stop if the role already exists until ownership is reconciled. Review a
saved plan and obtain separate approval before applying it.

Publishing additionally requires a reviewed, CI-validated workflow, immutable
build inputs, image provenance/scanning and explicit publication approval. The
admin image currently builds without a configured gateway URL; frontend release
configuration must be reviewed independently. OSRM dataset publication, database
roles/migrations, certificate/DNS, OIDC, and deployment remain separate gates.
