########################################################################################################################
### Common
########################################################################################################################

variable "environment" {
  type        = string
  nullable    = false
  description = "The environment to deploy the worker service to."
}

variable "ecs_cluster_arn" {
  type        = string
  description = "The ARN of the ecs cluster to deploy the service on."
}

variable "ecs_cluster_name" {
  type        = string
  description = "The name of the ecs cluster to deploy the service on."
}

variable "worker_name" {
  type        = string
  nullable    = false
  description = "The name of the worker."
}

variable "service_name" {
  type        = string
  nullable    = false
  description = "The name of the service."
}

########################################################################################################################
### ECS Cluster/Service
########################################################################################################################

variable "subnets" {
  type        = set(string)
  description = "The subnets to deploy the service in to."
}

variable "security_groups" {
  type        = list(string)
  description = "IDs of the extra security groups you want the task to have access to."
}

variable "use_ec2" {
  type        = bool
  default     = false
  description = "Whether to deploy the service on an ec2 backed service or fargate."
}

variable "capacity_providers" {
  default = []
  type = set(object({
    capacity_provider = string
    base              = number
    weight            = number
  }))
  description = "List of capacity providers to use for distributing tasks. Should primarily be used when utilizing ec2 backed ecs."
}

variable "ordered_placement_strategies" {
  default = []
  type = set(object({
    type  = string
    field = string
  }))
  description = "List of ordered placement strategies to use for distributing tasks. Should primarily be used when utilizing ec2 backed ecs."
}

variable "force_new_deployment" {
  type        = bool
  default     = false
  description = "Whether to force a new deployment when updating the ecs service."
}

variable "deployment_minimum_healthy_percent" {
  type        = number
  default     = 100
  nullable    = false
  description = "The share of desired_count, as a percent, that must keep running during a deployment. ECS's default, 100, starts new tasks before stopping old ones. Set 0, with deployment_maximum_percent at 100, to stop the old tasks first, as a task that needs a whole instance must."

  validation {
    condition     = floor(var.deployment_minimum_healthy_percent) == var.deployment_minimum_healthy_percent && var.deployment_minimum_healthy_percent >= 0 && var.deployment_minimum_healthy_percent <= 100
    error_message = "deployment_minimum_healthy_percent must be a whole number from 0 to 100."
  }
}

variable "deployment_maximum_percent" {
  type        = number
  default     = 200
  nullable    = false
  description = "The most tasks, as a percent of desired_count, that may run during a deployment. ECS's default, 200, runs the new tasks beside the old ones. At 100 or less, the service turns off Availability Zone rebalancing, which ECS allows only with room for an extra task."

  validation {
    condition     = floor(var.deployment_maximum_percent) == var.deployment_maximum_percent && var.deployment_maximum_percent >= 100
    error_message = "deployment_maximum_percent must be a whole number of at least 100."
  }
}

variable "deployment_circuit_breaker" {
  type        = bool
  default     = false
  nullable    = false
  description = "Whether ECS stops a deployment whose tasks keep failing to start or turn healthy, and rolls back to the last completed deployment. After a rollback, the next plan moves the service back to the newest task definition revision, so applying it without a fix deploys the failed revision again."
}

########################################################################################################################
### ECS Task
########################################################################################################################

variable "iam_policies" {
  type        = map(string)
  default     = {}
  nullable    = false
  description = "Map of inline policy names to IAM policy JSON documents to attach to the worker task role."
}

variable "environment_variables" {
  type = list(object({
    name  = string
    value = string
  }))
  default     = []
  description = "The environment variables to use for the service."
}

variable "log_retention_days" {
  type        = number
  default     = 7
  nullable    = false
  description = "How many days CloudWatch keeps the worker's logs."
}

variable "secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default     = []
  description = "The secrets to use for the service."
}

