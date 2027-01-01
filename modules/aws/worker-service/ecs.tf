data "aws_region" "current" {}

locals {
  task_env_variables = concat(var.environment_variables, [
    { name : "ENV", value : var.environment },
    // This is a commonly overlooked variable as it is needed to have your aws default config correctly manage the region.
    { name : "AWS_REGION", value : data.aws_region.current.region }
  ])

  main_container = merge(
    {
      name        = "main"
      image       = var.image
      entryPoint  = []
      environment = local.task_env_variables
      secrets     = var.secrets
      essential   = true
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.log-group.id
          awslogs-region        = data.aws_region.current.region
          awslogs-stream-prefix = "${var.service_name}-${var.environment}"
        }
      }
      cpu         = var.cpu
      memory      = var.memory
      networkMode = "awsvpc"
    },
    var.health_check == null ? {} : {
      // ECS omits an unset startPeriod, so sending one only when set keeps plans free of diffs.
      healthCheck = merge(
        {
          command  = var.health_check.command
          interval = var.health_check.interval
          timeout  = var.health_check.timeout
          retries  = var.health_check.retries
        },
        var.health_check.start_period == null ? {} : { startPeriod = var.health_check.start_period },
      )
    },
    // Each key is sent only when set, so a worker without volumes or sidecars keeps the same definition.
    length(var.mount_points) == 0 ? {} : {
      mountPoints = [for mount in var.mount_points : {
        sourceVolume  = mount.source_volume
        containerPath = mount.container_path
        readOnly      = mount.read_only
      }]
    },
    length(var.container_dependencies) == 0 ? {} : {
      dependsOn = [for dependency in var.container_dependencies : {
        containerName = dependency.container_name
        condition     = dependency.condition
      }]
    },
  )

  sidecar_containers = [
    for sidecar in var.sidecars : merge(
      {
        name        = sidecar.name
        image       = sidecar.image
        environment = sidecar.environment
        essential   = sidecar.essential
        logConfiguration = {
          logDriver = "awslogs"
          options = {
            awslogs-group         = aws_cloudwatch_log_group.log-group.id
            awslogs-region        = data.aws_region.current.region
            awslogs-stream-prefix = "${var.service_name}-${var.environment}"
          }
        }
      },
      sidecar.privileged ? { privileged = true } : {},
      // The provider knows no default for the attempt period, so ECS's own is sent to keep plans free of diffs.
      sidecar.restart ? { restartPolicy = { enabled = true, restartAttemptPeriod = 300 } } : {},
      sidecar.command == null ? {} : { command = sidecar.command },
      length(sidecar.secrets) == 0 ? {} : { secrets = sidecar.secrets },
      length(sidecar.mount_points) == 0 ? {} : {
        mountPoints = [for mount in sidecar.mount_points : {
          sourceVolume  = mount.source_volume
          containerPath = mount.container_path
          readOnly      = mount.read_only
        }]
      },
      sidecar.health_check == null ? {} : {
        healthCheck = merge(
          {
            command  = sidecar.health_check.command
            interval = sidecar.health_check.interval
            timeout  = sidecar.health_check.timeout
            retries  = sidecar.health_check.retries
          },
          sidecar.health_check.start_period == null ? {} : { startPeriod = sidecar.health_check.start_period },
        )
      },
    )
  ]
}

resource "aws_ecs_task_definition" "worker" {
  family = "${var.service_name}-${var.environment}-worker-${var.worker_name}"

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode(concat([local.main_container], local.sidecar_containers))

  // A volume without a host_path is a Docker volume on the instance, or task storage on Fargate, removed with the task.
  dynamic "volume" {
    for_each = var.volumes
    content {
      name      = volume.value.name
      host_path = volume.value.host_path
    }
  }

  requires_compatibilities = [var.use_ec2 ? "EC2" : "FARGATE"]
  network_mode             = "awsvpc"
  memory                   = var.memory
  cpu                      = var.cpu
  execution_role_arn       = aws_iam_role.service.arn
  task_role_arn            = aws_iam_role.service.arn

  tags = {
    Name = "${var.service_name}-${var.environment}-worker-${var.worker_name}"
  }
}

data "aws_ecs_task_definition" "main" {
  task_definition = aws_ecs_task_definition.worker.family
}

resource "aws_ecs_service" "worker" {
  name                   = "${var.service_name}-worker-${var.worker_name}"
  cluster                = var.ecs_cluster_arn
  task_definition        = "${aws_ecs_task_definition.worker.family}:${max(aws_ecs_task_definition.worker.revision, data.aws_ecs_task_definition.main.revision)}"
  desired_count          = var.desired_count
  force_new_deployment   = length(var.capacity_providers) > 0 ? true : var.force_new_deployment
  launch_type            = length(var.capacity_providers) > 0 ? null : var.use_ec2 ? "EC2" : "FARGATE"
  enable_execute_command = true
  propagate_tags         = "SERVICE"

  deployment_minimum_healthy_percent = var.deployment_minimum_healthy_percent
  deployment_maximum_percent         = var.deployment_maximum_percent
  // Rebalancing across Availability Zones starts a task before stopping one, which ECS refuses when no more tasks may
  // run than desired_count. Otherwise the service keeps its setting.
  availability_zone_rebalancing = var.deployment_maximum_percent <= 100 ? "DISABLED" : null

  dynamic "deployment_circuit_breaker" {
    for_each = var.deployment_circuit_breaker ? [1] : []
    content {
      enable   = true
      rollback = true
    }
  }

  dynamic "capacity_provider_strategy" {
    for_each = var.capacity_providers
    content {
      capacity_provider = capacity_provider_strategy.value.capacity_provider
      base              = capacity_provider_strategy.value.base
      weight            = capacity_provider_strategy.value.weight
    }
  }

  dynamic "ordered_placement_strategy" {
    for_each = var.ordered_placement_strategies
    content {
      type  = ordered_placement_strategy.value.type
      field = ordered_placement_strategy.value.field
    }
  }

  network_configuration {
    subnets          = var.subnets
    assign_public_ip = false
    security_groups  = concat([aws_security_group.service.id], var.security_groups)
  }

  lifecycle {
    ignore_changes = [desired_count]
  }
}