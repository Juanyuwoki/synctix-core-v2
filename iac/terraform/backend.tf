###############################################################################
# Remote backend for Terraform state.
#
# IMPORTANT: backend blocks do not support variables or interpolation. The
# values below MUST match what was provisioned by iac/terraform/bootstrap/.
# If you change the bucket or table name in the bootstrap, change it here too.
#
# First-time setup (after running bootstrap):
#     cd iac/terraform
#     terraform init
#
# Terraform will detect the new backend and ask whether to migrate any
# existing local state into S3. On a fresh repo there's nothing to migrate,
# so just confirm.
###############################################################################

terraform {
  backend "s3" {
    bucket         = "synctix-tfstate"
    key            = "synctix/main.tfstate"
    region         = "us-east-1"
    dynamodb_table = "synctix-tf-locks"
    encrypt        = true
  }
}
