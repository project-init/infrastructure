module "label_context_bucket" {
  source  = "cloudposse/label/null"
  version = "0.25.0"

  namespace = local.service_name
  name      = "context"
}

locals {
  # How long tickets are kept, whatever their source. Tickets only. A pull request's sync record must live as long as
  # the pull request can be reopened: an expired record would make the review intake see the pull request for the first
  # time again and lose its mark.
  ticket_lifecycle = {
    # S3 skips transitioning objects under 128 KB by default, so mostly attachments move.
    transitions = [{
      days          = 30
      storage_class = "GLACIER_IR"
    }]

    # Matches Glacier Instant Retrieval's 90-day minimum storage charge.
    expiration_days = 90

    # Required by the module; inert while versioning is off.
    noncurrent_expiration_days             = 1
    abort_incomplete_multipart_upload_days = 7
  }
}

# Holds each ticket's assessment (the content it was made from and the answer), its attachments, its agent session, and
# the ticket worker's watermark state, under jira/ or github/, whichever the ticket came from, the review intake's
# records, under intake/, its sync records of SAL's pull requests, under pulls/, and its record of each pull request it
# saw merged, under merges/, the agent worker's record of each agent run, under runs/, and of each pull request review,
# under reviews/, and the API's record of each action an operator asked for, under actions/. Public access is fully
# blocked and encryption is SSE-S3 (AES256) via the module defaults.
module "context_bucket" {
  source  = "project-init/s3/aws"
  version = "0.1.0"

  name    = "${module.label_context_bucket.id}-${var.environment}-${data.aws_caller_identity.current.account_id}"
  context = module.label_context_bucket.context

  # Under every prefix, a write leaves the one copy that counts and nothing reads an earlier one, so versions would add
  # cost without value.
  versioning_enabled = false

  lifecycle_rules = [
    # Jira projects' tickets.
    merge(local.ticket_lifecycle, { id = "glacier-ir-then-expire", prefix = "jira/" }),
    {
      id = "expire-run-records"

      # What SAL's agent runs cost, which outlives the tickets' files. Records are too small to be worth a transition.
      prefix          = "runs/"
      expiration_days = var.run_record_retention_days

      # Required by the module; inert while versioning is off.
      noncurrent_expiration_days             = 1
      abort_incomplete_multipart_upload_days = 7
    },
    {
      id = "expire-review-records"

      # What each review found and cost, which a later reviews dashboard reads. Records are too small to be worth a
      # transition.
      prefix          = "reviews/"
      expiration_days = var.review_record_retention_days

      # Required by the module; inert while versioning is off.
      noncurrent_expiration_days             = 1
      abort_incomplete_multipart_upload_days = 7
    },
    {
      id = "expire-intake-records"

      # The review intake's record of each pull request it queued a review for, and of its last pass. Each is rewritten
      # when its pull request asks again, so one left alone this long belongs to a pull request nobody asks about.
      prefix          = "intake/"
      expiration_days = var.intake_record_retention_days

      # Required by the module; inert while versioning is off.
      noncurrent_expiration_days             = 1
      abort_incomplete_multipart_upload_days = 7
    },
    {
      id = "expire-action-records"

      # Who asked SAL to do what through the API: the audit trail, which outlives the tickets' files.
      prefix          = "actions/"
      expiration_days = var.action_record_retention_days

      # Required by the module; inert while versioning is off.
      noncurrent_expiration_days             = 1
      abort_incomplete_multipart_upload_days = 7
    },
    # GitHub projects' tickets.
    merge(local.ticket_lifecycle, { id = "github-glacier-ir-then-expire", prefix = "github/" }),
  ]
}