output "ecs_cluster_name" {
  value       = module.ecs_cluster.name
  description = "ECS cluster name"
}

output "ecs_cluster_arn" {
  value       = module.ecs_cluster.arn
  description = "ECS cluster ARN"
}

output "ecs_cluster_id" {
  value       = module.ecs_cluster.id
  description = "ECS cluster id"
}

output "ecs_cluster_role_name" {
  value       = module.ecs_cluster.role_name
  description = "IAM role name"
}

output "ecs_cluster_capacity_provider" {
  value       = aws_ecs_capacity_provider.ecs.name
  description = "Name of the Capacity Provider for the ECS Cluster."
}

output "launch_template_arn" {
  value       = aws_launch_template.ec2.arn
  description = "ARN of the instances' launch template."
}

output "autoscaling_group_arn" {
  value       = aws_autoscaling_group.ec2.arn
  description = "ARN of the instances' Auto Scaling group."
}

output "instance_role_arn" {
  value       = aws_iam_role.ec2.arn
  description = "ARN of the instances' IAM role, which their instance profile holds; not ecs_cluster_role_name."
}

output "instance_profile_arn" {
  value       = aws_iam_instance_profile.ecs_node.arn
  description = "ARN of the instances' instance profile."
}

output "node_security_group_id" {
  value       = aws_security_group.ecs_node_sg.id
  description = "ID of the instances' security group."
}
