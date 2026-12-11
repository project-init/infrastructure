module "secret" {
  source = "project-init/secret/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  environment = "staging"
  secret_name = "vpn"
}
