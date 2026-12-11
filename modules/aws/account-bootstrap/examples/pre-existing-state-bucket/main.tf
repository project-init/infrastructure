module "aws_account_bootstrap" {
  source = "project-init/account-bootstrap/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  # Will require importing of the s3 bucket
  input_state_bucket_name_override = "my-state-bucket-name"
}
