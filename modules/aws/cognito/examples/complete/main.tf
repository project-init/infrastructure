module "cognito" {
  source = "project-init/cognito/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  environment                = "environment"
  service_name               = "service_name"
  enable_deletion_protection = true

  allow_admin_create_user_only             = true
  require_verification_before_email_update = true

  custom_attributes = [
    {
      data_type = "Boolean"
      name      = "variable"
      mutable   = true
      required  = false
    }
  ]

  cognito_via_managed_login = false
  google_auth = {
    client_id     = jsondecode(data.aws_secretsmanager_secret_version.secret.secret_string)["googleOauth2ClientId"]
    client_secret = jsondecode(data.aws_secretsmanager_secret_version.secret.secret_string)["googleOauth2ClientSecret"]
  }
  apple_auth = {
    client_id   = jsondecode(data.aws_secretsmanager_secret_version.secret.secret_string)["appleServicesId"]
    team_id     = jsondecode(data.aws_secretsmanager_secret_version.secret.secret_string)["appleTeamId"]
    key_id      = jsondecode(data.aws_secretsmanager_secret_version.secret.secret_string)["appleKeyId"]
    private_key = jsondecode(data.aws_secretsmanager_secret_version.secret.secret_string)["applePrivateKey"]
  }

  callback_urls = compact([
    "callback_url",
    var.add_localhost_auth_callback_url ? "localhost_callback_url" : ""
  ])
}

resource "aws_iam_role_policy_attachment" "cognito_update_user_attributes" {
  role       = module.api.service_iam_role_name
  policy_arn = module.cognito.cognito_policy_arn
}