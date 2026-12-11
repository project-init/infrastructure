################################################################################
# Secret
################################################################################

output "secret_arn" {
  description = "The ARN of the secret"
  value       = aws_secretsmanager_secret.secret.arn
}

output "secret_id" {
  description = "The ID of the secret"
  value       = aws_secretsmanager_secret.secret.id
}

output "secret_name" {
  description = "The name of the secret"
  value       = aws_secretsmanager_secret.secret.name
}

output "secret_policy_arn" {
  description = "The readonly policy for the secret."
  value       = aws_iam_policy.api_secret_policy.arn
}

output "kms_key_arn" {
  description = "The ARN of the KMS key that encrypts the secret."
  value       = aws_kms_key.secret.arn
}
