# For each project, queues a reconcile-ticket job on the project's ticket queue for every in-scope Jira ticket that is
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
  secrets               = local.task_secrets.scan_tickets_cron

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

# For each project, queues a revise-pull-request job on the project's agent queue for each of SAL's pull requests with
# new review comments that mention SAL, keeps each pull request's sync record in the context bucket, then exits.
module "scan_pull_requests_cron" {
  source   = "project-init/cron/aws"
  version  = "v0.4.0"
  for_each = local.projects

  environment  = var.environment
  service_name = each.value.name
  # Must differ from every other task's name; see scan_tickets_cron.
  cron_name = "scan-pull-requests"

  schedule_expression = local.settings[each.key].scan_pull_requests_cron.schedule_expression
  schedule_enabled    = local.settings[each.key].scan_pull_requests_cron.schedule_enabled

  # ECS Cluster/Service
  ecs_cluster_arn    = module.ecs_cluster.ecs_cluster_arn
  subnets            = var.private_subnet_ids
  security_groups    = []
  use_ec2            = false
  capacity_providers = []

  # ECS Task
  image                 = each.value.images.cronjob
  environment_variables = local.task_env[each.key].scan_pull_requests_cron
  secrets               = local.task_secrets.scan_pull_requests_cron

  cpu    = local.settings[each.key].scan_pull_requests_cron.cpu
  memory = local.settings[each.key].scan_pull_requests_cron.memory

  # Load Balancer/Routing
  vpc_id = var.vpc_id
}

resource "aws_iam_role_policy_attachment" "scan_pull_requests_cron" {
  for_each = local.projects

  role       = module.scan_pull_requests_cron[each.key].task_role_name
  policy_arn = aws_iam_policy.scan_pull_requests_cron[each.key].arn
}

# One per deployment, not per project: each run searches GitHub once per org for comments that mention SAL, reads the
# pull requests the search returns, and queues a review-pull-request job on the agent queue of the first project, in the
# order of var.projects, whose repos list the pull request's repository. It keeps its own records under intake/ in the
# context bucket, reacts to each comment it queues a review for, and replies once where SAL will not review. It runs no
# agent, so it never reads the models secret, and it never reaches Jira.
module "review_intake_cron" {
  source  = "project-init/cron/aws"
  version = "v0.4.0"

  environment = var.environment
  # A project's tasks are named sal-<key>; the intake is the deployment's, so it is named sal alone. As for the projects'
  # cron jobs, cron_name must differ from every other task's name.
  service_name = local.intake_name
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
  secrets               = local.task_secrets.review_intake_cron

  cpu    = local.review_intake_cron.cpu
  memory = local.review_intake_cron.memory

  # Load Balancer/Routing
  vpc_id = var.vpc_id
}

resource "aws_iam_role_policy_attachment" "review_intake_cron" {
  role       = module.review_intake_cron.task_role_name
  policy_arn = aws_iam_policy.review_intake_cron.arn
}
