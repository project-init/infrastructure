mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
      arn        = "arn:aws:iam::123456789012:user/test"
    }
  }

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json          = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
      minified_json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  # The provider checks the form of ARNs and some IDs, which a mock's random string fails.
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/test"
    }
  }

  mock_resource "aws_iam_policy" {
    defaults = {
      arn = "arn:aws:iam::123456789012:policy/test"
    }
  }

  mock_resource "aws_iam_instance_profile" {
    defaults = {
      arn = "arn:aws:iam::123456789012:instance-profile/test"
    }
  }

  mock_resource "aws_ecs_cluster" {
    defaults = {
      arn = "arn:aws:ecs:us-east-1:123456789012:cluster/test"
    }
  }

  mock_resource "aws_ecs_task_definition" {
    defaults = {
      arn = "arn:aws:ecs:us-east-1:123456789012:task-definition/test:1"
    }
  }

  mock_resource "aws_sqs_queue" {
    defaults = {
      arn = "arn:aws:sqs:us-east-1:123456789012:test"
    }
  }

  mock_resource "aws_appautoscaling_policy" {
    defaults = {
      arn = "arn:aws:autoscaling:us-east-1:123456789012:scalingPolicy:12345678-1234-1234-1234-123456789012:resource/ecs/service/test/test:policyName/test"
    }
  }

  mock_resource "aws_autoscaling_group" {
    defaults = {
      arn = "arn:aws:autoscaling:us-east-1:123456789012:autoScalingGroup:12345678-1234-1234-1234-123456789012:autoScalingGroupName/test"
    }
  }

  mock_resource "aws_launch_template" {
    defaults = {
      id = "lt-12345678"
    }
  }
}

# Each secret's read policy names the secret, so a test can tell which secrets a task's policy reads.
override_data {
  target = data.aws_iam_policy.secret_read["jira"]
  values = {
    policy = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"jira\"}]}"
  }
}

override_data {
  target = data.aws_iam_policy.secret_read["license"]
  values = {
    policy = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"license\"}]}"
  }
}

override_data {
  target = data.aws_iam_policy.secret_read["github-app"]
  values = {
    policy = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"github-app\"}]}"
  }
}

override_data {
  target = data.aws_iam_policy.secret_read["models"]
  values = {
    policy = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"models\"}]}"
  }
}

variables {
  environment            = "test"
  ignore_comments_before = "2026-12-01T09:00:00Z"
  vpc_id                 = "vpc-12345678"
  private_subnet_ids     = ["subnet-12345678"]
  images = {
    worker  = "example/worker:test"
    cronjob = "example/cronjob:test"
  }

  # A Jira project, and a GitHub project.
  projects = [
    {
      key   = "APP"
      repos = [{ url = "https://github.com/example-org/app.git", description = "The app." }]
    },
    {
      key               = "WEB"
      issues_repository = "https://github.com/example-org/web"
      repos             = [{ url = "https://github.com/example-org/web.git", description = "The web app." }]
    },
  ]
}

run "tasks_reach_their_own_projects_tickets" {
  command = plan

  assert {
    condition = alltrue(flatten([
      for key, pattern in { APP = "jira/APP-*", WEB = "github/WEB-*" } : [
        for document in [
          data.aws_iam_policy_document.context_bucket_read[key],
          data.aws_iam_policy_document.context_bucket_read_write[key],
        ] : document.statement[1].resources == toset(["${module.context_bucket.bucket_arn}/${pattern}"])
      ]
    ]))
    error_message = "A project's tasks must read and write its own tickets, under its source's prefix, and no others."
  }
}

run "tasks_get_their_sources_settings" {
  command = plan

  assert {
    condition = alltrue([
      for task, env in local.task_env["WEB"] :
      [for variable in env : variable.value if variable.name == "GITHUB_ISSUES_REPOSITORY"] == ["https://github.com/example-org/web"] &&
      length([for variable in env : variable.name if strcontains(variable.name, "STATUS")]) == 0
    ])
    error_message = "Each of a GitHub project's tasks must get GITHUB_ISSUES_REPOSITORY and no status setting."
  }

  assert {
    condition = {
      for task, env in local.task_env["APP"] :
      task => join(",", sort([for variable in env : variable.name if strcontains(variable.name, "STATUS") || variable.name == "GITHUB_ISSUES_REPOSITORY"]))
      } == {
      agent_worker      = "APPROVED_STATUS,ASSESS_STATUSES,IN_PROGRESS_STATUS,REVIEW_STATUS"
      scan_tickets_cron = "STATUSES"
      ticket_worker     = "APPROVED_STATUS,ASSESS_STATUSES,IN_PROGRESS_STATUS"
    }
    error_message = "A Jira project's tasks must get their status settings and no GITHUB_ISSUES_REPOSITORY."
  }
}

