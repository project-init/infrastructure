module "aws_account_bootstrap" {
  source = "project-init/account-bootstrap/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  input_aws_account_short_name = "account-name"
}