locals {
  osrm_bucket = "shopstops-staging-osrm-${var.expected_aws_account_id}-${var.aws_region}"
}

resource "aws_s3_bucket" "osrm" {
  bucket = local.osrm_bucket
}

resource "aws_s3_bucket_versioning" "osrm" {
  bucket = aws_s3_bucket.osrm.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "osrm" {
  bucket = aws_s3_bucket.osrm.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_public_access_block" "osrm" {
  bucket                  = aws_s3_bucket.osrm.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_iam_role" "osrm_task" {
  name = "shopstops-staging-osrm-task"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
      Action    = "sts:AssumeRole"
      Condition = {
        StringEquals = { "aws:SourceAccount" = var.expected_aws_account_id }
        ArnLike      = { "aws:SourceArn" = "arn:aws:ecs:${var.aws_region}:${var.expected_aws_account_id}:*" }
      }
    }]
  })
}

resource "aws_iam_role_policy" "osrm_release" {
  name = "shopstops-staging-osrm-release"
  role = aws_iam_role.osrm_task.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject"]
      Resource = "${aws_s3_bucket.osrm.arn}/datasets/new-york/${var.osrm_dataset_version}/*"
      Condition = {
        Bool         = { "aws:SecureTransport" = "true" }
        StringEquals = { "s3:ResourceAccount" = var.expected_aws_account_id }
      }
    }]
  })
}
