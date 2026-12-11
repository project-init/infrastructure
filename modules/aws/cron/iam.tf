resource "aws_iam_role" "cron" {
  name               = "${var.service_name}-${var.cron_name}-execution-task-role"
  assume_role_policy = data.aws_iam_policy_document.assume_role_policy.json
  tags = {
    Name        = "${var.service_name}-${var.cron_name}-iam-role"
    Environment = var.environment
  }
}

data "aws_iam_policy_document" "assume_role_policy" {
  statement {
    actions = ["sts:AssumeRole"]
    effect  = "Allow"

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "policy" {
  version = "2012-10-17"
  # The channels ECS Exec opens into the task. Starting a session is the caller's permission, not the task's.
  statement {
    effect = "Allow"
    actions = [
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel"
    ]
    resources = [
      "*"
    ]
  }

  # Read access to exactly the secrets injected into the container via var.secrets
  dynamic "statement" {
    for_each = length(local.secretsmanager_arns) > 0 ? [1] : []
    content {
      sid       = "ReadInjectedSecretsManagerSecrets"
      effect    = "Allow"
      actions   = ["secretsmanager:GetSecretValue"]
      resources = local.secretsmanager_arns
    }
  }

  dynamic "statement" {
    for_each = length(local.ssm_parameter_arns) > 0 ? [1] : []
    content {
      sid       = "ReadInjectedSSMParameters"
      effect    = "Allow"
      actions   = ["ssm:GetParameters"]
      resources = local.ssm_parameter_arns
    }
  }
}

resource "aws_iam_policy" "policy" {
  name   = "${var.service_name}-cron-${var.cron_name}-policy"
  policy = data.aws_iam_policy_document.policy.json
}

# The role is also the execution role, which pulls the image and writes the container's logs.
resource "aws_iam_role_policy_attachment" "service_policy_ecs" {
  role       = aws_iam_role.cron.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"

  # A new policy replaces the attachment; attaching it first keeps the role able to start tasks throughout.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_iam_role_policy_attachment" "policy" {
  role       = aws_iam_role.cron.name
  policy_arn = aws_iam_policy.policy.arn
}

# EventBridge starts the cron with its own role, so the task's role can't start tasks.
resource "aws_iam_role" "events" {
  name               = "${var.service_name}-${var.cron_name}-events-role"
  assume_role_policy = data.aws_iam_policy_document.events_assume_role_policy.json
  tags = {
    Name        = "${var.service_name}-${var.cron_name}-events-role"
    Environment = var.environment
  }
}

data "aws_iam_policy_document" "events_assume_role_policy" {
  statement {
    actions = ["sts:AssumeRole"]
    effect  = "Allow"

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

data "aws_iam_policy_document" "events" {
  version = "2012-10-17"

  statement {
    sid       = "RunTheCronTask"
    effect    = "Allow"
    actions   = ["ecs:RunTask"]
    resources = ["${aws_ecs_task_definition.cron.arn_without_revision}:*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [var.ecs_cluster_arn]
    }
  }

  statement {
    sid       = "PassTheCronTaskRole"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.cron.arn]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "events" {
  name   = "${var.service_name}-${var.cron_name}-events-policy"
  role   = aws_iam_role.events.name
  policy = data.aws_iam_policy_document.events.json
}
