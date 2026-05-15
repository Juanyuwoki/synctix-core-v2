###############################################################################
# GitHub Actions -> AWS via OIDC (least-privilege edition)
#
# Provisions:
#   1. The GitHub OIDC identity provider in this AWS account.
#   2. The github-actions-deployer IAM role, assumable only from the
#      configured repository's main branch.
#   3. A least-privilege inline policy granting exactly the permissions
#      needed to manage the current SyncTix infrastructure:
#        - S3 state bucket (read/write objects, list bucket)
#        - DynamoDB lock table (get/put/delete the lock item)
#        - KMS keys/aliases (resource-level gating happens in key policies)
#        - IAM roles + the GitHub OIDC provider (scoped by name prefix)
#        - STS GetCallerIdentity
#
# Self-management caveat:
#   This role can modify its own trust policy and its own inline permissions
#   (because the IAM statements below cover the role itself). The mitigation
#   is the GitHub side: branch protection on `main` + required reviewers on
#   the `production` environment. If you need a hard guarantee that this
#   role can never grant itself more permissions, attach an IAM permissions
#   boundary -- see TODO at the bottom.
#
# When you add new services (ECS, RDS, ECR, Secrets Manager, ...), extend
# data.aws_iam_policy_document.deployer_permissions. There is no static
# policy that auto-tracks Terraform's surface area.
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

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

# ----------------------------------------------------------------------------
# Variables
# ----------------------------------------------------------------------------

variable "github_repository" {
  description = "GitHub repository allowed to assume the deployer role, in 'owner/repo' form."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository must be in 'owner/repo' form."
  }
}

variable "github_allowed_subs" {
  description = <<-EOT
    List of `sub` claim patterns that may assume the role. Matched as StringLike
    against `token.actions.githubusercontent.com:sub`. Defaults to main only.

    Examples:
      repo:owner/repo:ref:refs/heads/main           # only main branch (default)
      repo:owner/repo:environment:production        # only the 'production' environment
      repo:owner/repo:*                             # any context in the repo (NOT recommended)
  EOT
  type        = list(string)
  default     = null
}

variable "role_name" {
  description = "Name of the IAM role assumed by GitHub Actions."
  type        = string
  default     = "github-actions-deployer"
}

variable "max_session_duration" {
  description = "Maximum session duration in seconds for assumed sessions (900-43200)."
  type        = number
  default     = 3600

  validation {
    condition     = var.max_session_duration >= 900 && var.max_session_duration <= 43200
    error_message = "max_session_duration must be between 900 and 43200 seconds."
  }
}

variable "state_bucket_name" {
  description = "S3 bucket used as the Terraform remote backend. MUST match backend.tf."
  type        = string
  default     = "synctix-tfstate-juan-david-2026"
}

variable "state_lock_table_name" {
  description = "DynamoDB table used for Terraform state locking. MUST match backend.tf."
  type        = string
  default     = "synctix-tf-locks"
}

variable "managed_role_name_prefixes" {
  description = "Glob patterns for IAM role names this deployer is allowed to manage (in addition to itself)."
  type        = list(string)
  default     = ["synctix-*"]
}

variable "tags" {
  description = "Tags applied to all resources created here."
  type        = map(string)
  default     = {}
}

# ----------------------------------------------------------------------------
# Locals
# ----------------------------------------------------------------------------

locals {
  github_oidc_url = "https://token.actions.githubusercontent.com"

  github_oidc_thumbprints = [
    "6938fd4d98bab03faadb97b34396831e3780aea1",
    "1c58a3a8518e8759bf075b76b750d4f2df264fcd",
  ]

  effective_subs = coalesce(
    var.github_allowed_subs,
    ["repo:${var.github_repository}:ref:refs/heads/main"],
  )

  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  state_bucket_arn     = "arn:${local.partition}:s3:::${var.state_bucket_name}"
  state_lock_table_arn = "arn:${local.partition}:dynamodb:*:${local.account_id}:table/${var.state_lock_table_name}"

  managed_role_arns = concat(
    ["arn:${local.partition}:iam::${local.account_id}:role/${var.role_name}"],
    [for p in var.managed_role_name_prefixes : "arn:${local.partition}:iam::${local.account_id}:role/${p}"],
  )

  github_oidc_provider_arn = "arn:${local.partition}:iam::${local.account_id}:oidc-provider/token.actions.githubusercontent.com"

  base_tags = {
    "synctix:component" = "ci-cd"
    "synctix:purpose"   = "github-actions-oidc"
    "ManagedBy"         = "terraform"
  }

  merged_tags = merge(local.base_tags, var.tags)
}

# ----------------------------------------------------------------------------
# OIDC Identity Provider
# ----------------------------------------------------------------------------

resource "aws_iam_openid_connect_provider" "github" {
  url             = local.github_oidc_url
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = local.github_oidc_thumbprints

  tags = local.merged_tags
}

# ----------------------------------------------------------------------------
# Trust policy
# ----------------------------------------------------------------------------

data "aws_iam_policy_document" "github_actions_trust" {
  statement {
    sid     = "AllowGitHubActionsAssumeRoleViaOIDC"
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = local.effective_subs
    }
  }
}

# ----------------------------------------------------------------------------
# IAM role
# ----------------------------------------------------------------------------

