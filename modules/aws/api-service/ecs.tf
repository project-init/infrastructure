data "aws_region" "current" {}

locals {
  task_env_variables = concat(var.environment_variables, [
    { name : "ENV", value : var.environment },
    // This is a commonly overlooked variable as it is needed to have your aws default config correctly manage the region.
    { name : "AWS_REGION", value : data.aws_region.current.region },
    { name : "LOG_LEVEL", value : var.log_level },
    { name : "LOG_ADD_SOURCE", value : tostring(var.log_add_source) }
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
          "awslogs-group"         = aws_cloudwatch_log_group.log-group.id
          "awslogs-region"        = data.aws_region.current.region
          "awslogs-stream-prefix" = "${var.service_name}-${var.environment}"
        }
      }
      portMappings = [
        {
          containerPort = var.container_port
          hostPort      = var.container_port
          protocol      = "tcp"
        }
      ]
      cpu         = var.cpu
      memory      = var.memory
      networkMode = "awsvpc"
    },
    // Sent only when set, so a service without dependencies keeps the same definition.
    length(var.container_dependencies) == 0 ? {} : {
      dependsOn = [for dependency in var.container_dependencies : {
        containerName = dependency.container_name
        condition     = dependency.condition
      }]
    },
  )

  sidecar_containers = [for s in var.sidecars : merge(
    {
      name         = s.name
      image        = s.image
      essential    = s.essential
      environment  = s.environment_variables
      secrets      = s.secrets
      portMappings = s.port_mappings
      cpu          = s.cpu
      memory       = s.memory
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.log-group.id
          "awslogs-region"        = data.aws_region.current.region
          "awslogs-stream-prefix" = "${s.name}-${var.environment}"
        }
      }
    },
    // The provider knows no default for the attempt period, so ECS's own is sent to keep plans free of diffs.
    s.restart ? { restartPolicy = { enabled = true, restartAttemptPeriod = 300 } } : {},
  )]
}

resource "aws_ecs_task_definition" "aws-ecs-task" {
  family = "${var.service_name}-task"

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "ARM64"
  }

  container_definitions = jsonencode(concat([local.main_container], local.sidecar_containers))

  requires_compatibilities = [var.use_ec2 ? "EC2" : "FARGATE"]
  network_mode             = "awsvpc"
  memory                   = sum([var.memory, var.sidecars_memory])
  cpu                      = sum([var.cpu, var.sidecars_cpu])
  execution_role_arn       = aws_iam_role.service.arn
  task_role_arn            = aws_iam_role.service.arn

  tags = {
    Name = "${var.service_name}-ecs-td"
  }

  // A variable's validation may read another variable only from OpenTofu 1.9, so this check stands here.
  lifecycle {
    precondition {
      condition     = alltrue([for dependency in var.container_dependencies : contains([for sidecar in var.sidecars : sidecar.name], dependency.container_name)])
      error_message = "Each container_dependencies container_name must name a sidecar."
    }
  }
}

data "aws_ecs_task_definition" "main" {
  task_definition = aws_ecs_task_definition.aws-ecs-task.family
}

resource "aws_ecs_service" "aws-ecs-service" {
  name                   = var.service_name
  cluster                = var.ecs_cluster_arn
  task_definition        = "${aws_ecs_task_definition.aws-ecs-task.family}:${max(aws_ecs_task_definition.aws-ecs-task.revision, data.aws_ecs_task_definition.main.revision)}"
  desired_count          = var.desired_count
  force_new_deployment   = length(var.capacity_providers) > 0 ? true : var.force_new_deployment
  launch_type            = length(var.capacity_providers) > 0 ? null : var.use_ec2 ? "EC2" : "FARGATE"
  enable_execute_command = true
  propagate_tags         = "SERVICE"

  health_check_grace_period_seconds = var.health_check_grace_period_seconds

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

  dynamic "deployment_circuit_breaker" {
    for_each = var.deployment_circuit_breaker ? [1] : []
    content {
      enable   = true
      rollback = true
    }
  }

  network_configuration {
    subnets          = var.subnets
    assign_public_ip = false
    security_groups  = concat([aws_security_group.service.id, var.lb_security_group_id], var.security_groups)
  }

  load_balancer {
    target_group_arn = var.api_target_group_arn
    container_name   = "main"
    container_port   = var.container_port
  }

  lifecycle {
    ignore_changes = [desired_count]
  }
}
