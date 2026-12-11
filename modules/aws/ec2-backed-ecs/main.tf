locals {
  ecs_cluster_name      = var.name
  ecs_cluster_full_name = "${var.environment}-${local.ecs_cluster_name}"
}

# EC2

data "aws_ssm_parameter" "ecs_node_ami" {
  name = "/aws/service/ecs/optimized-ami/amazon-linux-2023/arm64/recommended/image_id"
}

# The AMI's root device name, so a root_volume_size resizes the device the AMI boots from. Read only when one is set.
data "aws_ami" "ecs_node" {
  count  = var.root_volume_size == null ? 0 : 1
  owners = ["amazon"]

  filter {
    name   = "image-id"
    values = [data.aws_ssm_parameter.ecs_node_ami.value]
  }
}

resource "aws_launch_template" "ec2" {
  name_prefix            = "${local.ecs_cluster_full_name}-"
  image_id               = data.aws_ssm_parameter.ecs_node_ami.value
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.ecs_node_sg.id]

  iam_instance_profile { arn = aws_iam_instance_profile.ecs_node.arn }
  monitoring { enabled = true }

  # Without a root_volume_size, the instances keep the AMI's root volume.
  dynamic "block_device_mappings" {
    for_each = data.aws_ami.ecs_node
    content {
      device_name = block_device_mappings.value.root_device_name

      ebs {
        volume_size           = var.root_volume_size
        volume_type           = "gp3"
        encrypted             = true
        delete_on_termination = true
      }
    }
  }

  user_data = base64encode(<<-EOF
      #!/bin/bash
      echo ECS_CLUSTER=${module.ecs_cluster.name} >> /etc/ecs/ecs.config;
      echo ECS_IMAGE_PULL_BEHAVIOR=prefer-cached >> /etc/ecs/ecs.config;
    EOF
  )
}

resource "aws_autoscaling_group" "ec2" {
  name_prefix               = "${local.ecs_cluster_full_name}-asg-"
  vpc_zone_identifier       = var.subnets
  min_size                  = var.minimum_asg_size
  max_size                  = var.maximum_asg_size
  health_check_grace_period = 0
  health_check_type         = "EC2"
  # Managed termination protection needs every instance protected from scale-in; ECS then lifts the protection from
  # the instances that run no tasks.
  protect_from_scale_in = var.managed_termination_protection

  launch_template {
    id      = aws_launch_template.ec2.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = local.ecs_cluster_full_name
    propagate_at_launch = true
  }

  tag {
    key                 = "AmazonECSManaged"
    value               = "true"
    propagate_at_launch = true
  }
}

resource "aws_security_group" "ecs_node_sg" {
  name_prefix = "${local.ecs_cluster_full_name}-sg-"
  vpc_id      = var.vpc_id

  egress {
    from_port   = 0
    to_port     = 65535
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

data "aws_iam_policy_document" "ec2" {
  statement {
    actions = ["sts:AssumeRole"]
    effect  = "Allow"

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ec2" {
  name_prefix        = "${local.ecs_cluster_full_name}-role"
  assume_role_policy = data.aws_iam_policy_document.ec2.json
}

resource "aws_iam_role_policy_attachment" "ec2" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEC2ContainerServiceforEC2Role"
}

resource "aws_iam_instance_profile" "ecs_node" {
  name_prefix = "${local.ecs_cluster_full_name}-profile"
  path        = "/ecs/instance/"
  role        = aws_iam_role.ec2.name
}

# ECS

module "label" {
  source  = "cloudposse/label/null"
  version = "0.25.0"

  environment = var.environment
  name        = local.ecs_cluster_name
}

module "ecs_cluster" {
  source  = "cloudposse/ecs-cluster/aws"
  version = "2.0.0"

  container_insights_mode    = var.container_insights_mode
  capacity_providers_fargate = false

  context = module.label.context
}

# This is used to enable more ENIs to exist on an instance. It is an account-wide default, so only one cluster per
# account should manage it.
resource "aws_ecs_account_setting_default" "vpcTrunking" {
  count = var.manage_account_settings ? 1 : 0

  name  = "awsvpcTrunking"
  value = "enabled"
}

moved {
  from = aws_ecs_account_setting_default.vpcTrunking
  to   = aws_ecs_account_setting_default.vpcTrunking[0]
}

resource "aws_ecs_capacity_provider" "ecs" {
  name = local.ecs_cluster_full_name

  auto_scaling_group_provider {
    auto_scaling_group_arn         = aws_autoscaling_group.ec2.arn
    managed_termination_protection = var.managed_termination_protection ? "ENABLED" : "DISABLED"

    managed_scaling {
      maximum_scaling_step_size = 2
      minimum_scaling_step_size = 1
      status                    = "ENABLED"
      target_capacity           = 100
    }
  }
}

resource "aws_ecs_cluster_capacity_providers" "ecs" {
  cluster_name       = local.ecs_cluster_full_name
  capacity_providers = [aws_ecs_capacity_provider.ecs.name]

  default_capacity_provider_strategy {
    capacity_provider = aws_ecs_capacity_provider.ecs.name
    base              = 1
    weight            = 100
  }
}