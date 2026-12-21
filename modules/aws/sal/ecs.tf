locals {
  defaults = {
    # At most one ticket task runs; it handles up to SQS_WORKER_CONCURRENCY (default 4) jobs at once. It runs on
    # Fargate, so its size is Fargate's smallest pairing. It scales on the ticket queue (worker.tf): none runs until a
    # job waits, and it stops once the queue has been empty for idle_minutes.
    ticket_worker = {
      cpu           = 256
      memory        = 512
      desired_count = 0
      min_capacity  = 0
      max_capacity  = 1
      idle_minutes  = 15
    }

    # Runs Pi (Node), clones every repository per job, and runs their mise installs and checks, and its docker sidecar
    # runs their compose stacks, all within this task's CPU and memory. It runs one job at a time; scale by task count.
    # It has an EC2 instance of its own (see ecs_cluster below), so it takes most of an m7g.large (2 vCPU, 8 GiB); the
    # ticket workers and cron jobs run on Fargate instead. Its CPU stays below the instance's 2048 units, so the task
    # places even when the instance registers fewer or holds anything else. On a smaller instance, a compose stack and
    # a build ran short of CPU.
    #
    # It scales on the agent queue (worker.tf), as the ticket worker does, and its instance comes and goes with it.
    agent_worker = {
      cpu           = 1792
      memory        = 7168
      desired_count = 0
      min_capacity  = 0
      max_capacity  = 1
      idle_minutes  = 15
    }

    # Every 15 minutes by default (var.schedules), so a ticket is implemented soon after a person approves it. The ticket queue keeps messages
    # for 2 hours (sqs.tf), about eight runs; var.schedules validates scan_tickets against it.
    scan_tickets_cron = {
      schedule_expression = var.schedules.scan_tickets
      schedule_enabled    = true
      cpu                 = 256
      memory              = 512
    }

    # Every 2 minutes by default (var.schedules), so a revision starts soon after a reviewer mentions SAL. Each run makes at least one GitHub call
    # per repository, against the GitHub App installation's rate limit, which every project and the agent worker share.
    scan_pull_requests_cron = {
      schedule_expression = var.schedules.scan_pull_requests
      schedule_enabled    = true
      cpu                 = 256
      memory              = 512
    }
  }

  # The deployment's one review intake (cron.tf), every minute by default (var.schedules), so a review starts soon after
  # someone asks. Each run makes one GitHub search per org, against search's own limit of 30 a minute, and reads only the
  # pull requests it returns. It is no project's, so it is not in defaults, and overrides cannot size it.
  review_intake_cron = {
    schedule_enabled = true
    cpu              = 256
    memory           = 512
  }

  # The agent workers run on SAL's cluster's EC2 capacity provider. The ticket workers and cron jobs run on Fargate and
  # take no capacity provider.
  agent_capacity_providers = [
    {
      capacity_provider = module.ecs_cluster.ecs_cluster_capacity_provider
      base              = 1
      weight            = 100
    }
  ]

  # locals.tf builds each task's environment as a map; the ECS modules take a list.
  task_env = {
    for key in keys(local.projects) : key => {
      for task, env in {
        ticket_worker           = local.ticket_worker_env[key]
        agent_worker            = local.agent_worker_env[key]
        scan_tickets_cron       = local.scan_tickets_cron_env[key]
        scan_pull_requests_cron = local.scan_pull_requests_cron_env[key]
      } : task => [for name, value in env : { name = name, value = value }]
    }
  }

  # Each project's sizing and schedule: the defaults, with any field its overrides set.
  settings = {
    for key in keys(local.projects) : key => {
      for task, fields in local.defaults : task => {
        for field, value in fields : field => coalesce(try(var.overrides[key][task][field], null), value)
      }
    }
  }
}

# SAL's own cluster. It holds one EC2 instance for each agent task the projects run, so the instance count follows the
# agent workers' counts: ECS managed scaling adds an instance when an agent task starts and removes it once empty, down
# to the agents' min_capacity. The ticket workers and cron jobs run on Fargate in the same cluster, not on these
# instances.
module "ecs_cluster" {
  source  = "project-init/ec2-backed-ecs/aws"
  version = "v0.6.0"

  environment = var.environment
  name        = "sal"
  vpc_id      = var.vpc_id
  subnets     = var.private_subnet_ids

  instance_type           = var.cluster.instance_type
  container_insights_mode = var.cluster.container_insights_mode
  root_volume_size        = var.cluster.root_volume_size
  minimum_asg_size        = sum(concat([0], [for settings in values(local.settings) : settings.agent_worker.min_capacity]))
  # One instance more per project, so the deploy's startup check of each agent worker (scripts/worker/check.sh) can
  # place while every agent task is busy.
  maximum_asg_size = sum(concat([0], [for settings in values(local.settings) : settings.agent_worker.max_capacity])) + length(local.projects)

  # Each project's agent scales in on its own queue, so a scale-in must remove only an empty instance, never another
  # project's busy one.
  managed_termination_protection = true
}
