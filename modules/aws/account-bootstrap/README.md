# Project Init AWS Account Bootstrap

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                                      | Type     |
| --------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| [aws_iam_openid_connect_provider.github](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_openid_connect_provider)         | resource |
| [aws_s3_bucket.tofu_state](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket)                                         | resource |
| [aws_s3_bucket_public_access_block.tofu_state](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_versioning.tofu_state](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning)                   | resource |
| [random_uuid.tofu_state_suffix](https://registry.terraform.io/providers/hashicorp/random/latest/docs/resources/uuid)                                      | resource |

## Inputs

| Name                                                                                                               | Description                                                                | Type     | Default | Required |
| ------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------- | -------- | ------- | :------: |
| <a name="input_aws_account_short_name"></a> [aws\_account\_short\_name](#input_aws_account_short_name)             | The shortened name of the AWS Account which must be 15 characters or less. | `string` | `""`    |    no    |
| <a name="input_state_bucket_name_override"></a> [state\_bucket\_name\_override](#input_state_bucket_name_override) | The full bucket name being used to store tofu state.                       | `string` | `""`    |    no    |

## Outputs

No outputs.
<!-- END_TF_DOCS -->
