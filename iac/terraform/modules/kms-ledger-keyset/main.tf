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

locals {
  account_root_arn = "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"

  key_administrators = length(var.key_administrators_arns) > 0 ? var.key_administrators_arns : [local.account_root_arn]

  base_tags = {
    "synctix:component" = "ledger"
    "synctix:purpose"   = "merkle-chain-signing"
    "synctix:algorithm" = "ECC_ED25519"
    "ManagedBy"         = "terraform"
  }

  rotation_tag = var.enable_key_rotation_reminder_tag ? {
    "synctix:rotation-policy" = "manual-asymmetric"
  } : {}

  merged_tags = merge(local.base_tags, local.rotation_tag, var.tags)
}

data "aws_iam_policy_document" "ledger_key" {
  statement {
    sid    = "EnableKeyAdministration"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = local.key_administrators
    }

    actions = [
      "kms:Create*",
      "kms:Describe*",
      "kms:Enable*",
      "kms:List*",
      "kms:Put*",
      "kms:Update*",
      "kms:Revoke*",
      "kms:Disable*",
      "kms:Get*",
      "kms:Delete*",
      "kms:TagResource",
      "kms:UntagResource",
      "kms:ScheduleKeyDeletion",
      "kms:CancelKeyDeletion",
    ]

    resources = ["*"]
  }

  statement {
    sid    = "AllowDeployMarkerSign"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = [var.deploy_marker_role_arn]
    }

    actions = [
      "kms:Sign",
      "kms:GetPublicKey",
      "kms:DescribeKey",
    ]

    resources = ["*"]
  }

  statement {
    sid    = "AllowChainValidatorVerify"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = [var.chain_validator_role_arn]
    }

    actions = [
      "kms:Verify",
      "kms:GetPublicKey",
      "kms:DescribeKey",
    ]

    resources = ["*"]
  }
}

resource "aws_kms_key" "ledger" {
  description              = "SyncTix Merkle ledger signing key (Ed25519). Used by deploy-marker to sign and chain-validator to verify."
  key_usage                = "SIGN_VERIFY"
  customer_master_key_spec = "ECC_ED25519"
  deletion_window_in_days  = var.deletion_window_in_days
  policy                   = data.aws_iam_policy_document.ledger_key.json
  enable_key_rotation      = false

  tags = local.merged_tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_kms_alias" "ledger" {
  name          = var.alias_name
  target_key_id = aws_kms_key.ledger.key_id
}
