locals {
  cognito_identity_providers = var.cognito_via_managed_login ? ["COGNITO"] : []
  google_identity_providers  = var.google_auth != null ? ["Google"] : []
  apple_identity_providers   = var.apple_auth != null ? ["SignInWithApple"] : []
}

resource "aws_cognito_user_pool" "user_pool" {
  name = "${var.environment}-${var.service_name}-user-pool"

  deletion_protection = var.enable_deletion_protection ? "ACTIVE" : "INACTIVE"
  user_pool_tier      = var.user_pool_tier

  // Only allow email as the username.
  username_attributes = [
    "email",
  ]
  auto_verified_attributes = [
    "email"
  ]
  username_configuration {
    case_sensitive = false
  }

  admin_create_user_config {
    allow_admin_create_user_only = var.allow_admin_create_user_only
  }

  # Cognito accepts an attribute here only if auto_verified_attributes lists it.
  dynamic "user_attribute_update_settings" {
    for_each = var.require_verification_before_email_update ? [1] : []
    content {
      attributes_require_verification_before_update = ["email"]
    }
  }

  schema {
    attribute_data_type = "String"
    name                = "given_name"
    mutable             = true
    required            = true
    string_attribute_constraints {
      min_length = 2
      max_length = 50
    }
  }

  schema {
    attribute_data_type = "String"
    name                = "family_name"
    mutable             = true
    required            = true
    string_attribute_constraints {
      min_length = 2
      max_length = 50
    }
  }

  dynamic "schema" {
    for_each = var.custom_attributes
    content {
      attribute_data_type = schema.value.data_type
      name                = schema.value.name
      mutable             = schema.value.mutable
      required            = schema.value.required
    }
  }
}

resource "aws_cognito_user_pool_client" "user_pool" {
  name = "${var.environment}-${var.service_name}"

  user_pool_id = aws_cognito_user_pool.user_pool.id
  explicit_auth_flows = [
    "ALLOW_USER_PASSWORD_AUTH",
    "ALLOW_USER_AUTH",
    "ALLOW_REFRESH_TOKEN_AUTH",
  ]

  callback_urls                        = var.callback_urls
  supported_identity_providers         = concat(local.cognito_identity_providers, local.google_identity_providers, local.apple_identity_providers)
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = var.google_auth != null ? split(" ", var.google_auth.authorized_scopes) : ["openid", "email"]

  # Pinned rather than left to default, so any change is deliberate. A federated account never takes the
  # email sign-in alias, so an account that federated first and added a password later authenticates
  # only by its provider username. Callers resolve the email to that username after any failed attempt,
  # not only UserNotFoundException, so ENABLED would not break that flow.
  prevent_user_existence_errors = "LEGACY"

  # supported_identity_providers lists providers by name without referencing their resources, so
  # Terraform has no ordering edge to them. Cognito rejects a client that names a provider before it
  # exists, so pin the ordering explicitly.
  depends_on = [aws_cognito_identity_provider.google, aws_cognito_identity_provider.apple]
}

resource "aws_cognito_user_pool_domain" "user_pool" {
  domain       = "${var.environment}-${var.service_name}"
  user_pool_id = aws_cognito_user_pool.user_pool.id
}

resource "aws_cognito_identity_provider" "google" {
  count = var.google_auth != null ? 1 : 0

  user_pool_id  = aws_cognito_user_pool.user_pool.id
  provider_name = "Google"
  provider_type = "Google"

  provider_details = {
    authorize_scopes              = var.google_auth.authorized_scopes
    attributes_url_add_attributes = true
    attributes_url                = "https://people.googleapis.com/v1/people/me?personFields="
    authorize_url                 = "https://accounts.google.com/o/oauth2/v2/auth"
    oidc_issuer                   = "https://accounts.google.com"
    client_id                     = var.google_auth.client_id
    client_secret                 = var.google_auth.client_secret
    token_request_method          = "POST"
    token_url                     = "https://www.googleapis.com/oauth2/v4/token"
  }

  # Cognito re-applies the mapping on every federated sign-in and resets an unmapped email_verified to
  # false, which blocks password sign-in and recovery for a federated principal that has a password.
  attribute_mapping = {
    email          = "email"
    email_verified = "email_verified"
    given_name     = "given_name"
    family_name    = "family_name"
    phone_number   = "phoneNumbers"
    birthdate      = "birthdays"
    username       = "sub"
  }
}

resource "aws_cognito_identity_provider" "apple" {
  count = var.apple_auth != null ? 1 : 0

  user_pool_id  = aws_cognito_user_pool.user_pool.id
  provider_name = "SignInWithApple"
  provider_type = "SignInWithApple"

  provider_details = {
    authorize_scopes = var.apple_auth.authorized_scopes
    client_id        = var.apple_auth.client_id
    team_id          = var.apple_auth.team_id
    key_id           = var.apple_auth.key_id
    private_key      = var.apple_auth.private_key
  }

  # The user pool requires given_name and family_name, so the mapping must supply them. Cognito names
  # Apple's attributes firstName and lastName; Apple sends them only on the first authorization. Map
  # email_verified too, or each sign-in marks the email unverified.
  attribute_mapping = {
    email          = "email"
    email_verified = "email_verified"
    given_name     = "firstName"
    family_name    = "lastName"
    username       = "sub"
  }
}

data "aws_iam_policy_document" "user_pool" {
  version = "2012-10-17"
  statement {
    effect = "Allow"
    actions = [
      # Lets a social sign-in account add a password. It sets any user's password without the current
      # one, so the calling service must decide who may use it.
      "cognito-idp:AdminSetUserPassword",
      "cognito-idp:AdminUpdateUserAttributes",
      "cognito-idp:ListUsers"
    ]
    resources = [
      aws_cognito_user_pool.user_pool.arn
    ]
  }
}

resource "aws_iam_policy" "cognito" {
  name   = "${var.service_name}-${var.environment}-user-pool-policy"
  policy = data.aws_iam_policy_document.user_pool.json
}