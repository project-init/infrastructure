# Project Init AWS Subdomain

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                                     | Type     |
| -------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| [aws_acm_certificate.domain](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate)                                | resource |
| [aws_acm_certificate_validation.cert_validation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate_validation) | resource |
| [aws_route53_record.cert_validation_record](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record)                  | resource |
| [aws_route53_zone.zone](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_zone)                                        | resource |

## Inputs

| Name                                                                      | Description                                                                                  | Type     | Default | Required |
| ------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- | -------- | ------- | :------: |
| <a name="input_domain"></a> [domain](#input_domain)                       | The domain to build the subdomain off of.                                                    | `string` | n/a     |   yes    |
| <a name="input_domain_prefix"></a> [domain\_prefix](#input_domain_prefix) | The prefix of the domain. This is the initial part of the subdomain (e.g. <sub>.domain.com). | `string` | n/a     |   yes    |

## Outputs

| Name                                                                                           | Description                                               |
| ---------------------------------------------------------------------------------------------- | --------------------------------------------------------- |
| <a name="output_acm_certificate_arn"></a> [acm\_certificate\_arn](#output_acm_certificate_arn) | The ARN of the ACM Certificate created for the Subdomain. |
| <a name="output_zone_id"></a> [zone\_id](#output_zone_id)                                      | The id of the route53 zone created for the subdomain.     |

<!-- END_TF_DOCS -->