resource "aws_iam_role" "github_actions_deployer" {
  name                 = var.role_name
  description          = "Assumed by GitHub Actions in ${var.github_repository} via OIDC. Runs Terraform with least-privilege."
  assume_role_policy   = data.aws_iam_policy_document.github_actions_trust.json
  max_session_duration = var.max_session_duration

  tags = local.merged_tags
}

# ----------------------------------------------------------------------------
# Least-privilege inline policy
# ----------------------------------------------------------------------------

data "aws_iam_policy_document" "deployer_permissions" {

  # --- Terraform state backend: S3 bucket-level operations ---
  statement {
    sid    = "TerraformStateBucket"
    effect = "Allow"
    actions = [
      "s3:ListBucket",
      "s3:GetBucketLocation",
      "s3:GetBucketVersioning",
    ]
    resources = [local.state_bucket_arn]
  }

  # --- Terraform state backend: S3 object-level operations ---
  statement {
    sid    = "TerraformStateObjects"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:GetObjectVersion",
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = ["${local.state_bucket_arn}/*"]
  }

  # --- Terraform state lock: DynamoDB ---
  statement {
    sid    = "TerraformStateLock"
    effect = "Allow"
    actions = [
      "dynamodb:GetItem",
      "dynamodb:PutItem",
      "dynamodb:DeleteItem",
      "dynamodb:DescribeTable",
    ]
    resources = [local.state_lock_table_arn]
  }

  # --- KMS: manage SyncTix keys and aliases ---
  # KMS resource-level gating is enforced via key policies (see the
  # kms-ledger-keyset module). '*' here is acceptable because the key
  # policy is the authoritative access control for each key.
  statement {
    sid    = "KmsKeyManagement"
    effect = "Allow"
    actions = [
      "kms:CreateKey",
      "kms:DescribeKey",
      "kms:ListKeys",
      "kms:ListAliases",
      "kms:ListResourceTags",
      "kms:TagResource",
      "kms:UntagResource",
      "kms:GetKeyPolicy",
      "kms:PutKeyPolicy",
      "kms:GetKeyRotationStatus",
      "kms:EnableKey",
      "kms:DisableKey",
      "kms:ScheduleKeyDeletion",
      "kms:CancelKeyDeletion",
      "kms:CreateAlias",
      "kms:UpdateAlias",
      "kms:DeleteAlias",
    ]
    resources = ["*"]
  }

  # --- IAM: manage the deployer role itself + synctix-prefixed roles ---
  statement {
    sid    = "IamRoleManagement"
    effect = "Allow"
    actions = [
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:GetRole",
      "iam:UpdateRole",
      "iam:UpdateRoleDescription",
      "iam:UpdateAssumeRolePolicy",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:ListRoleTags",
      "iam:PutRolePolicy",
      "iam:GetRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:ListRolePolicies",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:ListAttachedRolePolicies",
      "iam:PassRole",
    ]
    resources = local.managed_role_arns
  }

  # iam:ListRoles is unscoped (no resource-level support). Read-only.
  statement {
    sid       = "IamRoleListing"
    effect    = "Allow"
    actions   = ["iam:ListRoles"]
    resources = ["*"]
  }

  # --- IAM: manage the GitHub OIDC provider only ---
  statement {
    sid    = "IamOidcProvider"
    effect = "Allow"
    actions = [
      "iam:CreateOpenIDConnectProvider",
      "iam:DeleteOpenIDConnectProvider",
      "iam:GetOpenIDConnectProvider",
      "iam:UpdateOpenIDConnectProviderThumbprint",
      "iam:AddClientIDToOpenIDConnectProvider",
      "iam:RemoveClientIDFromOpenIDConnectProvider",
      "iam:TagOpenIDConnectProvider",
      "iam:UntagOpenIDConnectProvider",
      "iam:ListOpenIDConnectProviderTags",
    ]
    resources = [local.github_oidc_provider_arn]
  }

  statement {
    sid       = "IamOidcListing"
    effect    = "Allow"
    actions   = ["iam:ListOpenIDConnectProviders"]
    resources = ["*"]
  }

  # --- STS: identity verification (used by configure-aws-credentials and
  #     the `aws sts get-caller-identity` step in the workflow). ---
  statement {
    sid       = "StsIdentity"
    effect    = "Allow"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "deployer_permissions" {
  name   = "synctix-deployer-permissions"
  role   = aws_iam_role.github_actions_deployer.name
  policy = data.aws_iam_policy_document.deployer_permissions.json
}

# TODO(devsecops): attach an IAM permissions boundary to this role so that
# any role it creates is capped at the same surface area. Closes the
# self-management privilege-escalation path.

# ----------------------------------------------------------------------------
# Outputs
# ----------------------------------------------------------------------------

output "github_oidc_provider_arn" {
  description = "ARN of the GitHub OIDC identity provider."
  value       = aws_iam_openid_connect_provider.github.arn
}

output "github_actions_role_arn" {
  description = "ARN of the deployer role. Set this as the AWS_DEPLOYER_ROLE_ARN repository variable in GitHub."
  value       = aws_iam_role.github_actions_deployer.arn
}

output "github_actions_role_name" {
  description = "Name of the deployer role."
  value       = aws_iam_role.github_actions_deployer.name
}

output "allowed_subject_claims" {
  description = "`sub` claim patterns currently authorized to assume the role."
  value       = local.effective_subs
}
