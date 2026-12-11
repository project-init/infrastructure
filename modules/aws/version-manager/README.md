# Project Init AWS Version Manager

Module used to help manage the version of the service deployed.

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                              | Type        |
| --------------------------------------------------------------------------------------------------------------------------------- | ----------- |
| [aws_ssm_parameter.service_version](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ssm_parameter)    | resource    |
| [aws_ssm_parameter.service_version](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ssm_parameter) | data source |

## Inputs

| Name                                                                            | Description                        | Type     | Default | Required |
| ------------------------------------------------------------------------------- | ---------------------------------- | -------- | ------- | :------: |
| <a name="input_environment"></a> [environment](#input_environment)              | The environment being deployed to. | `string` | n/a     |   yes    |
| <a name="input_service_name"></a> [service\_name](#input_service_name)          | The name of the service.           | `string` | n/a     |   yes    |
| <a name="input_service_version"></a> [service\_version](#input_service_version) | The version of the service.        | `string` | n/a     |   yes    |

## Outputs

| Name                                                                              | Description |
| --------------------------------------------------------------------------------- | ----------- |
| <a name="output_service_version"></a> [service\_version](#output_service_version) | n/a         |

<!-- END_TF_DOCS -->
