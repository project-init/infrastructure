# Project Init AWS EC2 Backed ECS

## Usage

Check our [Examples](examples) for full usage information.

### Scaling to zero instances

ECS managed scaling adds an instance when a task needs one and removes instances that run no tasks, down to
`minimum_asg_size`. Set it to 0 to run no instances while no task needs one:

```hcl
minimum_asg_size               = 0
maximum_asg_size               = 3
managed_termination_protection = true
```

Without `managed_termination_protection`, the Auto Scaling group chooses which instance to terminate on a scale-in, and
may pick one that runs a task while another sits empty. That happens whenever services scale in on their own, such as
workers that scale on a queue. With it, the group protects every instance it launches from scale-in, and ECS lifts the
protection only from instances that run no tasks, so a scale-in removes only empty instances. Instances that are already
running when you turn it on get ECS's protection once they run a task.

A protected instance blocks the group from terminating it. To destroy the cluster, first stop its services, or set
`managed_termination_protection = false` and apply.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                                   | Type        |
| ------------------------------------------------------------------------------------------------------------------------------------------------------ | ----------- |
| [aws_autoscaling_group.ec2](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/autoscaling_group)                             | resource    |
| [aws_ecs_account_setting_default.vpcTrunking](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_account_setting_default) | resource    |
| [aws_ecs_capacity_provider.ecs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_capacity_provider)                     | resource    |
| [aws_ecs_cluster_capacity_providers.ecs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_cluster_capacity_providers)   | resource    |
| [aws_iam_instance_profile.ecs_node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_instance_profile)                  | resource    |
| [aws_iam_role.ec2](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role)                                               | resource    |
| [aws_iam_role_policy_attachment.ec2](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment)           | resource    |
| [aws_launch_template.ec2](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/launch_template)                                 | resource    |
| [aws_security_group.ecs_node_sg](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/security_group)                           | resource    |
| [aws_ami.ecs_node](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ami)                                                 | data source |
| [aws_iam_policy_document.ec2](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)                      | data source |
| [aws_ssm_parameter.ecs_node_ami](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter)                         | data source |

## Inputs

| Name                                                                                                                          | Description                                                                                                                                                                                                                                                                                                                                                                                                                   | Type           | Default         | Required |
| ----------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------- | --------------- | :------: |
| <a name="input_container_insights_mode"></a> [container\_insights\_mode](#input_container_insights_mode)                      | Level of container insights to have.                                                                                                                                                                                                                                                                                                                                                                                          | `string`       | `"disabled"`    |    no    |
| <a name="input_environment"></a> [environment](#input_environment)                                                            | The name of the environment to produce the cluster in.                                                                                                                                                                                                                                                                                                                                                                        | `string`       | n/a             |   yes    |
| <a name="input_instance_type"></a> [instance\_type](#input_instance_type)                                                     | The instance type to use for the instances in the cluster.                                                                                                                                                                                                                                                                                                                                                                    | `string`       | `"c7g.medium"`  |    no    |
| <a name="input_manage_account_settings"></a> [manage\_account\_settings](#input_manage_account_settings)                      | Whether this cluster manages the account-wide ECS default that enables awsvpcTrunking. Set it to false on every cluster in an account but one, so only one state owns the setting.                                                                                                                                                                                                                                            | `bool`         | `false`         |    no    |
| <a name="input_managed_termination_protection"></a> [managed\_termination\_protection](#input_managed_termination_protection) | Whether ECS keeps the Auto Scaling group from terminating an instance that runs tasks. When true, the group protects every instance it launches from scale-in, and ECS lifts the protection only from instances that run no tasks, so a scale-in removes only empty instances. Set it when tasks scale in and out on their own, such as workers that scale on a queue, so one task's scale-in never stops another's instance. | `bool`         | `false`         |    no    |
| <a name="input_maximum_asg_size"></a> [maximum\_asg\_size](#input_maximum_asg_size)                                           | The maximum number of ecs instances to have in the cluster.                                                                                                                                                                                                                                                                                                                                                                   | `number`       | `1`             |    no    |
| <a name="input_minimum_asg_size"></a> [minimum\_asg\_size](#input_minimum_asg_size)                                           | The minimum number of ec2 instances to have in the cluster. Set 0 to let ECS managed scaling remove every instance while no task needs one.                                                                                                                                                                                                                                                                                   | `number`       | `1`             |    no    |
| <a name="input_name"></a> [name](#input_name)                                                                                 | The cluster's name. The cluster, its capacity provider, and its EC2 resources are named <environment>-<name>, so a second cluster in the same account needs its own name.                                                                                                                                                                                                                                                     | `string`       | `"ecs-cluster"` |    no    |
| <a name="input_root_volume_size"></a> [root\_volume\_size](#input_root_volume_size)                                           | The size, in GB, of each instance's gp3 root volume, which holds the images and containers its tasks run. Leave it null to keep the AMI's size, 30 GB for the ECS-optimized Amazon Linux 2023 AMI.                                                                                                                                                                                                                            | `number`       | `null`          |    no    |
| <a name="input_subnets"></a> [subnets](#input_subnets)                                                                        | The subnets the cluster will go in to.                                                                                                                                                                                                                                                                                                                                                                                        | `list(string)` | n/a             |   yes    |
| <a name="input_vpc_id"></a> [vpc\_id](#input_vpc_id)                                                                          | The VPC ID.                                                                                                                                                                                                                                                                                                                                                                                                                   | `string`       | n/a             |   yes    |

## Outputs

| Name                                                                                                                          | Description                                                                                       |
| ----------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| <a name="output_autoscaling_group_arn"></a> [autoscaling\_group\_arn](#output_autoscaling_group_arn)                          | ARN of the instances' Auto Scaling group.                                                         |
| <a name="output_ecs_cluster_arn"></a> [ecs\_cluster\_arn](#output_ecs_cluster_arn)                                            | ECS cluster ARN                                                                                   |
| <a name="output_ecs_cluster_capacity_provider"></a> [ecs\_cluster\_capacity\_provider](#output_ecs_cluster_capacity_provider) | Name of the Capacity Provider for the ECS Cluster.                                                |
| <a name="output_ecs_cluster_id"></a> [ecs\_cluster\_id](#output_ecs_cluster_id)                                               | ECS cluster id                                                                                    |
| <a name="output_ecs_cluster_name"></a> [ecs\_cluster\_name](#output_ecs_cluster_name)                                         | ECS cluster name                                                                                  |
| <a name="output_ecs_cluster_role_name"></a> [ecs\_cluster\_role\_name](#output_ecs_cluster_role_name)                         | IAM role name                                                                                     |
| <a name="output_instance_profile_arn"></a> [instance\_profile\_arn](#output_instance_profile_arn)                             | ARN of the instances' instance profile.                                                           |
| <a name="output_instance_role_arn"></a> [instance\_role\_arn](#output_instance_role_arn)                                      | ARN of the instances' IAM role, which their instance profile holds; not ecs\_cluster\_role\_name. |
| <a name="output_launch_template_arn"></a> [launch\_template\_arn](#output_launch_template_arn)                                | ARN of the instances' launch template.                                                            |
| <a name="output_node_security_group_id"></a> [node\_security\_group\_id](#output_node_security_group_id)                      | ID of the instances' security group.                                                              |

<!-- END_TF_DOCS -->
