###############################################################################
# Terraform state backend bootstrap
#
# Creates the S3 bucket + DynamoDB table that every OTHER Terraform config in
# this repo will use as its remote backend.
#
# Run this ONCE, from your local machine, with local state:
#     cd iac/terraform/bootstrap
#     terraform init
#     terraform apply
#
# The resulting terraform.tfstate file stays on your laptop. Back it up
# somewhere safe (1Password, encrypted USB, etc.) -- if you lose it, Terraform
# forgets it owns the bucket and table, but the resources themselves keep
# working. You only need it if you want to modify or destroy them later.
###############################################################################

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }
}

provider "aws" {
  region = var.region
}

# ----------------------------------------------------------------------------
# Variables
# ----------------------------------------------------------------------------

variable "region" {
  description = "AWS region for the state bucket and lock table."
  type        = string
  default     = "us-east-1"
}

variable "state_bucket_name" {
  description = "Globally unique S3 bucket name. MUST match the value in iac/terraform/backend.tf."
  type        = string
  default     = "synctix-tfstate"
}

variable "lock_table_name" {
  description = "DynamoDB table name for Terraform state locks. MUST match the value in iac/terraform/backend.tf."
  type        = string
  default     = "synctix-tf-locks"
}

# ----------------------------------------------------------------------------
# S3 bucket for state files
# ----------------------------------------------------------------------------

resource "aws_s3_bucket" "state" {
  bucket = var.state_bucket_name

  # Refuse to delete the bucket while it still contains state.
  force_destroy = false

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    "synctix:component" = "tf-backend"
    "synctix:purpose"   = "terraform-state"
    "ManagedBy"         = "terraform"
  }
}

# Versioning: a corrupted apply can be rolled back by promoting a previous
# version of the state file. This is the single most important setting on
# this bucket.
resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# ----------------------------------------------------------------------------
# DynamoDB table for state locking
# ----------------------------------------------------------------------------

resource "aws_dynamodb_table" "locks" {
  name         = var.lock_table_name
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  # Terraform expects exactly this attribute name + type.
  attribute {
    name = "LockID"
    type = "S"
  }

  server_side_encryption {
    enabled = true
  }

  lifecycle {
    prevent_destroy = true
  }

  tags = {
    "synctix:component" = "tf-backend"
    "synctix:purpose"   = "terraform-state-lock"
    "ManagedBy"         = "terraform"
  }
}

# ----------------------------------------------------------------------------
# Outputs
# ----------------------------------------------------------------------------

output "state_bucket" {
  description = "Name of the S3 bucket. Put this in iac/terraform/backend.tf."
  value       = aws_s3_bucket.state.id
}

output "lock_table" {
  description = "Name of the DynamoDB lock table. Put this in iac/terraform/backend.tf."
  value       = aws_dynamodb_table.locks.name
}

output "region" {
  description = "AWS region of the backend resources."
  value       = var.region
}
