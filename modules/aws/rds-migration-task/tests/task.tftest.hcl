mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "us-east-2" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/mock" }
  }
  mock_resource "aws_iam_policy" {
    defaults = { arn = "arn:aws:iam::123456789012:policy/mock" }
  }
}

variables {
  service_name          = "example"
  environment           = "test"
  image                 = "example:latest"
  rds_user_policy_arn   = "arn:aws:iam::123456789012:policy/connect"
  subnet_id             = "subnet-12345678"
  security_group_id     = "sg-12345678"
  rds                   = { endpoint = "db.example.com", database = "example", username = "migrator" }
  environment_variables = [{ name = "PGHOST", value = "db.example.com" }]
}

run "logs_go_to_the_providers_region" {
  assert {
    condition     = jsondecode(aws_ecs_task_definition.migration.container_definitions)[0].logConfiguration.options["awslogs-region"] == "us-east-2"
    error_message = "The log driver must write to the provider's region."
  }
}

run "extra_environment_variables_join_the_modules_own" {
  assert {
    condition = length(setsubtract(
      ["HOST", "PGHOST"],
      [for e in jsondecode(aws_ecs_task_definition.migration.container_definitions)[0].environment : e.name]
    )) == 0
    error_message = "The container must get both the module's variables and environment_variables."
  }
}

run "policy_name_is_unique_to_the_service" {
  assert {
    condition     = aws_iam_policy.migrator_exec_policy.name == "example-migrator-ecs-exec-policy"
    error_message = "IAM policy names are unique in an account, so the name must include the service."
  }
}
