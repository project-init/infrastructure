resource "aws_iam_role" "service" {
  name               = "${var.service_name}-${var.worker_name}-execution-task-role"
  assume_role_policy = data.aws_iam_policy_document.assume_role_policy.json
  tags = {
    Name        = "${var.service_name}-${var.worker_name}-iam-role"
    Environment = var.environment
  }
}

data "aws_iam_policy_document" "assume_role_policy" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

// The channels ECS Exec opens into the task. Starting a session is the caller's permission, not the task's.
data "aws_iam_policy_document" "ecs_exec_policy" {
  version = "2012-10-17"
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
}

resource "aws_iam_policy" "ecs_exec_policy" {
  // Two workers, or a worker and an api-service, can share a service_name, so the policy names the worker.
  name   = "${var.service_name}-${var.worker_name}-ecs-exec-policy"
  policy = data.aws_iam_policy_document.ecs_exec_policy.json

  // A renamed policy replaces the old one; creating it first keeps the role's exec permissions throughout.
  lifecycle {
    create_before_destroy = true
  }
}

// The role is also the execution role, which pulls the image and writes the container's logs.
resource "aws_iam_role_policy_attachment" "service_policy" {
  role       = aws_iam_role.service.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"

  // A new policy replaces the attachment; attaching it first keeps the role able to start tasks throughout.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_iam_role_policy_attachment" "ecs_exec_policy" {
  role       = aws_iam_role.service.name
  policy_arn = aws_iam_policy.ecs_exec_policy.arn
}

resource "aws_iam_role_policy" "service" {
  for_each = var.iam_policies

  name   = each.key
  role   = aws_iam_role.service.name
  policy = each.value
}
