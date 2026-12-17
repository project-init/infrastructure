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
