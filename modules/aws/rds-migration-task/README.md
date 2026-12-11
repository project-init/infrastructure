# Project Init AWS RDS Migration Task

Module used to set up an ECS task to be run in GH Actions to perform a postgres migration.

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                                              | Type        |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------- |
| [aws_cloudwatch_log_group.migration_logs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudwatch_log_group)                       | resource    |
| [aws_ecs_task_definition.migration](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_task_definition)                              | resource    |
| [aws_iam_policy.migrator_exec_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy)                                     | resource    |
| [aws_iam_policy.migrator_secrets_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy)                                  | resource    |
| [aws_iam_role.migrator](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role)                                                     | resource    |
| [aws_iam_role_policy_attachment.migrator_exec_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment)     | resource    |
| [aws_iam_role_policy_attachment.migrator_rds_auth_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment) | resource    |
| [aws_iam_role_policy_attachment.migrator_secrets_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment)  | resource    |
| [aws_iam_role_policy_attachment.migrator_service_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment)  | resource    |
| [aws_ssm_parameter.migration_security_group](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ssm_parameter)                           | resource    |
| [aws_ssm_parameter.migration_subnet](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ssm_parameter)                                   | resource    |
| [aws_iam_policy_document.migrator_assume_role_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)         | data source |
| [aws_iam_policy_document.migrator_exec_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)                | data source |
| [aws_iam_policy_document.migrator_secrets_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)             | data source |

## Inputs

| Name                                                                                                                       | Description                                                               | Type                                                                                             | Default | Required |
| -------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------ | ------- | :------: |
| <a name="input_enable_repository_credentials"></a> [enable\_repository\_credentials](#input_enable_repository_credentials) | Whether or not to create IAM permissions for private registry image pull. | `bool`                                                                                           | `false` |    no    |
| <a name="input_environment"></a> [environment](#input_environment)                                                         | The name of the environment the migration is happening.                   | `string`                                                                                         | n/a     |   yes    |
| <a name="input_image"></a> [image](#input_image)                                                                           | The docker image to use for the container.                                | `string`                                                                                         | n/a     |   yes    |
| <a name="input_permissions_boundary_arn"></a> [permissions\_boundary\_arn](#input_permissions_boundary_arn)                | ARN for the IAM permissions boundary to attach to the task execution role | `string`                                                                                         | `null`  |    no    |
| <a name="input_rds"></a> [rds](#input_rds)                                                                                 | n/a                                                                       | <pre>object({<br/> endpoint = string<br/> database = string<br/> username = string<br/> })</pre> | n/a     |   yes    |
| <a name="input_rds_user_policy_arn"></a> [rds\_user\_policy\_arn](#input_rds_user_policy_arn)                              | The ARN of the rds user policy that can run migrations.                   | `string`                                                                                         | n/a     |   yes    |
| <a name="input_repository_credentials_arn"></a> [repository\_credentials\_arn](#input_repository_credentials_arn)          | ARN of Secrets Manager secret containing private registry credentials.    | `string`                                                                                         | `null`  |    no    |
| <a name="input_security_group_id"></a> [security\_group\_id](#input_security_group_id)                                     | The id of the security group to use for the task.                         | `string`                                                                                         | n/a     |   yes    |
| <a name="input_service_name"></a> [service\_name](#input_service_name)                                                     | The name of the service.                                                  | `string`                                                                                         | n/a     |   yes    |
| <a name="input_subnet_id"></a> [subnet\_id](#input_subnet_id)                                                              | The subnet to run the task in.                                            | `string`                                                                                         | n/a     |   yes    |
| <a name="input_use_ec2"></a> [use\_ec2](#input_use_ec2)                                                                    | Whether to deploy the service on an ec2 backed service or fargate.        | `bool`                                                                                           | `false` |    no    |

## Outputs

No outputs.
<!-- END_TF_DOCS -->
