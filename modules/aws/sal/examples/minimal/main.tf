# One Jira project, no API. Replace the placeholder IDs, then apply and run salctl (see the README).

module "sal" {
  source = "project-init/sal/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  environment            = "production"
  ignore_comments_before = "2026-12-01T09:00:00Z"

  vpc_id             = "vpc-0123456789abcdef0"
  private_subnet_ids = ["subnet-0123456789abcdef0", "subnet-0fedcba9876543210"]

  # Run the images of one SAL release; the module's README says which releases work with this version.
  images = {
    worker  = "public.ecr.aws/project-init/software-assembly-line-worker:vX.X.X"
    cronjob = "public.ecr.aws/project-init/software-assembly-line-cronjob:vX.X.X"
  }

  projects = [
    {
      key = "APP"
      repos = [
        {
          url         = "https://github.com/example-org/app.git"
          description = "The web app and its API, in Go and TypeScript."
        },
      ]
    },
  ]
}

# salctl reads this output to set SAL up: run tofu output -json setup > setup.json after each apply that changes it.
output "setup" {
  value = module.sal.setup
}
