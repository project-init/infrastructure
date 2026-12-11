# Project Init AWS VPN

Module used to set up a vpn in an AWS account.

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                  | Type        |
| ----------------------------------------------------------------------------------------------------- | ----------- |
| [aws_ami.openvpn](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/ami) | data source |

## Inputs

| Name                                                                                            | Description                                                                       | Type     | Default      | Required |
| ----------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------- | -------- | ------------ | :------: |
| <a name="input_admin_password"></a> [admin\_password](#input_admin_password)                    | Administrator password for VPN Access Server web interface                        | `string` | n/a          |   yes    |
| <a name="input_admin_username"></a> [admin\_username](#input_admin_username)                    | Administrator username for VPN Access Server web interface                        | `string` | n/a          |   yes    |
| <a name="input_environment"></a> [environment](#input_environment)                              | The environment where the vpn is being deployed.                                  | `string` | n/a          |   yes    |
| <a name="input_instance_type"></a> [instance\_type](#input_instance_type)                       | The EC2 instance type for the OpenVPN server                                      | `string` | `"t3.small"` |    no    |
| <a name="input_openvpn_product_code"></a> [openvpn\_product\_code](#input_openvpn_product_code) | The product code of the openvpn server type you want.                             | `string` | n/a          |   yes    |
| <a name="input_subnet_id"></a> [subnet\_id](#input_subnet_id)                                   | The subnet ID where the VPN instance will be launched (should be a public subnet) | `string` | n/a          |   yes    |
| <a name="input_vpc_id"></a> [vpc\_id](#input_vpc_id)                                            | The VPC ID where the VPN instance will be deployed                                | `string` | n/a          |   yes    |

## Outputs

| Name                                                                                                  | Description            |
| ----------------------------------------------------------------------------------------------------- | ---------------------- |
| <a name="output_vpn_security_group_id"></a> [vpn\_security\_group\_id](#output_vpn_security_group_id) | The security group id. |

<!-- END_TF_DOCS -->
