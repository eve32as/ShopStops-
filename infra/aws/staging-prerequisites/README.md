# ShopStops staging prerequisites

This isolated Terraform root provisions the staging-network and prerequisite resources only. It does not start ECS services, build images, apply database migrations, or deploy the application runtime.

## Resources
- Dedicated VPC, public/private subnets, NAT gateways and interface/gateway endpoints
- Single-AZ PostgreSQL RDS baseline
- Database URL, database password and internal-token Secrets Manager secrets
- ECR repositories for API, gateway, admin and OSRM
- Public Route53 zone and ACM certificate for staging.shopsstops.com
- OSRM S3 bucket and ECS task role

## External gates
- Supply expected AWS account ID explicitly.
- Configure a separate encrypted/versioned S3 Terraform backend and native lockfile.
- Use the dedicated state key `shopstops/staging-prerequisites/terraform.tfstate`; never initialize this root against the staging-images, service-runtime or legacy state.
- Run `terraform init -reconfigure -backend-config=...` with an explicitly approved bucket, region, account-owner check, KMS key and `use_lockfile=true`. Do not use local state for AWS operations.
- Review RDS password and TLS trust; verify-full requires the RDS CA chain.
- Review public DNS zone ownership before creating records.
- Build and scan immutable image digests outside this root.
- Publish a verified OSRM dataset externally before ECS startup.
- Run database migrations through the separate private, least-privilege `shopstops-migrate` ECS task runner. The script defaults to plan/read-only; apply requires explicit evidence labels and exact `shopstops` database.
- Do not apply this root against production or without a reviewed plan.
