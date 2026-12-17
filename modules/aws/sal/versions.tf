terraform {
  # secret_string_wo in secret.tf needs 1.11 or later.
  required_version = ">= 1.11"

  required_providers {
    # secret_string_wo, which writes the secrets' empty keys without storing them in state (secret.tf).
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.37"
    }
  }
}