variable "health_check" {
  type = object({
    command      = list(string)
    interval     = optional(number, 30)
    timeout      = optional(number, 5)
    retries      = optional(number, 3)
    start_period = optional(number)
  })
  default     = null
  description = "The container health check. ECS counts a new task as healthy only once it passes, so a rolling deploy keeps the old tasks until then. Times are whole seconds."

  validation {
    condition = var.health_check == null || try(
      contains(["CMD", "CMD-SHELL"], var.health_check.command[0]) && length(var.health_check.command) > 1,
      false
    )
    error_message = "health_check.command must start with CMD or CMD-SHELL and name the command to run."
  }

  validation {
    condition = var.health_check == null || try(
      floor(var.health_check.interval) == var.health_check.interval &&
      var.health_check.interval >= 5 && var.health_check.interval <= 300,
      false
    )
    error_message = "health_check.interval must be a whole number of seconds from 5 to 300."
  }

  validation {
    condition = var.health_check == null || try(
      floor(var.health_check.timeout) == var.health_check.timeout &&
      var.health_check.timeout >= 2 && var.health_check.timeout <= 60,
      false
    )
    error_message = "health_check.timeout must be a whole number of seconds from 2 to 60."
  }

  validation {
    condition = var.health_check == null || try(
      floor(var.health_check.retries) == var.health_check.retries &&
      var.health_check.retries >= 1 && var.health_check.retries <= 10,
      false
    )
    error_message = "health_check.retries must be a whole number from 1 to 10."
  }

  validation {
    condition = var.health_check == null || try(
      var.health_check.start_period == null || (
        floor(var.health_check.start_period) == var.health_check.start_period &&
        var.health_check.start_period >= 0 && var.health_check.start_period <= 300
      ),
      false
    )
    error_message = "health_check.start_period must be a whole number of seconds from 0 to 300."
  }
}

variable "volumes" {
  type = list(object({
    name      = string
    host_path = optional(string)
  }))
  default     = []
  nullable    = false
  description = "Task volumes the containers mount by name through mount_points. Without a host_path, a volume lives on the instance's disk (or the task's storage on Fargate) and is removed with the task."
}

variable "mount_points" {
  type = list(object({
    source_volume  = string
    container_path = string
    read_only      = optional(bool, false)
  }))
  default     = []
  nullable    = false
  description = "The volumes the main container mounts, each a name from volumes and the path to mount it at."

  validation {
    condition     = alltrue([for mount in var.mount_points : contains([for volume in var.volumes : volume.name], mount.source_volume)])
    error_message = "Each mount_points source_volume must name a volume in volumes."
  }
}

variable "sidecars" {
  type = list(object({
    name        = string
    image       = string
    command     = optional(list(string))
    environment = optional(list(object({ name = string, value = string })), [])
    secrets     = optional(list(object({ name = string, valueFrom = string })), [])
    essential   = optional(bool, true)
    privileged  = optional(bool, false)
    restart     = optional(bool, false)
    mount_points = optional(list(object({
      source_volume  = string
      container_path = string
      read_only      = optional(bool, false)
    })), [])
    health_check = optional(object({
      command      = list(string)
      interval     = optional(number, 30)
      timeout      = optional(number, 5)
      retries      = optional(number, 3)
      start_period = optional(number)
    }))
  }))
  default     = []
  nullable    = false
  description = "Containers that run beside the main one in the same task, sharing its network (localhost) and its volumes. Each logs to the worker's log group. An essential sidecar that stops stops the task. With restart = true, ECS restarts a sidecar that exits after at least 5 minutes, without replacing the task; on EC2 that needs container agent 1.86.0 or later. Sidecars have no cpu or memory of their own: the main container reserves the task's, and they share it. Grant read access to a sidecar's secrets through iam_policies."

  validation {
    condition     = length(distinct([for sidecar in var.sidecars : sidecar.name])) == length(var.sidecars) && !contains([for sidecar in var.sidecars : sidecar.name], "main")
    error_message = "Each sidecar needs its own name, and none may be named main, the worker's container."
  }

  validation {
    condition     = var.use_ec2 || !anytrue([for sidecar in var.sidecars : sidecar.privileged])
    error_message = "A privileged sidecar needs use_ec2 = true: Fargate runs no privileged containers."
  }

  validation {
    condition = alltrue(flatten([
      for sidecar in var.sidecars : [
        for mount in sidecar.mount_points : contains([for volume in var.volumes : volume.name], mount.source_volume)
      ]
    ]))
    error_message = "Each sidecar mount_points source_volume must name a volume in volumes."
  }

  validation {
    condition = alltrue([
      for sidecar in var.sidecars : sidecar.health_check == null || try(
        contains(["CMD", "CMD-SHELL"], sidecar.health_check.command[0]) && length(sidecar.health_check.command) > 1,
        false
      )
    ])
    error_message = "A sidecar's health_check.command must start with CMD or CMD-SHELL and name the command to run."
  }
}

