########################################################################################################################
### Common
########################################################################################################################

variable "environment" {
  type        = string
  nullable    = false
  description = "The environment to deploy the grpc service to."
}

variable "cron_name" {
  type        = string
  nullable    = false
  description = "The name of the cron task."
}

variable "service_name" {
  type        = string
  nullable    = false
  description = "The name of the service."
}

########################################################################################################################
### Cron
########################################################################################################################

variable "schedule_expression" {
  type        = string
  nullable    = false
  description = "The schedule expression for the task, e.g. cron(0 12 * * ? *) or rate(30 minutes). Evaluated in UTC."
}

variable "schedule_enabled" {
  type        = bool
  nullable    = false
  default     = true
  description = "Whether the EventBridge rule is enabled. Set to false to deploy the role and task without runs."
}

########################################################################################################################
### ECS Cluster/Service
########################################################################################################################

variable "ecs_cluster_arn" {
  type        = string
  description = "The ARN of the ecs cluster to deploy the service on."
}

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

########################################################################################################################
### ECS Task
########################################################################################################################

variable "environment_variables" {
  type = list(object({
    name  = string
    value = string
  }))
  default     = []
  description = "The environment variables to use for the service."
}

variable "secrets" {
  type = list(object({
    name      = string
    valueFrom = string
  }))
  default     = []
  description = "The secrets to inject into the container. valueFrom must be a full Secrets Manager secret ARN (including the 6-character suffix, optionally followed by :json-key:version-stage:version-id) or an SSM parameter ARN or same-region name. The task role is granted read access to exactly these secrets and nothing else."
}

variable "image" {
  type        = string
  nullable    = false
  description = "The docker image to use for the container."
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
