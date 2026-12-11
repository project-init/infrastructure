resource "aws_appautoscaling_target" "service" {
  max_capacity       = var.max_capacity
  min_capacity       = var.min_capacity
  resource_id        = "service/${var.ecs_cluster_name}/${aws_ecs_service.worker.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

locals {
  // A service that scales on its queue takes no CPU or memory target tracking: a service with no tasks publishes no
  // utilization to wake it, and a worker waiting on I/O reads as idle and would be scaled in mid-job.
  scale_on_utilization = var.sqs_scaling == null
  scale_on_queue       = !local.scale_on_utilization
}

resource "aws_appautoscaling_policy" "ecs_policy_memory" {
  count = local.scale_on_utilization ? 1 : 0

  name               = "${var.service_name}-${var.environment}-${var.worker_name}-memory-autoscaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.service.resource_id
  scalable_dimension = aws_appautoscaling_target.service.scalable_dimension
  service_namespace  = aws_appautoscaling_target.service.service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageMemoryUtilization"
    }

    target_value = 80
  }
}

moved {
  from = aws_appautoscaling_policy.ecs_policy_memory
  to   = aws_appautoscaling_policy.ecs_policy_memory[0]
}

resource "aws_appautoscaling_policy" "ecs_policy_cpu" {
  count = local.scale_on_utilization ? 1 : 0

  name               = "${var.service_name}-${var.environment}-${var.worker_name}-cpu-autoscaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.service.resource_id
  scalable_dimension = aws_appautoscaling_target.service.scalable_dimension
  service_namespace  = aws_appautoscaling_target.service.service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }

    target_value = 80
  }
}

moved {
  from = aws_appautoscaling_policy.ecs_policy_cpu
  to   = aws_appautoscaling_policy.ecs_policy_cpu[0]
}

########################################################################################################################
### Scaling on an SQS queue
########################################################################################################################

locals {
  // With a scale_out_threshold above 1, a service at zero tasks would never start one for a smaller backlog, so a
  // separate wake alarm starts the first task for any visible message. A service that never drops below one task
  // needs no wake.
  wake_from_zero = local.scale_on_queue && var.min_capacity == 0 && try(var.sqs_scaling.scale_out_threshold > 1, false)
}

// Adds scale_out_step tasks, up to max_capacity, once the queue's backlog stays at or above scale_out_threshold for
// scale_out_minutes. The alarm keeps invoking the policy each minute it stays in alarm, so the cooldown leaves time for
// the last tasks to start, and on EC2 for their instances.
resource "aws_appautoscaling_policy" "sqs_scale_out" {
  count = local.scale_on_queue ? 1 : 0

  name               = "${var.service_name}-${var.environment}-${var.worker_name}-sqs-scale-out"
  policy_type        = "StepScaling"
  resource_id        = aws_appautoscaling_target.service.resource_id
  scalable_dimension = aws_appautoscaling_target.service.scalable_dimension
  service_namespace  = aws_appautoscaling_target.service.service_namespace

  step_scaling_policy_configuration {
    adjustment_type         = "ChangeInCapacity"
    cooldown                = var.sqs_scaling.cooldown
    metric_aggregation_type = "Maximum"

    step_adjustment {
      metric_interval_lower_bound = 0
      scaling_adjustment          = var.sqs_scaling.scale_out_step
    }
  }

  lifecycle {
    precondition {
      condition     = var.max_capacity >= 1
      error_message = "sqs_scaling needs a max_capacity of at least 1, or the service can never start a task."
    }
  }
}

// Sets the service to min_capacity once the queue has held no message, visible, in flight, or delayed, for the whole
// idle window. A worker that is handling a message keeps it in flight, so this fires only when every task is idle and
// never stops one mid-job. The cooldown keeps it from firing again right after a scale-in, while the queue's metrics
// may still lag a message that just arrived.
resource "aws_appautoscaling_policy" "sqs_scale_in" {
  count = local.scale_on_queue ? 1 : 0

  name               = "${var.service_name}-${var.environment}-${var.worker_name}-sqs-scale-in"
  policy_type        = "StepScaling"
  resource_id        = aws_appautoscaling_target.service.resource_id
  scalable_dimension = aws_appautoscaling_target.service.scalable_dimension
  service_namespace  = aws_appautoscaling_target.service.service_namespace

  step_scaling_policy_configuration {
    adjustment_type         = "ExactCapacity"
    cooldown                = var.sqs_scaling.cooldown
    metric_aggregation_type = "Maximum"

    step_adjustment {
      metric_interval_upper_bound = 0
      scaling_adjustment          = var.min_capacity
    }
  }
}

