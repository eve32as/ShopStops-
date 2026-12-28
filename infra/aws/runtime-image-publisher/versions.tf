terraform {
  required_version = ">= 1.10.0, < 2.0.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.0" }
  }
  # Must be initialized with an independently reviewed, isolated S3 state key.
  backend "s3" {}
}

provider "aws" {
  region              = "us-east-1"
  allowed_account_ids = ["744135172317"]
  default_tags {
    tags = { Project = "ShopStops", Environment = "staging", ManagedBy = "Terraform", Scope = "runtime-image-publishing" }
  }
}