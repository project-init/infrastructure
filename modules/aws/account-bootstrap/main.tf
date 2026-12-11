# S3 State Bucket

resource "random_uuid" "tofu_state_suffix" {}

locals {
  default_bucket_name = "${var.aws_account_short_name}-tofu-state-${random_uuid.tofu_state_suffix.result}"
  bucket_name         = var.state_bucket_name_override == "" ? local.default_bucket_name : var.state_bucket_name_override
}

resource "aws_s3_bucket" "tofu_state" {
  bucket = local.bucket_name
}

resource "aws_s3_bucket_public_access_block" "tofu_state" {
  bucket = aws_s3_bucket.tofu_state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "tofu_state" {
  bucket = aws_s3_bucket.tofu_state.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Github OIDC

resource "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"

  client_id_list = ["sts.amazonaws.com"]

  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"] # GitHub's OIDC thumbprint
}