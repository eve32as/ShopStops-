# ECS ECR connectivity review — prepare only

## Status

This is a local preparation artifact. It does not change AWS, start ECS tasks,
create PITR copies, create secrets, modify IAM or connect to PostgreSQL.

## Existing configuration

The staging prerequisites provision interface VPC endpoints for:

- `com.amazonaws.us-east-1.ecr.api`
- `com.amazonaws.us-east-1.ecr.dkr`
- `com.amazonaws.us-east-1.secretsmanager`
- `com.amazonaws.us-east-1.logs`
- `com.amazonaws.us-east-1.sts`

They use private DNS and private subnets, with endpoint ingress restricted to
the staging VPC CIDR on TCP 443.

The migration task security group permits:

- TCP 5432 only to the staging RDS security group.
- TCP 443 to the VPC endpoint security group.
- TCP 443 to `0.0.0.0/0` as a NAT/ECR fallback for private image pulls.

The HTTPS fallback is required for DKR/S3/ECR resolution paths that may use
public AWS service IPs instead of an interface endpoint. It must not be paired
with a public IP or public ECS task subnet.

A saved Terraform plan with live refresh disabled found no infrastructure drift.
The migration security group and endpoint resources match the checked-in configuration.

## Previous evidence

A public-image ECS smoke task in the private migration subnets succeeded.
A migration image ECS task pulled through private networking earlier than a
later retry; its container exited on missing `DATABASE_URL`, confirming the
private image pull and execution path can work.

A later private migration task returned `CannotPullContainerError` and timed out
connecting to ECR. That result does not establish a missing endpoint or
security-group resource because a public-image smoke task and later migration
container startup showed the private task network can work.

## Safe diagnostic plan

1. Run a no-secret ECS task from the migration subnets.
2. Pull a public ECR image and echo a safe marker.
3. Pull the immutable private migration image with no database secret.
4. Verify ECS task ENI DNS resolves private ECR API/DKR endpoints.
5. Capture ECS stopped reason and CloudWatch log evidence.
6. Stop if the private image pull fails; do not create credentials or PITR clones.

## Cleanup

No live smoke task or network rule should remain. Deregister its task definition,
remove temporary HTTPS rules if created, and retain no task logs containing
credentials or database details.

## Approval boundary

Apply or ECS execution is not authorized by this preparation step. A separate
operator approval is required before any future ECS run, PITR copy, database
login, migration plan or migration apply.
