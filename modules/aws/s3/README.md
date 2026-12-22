# AWS S3 module

Small wrapper around `cloudposse/s3-bucket/aws`.

The caller supplies the complete bucket name, Cloud Posse label context, tags, and lifecycle rules. Naming conventions,
workload IAM, Firehose, Glue, and EventBridge remain caller responsibilities.

## Behavior

- Versioning enabled by default and configurable with `versioning_enabled`.
- Default encryption uses `AES256`, with `blocked_encryption_types = ["NONE"]`; callers may select `aws:kms` and supply
  a KMS key ARN.
- Bucket policy requires HTTPS by default.
- Bucket ownership defaults to `BucketOwnerEnforced`; object ACLs are disabled by default.
- All four public-access-block settings are enabled by default.
- `force_destroy = false` by default; callers may explicitly enable destructive deletion.
- No IAM user created.
- Context and explicit tags retain Cloud Posse's merging behavior. The wrapper adds no tags.

Lifecycle rules are enabled and match the supplied prefixes. Current-version storage-class transitions, current-version
expiration, noncurrent-version expiration, and incomplete multipart-upload cleanup are configured independently. An
empty rules list creates no lifecycle configuration.

## Usage

Consume this module from the Terraform or OpenTofu registry as `project-init/s3/aws`, pinned to an exact version.

This example assumes the caller already defines its label module, environment, account identity, and retention
configuration.

```hcl
module "event_analytics_bucket" {
  source = "project-init/s3/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  name    = "${module.label_event_analytics_bucket.id}-${var.environment}-${data.aws_caller_identity.current.account_id}"
  context = module.label_event_analytics_bucket.context

  tags = {
    Purpose = "business-event-analytics"
  }

  lifecycle_rules = [
    {
      id                                     = "raw-retention"
      prefix                                 = "raw/"
      expiration_days                        = var.event_analytics.raw_retention_days
      noncurrent_expiration_days             = var.event_analytics.noncurrent_version_retention_days
      abort_incomplete_multipart_upload_days = var.event_analytics.abort_incomplete_multipart_upload_days
    },
    {
      id                                     = "failed-retention"
      prefix                                 = "failed/"
      expiration_days                        = var.event_analytics.failed_retention_days
      noncurrent_expiration_days             = var.event_analytics.noncurrent_version_retention_days
      abort_incomplete_multipart_upload_days = var.event_analytics.abort_incomplete_multipart_upload_days
    },
  ]
}
```

## Malware scanning

Set `malware_protection` to scan new objects with GuardDuty Malware Protection for S3. GuardDuty tags each object
`GuardDutyMalwareScanStatus` with its result, such as `NO_THREATS_FOUND` or `THREATS_FOUND`. The default `null` creates
nothing. An empty `object_prefixes` scans the whole bucket.

```hcl
module "uploads_bucket" {
  source = "project-init/s3/aws"
  # Project Init recommends pinning every module to a specific version
  # version = "vX.X.X"

  name    = "example-uploads"
  context = module.label_uploads_bucket.context

  malware_protection = {
    object_prefixes = ["uploads/"]
  }
}
```

- Only objects uploaded after scanning is enabled are scanned automatically.
- Scanning only tags objects; it does not block reads. The application must treat a missing tag, or any value other than
  `NO_THREATS_FOUND`, as unsafe.
- GuardDuty turns on EventBridge notifications for the bucket. A caller that manages its own
  `aws_s3_bucket_notification` for this bucket must set `eventbridge = true`, or it may turn scanning events off.
- Whoever applies the module needs `guardduty:CreateMalwareProtectionPlan` and `iam:PassRole`. A customer-managed KMS
  key's policy must also let the scan role use the key.

## Lifecycle rule fields

Each lifecycle rule requires:

| Field                                    | Type     | Description                                                            |
| ---------------------------------------- | -------- | ---------------------------------------------------------------------- |
| `id`                                     | `string` | Unique, nonblank rule ID, at most 255 characters.                      |
| `prefix`                                 | `string` | Object key prefix; empty string matches all objects.                   |
| `expiration_days`                        | `number` | Positive integer days before current-object expiration.                |
| `noncurrent_expiration_days`             | `number` | Positive integer days before noncurrent-version expiration.            |
| `abort_incomplete_multipart_upload_days` | `number` | Positive integer days before unfinished multipart uploads are aborted. |

