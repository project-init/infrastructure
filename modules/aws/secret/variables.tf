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
