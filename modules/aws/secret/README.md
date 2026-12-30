# Project Init AWS Secret

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                                  | Type        |
| ----------------------------------------------------------------------------------------------------------------------------------------------------- | ----------- |
| [aws_iam_policy.api_secret_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy)                            | resource    |
| [aws_kms_key.secret](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/kms_key)                                             | resource    |
| [aws_secretsmanager_secret.secret](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret)                 | resource    |
| [aws_secretsmanager_secret_version.secret](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/secretsmanager_secret_version) | resource    |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity)                         | data source |
| [aws_iam_policy_document.api_secret_policy](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)       | data source |
| [aws_iam_policy_document.secret](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)                  | data source |

## Inputs

| Name                                                                                                      | Description                                                                                                                      | Type          | Default | Required |
| --------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- | ------------- | ------- | :------: |
| <a name="input_environment"></a> [environment](#input_environment)                                        | The environment the secret will exist in.                                                                                        | `string`      | n/a     |   yes    |
| <a name="input_recovery_window_in_days"></a> [recovery\_window\_in\_days](#input_recovery_window_in_days) | How many days Secrets Manager can restore the secret after it is deleted, from 7 to 30.                                          | `number`      | `7`     |    no    |
| <a name="input_secret_map"></a> [secret\_map](#input_secret_map)                                          | The initial key value pairs to put in the secret. These should only serve as placeholders, not the actual values held long term. | `map(string)` | `{}`    |    no    |
| <a name="input_secret_name"></a> [secret\_name](#input_secret_name)                                       | The common use name of the secret.                                                                                               | `string`      | n/a     |   yes    |

## Outputs

| Name                                                                                     | Description                                      |
| ---------------------------------------------------------------------------------------- | ------------------------------------------------ |
| <a name="output_kms_key_arn"></a> [kms\_key\_arn](#output_kms_key_arn)                   | The ARN of the KMS key that encrypts the secret. |
| <a name="output_secret_arn"></a> [secret\_arn](#output_secret_arn)                       | The ARN of the secret                            |
| <a name="output_secret_id"></a> [secret\_id](#output_secret_id)                          | The ID of the secret                             |
| <a name="output_secret_name"></a> [secret\_name](#output_secret_name)                    | The name of the secret                           |
| <a name="output_secret_policy_arn"></a> [secret\_policy\_arn](#output_secret_policy_arn) | The readonly policy for the secret.              |

<!-- END_TF_DOCS -->
