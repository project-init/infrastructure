module "subdomain" {
  source = "project-init/subdomain/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  domain        = "my-domain.com"
  domain_prefix = "staging"
}