mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = <<-JSON
          {
            "Version": "2012-10-17",
            "Statement": [{
              "Effect": "Allow",
              "Action": "sts:AssumeRole",
              "Principal": {
                "Service": "ecs-tasks.amazonaws.com"
              }
            }]
          }
        JSON
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_data "aws_ecs_task_definition" {
    defaults = {
      revision = 1
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/test-worker"
    }
  }

  mock_resource "aws_iam_policy" {
    defaults = {
      arn = "arn:aws:iam::123456789012:policy/test-worker"
    }
  }

  mock_resource "aws_kms_key" {
    defaults = {
      arn = "arn:aws:kms:us-east-1:123456789012:key/12345678-1234-1234-1234-123456789012"
    }
  }

  mock_resource "aws_appautoscaling_policy" {
    defaults = {
      arn = "arn:aws:autoscaling:us-east-1:123456789012:scalingPolicy:test"
    }
  }
}

variables {
  environment      = "test"
  ecs_cluster_arn  = "arn:aws:ecs:us-east-1:123456789012:cluster/test"
  ecs_cluster_name = "test"
  worker_name      = "worker"
  service_name     = "service"
  subnets          = ["subnet-12345678"]
  security_groups  = []
  image            = "example/worker:test"
  vpc_id           = "vpc-12345678"
  max_capacity     = 1
}

run "default_scales_on_cpu_and_memory" {
  command = plan

  assert {
    condition     = length(aws_appautoscaling_policy.ecs_policy_cpu) == 1 && length(aws_appautoscaling_policy.ecs_policy_memory) == 1
    error_message = "Without sqs_scaling the service must keep its CPU and memory target tracking."
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.sqs_scale_out) == 0 && length(aws_cloudwatch_metric_alarm.sqs_scale_in) == 0
    error_message = "Without sqs_scaling the module must create no queue alarms."
  }
}

run "scales_on_the_queue" {
  command = apply

  variables {
    sqs_scaling = { queue_name = "service-worker-test" }
  }

  assert {
    condition     = length(aws_appautoscaling_policy.ecs_policy_cpu) == 0 && length(aws_appautoscaling_policy.ecs_policy_memory) == 0
    error_message = "With sqs_scaling the service must drop CPU and memory target tracking."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.sqs_scale_out[0].dimensions.QueueName == "service-worker-test" && aws_cloudwatch_metric_alarm.sqs_scale_out[0].metric_name == "ApproximateNumberOfMessagesVisible"
    error_message = "The scale-out alarm must watch the queue's visible messages."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.sqs_scale_in[0].evaluation_periods == 15 && aws_cloudwatch_metric_alarm.sqs_scale_in[0].datapoints_to_alarm == 15
    error_message = "The scale-in alarm must wait the default 15 idle minutes."
  }

  assert {
    condition = toset([
      for query in aws_cloudwatch_metric_alarm.sqs_scale_in[0].metric_query : query.metric[0].metric_name if length(query.metric) > 0
    ]) == toset(["ApproximateNumberOfMessagesVisible", "ApproximateNumberOfMessagesNotVisible", "ApproximateNumberOfMessagesDelayed"])
    error_message = "The scale-in alarm must count visible, in-flight, and delayed messages, so it never scales in a busy worker."
  }

  assert {
    condition = (
      aws_appautoscaling_policy.sqs_scale_in[0].step_scaling_policy_configuration[0].adjustment_type == "ExactCapacity" &&
      [for step in aws_appautoscaling_policy.sqs_scale_in[0].step_scaling_policy_configuration[0].step_adjustment : step.scaling_adjustment] == [0]
    )
    error_message = "The scale-in policy must set the service to min_capacity."
  }
}

run "wakes_on_one_message_without_a_separate_wake_alarm" {
  command = plan

  variables {
    sqs_scaling = { queue_name = "service-worker-test" }
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.sqs_scale_out[0].threshold == 1 && aws_cloudwatch_metric_alarm.sqs_scale_out[0].evaluation_periods == 1
    error_message = "By default one visible message for one minute must add a task."
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.sqs_wake) == 0
    error_message = "At a threshold of 1 the scale-out alarm already starts the first task, so no wake alarm is needed."
  }
}

run "scales_from_one_to_n_on_a_sustained_backlog" {
  command = plan

  variables {
    min_capacity = 1
    max_capacity = 5
    sqs_scaling = {
      queue_name          = "service-worker-test"
      scale_out_threshold = 50
      scale_out_minutes   = 5
      scale_out_step      = 2
    }
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.sqs_scale_out[0].threshold == 50 && aws_cloudwatch_metric_alarm.sqs_scale_out[0].evaluation_periods == 5 && aws_cloudwatch_metric_alarm.sqs_scale_out[0].datapoints_to_alarm == 5
    error_message = "The scale-out alarm must wait for scale_out_threshold messages over scale_out_minutes."
  }

  assert {
    condition     = [for step in aws_appautoscaling_policy.sqs_scale_out[0].step_scaling_policy_configuration[0].step_adjustment : step.scaling_adjustment] == [2]
    error_message = "The scale-out policy must add scale_out_step tasks."
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.sqs_wake) == 0
    error_message = "A service that never drops below one task needs no wake alarm."
  }
}

run "wakes_from_zero_below_the_threshold" {
  command = plan

  variables {
    max_capacity = 5
    sqs_scaling = {
      queue_name          = "service-worker-test"
      scale_out_threshold = 50
    }
  }

  assert {
    condition     = length(aws_cloudwatch_metric_alarm.sqs_wake) == 1 && aws_cloudwatch_metric_alarm.sqs_wake[0].threshold == 1
    error_message = "A service that scales to zero with a threshold above 1 must start its first task for any waiting message."
  }

  assert {
    condition     = [for step in aws_appautoscaling_policy.sqs_wake[0].step_scaling_policy_configuration[0].step_adjustment : step.scaling_adjustment] == [1]
    error_message = "The wake policy must start exactly one task."
  }
}

run "waits_the_idle_minutes_it_is_given" {
  command = plan

  variables {
    sqs_scaling = { queue_name = "service-worker-test", idle_minutes = 30 }
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.sqs_scale_in[0].evaluation_periods == 30
    error_message = "The scale-in alarm must evaluate over idle_minutes."
  }
}

run "rejects_zero_idle_minutes" {
  command = plan

  variables {
    sqs_scaling = { queue_name = "service-worker-test", idle_minutes = 0 }
  }

  expect_failures = [var.sqs_scaling]
}

run "rejects_a_zero_threshold" {
  command = plan

  variables {
    sqs_scaling = { queue_name = "service-worker-test", scale_out_threshold = 0 }
  }

  expect_failures = [var.sqs_scaling]
}

run "rejects_a_zero_step" {
  command = plan

  variables {
    sqs_scaling = { queue_name = "service-worker-test", scale_out_step = 0 }
  }

  expect_failures = [var.sqs_scaling]
}

run "rejects_a_blank_queue_name" {
  command = plan

  variables {
    sqs_scaling = { queue_name = " " }
  }

  expect_failures = [var.sqs_scaling]
}

run "rejects_a_max_capacity_of_zero" {
  command = plan

  variables {
    max_capacity = 0
    sqs_scaling  = { queue_name = "service-worker-test" }
  }

  expect_failures = [aws_appautoscaling_policy.sqs_scale_out]
}
