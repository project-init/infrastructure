# Project Init AWS Cognito

## Usage

### Terraform

Check our [Examples](examples) for full usage information.

### Golang

Check out our [gommon package](https://github.com/project-init/gommon/blob/main/pkg/auth/cognito.go) which is meant to
be used in conjunction with this module to ensure the environment setup is linked.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                           | Type        |
| ---------------------------------------------------------------------------------------------------------------------------------------------- | ----------- |
| [aws_cognito_identity_provider.apple](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_identity_provider)   | resource    |
| [aws_cognito_identity_provider.google](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_identity_provider)  | resource    |
| [aws_cognito_user_pool.user_pool](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_pool)               | resource    |
| [aws_cognito_user_pool_client.user_pool](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_pool_client) | resource    |
| [aws_cognito_user_pool_domain.user_pool](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_pool_domain) | resource    |
| [aws_iam_policy.cognito](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_policy)                               | resource    |
| [aws_iam_policy_document.user_pool](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)        | data source |

## Inputs

| Name                                                                                                                                                          | Description                                                                                                                                                  | Type                                                                                                                                                                                                                                         | Default  | Required |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------- | :------: |
| <a name="input_allow_admin_create_user_only"></a> [allow\_admin\_create\_user\_only](#input_allow_admin_create_user_only)                                     | Whether only an administrator can create users. True turns off self sign-up through the SignUp API and managed login; federated sign-in still creates users. | `bool`                                                                                                                                                                                                                                       | `false`  |    no    |
| <a name="input_apple_auth"></a> [apple\_auth](#input_apple_auth)                                                                                              | Sign in with Apple provider credentials. Null omits the Apple identity provider.                                                                             | <pre>object({<br/> client_id = string # the Sign in with Apple Services ID<br/> team_id = string<br/> key_id = string<br/> private_key = string # the .p8 key contents<br/> authorized_scopes = optional(string, "email name")<br/> })</pre> | `null`   |    no    |
| <a name="input_callback_urls"></a> [callback\_urls](#input_callback_urls)                                                                                     | Set of URLs allowed for callback. Needs to also be set in your google oauth app.                                                                             | `set(string)`                                                                                                                                                                                                                                | n/a      |   yes    |
| <a name="input_cognito_via_managed_login"></a> [cognito\_via\_managed\_login](#input_cognito_via_managed_login)                                               | Whether to add Email/Password to the managed login screen.                                                                                                   | `bool`                                                                                                                                                                                                                                       | `false`  |    no    |
| <a name="input_custom_attributes"></a> [custom\_attributes](#input_custom_attributes)                                                                         | n/a                                                                                                                                                          | <pre>set(object({<br/> data_type = string<br/> mutable = bool<br/> name = string<br/> required = bool<br/> }))</pre>                                                                                                                         | n/a      |   yes    |
| <a name="input_enable_deletion_protection"></a> [enable\_deletion\_protection](#input_enable_deletion_protection)                                             | Whether to enable or disable deletion protection.                                                                                                            | `bool`                                                                                                                                                                                                                                       | n/a      |   yes    |
| <a name="input_environment"></a> [environment](#input_environment)                                                                                            | The environment to deploy cognito in.                                                                                                                        | `string`                                                                                                                                                                                                                                     | n/a      |   yes    |
| <a name="input_google_auth"></a> [google\_auth](#input_google_auth)                                                                                           | n/a                                                                                                                                                          | <pre>object({<br/> client_id = string<br/> client_secret = string<br/> authorized_scopes = optional(string, "openid profile email")<br/> })</pre>                                                                                            | n/a      |   yes    |
| <a name="input_require_verification_before_email_update"></a> [require\_verification\_before\_email\_update](#input_require_verification_before_email_update) | Whether a changed email takes effect only after the user verifies the new address. False applies the new email at once, unverified.                          | `bool`                                                                                                                                                                                                                                       | `false`  |    no    |
| <a name="input_service_name"></a> [service\_name](#input_service_name)                                                                                        | The name of the service connecting to cognito.                                                                                                               | `string`                                                                                                                                                                                                                                     | n/a      |   yes    |
| <a name="input_user_pool_tier"></a> [user\_pool\_tier](#input_user_pool_tier)                                                                                 | The tier for the user pool. Must be LITE, ESSENTIALS, or PLUS.                                                                                               | `string`                                                                                                                                                                                                                                     | `"LITE"` |    no    |

## Outputs

| Name                                                                                        | Description                             |
| ------------------------------------------------------------------------------------------- | --------------------------------------- |
| <a name="output_client_id"></a> [client\_id](#output_client_id)                             | The ID of the client for the user pool. |
| <a name="output_cognito_policy_arn"></a> [cognito\_policy\_arn](#output_cognito_policy_arn) | The ARN of the user pool.               |
| <a name="output_endpoint"></a> [endpoint](#output_endpoint)                                 | The Endpoint of the user pool.          |
| <a name="output_env_variables"></a> [env\_variables](#output_env_variables)                 | n/a                                     |
| <a name="output_user_pool_arn"></a> [user\_pool\_arn](#output_user_pool_arn)                | The ARN of the user pool.               |
| <a name="output_user_pool_id"></a> [user\_pool\_id](#output_user_pool_id)                   | The ID of the user pool.                |

<!-- END_TF_DOCS -->
