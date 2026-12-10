variable "domain" {
  type        = string
  description = "The domain to build the subdomain off of."
  nullable    = false

  validation {
    condition     = var.domain != ""
    error_message = "domain must not be an empty string."
  }
}

variable "domain_prefix" {
  type        = string
  description = "The prefix of the domain. This is the initial part of the subdomain (e.g. <sub>.domain.com)."
  nullable    = false

  validation {
    condition     = var.domain_prefix != ""
    error_message = "domain_prefix must not be an empty string."
  }
}
