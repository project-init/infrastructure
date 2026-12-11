resource "aws_sqs_queue" "deadletter_queue" {
  name                       = "${var.service_name}-cron-${var.cron_name}-DLQ"
  message_retention_seconds  = 86400
  visibility_timeout_seconds = 43200
  sqs_managed_sse_enabled    = true
}

# EventBridge rules deliver to a DLQ with the events service principal (not the target role),
# so the queue itself must allow it.
data "aws_iam_policy_document" "deadletter_queue" {
  statement {
    sid     = "AllowEventBridgeRuleDLQ"
    effect  = "Allow"
    actions = ["sqs:SendMessage"]

    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }

    resources = [aws_sqs_queue.deadletter_queue.arn]

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_cloudwatch_event_rule.cron.arn]
    }
  }
}

resource "aws_sqs_queue_policy" "deadletter_queue" {
  queue_url = aws_sqs_queue.deadletter_queue.id
  policy    = data.aws_iam_policy_document.deadletter_queue.json
}
