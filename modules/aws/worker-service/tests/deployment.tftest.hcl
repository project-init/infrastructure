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
