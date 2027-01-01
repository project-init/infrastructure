# SAL's secrets, one per kind of credential, each named sal-<kind>-<environment>. Each holds top-level keys named for
# the environment variables ECS sets from them in the tasks that get them (locals.tf, task_secrets): no task reads
# Secrets Manager itself. The keys are written once with empty values, so the console shows what each secret needs and
# no value lands in Terraform state: salctl setup fills them. ECS refuses to start a task whose secret lacks a key it
# names, so never delete a key; a task whose value is still empty fails at startup naming it.
#
# - jira: the Jira site and the credentials SAL uses there.
# - license: SAL's license.
# - github-app: the GitHub App's ID and private key.
# - models: the model providers' keys (gommon's configs.Agents). Only the agent worker gets it.
#
# An API run beside the module keeps its own secret; the module creates none for it. The issues token, at the end, is no
# credential anyone fills, so it is not one of these.
locals {
  secret_keys = merge({
    jira       = ["JIRA_BASE_URL", "JIRA_EMAIL", "JIRA_API_KEY"]
    license    = ["LICENSE"]
    github-app = ["GITHUB_APP_ID", "GITHUB_APP_PRIVATE_KEY"]
    models = [
      "ANTHROPIC_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "XAI_API_KEY", "DEEPSEEK_API_KEY", "OPENROUTER_API_KEY",
      "AWS_BEARER_TOKEN_BEDROCK", "BEDROCK_REGION",
    ]
  })
}

module "secret" {
  source   = "project-init/secret/aws"
  version  = "v0.3.0"
  for_each = local.secret_keys

  environment = var.environment
  secret_name = "sal-${each.key}"

  secret_map = {}
}

# Written once: the version number never changes, so a later apply leaves the secret, and every value a person filled,
# alone. It must follow the module's empty version, or that one would become the current one.
resource "aws_secretsmanager_secret_version" "keys" {
  for_each = local.secret_keys

  secret_id = module.secret[each.key].secret_id
  secret_string_wo = jsonencode({
    for key in each.value : key => ""
  })
  secret_string_wo_version = 1

  depends_on = [module.secret]
}

# The GitHub tokens the refresh-issues-token cron job (cron.tf) stores for the API, with a GitHub project only. The job
# alone writes it and the API alone reads it (iam.tf). Terraform sets no value, not even a first one: the job adds 72
# versions a day, so Secrets Manager would soon remove Terraform's, and the next apply would put it back over the live
# tokens.
resource "aws_secretsmanager_secret" "issues_token" {
  count = local.github_enabled ? 1 : 0

  name        = "sal-issues-token-${var.environment}"
  description = "GitHub tokens that reach only the issues of SAL's issues repositories. The refresh-issues-token cron job replaces them every 20 minutes; do not edit."
  kms_key_id  = aws_kms_key.issues_token[0].arn

  # Deleted at once: its tokens last an hour, and a secret kept for recovery would hold the name when a GitHub project
  # is added back.
  recovery_window_in_days = 0
}

# The key has AWS's default policy, so IAM policies decide who uses it, as for the other secrets' keys.
resource "aws_kms_key" "issues_token" {
  count = local.github_enabled ? 1 : 0

  description = "KMS Key for sal-issues-token in ${var.environment}"
}