run "tasks_read_their_sources_secrets" {
  command = plan

  assert {
    condition = {
      for name, document in {
        jira_ticket_worker   = data.aws_iam_policy_document.ticket_worker["APP"]
        jira_agent_worker    = data.aws_iam_policy_document.agent_worker["APP"]
        jira_scan_tickets    = data.aws_iam_policy_document.scan_tickets_cron["APP"]
        github_ticket_worker = data.aws_iam_policy_document.ticket_worker["WEB"]
        github_agent_worker  = data.aws_iam_policy_document.agent_worker["WEB"]
        github_scan_tickets  = data.aws_iam_policy_document.scan_tickets_cron["WEB"]
      } : name => join(",", sort(flatten([for json in document.source_policy_documents : jsondecode(json).Statement[*].Sid])))
      } == {
      jira_ticket_worker   = "jira,license"
      jira_agent_worker    = "github-app,jira,license,models"
      jira_scan_tickets    = "jira,license"
      github_ticket_worker = "github-app,license"
      github_agent_worker  = "github-app,license,models"
      github_scan_tickets  = "github-app,license"
    }
    error_message = "A GitHub project's tasks must read the GitHub App secret and never the Jira one."
  }

  assert {
    condition = {
      for task, secrets in local.task_secrets.github : task => contains(secrets[*].name, "GITHUB_APP_ID") && !anytrue([for name in secrets[*].name : startswith(name, "JIRA_")])
    } == { ticket_worker = true, agent_worker = true, scan_tickets_cron = true }
    error_message = "ECS must set the GitHub App's keys, and no Jira key, in a GitHub project's tasks."
  }
}

run "api_and_salctl_get_jira_projects_alone" {
  command = plan

  assert {
    condition     = jsondecode(output.api_inputs.env.PROJECTS)[*].key == ["APP"] && output.setup.projects[*].key == ["APP"]
    error_message = "The api_inputs and setup outputs must leave GitHub projects out."
  }
}

run "no_jira_project" {
  command = plan

  variables {
    projects = [{
      key               = "WEB"
      issues_repository = "https://github.com/example-org/web"
      repos             = [{ url = "https://github.com/example-org/web.git", description = "The web app." }]
    }]
  }

  assert {
    condition     = output.api_inputs.env.PROJECTS == "[]" && length(output.setup.projects) == 0
    error_message = "A deployment with no Jira project must plan, with no project for the API or salctl."
  }
}

run "github_project_refuses_statuses" {
  command = plan

  variables {
    projects = [{
      key               = "WEB"
      issues_repository = "https://github.com/example-org/web"
      statuses          = { review = "In Review" }
      repos             = [{ url = "https://github.com/example-org/web.git", description = "The web app." }]
    }]
  }

  expect_failures = [var.projects]
}

run "issues_repository_refuses_a_clone_url" {
  command = plan

  variables {
    projects = [{
      key               = "WEB"
      issues_repository = "https://github.com/example-org/web.git"
      repos             = [{ url = "https://github.com/example-org/web.git", description = "The web app." }]
    }]
  }

  expect_failures = [var.projects]
}

run "issues_repository_refuses_a_page_of_the_repository" {
  command = plan

  variables {
    projects = [{
      key               = "WEB"
      issues_repository = "https://github.com/example-org/web/issues"
      repos             = [{ url = "https://github.com/example-org/web.git", description = "The web app." }]
    }]
  }

  expect_failures = [var.projects]
}

run "issues_repository_serves_one_project" {
  command = plan

  variables {
    projects = [
      for key, url in { WEB = "https://github.com/example-org/web", SITE = "https://github.com/Example-Org/Web" } : {
        key                 = key
        issues_repository   = url
        repos               = [{ url = "https://github.com/example-org/web.git", description = "The web app." }]
      }
    ]
  }

  expect_failures = [var.projects]
}
