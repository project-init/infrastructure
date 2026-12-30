variable "environment" {
  type        = string
  nullable    = false
  description = "The environment the secret will exist in."
}

variable "secret_name" {
  type        = string
  nullable    = false
  description = "The common use name of the secret."
}

variable "secret_map" {
  default = {}

  type        = map(string)
  nullable    = false
  description = "The initial key value pairs to put in the secret. These should only serve as placeholders, not the actual values held long term."
}

variable "recovery_window_in_days" {
  type        = number
  default     = 7
  nullable    = false
  description = "How many days Secrets Manager can restore the secret after it is deleted, from 7 to 30."

  validation {
    condition     = var.recovery_window_in_days >= 7 && var.recovery_window_in_days <= 30
    error_message = "recovery_window_in_days must be from 7 to 30."
  }
}
