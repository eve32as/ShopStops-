resource "random_password" "database" {
  length           = 32
  special          = true
  override_special = "-_"
}

resource "random_password" "internal_token" {
  length  = 32
  special = false
}

resource "aws_secretsmanager_secret" "database_url" {
  name                    = "shopstops/staging/database-url"
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "database_url" {
  secret_id     = aws_secretsmanager_secret.database_url.id
  secret_string = format("postgresql://%s:%s@%s:5432/%s?sslmode=verify-full", var.db_username, random_password.database.result, aws_db_instance.staging.address, var.db_name)
  depends_on    = [aws_db_instance.staging]
}

resource "aws_secretsmanager_secret" "internal_token" {
  name                    = "shopstops/staging/internal-token"
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "internal_token" {
  secret_id     = aws_secretsmanager_secret.internal_token.id
  secret_string = random_password.internal_token.result
}

resource "aws_secretsmanager_secret" "database_password" {
  name                    = "shopstops/staging/database-password"
  recovery_window_in_days = 7
}

resource "aws_secretsmanager_secret_version" "database_password" {
  secret_id     = aws_secretsmanager_secret.database_password.id
  secret_string = random_password.database.result
}
