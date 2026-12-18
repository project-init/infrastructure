# Two Jira projects. PAY renames SAL's statuses for its own workflow, gets more agent workers and a slower ticket scan,
# lets the agent pull a private image for its tests, and allows larger pull request reviews. Replace the placeholder
# IDs, then apply and run salctl.

module "sal" {
  source = "project-init/sal/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  environment            = "production"
  ignore_comments_before = "2026-12-01T09:00:00Z"

  vpc_id             = "vpc-0123456789abcdef0"
  private_subnet_ids = ["subnet-0123456789abcdef0", "subnet-0fedcba9876543210"]

  images = {
    worker  = "public.ecr.aws/project-init/software-assembly-line-worker:vX.X.X"
    cronjob = "public.ecr.aws/project-init/software-assembly-line-cronjob:vX.X.X"
  }

  # Assess and implement with the heavier model; revise pull requests with the lighter one.
  models = {
    light  = "anthropic/claude-haiku-5-5"
    medium = "anthropic/claude-sonnet-5-5"
    heavy  = "anthropic/claude-opus-5-5"
  }
  default_weights = {
    assess    = "heavy"
    implement = "heavy"
    revise    = "light"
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
    {
      key          = "PAY"
      ticket_types = ["Bug", "Story"]
      statuses = {
        assess      = ["To Do"]
        approved    = "Approved"
        in_progress = "Doing"
        review      = "In Review"
      }
      repos = [
        {
          url         = "https://github.com/example-org/payments.git"
          description = "The payments service, in Go."
        },
        {
          url         = "https://github.com/example-org/payments-sdk.git"
          description = "The payments client library the web app uses, in TypeScript."
        },
      ]
      agent_policy_arns = [aws_iam_policy.agent_ecr_pull.arn]
      review = {
        max_cost_usd = 10
        time_limit   = "20m"
      }
    },
  ]

  schedules = {
    scan_tickets = "rate(10 minutes)"
  }

  overrides = {
    PAY = {
      agent_worker      = { max_capacity = 2 }
      scan_tickets_cron = { schedule_expression = "rate(30 minutes)" }
    }
  }
}

# The agent, and every command it runs, can read these credentials: grant only what the repositories' tests need.
data "aws_iam_policy_document" "agent_ecr_pull" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer"]
    resources = ["arn:aws:ecr:us-east-1:123456789012:repository/payments-test-db"]
  }
}

resource "aws_iam_policy" "agent_ecr_pull" {
  name   = "agent-ecr-pull"
  policy = data.aws_iam_policy_document.agent_ecr_pull.json
}

output "setup" {
  value = module.sal.setup
}
