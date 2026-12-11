variable "environment" {
  type        = string
  description = "The name of the environment to produce the cluster in."
}

variable "name" {
  type        = string
  default     = "ecs-cluster"
  description = "The cluster's name. The cluster, its capacity provider, and its EC2 resources are named <environment>-<name>, so a second cluster in the same account needs its own name."
}

variable "manage_account_settings" {
  type        = bool
  default     = false
  description = "Whether this cluster manages the account-wide ECS default that enables awsvpcTrunking. Set it to false on every cluster in an account but one, so only one state owns the setting."
}

variable "vpc_id" {
  type        = string
  description = "The VPC ID."
}

variable "subnets" {
  type        = list(string)
  description = "The subnets the cluster will go in to."
}

variable "instance_type" {
  type        = string
  default     = "c7g.medium"
  description = "The instance type to use for the instances in the cluster."
}

variable "root_volume_size" {
  type        = number
  default     = null
  description = "The size, in GB, of each instance's gp3 root volume, which holds the images and containers its tasks run. Leave it null to keep the AMI's size, 30 GB for the ECS-optimized Amazon Linux 2023 AMI."

  validation {
    condition     = var.root_volume_size == null || try(var.root_volume_size >= 30 && floor(var.root_volume_size) == var.root_volume_size, false)
    error_message = "root_volume_size must be a whole number of GB, at least 30, the AMI's own size."
  }
}

variable "minimum_asg_size" {
  type        = number
  default     = 1
  description = "The minimum number of ec2 instances to have in the cluster. Set 0 to let ECS managed scaling remove every instance while no task needs one."

  validation {
    condition     = floor(var.minimum_asg_size) == var.minimum_asg_size && var.minimum_asg_size >= 0
    error_message = "minimum_asg_size must be a whole number, at least 0."
  }
}

variable "maximum_asg_size" {
  type        = number
  default     = 1
  description = "The maximum number of ecs instances to have in the cluster."

  validation {
    condition     = floor(var.maximum_asg_size) == var.maximum_asg_size && var.maximum_asg_size >= 0
    error_message = "maximum_asg_size must be a whole number, at least 0."
  }
}

variable "managed_termination_protection" {
  type        = bool
  default     = false
  nullable    = false
  description = "Whether ECS keeps the Auto Scaling group from terminating an instance that runs tasks. When true, the group protects every instance it launches from scale-in, and ECS lifts the protection only from instances that run no tasks, so a scale-in removes only empty instances. Set it when tasks scale in and out on their own, such as workers that scale on a queue, so one task's scale-in never stops another's instance."
}

variable "container_insights_mode" {
  type        = string
  default     = "disabled"
  description = "Level of container insights to have."

  validation {
    condition     = contains(["disabled", "enabled", "enhanced"], var.container_insights_mode)
    error_message = "container_insights_mode must be disabled, enabled, or enhanced."
  }
}
