module "ecs_cluster" {
  source = "project-init/ec2-backed-ecs/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  environment             = "staging"
  vpc_id                  = "vpc-id"
  manage_account_settings = true
  subnets                 = ["subnet-1", "subnet-2"]

  instance_type    = "c7g.xlarge"
  root_volume_size = 50
  minimum_asg_size = 1
  maximum_asg_size = 3
}

# A second cluster in the same account needs its own name, and leaves the account-wide settings to the first.
module "second_ecs_cluster" {
  source = "project-init/ec2-backed-ecs/aws"
  # version = "vX.X.X"

  environment = "staging"
  name        = "sal"
  vpc_id      = "vpc-id"
  subnets     = ["subnet-1", "subnet-2"]
}

# A cluster that runs no instances while no task needs one. ECS adds an instance for each task that needs one and
# removes only instances that run no tasks.
module "scale_to_zero_ecs_cluster" {
  source = "project-init/ec2-backed-ecs/aws"
  # version = "vX.X.X"

  environment = "staging"
  name        = "workers"
  vpc_id      = "vpc-id"
  subnets     = ["subnet-1", "subnet-2"]

  minimum_asg_size               = 0
  maximum_asg_size               = 3
  managed_termination_protection = true
}
