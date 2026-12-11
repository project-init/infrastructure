# The ECS console's "Scheduled tasks" tab only lists EventBridge rules (default event bus) that target the cluster.
# EventBridge Scheduler schedules live outside ECS and never appear there, so the cron is modeled as a rule + target.
locals {
  schedule_name = "${var.service_name}-${var.environment}-cron-${var.cron_name}"
}

resource "aws_cloudwatch_event_rule" "cron" {
  name                = local.schedule_name
  description         = "Runs the ${var.cron_name} cron for ${var.service_name} in ${var.environment}."
  schedule_expression = var.schedule_expression
  state               = var.schedule_enabled ? "ENABLED" : "DISABLED"

  tags = {
    Name        = local.schedule_name
    Environment = var.environment
  }
}

resource "aws_cloudwatch_event_target" "cron" {
  rule      = aws_cloudwatch_event_rule.cron.name
  target_id = "${var.cron_name}-ecs-task"
  arn       = var.ecs_cluster_arn
  role_arn  = aws_iam_role.events.arn

  ecs_target {
    task_count = 1
    # Pinned to the exact revision Terraform manages; a new revision updates the target on apply.
    task_definition_arn    = aws_ecs_task_definition.cron.arn
    launch_type            = length(var.capacity_providers) > 0 ? null : var.use_ec2 ? "EC2" : "FARGATE"
    enable_execute_command = true

    network_configuration {
      assign_public_ip = false
      security_groups  = [aws_security_group.cron.id]
      subnets          = var.subnets
    }

    dynamic "capacity_provider_strategy" {
      for_each = var.capacity_providers
      content {
        capacity_provider = capacity_provider_strategy.value.capacity_provider
        base              = capacity_provider_strategy.value.base
        weight            = capacity_provider_strategy.value.weight
      }
    }
  }

  dead_letter_config {
    arn = aws_sqs_queue.deadletter_queue.arn
  }

  retry_policy {
    maximum_event_age_in_seconds = 300
    maximum_retry_attempts       = 10
  }

  # The role must hold its permissions before the next scheduled run uses it.
  depends_on = [aws_iam_role_policy.events]
}
