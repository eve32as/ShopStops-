# ShopStops staging status

## Applied prerequisites
- Dedicated staging VPC and public/private subnets
- Internet gateway, NAT gateways and private routes
- Interface and gateway VPC endpoints
- PostgreSQL RDS staging instance
- Database URL, password and internal-token Secrets Manager secrets
- ECR repositories
- Route53 staging hosted zone
- ACM certificate pending validation
- OSRM IAM task role

## Resource IDs
- RDS: `shopstops-staging`
- RDS endpoint: `shopstops-staging.csjwi6ugs2iq.us-east-1.rds.amazonaws.com`
- Hosted zone: `Z03022643D6P53IUJI4UW`
- Certificate: `arn:aws:acm:us-east-1:744135172317:certificate/728b05ad-b0a9-4827-bcb1-ca93919ac3b9`
- VPC: `vpc-0a3de7e2c5b38719a`

## Remaining blockers
1. Delegate `staging.shopstops.com` NS records from the parent DNS domain.
2. Exempt S3 bucket creation and OSRM operations from organization SCP `p-1yjzmfph`.
3. Create the OSRM S3 bucket.
4. Publish an immutable OSRM dataset.
5. Start Docker/Colima and build/push pinned API, gateway, admin and OSRM images.
6. Configure the approved Terraform S3 state backend.
7. Generate database migration TLS/bundle evidence and run migrations externally.
8. Configure the OIDC issuer/audience and edge certificate/DNS before ECS deployment.

## Do not claim
- No ECS services exist.
- No application deployment is running.
- No OSRM dataset is published.
- ACM is not issued.
- Database migrations are not applied.
- Stripe/checkout/driver routes remain test/blocked surfaces.
