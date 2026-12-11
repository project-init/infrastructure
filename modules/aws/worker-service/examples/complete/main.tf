module "worker" {
  source = "project-init/worker-service/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"
}

# A worker with a sidecar: the main container shares a volume with it, reaches it on localhost, and starts only once
# its health check passes.
module "worker_with_sidecar" {
  source = "project-init/worker-service/aws"
  # version = "vX.X.X"

  environment      = "staging"
  ecs_cluster_arn  = "arn:aws:ecs:us-east-1:123456789012:cluster/staging-ecs-cluster"
  ecs_cluster_name = "staging-ecs-cluster"
  worker_name      = "worker"
  service_name     = "example"
  subnets          = ["subnet-1", "subnet-2"]
  security_groups  = []
  vpc_id           = "vpc-id"
  image            = "example/worker:v1.0.0"

  volumes      = [{ name = "shared" }]
  mount_points = [{ source_volume = "shared", container_path = "/shared" }]

  sidecars = [{
    name         = "collector"
    image        = "example/collector:v1.0.0"
    command      = ["--config=/etc/collector.yaml"]
    mount_points = [{ source_volume = "shared", container_path = "/shared" }]
    health_check = { command = ["CMD", "/collector", "healthcheck"] }
  }]

  container_dependencies = [{ container_name = "collector", condition = "HEALTHY" }]
}

# A worker that scales on the queue it consumes: no tasks while the queue is idle, one once a message arrives.
module "worker_scaled_on_queue" {
  source = "project-init/worker-service/aws"
  # version = "vX.X.X"

  environment      = "staging"
  ecs_cluster_arn  = "arn:aws:ecs:us-east-1:123456789012:cluster/staging-ecs-cluster"
  ecs_cluster_name = "staging-ecs-cluster"
  worker_name      = "jobs"
  service_name     = "example"
  subnets          = ["subnet-1", "subnet-2"]
  security_groups  = []
  vpc_id           = "vpc-id"
  image            = "example/worker:v1.0.0"

  desired_count = 0
  min_capacity  = 0
  max_capacity  = 1

  sqs_scaling = {
    queue_name = "example-jobs-staging"
  }
}

# A worker that always runs one task and adds two more at a time, up to five, while 50 or more messages wait for five
# minutes.
module "worker_scaled_on_backlog" {
  source = "project-init/worker-service/aws"
  # version = "vX.X.X"

  environment      = "staging"
  ecs_cluster_arn  = "arn:aws:ecs:us-east-1:123456789012:cluster/staging-ecs-cluster"
  ecs_cluster_name = "staging-ecs-cluster"
  worker_name      = "events"
  service_name     = "example"
  subnets          = ["subnet-1", "subnet-2"]
  security_groups  = []
  vpc_id           = "vpc-id"
  image            = "example/worker:v1.0.0"

  desired_count = 1
  min_capacity  = 1
  max_capacity  = 5

  sqs_scaling = {
    queue_name          = "example-events-staging"
    scale_out_threshold = 50
    scale_out_minutes   = 5
    scale_out_step      = 2
  }
}
