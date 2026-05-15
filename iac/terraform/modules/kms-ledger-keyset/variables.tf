variable "alias_name" {
  description = "Alias name for the KMS key. Must start with 'alias/'."
  type        = string
  default     = "alias/synctix-merkle-key"

  validation {
    condition     = startswith(var.alias_name, "alias/")
    error_message = "The alias_name must start with 'alias/'."
  }
}

variable "deploy_marker_role_arn" {
  description = "ARN of the IAM role used by the deploy-marker service. Granted kms:Sign on the ledger key."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:role/.+$", var.deploy_marker_role_arn))
    error_message = "deploy_marker_role_arn must be a valid IAM role ARN."
  }
}

variable "chain_validator_role_arn" {
  description = "ARN of the IAM role used by the chain-validator service. Granted kms:Verify on the ledger key."
  type        = string

  validation {
    condition     = can(regex("^arn:aws[a-zA-Z-]*:iam::[0-9]{12}:role/.+$", var.chain_validator_role_arn))
    error_message = "chain_validator_role_arn must be a valid IAM role ARN."
  }
}

variable "key_administrators_arns" {
  description = "List of IAM principal ARNs that can administer the KMS key (manage policy, schedule deletion, etc). Defaults to the account root."
  type        = list(string)
  default     = []
}

variable "deletion_window_in_days" {
  description = "Number of days to wait before deleting the key when scheduled for deletion (7-30)."
  type        = number
  default     = 30

  validation {
    condition     = var.deletion_window_in_days >= 7 && var.deletion_window_in_days <= 30
    error_message = "deletion_window_in_days must be between 7 and 30."
  }
}

variable "enable_key_rotation_reminder_tag" {
  description = "Whether to tag the key with a manual-rotation reminder. Asymmetric KMS keys do not support automatic rotation."
  type        = bool
  default     = true
}

variable "tags" {
  description = "Additional tags applied to all resources created by this module."
  type        = map(string)
  default     = {}
}
