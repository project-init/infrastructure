# Amazon Bedrock as an IAM role. When a model in var.models is amazon-bedrock's and var.bedrock.auth is role, the module
# creates one role for the deployment, sal-<environment>-bedrock, that every project's agent worker can assume. The
# worker assumes it before each agent run and writes the session where Pi signs its Bedrock calls with it, so no
# long-lived Bedrock key is stored anywhere. The agent can read the session as it could a key, so the role may only call
# the models var.models names, and the session expires with the run. With auth key, the worker uses
# AWS_BEARER_TOKEN_BEDROCK and BEDROCK_REGION from the models secret instead, and the module creates no role.
locals {
  # The Bedrock model IDs var.models names, as Bedrock names them: a foundation model, such as
  # anthropic.claude-sonnet-5-5, or an inference profile, which adds a geography, such as us.anthropic.claude-sonnet-5-5.
  bedrock_model_ids = distinct([
    for model in values(var.models) : trimprefix(model, "amazon-bedrock/") if startswith(model, "amazon-bedrock/")
  ])

  bedrock_role_enabled = var.bedrock.auth == "role" && length(local.bedrock_model_ids) > 0
  bedrock_region       = coalesce(var.bedrock.region, data.aws_region.current.region)

  # Built from the name, not read from the role, so the agent worker's environment does not depend on a role whose trust
  # names the agent worker's own role, as the agent role's is (locals.tf, agent_run_roles).
  bedrock_role_name = "sal-${var.environment}-bedrock"
  bedrock_role_arn  = "${local.role_arn_prefix}${local.bedrock_role_name}"

  # Each model ID's foundation model. A foundation model's ID has two dot-separated parts, its provider's and its own,
  # and an inference profile's adds its geography in front.
  bedrock_models = {
    for id in local.bedrock_model_ids : id => {
      profile    = length(split(".", id)) > 2
      foundation = join(".", slice(split(".", id), length(split(".", id)) > 2 ? 1 : 0, length(split(".", id))))
    }
  }

  # What the role may invoke. A call through an inference profile is authorized against the profile, in the region
  # Bedrock is called in, and against its foundation model in every region the profile routes to, which a global profile
  # names with no region at all.
  bedrock_resource_arns = distinct(flatten([
    for id, model in local.bedrock_models : model.profile ? [
      "arn:${local.partition}:bedrock:${local.bedrock_region}:${data.aws_caller_identity.current.account_id}:inference-profile/${id}",
      "arn:${local.partition}:bedrock:*::foundation-model/${model.foundation}",
      "arn:${local.partition}:bedrock:::foundation-model/${model.foundation}",
      ] : [
      "arn:${local.partition}:bedrock:${local.bedrock_region}::foundation-model/${id}",
    ]
  ]))

  # AGENT_BEDROCK_ROLE_ARN and BEDROCK_REGION for the agent worker, which then calls Bedrock as the role. Empty with no
  # role, so the worker reads BEDROCK_REGION from the models secret.
  bedrock_env = local.bedrock_role_enabled ? {
    AGENT_BEDROCK_ROLE_ARN = local.bedrock_role_arn
    BEDROCK_REGION         = local.bedrock_region
  } : {}

  # The models secret's Bedrock keys, which the agent worker does not get when it calls Bedrock as the role: BEDROCK_REGION
  # comes from bedrock_env, and a key beside the role stops the worker at startup. The secret keeps both keys, since ECS
  # refuses a task whose secret lacks a key it names (secret.tf).
  bedrock_secret_keys = local.bedrock_role_enabled ? ["AWS_BEARER_TOKEN_BEDROCK", "BEDROCK_REGION"] : []
}

data "aws_iam_policy_document" "bedrock_trust" {
  count = local.bedrock_role_enabled ? 1 : 0

  statement {
    sid     = "AgentWorkersAssume"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [for worker in values(module.agent_worker) : worker.service_iam_role_arn]
    }
  }
}

# A session assumed with a task role's credentials lasts at most an hour, which the default max_session_duration
# matches; a run's session lasts its time limit plus five minutes.
resource "aws_iam_role" "bedrock" {
  count = local.bedrock_role_enabled ? 1 : 0

  name               = local.bedrock_role_name
  description        = "What SAL's agent runs call Amazon Bedrock as: invoking the models the sal module's models variable names, and nothing else."
  assume_role_policy = data.aws_iam_policy_document.bedrock_trust[0].json
}

# Pi streams its calls through ConverseStream, which InvokeModelWithResponseStream authorizes; InvokeModel covers Converse.
data "aws_iam_policy_document" "bedrock_invoke" {
  count = local.bedrock_role_enabled ? 1 : 0

  statement {
    sid       = "InvokeModels"
    effect    = "Allow"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = local.bedrock_resource_arns
  }
}

resource "aws_iam_role_policy" "bedrock_invoke" {
  count = local.bedrock_role_enabled ? 1 : 0

  name   = "invoke-models"
  role   = aws_iam_role.bedrock[0].name
  policy = data.aws_iam_policy_document.bedrock_invoke[0].json
}

# Every agent worker assumes the Bedrock role, and no other but its own project's agent role (iam.tf).
data "aws_iam_policy_document" "assume_bedrock" {
  count = local.bedrock_role_enabled ? 1 : 0

  statement {
    sid       = "AssumeBedrock"
    effect    = "Allow"
    actions   = ["sts:AssumeRole"]
    resources = [local.bedrock_role_arn]
  }
}
