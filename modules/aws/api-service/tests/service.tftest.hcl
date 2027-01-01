mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "us-east-2" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_data "aws_ecs_task_definition" {
    defaults = { revision = 1 }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/mock" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-east-2:123456789012:key/12345678-1234-1234-1234-123456789012" }
  }
  mock_resource "aws_ecs_task_definition" {
    defaults = { revision = 1 }
  }
}

variables {
  environment          = "test"
  service_name         = "example"
  ecs_cluster_arn      = "arn:aws:ecs:us-east-2:123456789012:cluster/example"
  ecs_cluster_name     = "example"
  subnets              = ["subnet-12345678"]
  security_groups      = []
  image                = "example:latest"
  api_target_group_arn = "arn:aws:elasticloadbalancing:us-east-2:123456789012:targetgroup/example/1234567890abcdef"
  vpc_id               = "vpc-12345678"
  lb_security_group_id = "sg-12345678"
  sidecars             = [{ name = "sidecar", image = "sidecar:latest" }]
}

run "every_container_logs_to_the_providers_region" {
  assert {
    condition = alltrue([
      for c in jsondecode(aws_ecs_task_definition.aws-ecs-task.container_definitions) :
      c.logConfiguration.options["awslogs-region"] == "us-east-2"
    ])
    error_message = "Every container's log driver must write to the provider's region."
  }

  assert {
    condition     = contains(flatten([for s in data.aws_iam_policy_document.log-group.statement : [for p in s.principals : p.identifiers]]), "logs.us-east-2.amazonaws.com")
    error_message = "The log group's key must admit CloudWatch Logs in the provider's region."
  }
}

run "log_retention_is_configurable" {
  variables {
    log_retention_days = 14
  }

  assert {
    condition     = aws_cloudwatch_log_group.log-group.retention_in_days == 14
    error_message = "The log group must use log_retention_days."
  }
}

run "deployment_circuit_breaker_is_absent_by_default" {
  assert {
    condition     = length(aws_ecs_service.aws-ecs-service.deployment_circuit_breaker) == 0
    error_message = "The service must set no deployment circuit breaker when deployment_circuit_breaker is left at its default."
  }
}

run "deployment_circuit_breaker_rolls_back_when_enabled" {
  variables {
    deployment_circuit_breaker = true
  }

  assert {
    condition     = [for b in aws_ecs_service.aws-ecs-service.deployment_circuit_breaker : b.enable && b.rollback] == [true]
    error_message = "The service must enable the deployment circuit breaker with rollback when deployment_circuit_breaker is true."
  }
}

run "containers_send_no_optional_keys_by_default" {
  assert {
    condition = alltrue([
      for c in jsondecode(aws_ecs_task_definition.aws-ecs-task.container_definitions) :
      length(setintersection(keys(c), ["dependsOn", "restartPolicy"])) == 0
    ])
    error_message = "Without container_dependencies or restart, no container may carry either key."
  }
}

run "sidecar_restarts_and_the_main_container_waits_for_it" {
  variables {
    sidecars               = [{ name = "sidecar", image = "sidecar:latest", restart = true }]
    container_dependencies = [{ container_name = "sidecar", condition = "START" }]
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.aws-ecs-task.container_definitions)[1].restartPolicy == { enabled = true, restartAttemptPeriod = 300 }
    error_message = "ECS must restart the sidecar, with the attempt period spelled out."
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.aws-ecs-task.container_definitions)[0].dependsOn == [{ containerName = "sidecar", condition = "START" }]
    error_message = "The main container must wait for the sidecar to start."
  }
}

run "rejects_a_healthy_dependency" {
  command = plan

  variables {
    container_dependencies = [{ container_name = "sidecar", condition = "HEALTHY" }]
  }

  expect_failures = [var.container_dependencies]
}

run "rejects_a_dependency_on_an_unknown_sidecar" {
  command = plan

  variables {
    container_dependencies = [{ container_name = "collector", condition = "START" }]
  }

  expect_failures = [aws_ecs_task_definition.aws-ecs-task]
}