Each lifecycle rule optionally accepts:

| Field         | Type                                                      | Default | Description                                                                                                                                                                                                                    |
| ------------- | --------------------------------------------------------- | ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `transitions` | `list(object({ days = number, storage_class = string }))` | `[]`    | Current-version storage-class transitions. `days` is a positive integer less than `expiration_days`; `storage_class` is one of `STANDARD_IA`, `ONEZONE_IA`, `INTELLIGENT_TIERING`, `GLACIER_IR`, `GLACIER`, or `DEEP_ARCHIVE`. |

S3 skips transitioning objects smaller than 128 KB by default. Glacier classes also bill a minimum storage duration (90
days for `GLACIER_IR` and `GLACIER`, 180 for `DEEP_ARCHIVE`), so expiring earlier is charged as if stored for the full
minimum.

<!-- BEGIN_TF_DOCS -->

## Resources

| Name                                                                                                                                                        | Type        |
| ----------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------- |
| [aws_guardduty_malware_protection_plan.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/guardduty_malware_protection_plan) | resource    |
| [aws_iam_role.malware_protection](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role)                                     | resource    |
| [aws_iam_role_policy.malware_protection](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy)                       | resource    |
| [aws_caller_identity.malware_protection](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity)                    | data source |
| [aws_iam_policy_document.malware_protection](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)            | data source |
| [aws_iam_policy_document.malware_protection_assume](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/iam_policy_document)     | data source |
| [aws_partition.malware_protection](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/partition)                                | data source |
| [aws_region.malware_protection](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region)                                      | data source |

## Inputs

