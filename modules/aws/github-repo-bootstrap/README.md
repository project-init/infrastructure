# Project Init AWS GitHub Repo Bootstrap

Module used to set up protections/defaults on a github repo and associate it with a service deployed in AWS.

## Usage

Check our [Examples](examples) for full usage information.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                                                                      | Type        |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------- |
| [aws_iam_role.github_ecr_production_environment_provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role)                                           | resource    |
| [aws_iam_role.github_ecr_test_environment_provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role)                                                 | resource    |
| [aws_iam_role_policy_attachment.github_production_environment_provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment)           | resource    |
| [aws_iam_role_policy_attachment.github_test_environment_provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy_attachment)                 | resource    |
| [github_repository_ruleset.default](https://registry.terraform.io/providers/integrations/github/latest/docs/resources/repository_ruleset)                                                 | resource    |
| [aws_iam_openid_connect_provider.github_oidc_production_environment_provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_openid_connect_provider) | data source |
| [aws_iam_openid_connect_provider.github_oidc_test_environment_provider](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_openid_connect_provider)       | data source |

## Inputs

| Name                                                                                                                      | Description                                                                            | Type                                                                                                                                                                                                                                                                                                        | Default | Required |
| ------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------- | :------: |
| <a name="input_aws_account_ids_and_policies"></a> [aws\_account\_ids\_and\_policies](#input_aws_account_ids_and_policies) | The AWS Account IDs to give access to with the given policy.                           | <pre>list(object({<br/> account_id = string<br/> policy_arn = string<br/> }))</pre>                                                                                                                                                                                                                         | `[]`    |    no    |
| <a name="input_create_default_repo_ruleset"></a> [create\_default\_repo\_ruleset](#input_create_default_repo_ruleset)     | Set to true to create an opinionated default ruleset.                                  | `bool`                                                                                                                                                                                                                                                                                                      | `false` |    no    |
| <a name="input_ecr_repos"></a> [ecr\_repos](#input_ecr_repos)                                                             | The set of ecr repos (i.e. service types) and namespaces (i.e. release/dev) to create. | <pre>list(object({<br/> name = string<br/> namespace = optional(string, "")<br/> image_tag_mutability = optional(string, "IMMUTABLE")<br/> image_tag_mutability_exclusion_filter = optional(list(object({<br/> filter = string<br/> filter_type = optional(string, "WILDCARD")<br/> })), [])<br/> }))</pre> | `[]`    |    no    |
| <a name="input_organization"></a> [organization](#input_organization)                                                     | The name of the organization the repo exists in.                                       | `string`                                                                                                                                                                                                                                                                                                    | n/a     |   yes    |
| <a name="input_repo"></a> [repo](#input_repo)                                                                             | The name of the repo using this module.                                                | `string`                                                                                                                                                                                                                                                                                                    | n/a     |   yes    |
| <a name="input_required_checks"></a> [required\_checks](#input_required_checks)                                           | A list of required checks that a PR has to pass before being eligible for merge.       | <pre>list(object({<br/> context = string<br/> integration_id = number<br/> }))</pre>                                                                                                                                                                                                                        | `[]`    |    no    |
| <a name="input_service_name"></a> [service\_name](#input_service_name)                                                    | The name of the service.                                                               | `string`                                                                                                                                                                                                                                                                                                    | n/a     |   yes    |

## Outputs

No outputs.
<!-- END_TF_DOCS -->
