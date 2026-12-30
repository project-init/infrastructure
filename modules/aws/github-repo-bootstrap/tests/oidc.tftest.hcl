mock_provider "aws" {
  alias = "production"
}

mock_provider "aws" {
  alias = "test"
}

mock_provider "github" {}

variables {
  service_name                 = "example"
  organization                 = "acme"
  repo                         = "example"
  aws_account_ids_and_policies = [{ account_id = "123456789012", policy_arn = "arn:aws:iam::123456789012:policy/deploy" }]
}

run "whole_repo_is_trusted_by_default" {
  command = plan
  providers = {
    aws.production_environment_provider = aws.production
    aws.test_environment_provider       = aws.test
    github                              = github
  }

  assert {
    condition = jsondecode(aws_iam_role.github_ecr_production_environment_provider[0].assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:sub"] == [
      "repo:acme/example:*", "repo:acme@*/example@*:*"
    ]
    error_message = "Without github_environments, the role must keep trusting the whole repo."
  }
}

run "named_environments_replace_the_default" {
  command = plan
  providers = {
    aws.production_environment_provider = aws.production
    aws.test_environment_provider       = aws.test
    github                              = github
  }

  variables {
    github_environments = ["production"]
  }

  assert {
    condition = jsondecode(aws_iam_role.github_ecr_production_environment_provider[0].assume_role_policy).Statement[0].Condition.StringLike["token.actions.githubusercontent.com:sub"] == [
      "repo:acme/example:environment:production", "repo:acme@*/example@*:environment:production"
    ]
    error_message = "github_environments must replace the default, or every branch keeps its access."
  }
}