| Name                                                                                                        | Description                                                                                                                                                      | Type                                                                                                                                                                                                                                                                                                       | Default                        | Required |
| ----------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------ | :------: |
| <a name="input_allow_ssl_requests_only"></a> [allow\_ssl\_requests\_only](#input_allow_ssl_requests_only)   | Whether the bucket policy denies requests that do not use HTTPS.                                                                                                 | `bool`                                                                                                                                                                                                                                                                                                     | `true`                         |    no    |
| <a name="input_block_public_acls"></a> [block\_public\_acls](#input_block_public_acls)                      | Whether S3 blocks new public ACLs on the bucket.                                                                                                                 | `bool`                                                                                                                                                                                                                                                                                                     | `true`                         |    no    |
| <a name="input_block_public_policy"></a> [block\_public\_policy](#input_block_public_policy)                | Whether S3 blocks new public bucket policies.                                                                                                                    | `bool`                                                                                                                                                                                                                                                                                                     | `true`                         |    no    |
| <a name="input_blocked_encryption_types"></a> [blocked\_encryption\_types](#input_blocked_encryption_types) | Encryption types blocked by the bucket encryption configuration.                                                                                                 | `list(string)`                                                                                                                                                                                                                                                                                             | <pre>[<br/> "NONE"<br/>]</pre> |    no    |
| <a name="input_context"></a> [context](#input_context)                                                      | Cloud Posse label context passed through to the bucket module.                                                                                                   | `any`                                                                                                                                                                                                                                                                                                      | n/a                            |   yes    |
| <a name="input_force_destroy"></a> [force\_destroy](#input_force_destroy)                                   | Whether Terraform may delete the bucket when it still contains objects.                                                                                          | `bool`                                                                                                                                                                                                                                                                                                     | `false`                        |    no    |
| <a name="input_ignore_public_acls"></a> [ignore\_public\_acls](#input_ignore_public_acls)                   | Whether S3 ignores public ACLs on the bucket.                                                                                                                    | `bool`                                                                                                                                                                                                                                                                                                     | `true`                         |    no    |
| <a name="input_kms_master_key_arn"></a> [kms\_master\_key\_arn](#input_kms_master_key_arn)                  | KMS key ARN used when sse\_algorithm is aws:kms. An empty value uses the AWS-managed S3 key.                                                                     | `string`                                                                                                                                                                                                                                                                                                   | `""`                           |    no    |
| <a name="input_lifecycle_rules"></a> [lifecycle\_rules](#input_lifecycle_rules)                             | Enabled prefix-based lifecycle rules. Retention choices belong to the caller.                                                                                    | <pre>list(object({<br/> id = string<br/> prefix = string<br/> expiration_days = number<br/> noncurrent_expiration_days = number<br/> abort_incomplete_multipart_upload_days = number<br/> transitions = optional(list(object({<br/> days = number<br/> storage_class = string<br/> })), [])<br/> }))</pre> | `[]`                           |    no    |
| <a name="input_malware_protection"></a> [malware\_protection](#input_malware_protection)                    | Scans new objects with GuardDuty Malware Protection for S3 and tags each with its result. Null disables scanning; empty object\_prefixes scans the whole bucket. | <pre>object({<br/> object_prefixes = optional(list(string), [])<br/> })</pre>                                                                                                                                                                                                                              | `null`                         |    no    |
| <a name="input_name"></a> [name](#input_name)                                                               | Complete bucket name supplied by the caller.                                                                                                                     | `string`                                                                                                                                                                                                                                                                                                   | n/a                            |   yes    |
| <a name="input_restrict_public_buckets"></a> [restrict\_public\_buckets](#input_restrict_public_buckets)    | Whether S3 restricts public bucket policies.                                                                                                                     | `bool`                                                                                                                                                                                                                                                                                                     | `true`                         |    no    |
| <a name="input_s3_object_ownership"></a> [s3\_object\_ownership](#input_s3_object_ownership)                | S3 object ownership mode for the bucket.                                                                                                                         | `string`                                                                                                                                                                                                                                                                                                   | `"BucketOwnerEnforced"`        |    no    |
| <a name="input_sse_algorithm"></a> [sse\_algorithm](#input_sse_algorithm)                                   | Server-side encryption algorithm used by the bucket.                                                                                                             | `string`                                                                                                                                                                                                                                                                                                   | `"AES256"`                     |    no    |
| <a name="input_tags"></a> [tags](#input_tags)                                                               | Additional tags merged with the Cloud Posse label context.                                                                                                       | `map(string)`                                                                                                                                                                                                                                                                                              | `{}`                           |    no    |
| <a name="input_versioning_enabled"></a> [versioning\_enabled](#input_versioning_enabled)                    | Whether S3 object versioning is enabled.                                                                                                                         | `bool`                                                                                                                                                                                                                                                                                                     | `true`                         |    no    |

## Outputs

| Name                                                                                                                    | Description                                                                   |
| ----------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------- |
| <a name="output_bucket_arn"></a> [bucket\_arn](#output_bucket_arn)                                                      | Bucket ARN.                                                                   |
| <a name="output_bucket_id"></a> [bucket\_id](#output_bucket_id)                                                         | Bucket name.                                                                  |
| <a name="output_env_variables"></a> [env\_variables](#output_env_variables)                                             | Environment variables containing S3\_BUCKET for the bucket.                   |
| <a name="output_malware_protection_plan_arn"></a> [malware\_protection\_plan\_arn](#output_malware_protection_plan_arn) | GuardDuty Malware Protection plan ARN. Null when malware\_protection is null. |

<!-- END_TF_DOCS -->

The caller supplies the AWS provider configuration. Cloud Posse also requires the Time provider. The module commits no
lock file; consuming roots use their own. The hub's
[`modules/README.md`](https://github.com/project-init/infrastructure/blob/main/modules/README.md) lists the provider
constraints and module versions.

## Validation and tests

Run from the repository root using the mise-pinned OpenTofu:

```sh
mise run test:module modules/aws/s3
```

For separate formatting and validation checks:

```sh
mise exec -- tofu -chdir=modules/aws/s3 fmt -check -recursive
mise exec -- tofu -chdir=modules/aws/s3 validate
```

Tests use mock AWS and Time providers and make no AWS API calls. They cover a valid lifecycle configuration, selected
invalid inputs, and output forwarding.

Use `test -verbose` to inspect planned resource settings and tag merging. The IAM policy document data source is mocked,
so these tests do not verify the generated HTTPS policy JSON. They also do not verify live state or prove that an
existing bucket migration is free of changes.
