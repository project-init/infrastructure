mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = <<-JSON
          {
            "Version": "2012-10-17",
            "Statement": []
          }
        JSON
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/service-cron-execution-task-role"
    }
  }

  mock_resource "aws_iam_policy" {
    defaults = {
      arn = "arn:aws:iam::123456789012:policy/service-cron-cron-policy"
    }
  }

  mock_resource "aws_sqs_queue" {
    defaults = {
      arn = "arn:aws:sqs:us-east-1:123456789012:service-cron-cron-DLQ"
    }
  }

  mock_resource "aws_ecs_task_definition" {
    defaults = {
      arn                  = "arn:aws:ecs:us-east-1:123456789012:task-definition/service-test-cron-cron:1"
      arn_without_revision = "arn:aws:ecs:us-east-1:123456789012:task-definition/service-test-cron-cron"
    }
  }
}

variables {
  environment         = "test"
  cron_name           = "cron"
  service_name        = "service"
  schedule_expression = "rate(30 minutes)"
  ecs_cluster_arn     = "arn:aws:ecs:us-east-1:123456789012:cluster/test"
  subnets             = ["subnet-12345678"]
  security_groups     = []
  image               = "example/cron:test"
  vpc_id              = "vpc-12345678"
}

run "only_eventbridge_starts_the_cron" {
  command = apply

  override_resource {
    target = aws_iam_role.events
    values = {
      arn = "arn:aws:iam::123456789012:role/service-cron-events-role"
    }
  }

  assert {
    condition     = aws_cloudwatch_event_target.cron.role_arn == "arn:aws:iam::123456789012:role/service-cron-events-role"
    error_message = "EventBridge must start the cron with its own role, not the task's."
  }

  assert {
    condition = toset(flatten(data.aws_iam_policy_document.assume_role_policy.statement[*].principals[*].identifiers)) == toset([
      "ecs-tasks.amazonaws.com",
    ])
    error_message = "Only ECS tasks may assume the task role."
  }

  assert {
    condition = data.aws_iam_policy_document.events.statement[0].resources == toset([
      "arn:aws:ecs:us-east-1:123456789012:task-definition/service-test-cron-cron:*",
    ])
    error_message = "EventBridge may run only the cron's own task definition."
  }
}

run "task_role_cannot_start_exec_sessions" {
  command = plan

  assert {
    condition = toset(flatten(data.aws_iam_policy_document.policy.statement[*].actions)) == toset([
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ])
    error_message = "The task role must not start, list, or end exec sessions; only callers may."
  }
}