variable "container_dependencies" {
  type = list(object({
    container_name = string
    condition      = string
  }))
  default     = []
  nullable    = false
  description = "The sidecars the main container waits for before it starts, and for what: START, COMPLETE, SUCCESS, or HEALTHY. HEALTHY needs the sidecar to have a health_check."

  validation {
    condition     = alltrue([for dependency in var.container_dependencies : contains(["START", "COMPLETE", "SUCCESS", "HEALTHY"], dependency.condition)])
    error_message = "Each container_dependencies condition must be START, COMPLETE, SUCCESS, or HEALTHY."
  }

  validation {
    condition     = alltrue([for dependency in var.container_dependencies : contains([for sidecar in var.sidecars : sidecar.name], dependency.container_name)])
    error_message = "Each container_dependencies container_name must name a sidecar."
  }

  validation {
    condition = alltrue([
      for dependency in var.container_dependencies : dependency.condition != "HEALTHY" || anytrue([
        for sidecar in var.sidecars : sidecar.name == dependency.container_name && sidecar.health_check != null
      ])
    ])
    error_message = "A HEALTHY dependency needs its sidecar to have a health_check."
  }
}

variable "image" {
  type        = string
  nullable    = false
  description = "The docker image to use for the container."
}

variable "desired_count" {
  type        = number
  default     = 0
  description = "Desired count of tasks to run. This is ignored after the first apply."
}

variable "max_capacity" {
  type        = number
  default     = 0
  description = "The maximum amount of the tasks to run."
}

variable "min_capacity" {
  type        = number
  default     = 0
  description = "The minimum amount of the tasks to run."
}

variable "sqs_scaling" {
  type = object({
    queue_name          = string
    scale_out_threshold = optional(number, 1)
    scale_out_minutes   = optional(number, 1)
    scale_out_step      = optional(number, 1)
    idle_minutes        = optional(number, 15)
    cooldown            = optional(number, 300)
  })
  default     = null
  description = "Scale the service on the SQS queue it consumes instead of on CPU and memory. Once the queue holds at least scale_out_threshold visible messages for scale_out_minutes, the service adds scale_out_step tasks, up to max_capacity, and keeps adding them each cooldown while the backlog stays. Once the queue holds no message, visible, in flight, or delayed, for idle_minutes, the service scales in to min_capacity. cooldown is the seconds each scaling step waits before the next. Leave it null to keep CPU and memory target tracking."

  validation {
    condition     = var.sqs_scaling == null || try(trimspace(var.sqs_scaling.queue_name) != "", false)
    error_message = "sqs_scaling.queue_name must name the queue the worker consumes."
  }

  validation {
    condition     = var.sqs_scaling == null || try(floor(var.sqs_scaling.scale_out_threshold) == var.sqs_scaling.scale_out_threshold && var.sqs_scaling.scale_out_threshold >= 1, false)
    error_message = "sqs_scaling.scale_out_threshold must be a whole number of messages, at least 1."
  }

  validation {
    condition     = var.sqs_scaling == null || try(floor(var.sqs_scaling.scale_out_step) == var.sqs_scaling.scale_out_step && var.sqs_scaling.scale_out_step >= 1, false)
    error_message = "sqs_scaling.scale_out_step must be a whole number of tasks, at least 1."
  }

  // CloudWatch evaluates an alarm over at most one day of one-minute periods.
  validation {
    condition     = var.sqs_scaling == null || try(floor(var.sqs_scaling.scale_out_minutes) == var.sqs_scaling.scale_out_minutes && var.sqs_scaling.scale_out_minutes >= 1 && var.sqs_scaling.scale_out_minutes <= 1440, false)
    error_message = "sqs_scaling.scale_out_minutes must be a whole number of minutes from 1 to 1440."
  }

  validation {
    condition     = var.sqs_scaling == null || try(floor(var.sqs_scaling.idle_minutes) == var.sqs_scaling.idle_minutes && var.sqs_scaling.idle_minutes >= 1 && var.sqs_scaling.idle_minutes <= 1440, false)
    error_message = "sqs_scaling.idle_minutes must be a whole number of minutes from 1 to 1440."
  }

  validation {
    condition     = var.sqs_scaling == null || try(floor(var.sqs_scaling.cooldown) == var.sqs_scaling.cooldown && var.sqs_scaling.cooldown >= 0, false)
    error_message = "sqs_scaling.cooldown must be a whole number of seconds, at least 0."
  }
}

variable "cpu" {
  type        = number
  default     = 256
  description = "The cpu value to give to the ecs task."
}

variable "memory" {
  type        = number
  default     = 512
  description = "The memory value to give to the ecs task."
}

########################################################################################################################
### Security/Networking
########################################################################################################################

variable "vpc_id" {
  type        = string
  nullable    = false
  description = "The VPC ID being deployed to."
}
