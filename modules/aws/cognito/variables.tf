variable "environment" {
  nullable    = false
  type        = string
  description = "The environment to deploy cognito in."
}

variable "service_name" {
  nullable    = false
  type        = string
  description = "The name of the service connecting to cognito."
}

########################################################################################################################
### User Pool
########################################################################################################################

variable "enable_deletion_protection" {
  type        = bool
  description = "Whether to enable or disable deletion protection."
}

variable "user_pool_tier" {
  type        = string
  default     = "LITE"
  description = "The tier for the user pool. Must be LITE, ESSENTIALS, or PLUS."

  validation {
    condition     = contains(["LITE", "ESSENTIALS", "PLUS"], var.user_pool_tier)
    error_message = "Must be one of LITE, ESSENTIALS, or PLUS."
  }
}

variable "allow_admin_create_user_only" {
  type        = bool
  default     = false
  description = "Whether only an administrator can create users. True turns off self sign-up through the SignUp API and managed login; federated sign-in still creates users."
}

variable "require_verification_before_email_update" {
  type        = bool
  default     = false
  description = "Whether a changed email takes effect only after the user verifies the new address. False applies the new email at once, unverified."
}

variable "custom_attributes" {
  type = set(object({
    data_type = string
    mutable   = bool
    name      = string
    required  = bool
  }))
}

########################################################################################################################
### App Client
########################################################################################################################

variable "callback_urls" {
  type        = set(string)
  description = "Set of URLs allowed for callback. Needs to also be set in your google oauth app."
}

########################################################################################################################
### Identity Providers
########################################################################################################################

variable "google_auth" {
  type = object({
    client_id         = string
    client_secret     = string
    authorized_scopes = optional(string, "openid profile email")
  })
  sensitive = true
}

variable "apple_auth" {
  type = object({
    client_id         = string # the Sign in with Apple Services ID
    team_id           = string
    key_id            = string
    private_key       = string # the .p8 key contents
    authorized_scopes = optional(string, "email name")
  })
  description = "Sign in with Apple provider credentials. Null omits the Apple identity provider."
  default     = null
  sensitive   = true
}

########################################################################################################################
### Managed Login
########################################################################################################################

variable "cognito_via_managed_login" {
  default     = false
  type        = bool
  description = "Whether to add Email/Password to the managed login screen."
}