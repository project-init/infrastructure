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
}

run "default_keeps_one_container_and_no_volumes" {
  command = apply

  assert {
    condition     = length(jsondecode(aws_ecs_task_definition.worker.container_definitions)) == 1
    error_message = "Without sidecars, the task must hold only the main container."
  }

  assert {
    condition     = length(setintersection(keys(jsondecode(aws_ecs_task_definition.worker.container_definitions)[0]), ["mountPoints", "dependsOn"])) == 0
    error_message = "Without mount_points or container_dependencies, the main container must carry neither key."
  }

  assert {
    condition     = length(aws_ecs_task_definition.worker.volume) == 0
    error_message = "Without volumes, the task must declare none."
  }
}

run "sidecar_shares_volumes_and_the_main_container_waits_for_it" {
  command = apply

  variables {
    volumes = [{ name = "shared" }, { name = "cache" }]
    mount_points = [
      { source_volume = "shared", container_path = "/shared", read_only = true },
    ]
    sidecars = [{
      name        = "collector"
      image       = "example/collector:test"
      command     = ["--config=/etc/collector.yaml"]
      environment = [{ name = "LOG_LEVEL", value = "info" }]
      restart     = true
      secrets     = [{ name = "API_TOKEN", valueFrom = "arn:aws:ssm:us-east-1:123456789012:parameter/collector/api-token" }]
      mount_points = [
        { source_volume = "shared", container_path = "/shared" },
        { source_volume = "cache", container_path = "/var/cache/collector" },
      ]
      health_check = {
        command = ["CMD", "/collector", "healthcheck"]
      }
    }]
    container_dependencies = [{ container_name = "collector", condition = "HEALTHY" }]
  }

  assert {
    condition     = toset([for volume in aws_ecs_task_definition.worker.volume : volume.name]) == toset(["shared", "cache"])
    error_message = "The task must declare each volume."
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.worker.container_definitions)[0].mountPoints == [
      { sourceVolume = "shared", containerPath = "/shared", readOnly = true },
    ]
    error_message = "The main container must mount its volumes."
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.worker.container_definitions)[0].dependsOn == [
      { containerName = "collector", condition = "HEALTHY" },
    ]
    error_message = "The main container must wait for the sidecar to be healthy."
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].name == "collector"
    error_message = "The sidecar must follow the main container."
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].command == ["--config=/etc/collector.yaml"] && jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].environment == [
      { name = "LOG_LEVEL", value = "info" },
    ]
    error_message = "The sidecar must carry its command and environment."
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].secrets == [
      { name = "API_TOKEN", valueFrom = "arn:aws:ssm:us-east-1:123456789012:parameter/collector/api-token" },
    ]
    error_message = "The sidecar must carry its secrets."
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].restartPolicy == { enabled = true, restartAttemptPeriod = 300 }
    error_message = "ECS must restart the sidecar, with the attempt period spelled out."
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].mountPoints == [
      { sourceVolume = "shared", containerPath = "/shared", readOnly = false },
      { sourceVolume = "cache", containerPath = "/var/cache/collector", readOnly = false },
    ]
    error_message = "The sidecar must mount its volumes."
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].healthCheck == {
      command  = ["CMD", "/collector", "healthcheck"]
      interval = 30
      timeout  = 5
      retries  = 3
    }
    error_message = "The sidecar's health check must take ECS's defaults."
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].essential && jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].logConfiguration.logDriver == "awslogs"
    error_message = "A sidecar must be essential by default and log to the worker's log group."
  }
}

run "privileged_sidecar_runs_on_ec2" {
  command = apply

  variables {
    use_ec2  = true
    sidecars = [{ name = "privileged", image = "example/privileged:test", privileged = true }]
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.worker.container_definitions)[1].privileged
    error_message = "A privileged sidecar on EC2 must run privileged."
  }
}

run "plain_sidecar_sends_no_optional_keys" {
  command = apply

  variables {
    sidecars = [{ name = "proxy", image = "example/proxy:test" }]
  }

  assert {
    condition     = length(setintersection(keys(jsondecode(aws_ecs_task_definition.worker.container_definitions)[1]), ["privileged", "restartPolicy", "command", "secrets", "cpu", "memory", "mountPoints", "healthCheck"])) == 0
    error_message = "A sidecar must send only the settings it was given."
  }
}

run "rejects_a_privileged_sidecar_on_fargate" {
  command = plan

  variables {
    sidecars = [{ name = "privileged", image = "example/privileged:test", privileged = true }]
  }

  expect_failures = [var.sidecars]
}

run "rejects_a_sidecar_named_main" {
  command = plan

  variables {
    sidecars = [{ name = "main", image = "example/proxy:test" }]
  }

  expect_failures = [var.sidecars]
}

run "rejects_a_mount_of_an_unknown_volume" {
  command = plan

  variables {
    mount_points = [{ source_volume = "shared", container_path = "/shared" }]
  }

  expect_failures = [var.mount_points]
}

run "rejects_a_dependency_on_an_unknown_sidecar" {
  command = plan

  variables {
    container_dependencies = [{ container_name = "collector", condition = "START" }]
  }

  expect_failures = [var.container_dependencies]
}

run "rejects_a_healthy_dependency_without_a_health_check" {
  command = plan

  variables {
    sidecars               = [{ name = "collector", image = "example/collector:test" }]
    container_dependencies = [{ container_name = "collector", condition = "HEALTHY" }]
  }

  expect_failures = [var.container_dependencies]
}
