########################################################################################################################
### Common
########################################################################################################################

variable "environment" {
  type        = string
  nullable    = false
  description = "The environment name being deployed to."
}

variable "name_prefix" {
  type        = string
  default     = null
  description = "Names every resource and the secure token's SSM path in place of environment. Set it to the application's name when several applications share an account; changing it later replaces the load balancer."
}

########################################################################################################################
### Internal Load Balancer
########################################################################################################################

variable "vpc_id" {
  type        = string
  description = "The ID of the VPC."
}

variable "ipv4_primary_cidr_block" {
  type        = string
  description = "The IPV4 CIDR Block of the VPC."
}

variable "private_subnet_ids" {
  type        = list(string)
  description = "The private subnet ids of the VPC."
}

variable "api_health_check_path" {
  type        = string
  default     = "/health"
  description = "The path of the health check endpoint on your API server."
}

variable "api_prefix" {
  type        = string
  default     = "api"
  description = "The prefix of the domain being used in the account. Defaults to api (i.e. api.your-domain.com)"
}

variable "domain" {
  type        = string
  nullable    = false
  description = "The main domain being used in the account. Will be prefixed with api_prefix to control API traffic."
}

variable "acm_certificate_arn" {
  type        = string
  nullable    = false
  description = "The ACM Cert ARN for the main domain."
}

variable "cloudfront_certificate_arn" {
  type        = string
  default     = null
  description = "The ACM certificate CloudFront serves, which must be in us-east-1. Defaults to acm_certificate_arn, so set it when the load balancer runs in another region."
}

variable "additional_hosts" {
  type        = list(string)
  default     = []
  nullable    = false
  description = "More hosts the load balancer sends to the API, such as a web app whose own CloudFront distribution passes some paths here. acm_certificate_arn must cover them. path_routes match the API host alone."
}

variable "cloudfront_only" {
  type        = bool
  default     = false
  nullable    = false
  description = "Whether the load balancer refuses every request that lacks CloudFront's secure token and closes its ports to the rest of the VPC, the prelive port included. Set it when other applications share the VPC."
}

variable "ssl_policy" {
  type        = string
  default     = "ELBSecurityPolicy-TLS13-1-2-2021-06"
  nullable    = false
  description = "The TLS security policy for the HTTPS listeners. The default allows only TLS 1.2 and 1.3."
}

variable "secure_token" {
  type        = string
  default     = ""
  nullable    = true
  description = "The secure token to set to ensure only Cloudfront is used when public traffic trickles down to the Internal LB. Should set with a initially, then changed to an empty string and controlled via the parameter store."
}

########################################################################################################################
### Cloudfront and WAF
########################################################################################################################

variable "allowed_country_codes" {
  type        = list(string)
  default     = ["US"]
  nullable    = false
  description = "The ISO 3166-1 alpha-2 country codes CloudFront serves; requests from other countries are blocked. An empty list allows all countries."

  validation {
    condition     = alltrue([for c in var.allowed_country_codes : can(regex("^[A-Z]{2}$", c))])
    error_message = "Each country code must be two uppercase letters, such as US."
  }
}

variable "block_anonymous_ips" {
  type        = bool
  default     = true
  nullable    = false
  description = "Whether to block VPN and hosting-provider traffic with the AWS anonymous IP rule group (AWSManagedRulesAnonymousIpList). false removes that rule."
}

variable "waf_metrics_enabled" {
  type        = bool
  default     = false
  nullable    = false
  description = "Whether the WAF sends CloudWatch a count of what each rule blocks."
}

variable "ip_rate_limit" {
  type        = number
  default     = 1000
  description = "The amount of requests to allow from an individual IP over 5 minutes before blocking."
}

variable "hosted_zone_id" {
  type        = string
  nullable    = false
  description = "The ID of the Hosted Zone to use for routing."
}
########################################################################################################################
### Path Routes
########################################################################################################################

variable "path_routes" {
  type = map(object({
    path_patterns     = list(string)
    health_check_path = string
    priority          = optional(number)
  }))
  default     = {}
  nullable    = false
  description = "Extra routes that send path patterns to their own target group and prelive twin, keyed by a short name. Rules also match the API host, and the live rule requires the X-Allow header. Priority (1-9, below the default rules' 10) defaults to the route's position in key order."

  validation {
    condition     = alltrue([for r in values(var.path_routes) : length(r.path_patterns) > 0])
    error_message = "Each path route needs at least one path pattern."
  }

  validation {
    condition     = alltrue([for r in values(var.path_routes) : r.priority == null ? true : (r.priority >= 1 && r.priority <= 9)])
    error_message = "A path route priority must be between 1 and 9, so it is evaluated before the default rules at priority 10."
  }

  validation {
    condition     = length(var.path_routes) <= 9
    error_message = "At most 9 path routes are supported."
  }

  validation {
    condition     = alltrue([for k in keys(var.path_routes) : can(regex("^[a-z0-9]([a-z0-9-]*[a-z0-9])?$", k))])
    error_message = "Path route names must be lowercase letters, digits, and inner hyphens, for use in target group names."
  }

  validation {
    condition     = length(compact([for r in values(var.path_routes) : r.priority == null ? null : tostring(r.priority)])) == length(distinct(compact([for r in values(var.path_routes) : r.priority == null ? null : tostring(r.priority)])))
    error_message = "Path route priorities must be unique."
  }
}