// SQS publishes its metrics each minute while the queue is active. A queue idle for six hours stops publishing, so
// both alarms treat missing data as not breaching: a quiet queue changes nothing, and its metrics can take up to 15
// minutes to resume once a message arrives.
resource "aws_cloudwatch_metric_alarm" "sqs_scale_out" {
  count = local.scale_on_queue ? 1 : 0

  alarm_name          = "${var.service_name}-${var.environment}-${var.worker_name}-sqs-scale-out"
  alarm_description   = "${var.sqs_scaling.queue_name} has held at least ${var.sqs_scaling.scale_out_threshold} visible messages for ${var.sqs_scaling.scale_out_minutes} minutes; add ${var.worker_name} tasks."
  namespace           = "AWS/SQS"
  metric_name         = "ApproximateNumberOfMessagesVisible"
  dimensions          = { QueueName = var.sqs_scaling.queue_name }
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = var.sqs_scaling.scale_out_minutes
  datapoints_to_alarm = var.sqs_scaling.scale_out_minutes
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = var.sqs_scaling.scale_out_threshold
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_appautoscaling_policy.sqs_scale_out[0].arn]
}

// Starts the first task when the service has none and a message is waiting. ECS publishes a service's CPUUtilization
// only while it runs tasks, so a minute with no sample means no task is running. Once one starts, its samples clear the
// alarm, and the threshold alarm alone adds more.
resource "aws_appautoscaling_policy" "sqs_wake" {
  count = local.wake_from_zero ? 1 : 0

  name               = "${var.service_name}-${var.environment}-${var.worker_name}-sqs-wake"
  policy_type        = "StepScaling"
  resource_id        = aws_appautoscaling_target.service.resource_id
  scalable_dimension = aws_appautoscaling_target.service.scalable_dimension
  service_namespace  = aws_appautoscaling_target.service.service_namespace

  step_scaling_policy_configuration {
    adjustment_type         = "ChangeInCapacity"
    cooldown                = var.sqs_scaling.cooldown
    metric_aggregation_type = "Maximum"

    step_adjustment {
      metric_interval_lower_bound = 0
      scaling_adjustment          = 1
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "sqs_wake" {
  count = local.wake_from_zero ? 1 : 0

  alarm_name          = "${var.service_name}-${var.environment}-${var.worker_name}-sqs-wake"
  alarm_description   = "A message is waiting on ${var.sqs_scaling.queue_name} and ${var.worker_name} runs no task; start one."
  evaluation_periods  = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  threshold           = 1
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_appautoscaling_policy.sqs_wake[0].arn]

  metric_query {
    id          = "waiting_with_no_task"
    expression  = "IF(visible >= 1 AND FILL(running, 0) == 0, 1, 0)"
    label       = "Messages waiting with no running task"
    return_data = true
  }

  metric_query {
    id = "visible"

    metric {
      namespace   = "AWS/SQS"
      metric_name = "ApproximateNumberOfMessagesVisible"
      dimensions  = { QueueName = var.sqs_scaling.queue_name }
      stat        = "Maximum"
      period      = 60
    }
  }

  metric_query {
    id = "running"

    metric {
      namespace   = "AWS/ECS"
      metric_name = "CPUUtilization"
      dimensions  = { ClusterName = var.ecs_cluster_name, ServiceName = aws_ecs_service.worker.name }
      stat        = "SampleCount"
      period      = 60
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "sqs_scale_in" {
  count = local.scale_on_queue ? 1 : 0

  alarm_name          = "${var.service_name}-${var.environment}-${var.worker_name}-sqs-scale-in"
  alarm_description   = "${var.sqs_scaling.queue_name} has been empty for ${var.sqs_scaling.idle_minutes} minutes; scale ${var.worker_name} in."
  evaluation_periods  = var.sqs_scaling.idle_minutes
  datapoints_to_alarm = var.sqs_scaling.idle_minutes
  comparison_operator = "LessThanOrEqualToThreshold"
  threshold           = 0
  treat_missing_data  = "notBreaching"
  alarm_actions       = [aws_appautoscaling_policy.sqs_scale_in[0].arn]

  metric_query {
    id          = "messages"
    expression  = "visible + in_flight + delayed"
    label       = "Messages visible, in flight, or delayed"
    return_data = true
  }

  dynamic "metric_query" {
    for_each = {
      visible   = "ApproximateNumberOfMessagesVisible"
      in_flight = "ApproximateNumberOfMessagesNotVisible"
      delayed   = "ApproximateNumberOfMessagesDelayed"
    }

    content {
      id = metric_query.key

      metric {
        namespace   = "AWS/SQS"
        metric_name = metric_query.value
        dimensions  = { QueueName = var.sqs_scaling.queue_name }
        stat        = "Maximum"
        period      = 60
      }
    }
  }
}
