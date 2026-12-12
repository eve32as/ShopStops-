terraform {
  required_version = ">=1.10.0,<2.0.0"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.0" }
    random = { source = "hashicorp/random", version = "~> 3.7" }
  }

  # Supply a separately approved S3 backend at init time.
  # Never reuse another root's state or initialize with an implicit local backend.
  backend "s3" {}
}

provider "aws" {
  region              = var.aws_region
  allowed_account_ids = [var.expected_aws_account_id]
  default_tags {
    tags = { Project = "ShopStops", Environment = "staging", ManagedBy = "Terraform" }
  }
}
