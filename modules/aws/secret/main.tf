data "aws_caller_identity" "current" {}

resource "aws_secretsmanager_secret" "secret" {
  name                    = "${var.secret_name}-${var.environment}"
  description             = "Secret for ${var.secret_name} application in ${var.environment}."
  recovery_window_in_days = var.recovery_window_in_days
  kms_key_id              = aws_kms_key.secret.arn
}

data "aws_iam_policy_document" "api_secret_policy" {
  version = "2012-10-17"
  statement {
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
    ]
    resources = [
      aws_secretsmanager_secret.secret.arn
    ]
  }

  statement {
    effect = "Allow"
    actions = [
      "kms:Decrypt",
    ]
    resources = [
      aws_kms_key.secret.arn
    ]
  }
}

resource "aws_iam_policy" "api_secret_policy" {
  name   = "${var.secret_name}-${var.environment}-readonly-policy"
  policy = data.aws_iam_policy_document.api_secret_policy.json
}

resource "aws_secretsmanager_secret_version" "secret" {
  secret_id     = aws_secretsmanager_secret.secret.id
  secret_string = jsonencode(var.secret_map)
}

resource "aws_kms_key" "secret" {
  description = "KMS Key for ${var.secret_name} in ${var.environment}"
  policy      = data.aws_iam_policy_document.secret.json
}

data "aws_iam_policy_document" "secret" {
  statement {
    sid    = "Enable IAM User Permissions"
    effect = "Allow"

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }

    actions = [
      "kms:*"
    ]

    resources = [
      "*"
    ]
  }
}
