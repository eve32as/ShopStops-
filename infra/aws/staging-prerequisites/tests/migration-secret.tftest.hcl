# All providers are mocked; no AWS calls, credentials, or real resources.
mock_provider "aws" {
  override_during = plan
}
mock_provider "random" {}

override_resource {
  target          = aws_acm_certificate.staging
  override_during = plan
  values = {
    domain_validation_options = [{
      domain_name           = "staging.shopsstops.com"
      resource_record_name  = "_mock.staging.shopsstops.com"
      resource_record_type  = "CNAME"
      resource_record_value = "_mock.example.invalid"
    }]
  }
}

override_resource {
  target          = aws_ecr_repository.service["shopstops-migrate"]
  override_during = plan
  values = {
    arn = "arn:aws:ecr:us-east-1:744135172317:repository/shopstops-migrate"
  }
}

override_resource {
  target          = aws_cloudwatch_log_group.migration
  override_during = plan
  values = {
    arn = "arn:aws:logs:us-east-1:744135172317:log-group:/ecs/shopstops-staging-migration"
  }
}

override_resource {
  target          = aws_secretsmanager_secret.migration_database_url
  override_during = plan
  values = {
    arn = "arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Ab1234"
  }
}

variables {
  expected_aws_account_id = "744135172317"
}

run "dedicated_secret_only" {
  command = plan
  assert {
    condition = length([
      for statement in jsondecode(aws_iam_role_policy.migration_execution.policy).Statement : statement
      if contains(statement.Action, "secretsmanager:GetSecretValue")
    ]) == 1
    error_message = "The execution policy must grant access to exactly one database secret."
  }
}

run "migration_https_fallback" {
  command = plan
  assert {
    condition = length([
      for rule in aws_security_group.migration.egress : rule
      if rule.from_port == 443 && rule.to_port == 443 && (rule.cidr_blocks == null ? false : contains(rule.cidr_blocks, "0.0.0.0/0"))
    ]) == 1
    error_message = "The migration task SG must allow HTTPS fallback for ECR image pulls."
  }
}