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

variables {
  expected_aws_account_id = "744135172317"
}

run "default_denies_secret_access" {
  command = plan
  assert {
    condition = length([
      for statement in jsondecode(aws_iam_role_policy.migration_execution.policy).Statement : statement
      if contains(statement.Action, "secretsmanager:GetSecretValue")
    ]) == 0
    error_message = "The default migration execution policy must not grant secret access."
  }
}

run "dedicated_secret_only" {
  command = plan
  variables {
    migration_database_url_secret_arn = "arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Ab1234"
  }
  assert {
    condition = [
      for statement in jsondecode(aws_iam_role_policy.migration_execution.policy).Statement : statement.Resource
      if contains(statement.Action, "secretsmanager:GetSecretValue")
    ] == [var.migration_database_url_secret_arn]
    error_message = "The execution policy must grant access only to the exact dedicated migration secret."
  }
}

run "reject_shared_secret" {
  command = plan
  variables {
    migration_database_url_secret_arn = "arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/database-url-Ab1234"
  }
  expect_failures = [var.migration_database_url_secret_arn]
}

run "reject_wrong_account" {
  command = plan
  variables {
    migration_database_url_secret_arn = "arn:aws:secretsmanager:us-east-1:999999999999:secret:shopstops/staging/migration-database-url-Ab1234"
  }
  expect_failures = [var.migration_database_url_secret_arn]
}

run "reject_wrong_region" {
  command = plan
  variables {
    migration_database_url_secret_arn = "arn:aws:secretsmanager:us-west-2:744135172317:secret:shopstops/staging/migration-database-url-Ab1234"
  }
  expect_failures = [var.migration_database_url_secret_arn]
}

run "reject_version_selector" {
  command = plan
  variables {
    migration_database_url_secret_arn = "arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Ab1234:version"
  }
  expect_failures = [var.migration_database_url_secret_arn]
}

run "reject_password_secret" {
  command = plan
  variables {
    migration_database_url_secret_arn = "arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/database-password-Ab1234"
  }
  expect_failures = [var.migration_database_url_secret_arn]
}

run "reject_other_account_input" {
  command = plan
  variables {
    expected_aws_account_id           = "999999999999"
    migration_database_url_secret_arn = "arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-Ab1234"
  }
  expect_failures = [var.migration_database_url_secret_arn]
}