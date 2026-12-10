variable "aws_account_short_name" {
  default     = ""
  description = "The shortened name of the AWS Account which must be 15 characters or less."
  type        = string
  nullable    = false

  validation {
    condition     = length(var.aws_account_short_name) < 16
    error_message = "AWS account name must be shorted to 15 characters or less."
  }
}

variable "state_bucket_name_override" {
  default     = ""
  description = "The full bucket name being used to store tofu state."
  type        = string
  nullable    = false

  validation {
    condition     = length(var.state_bucket_name_override) < 64
    error_message = "Bucket name must be 63 characters or less."
  }
}
