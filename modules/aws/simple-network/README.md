# Project Init AWS Simple Network

Module used to set up vpc and subnets to be used in a single AWS Account.

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

No resources.

## Inputs

| Name                                                                                     | Description                                                                                                                                                      | Type           | Default | Required |
| ---------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------- | ------- | :------: |
| <a name="input_account_name"></a> [account\_name](#input_account_name)                   | The account name to create the vpc in. Will be used as the vpc name.                                                                                             | `string`       | n/a     |   yes    |
| <a name="input_availability_zones"></a> [availability\_zones](#input_availability_zones) | List of availability zones for the VPC                                                                                                                           | `list(string)` | n/a     |   yes    |
| <a name="input_cidr_block"></a> [cidr\_block](#input_cidr_block)                         | CIDR block for the VPC                                                                                                                                           | `string`       | n/a     |   yes    |
| <a name="input_max_nats"></a> [max\_nats](#input_max_nats)                               | The most NAT gateways to create. Leave null for one in each availability zone; 1 costs less, but every private subnet loses outbound traffic if that zone fails. | `number`       | `null`  |    no    |

## Outputs

| Name                                                                                                        | Description                                 |
| ----------------------------------------------------------------------------------------------------------- | ------------------------------------------- |
| <a name="output_private_route_table_ids"></a> [private\_route\_table\_ids](#output_private_route_table_ids) | The route table ids of the private subnets. |
| <a name="output_private_subnet_ids"></a> [private\_subnet\_ids](#output_private_subnet_ids)                 | The ids of the private subnets.             |
| <a name="output_public_route_table_ids"></a> [public\_route\_table\_ids](#output_public_route_table_ids)    | The route table ids of the public subnets.  |
| <a name="output_public_subnet_ids"></a> [public\_subnet\_ids](#output_public_subnet_ids)                    | The ids of the public subnets.              |
| <a name="output_vpc_cidr_block"></a> [vpc\_cidr\_block](#output_vpc_cidr_block)                             | The cidr block of the created VPC.          |
| <a name="output_vpc_id"></a> [vpc\_id](#output_vpc_id)                                                      | The id of the created VPC.                  |

<!-- END_TF_DOCS -->
