output "key_id" {
  description = "The globally unique identifier of the KMS ledger key."
  value       = aws_kms_key.ledger.key_id
}

output "key_arn" {
  description = "ARN of the KMS ledger key. Reference this from the deploy-marker and chain-validator IAM policies."
  value       = aws_kms_key.ledger.arn
}

output "alias_name" {
  description = "Alias name pointing at the ledger key (e.g. alias/synctix-merkle-key)."
  value       = aws_kms_alias.ledger.name
}

output "alias_arn" {
  description = "ARN of the alias resource."
  value       = aws_kms_alias.ledger.arn
}

output "key_spec" {
  description = "The asymmetric key spec in use (ECC_ED25519)."
  value       = aws_kms_key.ledger.customer_master_key_spec
}

output "key_usage" {
  description = "The cryptographic operation the key supports (SIGN_VERIFY)."
  value       = aws_kms_key.ledger.key_usage
}
