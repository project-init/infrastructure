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

# Mocked ARNs repeat across resources, so the issues token's secret and key get their own, and its grants name
# themselves as the secrets' do.
override_resource {
  target = aws_secretsmanager_secret.issues_token[0]
  values = {
    arn = "arn:aws:secretsmanager:us-east-1:123456789012:secret:sal-issues-token-test-AbCdEf"
  }
}

override_resource {
  target = aws_kms_key.issues_token[0]
  values = {
    arn = "arn:aws:kms:us-east-1:123456789012:key/issues-token"
  }
}

override_data {
  target = data.aws_iam_policy_document.issues_token_read[0]
  values = {
    json = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"issues-token-read\"}]}"
  }
}

override_data {
  target = data.aws_iam_policy_document.issues_token_write[0]
  values = {
    json = "{\"Version\":\"2012-10-17\",\"Statement\":[{\"Sid\":\"issues-token-write\"}]}"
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

run "tasks_get_their_projects_settings" {
  command = plan

  # The module's ticket_types, which leave Task out, a project's with it, and a project's without it.
  variables {
    ticket_types = ["Epic", "Bug"]
    projects = [
      {
        key   = "APP"
        repos = [{ url = "https://github.com/example-org/app.git", description = "The app." }]
      },
      {
        key               = "WEB"
        issues_repository = "https://github.com/example-org/web"
        ticket_types      = ["Bug", "task"]
        repos             = [{ url = "https://github.com/example-org/web.git", description = "The web app." }]
      },
      {
        key          = "OPS"
        ticket_types = ["Story", "Bug"]
        repos        = [{ url = "https://github.com/example-org/ops.git", description = "The tooling." }]
      },
    ]
  }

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

  assert {
    condition = {
      for key in ["APP", "WEB", "OPS"] : key => [for variable in local.task_env[key].agent_worker : variable.value if variable.name == "TICKET_TYPE"]
    } == { APP = ["Epic"], WEB = [], OPS = ["Story"] }
    error_message = "Only a project whose ticket types leave out Task must get TICKET_TYPE, its first type."
  }
}

# Applied, as the next run is: a plan does not know the policies that name the issues token.
run "tasks_reach_their_own_secrets" {
  command = apply

  assert {
    condition = {
      for name, document in {
        jira_ticket_worker   = data.aws_iam_policy_document.ticket_worker["APP"]
        jira_agent_worker    = data.aws_iam_policy_document.agent_worker["APP"]
        jira_scan_tickets    = data.aws_iam_policy_document.scan_tickets_cron["APP"]
        github_ticket_worker = data.aws_iam_policy_document.ticket_worker["WEB"]
        github_agent_worker  = data.aws_iam_policy_document.agent_worker["WEB"]
        github_scan_tickets  = data.aws_iam_policy_document.scan_tickets_cron["WEB"]
        review_intake        = data.aws_iam_policy_document.review_intake_cron
        refresh_issues_token = data.aws_iam_policy_document.refresh_issues_token_cron[0]
        api                  = data.aws_iam_policy_document.api
      } : name => join(",", sort(flatten([for json in document.source_policy_documents : jsondecode(json).Statement[*].Sid])))
      } == {
      jira_ticket_worker   = "jira,license"
      jira_agent_worker    = "github-app,jira,license,models"
      jira_scan_tickets    = "jira,license"
      github_ticket_worker = "github-app,license"
      github_agent_worker  = "github-app,license,models"
      github_scan_tickets  = "github-app,license"
      review_intake        = "github-app"
      refresh_issues_token = "github-app,issues-token-write"
      api                  = "issues-token-read,jira,license"
    }
    error_message = "Each task must read its own secrets alone: a GitHub project's never the Jira one. Only the refresh-issues-token job may write the issues token, and only the API may read it."
  }

  assert {
    condition = {
      for task, secrets in local.task_secrets.github : task => contains(secrets[*].name, "GITHUB_APP_ID") && !anytrue([for name in secrets[*].name : startswith(name, "JIRA_")])
    } == { ticket_worker = true, agent_worker = true, scan_tickets_cron = true }
    error_message = "ECS must set the GitHub App's keys, and no Jira key, in a GitHub project's tasks."
  }
}

run "issues_token_is_the_jobs_to_write_and_the_apis_to_read" {
  command = apply

  assert {
    condition = {
      for name, document in {
        write = data.aws_iam_policy_document.issues_token_write[0]
        read  = data.aws_iam_policy_document.issues_token_read[0]
      } : name => { for statement in document.statement : join(",", statement.resources) => join(",", statement.actions) }
      } == {
      write = {
        (aws_secretsmanager_secret.issues_token[0].arn) = "secretsmanager:PutSecretValue"
        (aws_kms_key.issues_token[0].arn)               = "kms:GenerateDataKey"
      }
      read = {
        (aws_secretsmanager_secret.issues_token[0].arn) = "secretsmanager:GetSecretValue"
        (aws_kms_key.issues_token[0].arn)               = "kms:Decrypt"
      }
    }
    error_message = "The job must only write the issues token, and the API only read it, each with its key."
  }

  assert {
    condition     = contains(local.sal_resource_arns, aws_kms_key.issues_token[0].arn) && startswith(aws_secretsmanager_secret.issues_token[0].name, "sal-")
    error_message = "The agent roles' deny must cover the issues token secret, by its sal- name, and its key."
  }

  assert {
    condition = length(setintersection(
      flatten(data.aws_iam_policy_document.setup.statement[*].resources),
      [aws_secretsmanager_secret.issues_token[0].arn, aws_kms_key.issues_token[0].arn],
    )) == 0
    error_message = "The setup policy must not reach the issues token."
  }
}

run "github_project_reaches_the_api_and_salctl" {
  command = plan

  assert {
    condition = (
      [for project in jsondecode(output.api_inputs.env.PROJECTS) : [project.key, project.approvedStatus]] == [["APP", "Ready"]] &&
      [for project in jsondecode(output.api_inputs.env.GITHUB_PROJECTS) : [project.key, project.issuesRepository]] == [["WEB", "https://github.com/example-org/web"]]
    )
    error_message = "PROJECTS must list the Jira projects alone, which an API that does not know GITHUB_PROJECTS looks up in Jira, and GITHUB_PROJECTS the GitHub ones."
  }

  assert {
    condition     = toset(keys(jsondecode(output.api_inputs.env.GITHUB_PROJECTS)[0])) == toset(["key", "issuesRepository", "issueTypes", "updatedWithinDays", "ticketQueueUrl", "agentQueueUrl", "ticketDeadLetterQueueUrl", "agentDeadLetterQueueUrl"])
    error_message = "A project in GITHUB_PROJECTS must have the fields the API reads, and no status."
  }

  assert {
    condition     = output.setup.version == 4 && jsonencode({ for project in output.setup.projects : project.key => project.issues_repository }) == jsonencode({ APP = null, WEB = "https://github.com/example-org/web" })
    error_message = "The setup output must be version 4 and list every project, each with its issues_repository."
  }

  assert {
    condition = (
      local.refresh_issues_token_cron_env.ISSUES_REPOSITORIES == "https://github.com/example-org/web" &&
      local.refresh_issues_token_cron_env.ISSUES_TOKEN_SECRET == "sal-issues-token-test" &&
      output.api_inputs.env.ISSUES_TOKEN_SECRET == "sal-issues-token-test"
    )
    error_message = "The refresh-issues-token job must get the GitHub projects' repositories, and the secret the API reads."
  }

  assert {
    condition     = contains(data.aws_iam_policy_document.api_context_bucket.statement[1].resources, "${module.context_bucket.bucket_arn}/github/*/assessment.json")
    error_message = "The API must read GitHub tickets' assessments."
  }
}

run "no_github_project" {
  command = plan

  variables {
    projects = [{
      key   = "APP"
      repos = [{ url = "https://github.com/example-org/app.git", description = "The app." }]
    }]
  }

  assert {
    condition     = length(module.refresh_issues_token_cron) == 0 && length(aws_secretsmanager_secret.issues_token) == 0
    error_message = "A deployment with no GitHub project must have no refresh-issues-token job and no issues token."
  }

  assert {
    condition     = toset(keys(output.api_inputs.env)) == toset(["S3_BUCKET", "PROJECTS"])
    error_message = "A deployment with no GitHub project must give the API no GitHub setting."
  }

  assert {
    condition     = !anytrue([for arn in data.aws_iam_policy_document.api_context_bucket.statement[1].resources : strcontains(arn, "/github/")])
    error_message = "A deployment with no GitHub project must not let the API read github/."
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
    condition     = output.api_inputs.env.PROJECTS == "[]" && output.api_inputs.secrets[*].name == ["LICENSE"]
    error_message = "A deployment with no Jira project must give the API no Jira project and no Jira key."
  }

  assert {
    condition     = sort(flatten([for json in data.aws_iam_policy_document.api.source_policy_documents : jsondecode(json).Statement[*].Sid])) == tolist(["issues-token-read", "license"])
    error_message = "The API must not read the Jira secret of a deployment with no Jira project."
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
