output "vpc_id" { value = aws_vpc.staging.id }
output "private_subnet_ids" { value = aws_subnet.private[*].id }
output "public_subnet_ids" { value = aws_subnet.public[*].id }
output "rds_security_group_id" { value = aws_security_group.rds.id }
output "rds_address" { value = aws_db_instance.staging.address }
output "database_url_secret_arn" { value = aws_secretsmanager_secret.database_url.arn }
output "database_password_secret_arn" { value = aws_secretsmanager_secret.database_password.arn }
output "internal_token_secret_arn" { value = aws_secretsmanager_secret.internal_token.arn }
output "certificate_arn" { value = aws_acm_certificate_validation.staging.certificate_arn }
output "hosted_zone_id" { value = aws_route53_zone.staging.zone_id }
output "ecr_repository_urls" { value = { for name, repo in aws_ecr_repository.service : name => repo.repository_url } }
output "osrm_bucket" { value = aws_s3_bucket.osrm.bucket }
output "osrm_task_role_arn" { value = aws_iam_role.osrm_task.arn }
output "migration_cluster_name" { value = aws_ecs_cluster.migration.name }
output "migration_security_group_id" { value = aws_security_group.migration.id }
output "migration_execution_role_arn" { value = aws_iam_role.migration_execution.arn }
output "migration_task_role_arn" { value = aws_iam_role.migration_task.arn }
output "migration_log_group_name" { value = aws_cloudwatch_log_group.migration.name }
