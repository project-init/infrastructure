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
# An API run beside the module keeps its own secret; the module creates none for it.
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
