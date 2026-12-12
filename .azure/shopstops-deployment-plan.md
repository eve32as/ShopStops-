# ShopStops deployment plan — preflight only

## Verified account
- AWS account: `744135172317`
- Region: `us-east-1`
- CLI profile: `Eva`
- IAM: Eva has AdministratorAccess and is in ShopStops-admin groups
- ECS, RDS, ECR, EC2, ELB, Secrets Manager, CloudFormation, S3, ACM, Route53 APIs are authorized
- Terraform service-runtime configuration: formatted and validates

## Existing verified infrastructure
- Default VPC: `vpc-07647782799073d70`
- Default public subnets exist in six availability zones
- Internet gateway exists
- No NAT gateways
- No VPC endpoints
- No RDS instances
- No runtime Secrets Manager secrets
- No ECR repositories
- No ACM issued certificates
- No Route53 hosted zones
- No S3 buckets
- No ECS clusters
- No load balancers
- No GitHub OIDC provider
- No existing budget returned

## Required external approvals and provisioning
1. Create or approve a dedicated private VPC and at least two private subnets in distinct AZs.
2. Provide NAT or VPC endpoints for ECR, S3, Logs, Secrets Manager, STS and OIDC discovery.
3. Create PostgreSQL RDS, app least-privilege login, TLS trust material and database secret.
4. Create the internal shared-token secret.
5. Create ECR repositories and approved digest-pinned API, gateway, admin and OSRM images.
6. Create a reviewed ACM certificate and public DNS zone/record.
7. Supply OIDC issuer/audience and security approval for trusted claims.
8. Publish an immutable OSRM dataset and exact task role/bucket/version.
9. Create the encrypted Terraform S3 backend and DynamoDB lock where approved.
10. Record a production migration/backup/restore plan and execute migrations externally.

## Safe staged sequence
1. Approve architecture, network, budget and security inputs.
2. Configure external prerequisites in private networking.
3. Create runtime secrets separately and privately.
4. Build, scan, sign and publish digest-pinned images.
5. Configure Terraform backend and review `terraform plan`.
6. Apply only after explicit owner approval.
7. Start OSRM, migrate database externally, then start API/gateway/admin.
8. Configure DNS/TLS and run authenticated negative, Stripe test-mode and OSRM smoke tests.
9. Obtain separate release-owner approval before traffic promotion.

## Explicitly not performed
- No AWS resource provisioning
- No Terraform apply
- No secret values created or stored
- No migrations
- No image publishing
- No DNS or certificate changes
- No deployment traffic changes
