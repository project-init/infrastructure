# For each project, queues a reconcile-ticket job on the project's ticket queue for every in-scope ticket that is
# missing or outdated in the context bucket, then exits.
module "scan_tickets_cron" {
  source   = "project-init/cron/aws"
  version  = "v0.4.0"
  for_each = local.projects

  environment  = var.environment
  service_name = each.value.name
  # The cron and worker modules name their IAM role, security group, and log group from service_name
  # plus this name alone, so it must differ from every worker's name.
  cron_name = "scan-tickets"

  schedule_expression = local.settings[each.key].scan_tickets_cron.schedule_expression
  schedule_enabled    = local.settings[each.key].scan_tickets_cron.schedule_enabled

  # ECS Cluster/Service
  ecs_cluster_arn    = module.ecs_cluster.ecs_cluster_arn
  subnets            = var.private_subnet_ids
  security_groups    = []
  use_ec2            = false
  capacity_providers = []

  # ECS Task
  image                 = each.value.images.cronjob
  environment_variables = local.task_env[each.key].scan_tickets_cron
  secrets               = local.task_secrets[each.value.source].scan_tickets_cron

  cpu    = local.settings[each.key].scan_tickets_cron.cpu
  memory = local.settings[each.key].scan_tickets_cron.memory

  # Load Balancer/Routing
  vpc_id = var.vpc_id
}

resource "aws_iam_role_policy_attachment" "scan_tickets_cron" {
  for_each = local.projects

  role       = module.scan_tickets_cron[each.key].task_role_name
  policy_arn = aws_iam_policy.scan_tickets_cron[each.key].arn
}

# One per deployment, not per project: each run searches GitHub once per org for pull requests with new activity, reads
# the pull requests the search returns, and queues a review-pull-request job on the agent queue of the first project, in
# the order of var.projects, whose repos list the pull request's repository. On SAL's own pull requests, from
# sal/<KEY> branches, it also queues a revise-pull-request job on KEY's project's agent queue for new comments that
# mention SAL, once they are quiet_period old. It keeps its own records under intake/ in the context bucket, and SAL's
# pull requests' sync records under pulls/<KEY>/ and merge records under merges/<KEY>/, reacts to each comment it queues
# a review for, and replies once where SAL will not review. It runs no agent, so it never reads the models secret, and
# it never reaches Jira.
module "review_intake_cron" {
  source  = "project-init/cron/aws"
  version = "v0.4.0"

  environment = var.environment
  # A project's tasks are named sal-<key>; the intake is the deployment's, so it is named sal alone. As for the projects'
  # cron jobs, cron_name must differ from every other task's name.
  service_name = local.deployment_name
  cron_name    = "review-intake"

  schedule_expression = var.schedules.review_intake
  schedule_enabled    = local.review_intake_cron.schedule_enabled

  # ECS Cluster/Service
  ecs_cluster_arn    = module.ecs_cluster.ecs_cluster_arn
  subnets            = var.private_subnet_ids
  security_groups    = []
  use_ec2            = false
  capacity_providers = []

  # ECS Task: the deployment's cronjob image, not a project's override, as it serves every project.
  image                 = var.images.cronjob
  environment_variables = [for name, value in local.review_intake_cron_env : { name = name, value = value }]
  secrets               = local.task_secrets.deployment.review_intake_cron

  cpu    = local.review_intake_cron.cpu
  memory = local.review_intake_cron.memory

  # Load Balancer/Routing
  vpc_id = var.vpc_id
}

resource "aws_iam_role_policy_attachment" "review_intake_cron" {
  role       = module.review_intake_cron.task_role_name
  policy_arn = aws_iam_policy.review_intake_cron.arn
}

# One per deployment, and only with a GitHub project: gives SAL's API its access to GitHub issues, so that the API, a
# web service, never holds the GitHub App's key. Each run creates tokens that reach only the issues of the projects'
# private issues repositories and stores them in the issues token secret, which the API reads.
module "refresh_issues_token_cron" {
  source  = "project-init/cron/aws"
  version = "v0.4.0"
  count   = local.github_enabled ? 1 : 0

  environment  = var.environment
  service_name = local.deployment_name
  cron_name    = "refresh-issues-token"

  schedule_expression = local.refresh_issues_token_cron.schedule_expression
  schedule_enabled    = local.refresh_issues_token_cron.schedule_enabled

  # ECS Cluster/Service
  ecs_cluster_arn    = module.ecs_cluster.ecs_cluster_arn
  subnets            = var.private_subnet_ids
  security_groups    = []
  use_ec2            = false
  capacity_providers = []

  # ECS Task: the deployment's cronjob image, as the review intake's.
  image                 = var.images.cronjob
  environment_variables = [for name, value in local.refresh_issues_token_cron_env : { name = name, value = value }]
  secrets               = local.task_secrets.deployment.refresh_issues_token_cron

  cpu    = local.refresh_issues_token_cron.cpu
  memory = local.refresh_issues_token_cron.memory

  # Load Balancer/Routing
  vpc_id = var.vpc_id
}

resource "aws_iam_role_policy_attachment" "refresh_issues_token_cron" {
  count = local.github_enabled ? 1 : 0

  role       = module.refresh_issues_token_cron[0].task_role_name
  policy_arn = aws_iam_policy.refresh_issues_token_cron[0].arn
}
