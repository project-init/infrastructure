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
      region = "us-east-2"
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
      arn = "arn:aws:kms:us-east-2:123456789012:key/12345678-1234-1234-1234-123456789012"
    }
  }
}

variables {
  environment      = "test"
  ecs_cluster_arn  = "arn:aws:ecs:us-east-2:123456789012:cluster/test"
  ecs_cluster_name = "test"
  worker_name      = "worker"
  service_name     = "service"
  subnets          = ["subnet-12345678"]
  security_groups  = []
  image            = "example/worker:test"
  vpc_id           = "vpc-12345678"
}

run "default_deploys_new_tasks_beside_the_old" {
  command = apply

  assert {
    condition     = aws_ecs_service.worker.deployment_minimum_healthy_percent == 100 && aws_ecs_service.worker.deployment_maximum_percent == 200
    error_message = "By default the service must keep ECS's 100 and 200 percent."
  }
}

run "deploys_by_stopping_the_old_tasks_first" {
  command = apply

  variables {
    deployment_minimum_healthy_percent = 0
    deployment_maximum_percent         = 100
  }

  assert {
    condition     = aws_ecs_service.worker.deployment_minimum_healthy_percent == 0 && aws_ecs_service.worker.deployment_maximum_percent == 100
    error_message = "The service must carry the deployment percents it was given."
  }

  assert {
    condition     = aws_ecs_service.worker.availability_zone_rebalancing == "DISABLED"
    error_message = "A maximum of 100 percent must turn off Availability Zone rebalancing, which ECS requires."
  }
}

run "rejects_a_minimum_healthy_percent_above_100" {
  command = plan

  variables {
    deployment_minimum_healthy_percent = 101
  }

  expect_failures = [var.deployment_minimum_healthy_percent]
}

run "rejects_a_maximum_percent_below_100" {
  command = plan

  variables {
    deployment_maximum_percent = 99
  }

  expect_failures = [var.deployment_maximum_percent]
}

run "logs_in_the_providers_region" {
  command = plan

  assert {
    condition     = contains(flatten([for s in data.aws_iam_policy_document.log-group.statement : [for p in s.principals : p.identifiers]]), "logs.us-east-2.amazonaws.com")
    error_message = "The log group's key must admit CloudWatch Logs in the provider's region."
  }

  assert {
    condition     = alltrue(flatten([for s in data.aws_iam_policy_document.log-group.statement : [for c in s.condition : [for v in c.values : startswith(v, "arn:aws:logs:us-east-2:")]]]))
    error_message = "The log group's key must name the log group in the provider's region."
  }
}

run "log_retention_is_configurable" {
  command = plan

  variables {
    log_retention_days = 14
  }

  assert {
    condition     = aws_cloudwatch_log_group.log-group.retention_in_days == 14
    error_message = "The log group must use log_retention_days."
  }
}

run "deployment_circuit_breaker_is_absent_by_default" {
  command = plan

  assert {
    condition     = length(aws_ecs_service.worker.deployment_circuit_breaker) == 0
    error_message = "The service must set no deployment circuit breaker when deployment_circuit_breaker is left at its default."
  }
}

run "deployment_circuit_breaker_rolls_back_when_enabled" {
  command = plan

  variables {
    deployment_circuit_breaker = true
  }

  assert {
    condition     = [for b in aws_ecs_service.worker.deployment_circuit_breaker : b.enable && b.rollback] == [true]
    error_message = "The service must enable the deployment circuit breaker with rollback when deployment_circuit_breaker is true."
  }
}
