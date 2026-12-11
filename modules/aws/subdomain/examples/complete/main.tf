module "subdomain" {
  source  = "project-init/subdomain/aws"
  version = "v0.1.0"

  domain        = "my-domain.com"
  domain_prefix = "staging"
}