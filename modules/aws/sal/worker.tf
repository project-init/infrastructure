# For each project, consumes the project's ticket queue, copies each job's ticket from its source to the context bucket,
# and queues an assess or implement job on the project's agent queue for each ticket that needs one.
module "ticket_worker" {
  source   = "project-init/worker-service/aws"
  version  = "0.6.0"
  for_each = local.projects

  # Common
  environment = var.environment
  # The service is named <service_name>-worker-<worker_name>; scripts/worker/check.sh and scripts/deploy/healthcheck.sh
  # find it by that name.
  service_name = each.value.name
  worker_name  = "ticket"

  # ECS Cluster/Service
  ecs_cluster_name   = module.ecs_cluster.ecs_cluster_name
  ecs_cluster_arn    = module.ecs_cluster.ecs_cluster_arn
  subnets            = var.private_subnet_ids
  security_groups    = []
  use_ec2            = false
  capacity_providers = []
  # The AWS provider changes a service's capacity provider strategy, as moving off the EC2 capacity provider does,
  # only with a forced deployment. worker-service forces one itself only for services that name capacity providers.
  force_new_deployment = true

  # ECS Task
  image                 = each.value.images.worker
  environment_variables = local.task_env[each.key].ticket_worker
  secrets               = local.task_secrets[each.value.source].ticket_worker

  cpu    = local.settings[each.key].ticket_worker.cpu
  memory = local.settings[each.key].ticket_worker.memory

  desired_count = local.settings[each.key].ticket_worker.desired_count
  min_capacity  = local.settings[each.key].ticket_worker.min_capacity
  max_capacity  = local.settings[each.key].ticket_worker.max_capacity

  # Scale on the ticket queue: a waiting job starts a task, and an idle queue stops it.
  sqs_scaling = {
    queue_name   = module.ticket_queue[each.key].queue_name
    idle_minutes = local.settings[each.key].ticket_worker.idle_minutes
  }

  # Load Balancer/Routing
  vpc_id = var.vpc_id
}

resource "aws_iam_role_policy_attachment" "ticket_worker" {
  for_each = local.projects

  role       = module.ticket_worker[each.key].service_iam_role_name
  policy_arn = aws_iam_policy.ticket_worker[each.key].arn
}

locals {
  # Each agent task runs its own Docker daemon in a privileged Docker-in-Docker sidecar, at the version of the CLI in
  # docker/worker/Dockerfile (DOCKER_CLI_IMAGE_TAG); change them together. dockerd listens only on the task's
  # loopback address, so only the task reaches it, without TLS.
  docker_host  = "tcp://127.0.0.1:2375"
  docker_image = "docker:28.5.1-dind"
}

# For each project, consumes the project's agent queue and runs assess, implement, and revise-pull-request jobs one at
# a time.
module "agent_worker" {
  source   = "project-init/worker-service/aws"
  version  = "0.6.0"
  for_each = local.projects

  # Common
  environment  = var.environment
  service_name = each.value.name
  worker_name  = "agent"

  # ECS Cluster/Service
  ecs_cluster_name   = module.ecs_cluster.ecs_cluster_name
  ecs_cluster_arn    = module.ecs_cluster.ecs_cluster_arn
  subnets            = var.private_subnet_ids
  security_groups    = []
  use_ec2            = true
  capacity_providers = local.agent_capacity_providers

  # An agent task takes most of its instance, so a new one cannot start beside the old: a deployment stops the old
  # task first. A job it was running returns to the queue and runs again, resuming its stored session.
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  # ECS Task
  image                 = each.value.images.worker
  environment_variables = local.task_env[each.key].agent_worker
  secrets               = local.task_secrets[each.value.source].agent_worker

  cpu    = local.settings[each.key].agent_worker.cpu
  memory = local.settings[each.key].agent_worker.memory

  desired_count = local.settings[each.key].agent_worker.desired_count
  min_capacity  = local.settings[each.key].agent_worker.min_capacity
  max_capacity  = local.settings[each.key].agent_worker.max_capacity

  # Scale on the agent queue. A running job stays in flight, so the service scales in only once every job has
  # finished; ECS then removes the instance it ran on.
  sqs_scaling = {
    queue_name   = module.agent_queue[each.key].queue_name
    idle_minutes = local.settings[each.key].agent_worker.idle_minutes
  }

  # The docker sidecar. Compose resolves bind mounts such as ${PWD} on the client's side, so the daemon must see the
  # workspace at the worker's workRoot, /work. Its images live in their own volume, on the instance's disk
  # (cluster.root_volume_size), not in an overlay inside the container's. The worker starts once the daemon answers.
  volumes      = [{ name = "work" }, { name = "docker" }]
  mount_points = [{ source_volume = "work", container_path = "/work" }]
  sidecars = [{
    name  = "docker"
    image = local.docker_image
    # Naming dockerd keeps the image's entrypoint from adding its default listeners, such as tcp://0.0.0.0:2375,
    # which would clash with this one. --tls=false says plainly that this listener has no TLS.
    command     = ["dockerd", "--host=${local.docker_host}", "--tls=false"]
    environment = [{ name = "DOCKER_TLS_CERTDIR", value = "" }]
    privileged  = true
    mount_points = [
      { source_volume = "work", container_path = "/work" },
      { source_volume = "docker", container_path = "/var/lib/docker" },
    ]
    health_check = {
      command      = ["CMD", "docker", "--host=${local.docker_host}", "info"]
      interval     = 5
      start_period = 30
    }
  }]
  container_dependencies = [{ container_name = "docker", condition = "HEALTHY" }]

  # Load Balancer/Routing
  vpc_id = var.vpc_id
}

resource "aws_iam_role_policy_attachment" "agent_worker" {
  for_each = local.projects

  role       = module.agent_worker[each.key].service_iam_role_name
  policy_arn = aws_iam_policy.agent_worker[each.key].arn
}
