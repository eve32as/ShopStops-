variable "expected_aws_account_id" {
  type = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.expected_aws_account_id)) && var.expected_aws_account_id != "000000000000"
    error_message = "Use the approved 12-digit AWS account ID."
  }
}

variable "aws_region" {
  type    = string
  default = "us-east-1"

  validation {
    condition     = var.aws_region == "us-east-1"
    error_message = "This staging baseline is intentionally fixed to us-east-1."
  }
}

variable "domain" {
  type    = string
  default = "staging.shopsstops.com"

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.domain))
    error_message = "Use a public lowercase DNS name."
  }
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_allocated_storage" {
  type    = number
  default = 20

  validation {
    condition     = var.db_allocated_storage >= 20 && var.db_allocated_storage <= 100
    error_message = "Use 20-100 GiB staging storage."
  }
}

variable "db_name" {
  type    = string
  default = "shopstops"
}

variable "db_username" {
  type    = string
  default = "shopstops_app"
}

variable "migration_database_url_secret_arn" {
  type        = string
  default     = ""
  description = "Optional exact ARN of an independently provisioned and reviewed migration URL secret; empty grants no database secret access."

  validation {
    condition = var.migration_database_url_secret_arn == "" || (
      var.expected_aws_account_id == "744135172317" &&
      can(regex("^arn:aws:secretsmanager:us-east-1:744135172317:secret:shopstops/staging/migration-database-url-[A-Za-z0-9]{6}$", var.migration_database_url_secret_arn))
    )
    error_message = "Use the exact separately reviewed staging migration secret ARN in account 744135172317, or leave empty."
  }
}

variable "availability_zones" {
  type    = list(string)
  default = ["us-east-1a", "us-east-1b"]

  validation {
    condition     = length(var.availability_zones) >= 2 && length(distinct(var.availability_zones)) == length(var.availability_zones)
    error_message = "Use at least two distinct availability zones."
  }
}

variable "osrm_dataset_version" {
  type    = string
  default = "ny-new-york-v1"

  validation {
    condition     = can(regex("^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$", var.osrm_dataset_version))
    error_message = "Use a 1-64 character immutable OSRM dataset version."
  }
}
