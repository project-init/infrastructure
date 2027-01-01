# For each project, one managed policy per task: the ticket worker, the agent worker, and the scan-tickets cron. Each
# holds everything its task needs, so each task's role gets this one policy attached
# (worker.tf, cron.tf) and nothing else. A project's policies reach only its own queues, and its own tickets, pull
# request sync and merge records, run records, and review records in the context bucket. Two policies span projects:
# the review intake's, which sends to every project's agent queue, and the API's. The issues token job's reaches no
# project's objects or queues. Every task's policy also denies ECS
# Exec into other tasks. A project with agent_policy_arns also gets an agent role, which
# holds the client's policies and which the agent worker assumes to hand its agent AWS credentials, and which is denied
# everything of SAL's (at the end).

# The secret module grants reading a secret only as a managed policy, so each document is read back and folded into the
# policy of each task that gets the secret: ECS reads and decrypts a task's secrets with its role when the task starts
# (locals.tf, task_secret_kinds).
data "aws_iam_policy" "secret_read" {
  for_each = local.secret_keys

  arn = module.secret[each.key].secret_policy_arn
}

locals {
  task_secret_read = {
    for source, tasks in local.task_secret_kinds : source => {
      for task, kinds in tasks : task => [
        for kind in kinds : data.aws_iam_policy.secret_read[kind].policy if contains(keys(local.secret_keys), kind)
      ]
    }
  }
}

locals {
  # The context bucket's top-level prefixes, each as the ARN its objects' ARNs start with: tickets under their source,
  # jira/ or github/ (contextstore.TicketPrefix), and pull request sync records, merge records, run records, action
  # records, and review records under pulls/, merges/, runs/, actions/, and reviews/, each by project key
  # (models.PullRequestRecordsPrefix, MergeRecordsPrefix, RunRecordsPrefix, ActionRecordsPrefix, and
  # ReviewRecordsPrefix), and the review intake's records under intake/, which are the deployment's
  # (models.IntakeRecordsPrefix).
  bucket_prefix_arn = {
    for prefix in ["jira", "github", "pulls", "merges", "runs", "actions", "reviews", "intake"] : prefix => "${module.context_bucket.bucket_arn}/${prefix}"
  }

  # Every object a ticket has sits under <source>/<TICKET-KEY>/, and a ticket key is its project key, a hyphen, and a
  # number, so this matches exactly one project's tickets.
  project_objects_arn = {
    for key, project in local.projects : key => "${local.bucket_prefix_arn[project.source]}/${key}-*"
  }

  # A project's pull request sync records.
  project_pull_records_arn = {
    for key, project in local.projects : key => "${local.bucket_prefix_arn.pulls}/${key}/*"
  }

  # The records of a project's merged pull requests.
  project_merge_records_arn = {
    for key, project in local.projects : key => "${local.bucket_prefix_arn.merges}/${key}/*"
  }

  # The records of a project's agent runs.
  project_run_records_arn = {
    for key, project in local.projects : key => "${local.bucket_prefix_arn.runs}/${key}/*"
  }

  # The records of a project's pull request reviews: each review's members' results and its review.json.
  project_review_records_arn = {
    for key, project in local.projects : key => "${local.bucket_prefix_arn.reviews}/${key}/*"
  }

  # The ARN of every project's queues in this environment, and of every project's dead-letter queues (locals.tf).
  queue_arn_prefix        = "arn:${local.partition}:sqs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:"
  source_queues_arns      = [for pattern in local.queue_name_patterns : "${local.queue_arn_prefix}${pattern}"]
  dead_letter_queues_arns = [for pattern in local.queue_name_patterns : "${local.queue_arn_prefix}${pattern}-dlq"]

  # The aliases of every project's queue KMS keys, which the sqs module creates for each queue and its dead-letter
  # queue to share.
  queue_kms_aliases = [for pattern in local.queue_name_patterns : "alias/${pattern}-sqs"]

  # IAM's most characters for a managed policy, whitespace aside.
  managed_policy_max_characters = 6144
}

# The scan-tickets cron job compares each ticket with its last-ticket-sync.json in the context bucket and writes
# nothing. ListBucket lets a lookup of a missing last-ticket-sync.json return 404 rather than 403. It cannot be limited
# to the project's prefix: a request for one object carries no s3:prefix. So a task can list other projects' object
# keys, but not read them.
data "aws_iam_policy_document" "context_bucket_read" {
  for_each = local.projects

  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [module.context_bucket.bucket_arn]
  }

  statement {
    sid       = "ReadObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject"]
    resources = [local.project_objects_arn[each.key]]
  }
}

# The ticket worker writes each ticket's sync records; the agent writes its assessment and attachments, and keeps its
# session and lock beside them. Neither deletes, since stale objects expire by lifecycle rule. ListBucket lets a lookup
# of a missing object return 404 rather than 403, as for the scan-tickets cron job. The bucket uses SSE-S3, so no KMS
# grant is needed.
data "aws_iam_policy_document" "context_bucket_read_write" {
  for_each = local.projects

  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [module.context_bucket.bucket_arn]
  }

  statement {
    sid       = "ReadWriteObjects"
    effect    = "Allow"
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = [local.project_objects_arn[each.key]]
  }
}

# The ticket worker receives and acknowledges (deletes, extends visibility on) messages from its own
# queue, and queues assess and implement jobs on the agent queue. It can only send there, not receive
# or delete agent jobs.
data "aws_iam_policy_document" "ticket_worker" {
  for_each = local.projects

  source_policy_documents = concat(local.task_secret_read[each.value.source].ticket_worker, [
    data.aws_iam_policy_document.context_bucket_read_write[each.key].json,
    module.ticket_queue[each.key].receiver_policy_json,
    module.agent_queue[each.key].sender_policy_json,
    data.aws_iam_policy_document.deny_exec.json,
  ])
}

resource "aws_iam_policy" "ticket_worker" {
  for_each = local.projects

  name        = "${each.value.name}-${var.environment}-ticket-worker"
  description = "What the SAL ${each.key} ticket worker needs: the ${each.value.source == "jira" ? "Jira" : "GitHub App"} and license secrets, the project's tickets in the context bucket, its queue, and sending to the agent queue."
  policy      = data.aws_iam_policy_document.ticket_worker[each.key].json
}

# The agent's AWS role, for each project that lists agent_policy_arns. The agent worker assumes it for each implement
# and revise run and hands the session to the agent, which can read it, so it holds only the client's policies and
# none of SAL's own access. Only the project's agent worker role can assume it. A session assumed with a task role's
# credentials lasts at most an hour, which the default max_session_duration matches.
data "aws_iam_policy_document" "agent_run_trust" {
  for_each = local.agent_run_roles

  statement {
    sid     = "AgentWorkerAssumes"
    effect  = "Allow"
    actions = ["sts:AssumeRole"]
    principals {
      type        = "AWS"
      identifiers = [module.agent_worker[each.key].service_iam_role_arn]
    }
  }
}

resource "aws_iam_role" "agent_run" {
  for_each = local.agent_run_roles

  name               = each.value.name
  description        = "What the SAL ${each.key} agent may do in AWS during an implement or revise run: the client's agent_policy_arns, and nothing of SAL's."
  assume_role_policy = data.aws_iam_policy_document.agent_run_trust[each.key].json
}

# Keyed by each policy's position, not its ARN: a policy the client creates in the same apply has no ARN at plan time,
# and for_each keys must be known then.
resource "aws_iam_role_policy_attachment" "agent_run" {
  for_each = merge([
    for key in keys(local.agent_run_roles) : {
      for index, arn in local.projects[key].agent_policy_arns : "${key}/${index}" => { key = key, arn = arn }
    }
  ]...)

  role       = aws_iam_role.agent_run[each.value.key].name
  policy_arn = each.value.arn
}

# The agent worker assumes its project's agent role, and no other.
data "aws_iam_policy_document" "assume_agent_run" {
  for_each = local.agent_run_roles

  statement {
    sid       = "AssumeAgentRun"
    effect    = "Allow"
    actions   = ["sts:AssumeRole"]
    resources = [each.value.arn]
  }
}

# The agent worker alone records its project's agent runs, so this is not in context_bucket_read_write, which the ticket
# worker shares. It only writes them.
data "aws_iam_policy_document" "run_records_write" {
  for_each = local.projects

  statement {
    sid       = "WriteRunRecords"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = [local.project_run_records_arn[each.key]]
  }
}

# The agent worker alone records its project's reviews, so this is not in context_bucket_read_write either. It reads them
# back so a redelivered review job skips the members that finished. context_bucket_read_write's ListBucket lets a lookup
# of a missing record return 404 rather than 403.
data "aws_iam_policy_document" "review_records_read_write" {
  for_each = local.projects

  statement {
    sid     = "ReadWriteReviewRecords"
    effect  = "Allow"
    actions = ["s3:GetObject", "s3:PutObject"]
    # The slash after the project key keeps SAL's pattern off a project keyed SALX.
    resources = [local.project_review_records_arn[each.key]]
  }
}

# The agent worker receives and acknowledges messages from its own queue, and sends a job whose ticket
# another agent job holds back to it, delayed, so it is tried again later without counting toward the
# queue's max_receive_count. Where the project has an agent role, it also assumes that role, and where the deployment
# calls Amazon Bedrock as a role, that one too (bedrock.tf).
data "aws_iam_policy_document" "agent_worker" {
  for_each = local.projects

  source_policy_documents = concat(local.task_secret_read[each.value.source].agent_worker, [
    data.aws_iam_policy_document.context_bucket_read_write[each.key].json,
    data.aws_iam_policy_document.run_records_write[each.key].json,
    data.aws_iam_policy_document.review_records_read_write[each.key].json,
    module.agent_queue[each.key].receiver_policy_json,
    module.agent_queue[each.key].sender_policy_json,
    data.aws_iam_policy_document.deny_exec.json,
  ], [for key, document in data.aws_iam_policy_document.assume_agent_run : document.json if key == each.key], data.aws_iam_policy_document.assume_bedrock[*].json)
}

resource "aws_iam_policy" "agent_worker" {
  for_each = local.projects

  name        = "${each.value.name}-${var.environment}-agent-worker"
  description = "What the SAL ${each.key} agent worker needs: the ${each.value.source == "jira" ? "Jira, " : ""}license, GitHub App, and models secrets, the project's tickets, run records, and review records in the context bucket, and its queue."
  policy      = data.aws_iam_policy_document.agent_worker[each.key].json
}

# The cron job only sends reconcile-ticket jobs: it cannot receive or delete them.
data "aws_iam_policy_document" "scan_tickets_cron" {
  for_each = local.projects

  source_policy_documents = concat(local.task_secret_read[each.value.source].scan_tickets_cron, [
    data.aws_iam_policy_document.context_bucket_read[each.key].json,
    module.ticket_queue[each.key].sender_policy_json,
    data.aws_iam_policy_document.deny_exec.json,
  ])
}

resource "aws_iam_policy" "scan_tickets_cron" {
  for_each = local.projects

  name        = "${each.value.name}-${var.environment}-scan-tickets-cron"
  description = "What the SAL ${each.key} scan-tickets cron needs: the ${each.value.source == "jira" ? "Jira" : "GitHub App"} and license secrets, reading the project's tickets in the context bucket, and sending to the ticket queue."
  policy      = data.aws_iam_policy_document.scan_tickets_cron[each.key].json
}

# The review intake is the deployment's, so its policy is the other that spans projects: it sends review-pull-request
# and revise-pull-request jobs to every project's agent queue, and cannot receive or delete them, reads and writes its
# own records under intake/ and every project's pull request sync records, and writes every project's merge records,
# which it never reads. It deletes nothing: a closed pull request's sync record stays, marked closed. ListBucket lets a
# lookup of a missing record return 404 rather than 403, as for the other tasks. It reads only the GitHub App secret.
data "aws_iam_policy_document" "intake_records_read_write" {
  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [module.context_bucket.bucket_arn]
  }

  statement {
    sid     = "ReadWriteIntakeRecords"
    effect  = "Allow"
    actions = ["s3:GetObject", "s3:PutObject"]
    # Every project's sync records sit under pulls/<PROJECT>/; the slash ends the project key, so SAL's pattern does not
    # match a project keyed SALX.
    resources = concat(["${local.bucket_prefix_arn.intake}/*"], [for key in keys(local.projects) : local.project_pull_records_arn[key]])
  }

  statement {
    sid       = "WriteMergeRecords"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = [for key in keys(local.projects) : local.project_merge_records_arn[key]]
  }
}

# Every agent queue's own sender policy names its statements alike, and source_policy_documents refuses a Sid twice, so
# the intake gets one statement for all of them: send to each project's agent queue, with its KMS key. The module
# creates a key for every agent queue (sqs.tf leaves create_kms_key at its default), so each has one.
data "aws_iam_policy_document" "agent_queues_send" {
  statement {
    sid       = "SendToAgentQueues"
    effect    = "Allow"
    actions   = ["sqs:SendMessage"]
    resources = [for key in keys(local.projects) : module.agent_queue[key].queue_arn]
  }

  statement {
    sid       = "EncryptAgentQueueMessages"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [for key in keys(local.projects) : module.agent_queue[key].kms_key_arn]
  }
}

data "aws_iam_policy_document" "review_intake_cron" {
  source_policy_documents = concat(local.task_secret_read.deployment.review_intake_cron, [
    data.aws_iam_policy_document.intake_records_read_write.json,
    data.aws_iam_policy_document.agent_queues_send.json,
    data.aws_iam_policy_document.deny_exec.json,
  ])
}

resource "aws_iam_policy" "review_intake_cron" {
  name        = "${local.deployment_name}-${var.environment}-review-intake-cron"
  description = "What SAL's review intake cron needs: the GitHub App secret, its records and SAL's pull requests' sync and merge records in the context bucket, and sending to every project's agent queue."
  policy      = data.aws_iam_policy_document.review_intake_cron.json
}

# The issues token job creates GitHub tokens with the GitHub App secret and stores them for the API. It cannot read back
# what it stored: storing a new version takes only GenerateDataKey on the secret's key.
data "aws_iam_policy_document" "issues_token_write" {
  count = local.github_enabled ? 1 : 0

  statement {
    sid       = "WriteIssuesToken"
    effect    = "Allow"
    actions   = ["secretsmanager:PutSecretValue"]
    resources = [aws_secretsmanager_secret.issues_token[0].arn]
  }

  statement {
    sid       = "EncryptIssuesToken"
    effect    = "Allow"
    actions   = ["kms:GenerateDataKey"]
    resources = [aws_kms_key.issues_token[0].arn]
  }
}

data "aws_iam_policy_document" "refresh_issues_token_cron" {
  count = local.github_enabled ? 1 : 0

  source_policy_documents = concat(local.task_secret_read.deployment.refresh_issues_token_cron, [
    data.aws_iam_policy_document.issues_token_write[0].json,
    data.aws_iam_policy_document.deny_exec.json,
  ])
}

resource "aws_iam_policy" "refresh_issues_token_cron" {
  count = local.github_enabled ? 1 : 0

  name        = "${local.deployment_name}-${var.environment}-refresh-issues-token-cron"
  description = "What SAL's refresh-issues-token cron needs: the GitHub App secret, and writing the issues token secret, which it cannot read."
  policy      = data.aws_iam_policy_document.refresh_issues_token_cron[0].json
}

# The API serves every project's board, so its policy is the module's one policy that spans projects. The module runs no
# API: whoever runs one beside it attaches this policy (the api_inputs output's policy_arn) to the API's role, beside a
# grant to read the API's own secret. Its statements
# name the objects, queues, and keys of every project by pattern (locals.tf), so the policy stays one size however many
# projects there are, well under IAM's limit for a managed policy, which aws_iam_policy.api checks.
#
# In the context bucket, it reads every ticket's assessment and assess-queued record, and every pull request sync
# record, merge record, run record, and action record, and writes action records: the record of each action an
# operator asks for, which it reads back to replay a request sent again and for a ticket's activity. It never deletes
# one: they expire by lifecycle rule. It never reads a ticket's attachments or agent sessions, which can hold what an
# agent printed. As for the other tasks, ListBucket covers the whole bucket, which also lets the API list each
# project's merge, run, and action records by month, and a lookup of a missing object returns 404 rather than 403.
data "aws_iam_policy_document" "api_context_bucket" {
  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [module.context_bucket.bucket_arn]
  }

  statement {
    sid     = "ReadObjects"
    effect  = "Allow"
    actions = ["s3:GetObject"]
    resources = concat([
      "${local.bucket_prefix_arn.jira}/*/assessment.json",
      "${local.bucket_prefix_arn.jira}/*/assess-queued.json",
      "${local.bucket_prefix_arn.pulls}/*",
      "${local.bucket_prefix_arn.merges}/*",
      "${local.bucket_prefix_arn.runs}/*",
      "${local.bucket_prefix_arn.actions}/*",
      ], local.github_enabled ? [
      "${local.bucket_prefix_arn.github}/*/assessment.json",
      "${local.bucket_prefix_arn.github}/*/assess-queued.json",
    ] : [])
  }

  statement {
    sid       = "WriteActionRecords"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${local.bucket_prefix_arn.actions}/*"]
  }
}

# The API's queue calls, on every project's queues. It reads the attributes of each queue and dead-letter queue to show
# their counts. It sends a reconcile-ticket job to a ticket queue after an operator acts on a ticket, a
# handoff-pull-request job to an agent queue when an operator takes a pull request over, and nothing else. When an
# operator redrives a dead-letter queue, it starts a message move task back to the source queue, and lists the queue's
# move tasks to show how the move went. AWS's minimum for a redrive is StartMessageMoveTask, ReceiveMessage,
# DeleteMessage, and GetQueueAttributes on the dead-letter queue, SendMessage on the source queue, and Decrypt and
# GenerateDataKey on their keys; and for showing a move, ListMessageMoveTasks
# (https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/sqs-configure-dead-letter-queue-redrive.html).
# ListDeadLetterSourceQueues, which AWS's example policy adds, lets SQS find the source queue a move without a
# destination goes back to. SAL never cancels a move, so CancelMessageMoveTask is not granted. A queue and its
# dead-letter queue share the queue's KMS key, which the sqs module creates with an alias named after the queue, so
# the keys are named by alias: their ARNs hold only a generated ID.
data "aws_iam_policy_document" "api_queues" {
  statement {
    sid       = "SourceQueues"
    effect    = "Allow"
    actions   = ["sqs:GetQueueAttributes", "sqs:SendMessage"]
    resources = local.source_queues_arns
  }

  statement {
    sid    = "DeadLetterQueues"
    effect = "Allow"
    actions = [
      "sqs:GetQueueAttributes",
      "sqs:StartMessageMoveTask",
      "sqs:ListMessageMoveTasks",
      "sqs:ListDeadLetterSourceQueues",
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
    ]
    resources = local.dead_letter_queues_arns
  }

  statement {
    sid       = "QueueKeys"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = ["arn:${local.partition}:kms:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:key/*"]

    condition {
      test     = "ForAnyValue:StringLike"
      variable = "kms:ResourceAliases"
      values   = local.queue_kms_aliases
    }
  }
}

# The API reads the issues token as it runs, not through ECS, since the cron job replaces it every 20 minutes.
data "aws_iam_policy_document" "issues_token_read" {
  count = local.github_enabled ? 1 : 0

  statement {
    sid       = "ReadIssuesToken"
    effect    = "Allow"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.issues_token[0].arn]
  }

  statement {
    sid       = "DecryptIssuesToken"
    effect    = "Allow"
    actions   = ["kms:Decrypt"]
    resources = [aws_kms_key.issues_token[0].arn]
  }
}

# The API's policy: reading the license secret, the Jira one with a Jira project, and the issues token with a GitHub
# one; the context bucket (api_context_bucket); the queues (api_queues); and the deny on ECS Exec. Leave the policy's
# description as it is, even where it lists fewer grants than this: changing it replaces the policy, which a client
# that attached it outside this module cannot apply.
data "aws_iam_policy_document" "api" {
  source_policy_documents = concat(local.task_secret_read.deployment.api, [
    data.aws_iam_policy_document.api_context_bucket.json,
    data.aws_iam_policy_document.api_queues.json,
    data.aws_iam_policy_document.deny_exec.json,
  ], data.aws_iam_policy_document.issues_token_read[*].json)
}

resource "aws_iam_policy" "api" {
  name        = "sal-api-${var.environment}"
  description = "What the SAL API needs: the Jira, license, and API secrets, and reading every project's assessments, assess-queued records, and pull request sync records in the context bucket."
  policy      = data.aws_iam_policy_document.api.json

  lifecycle {
    precondition {
      # jsonencode writes JSON without whitespace, as IAM counts it.
      condition     = length(jsonencode(jsondecode(data.aws_iam_policy_document.api.json))) <= local.managed_policy_max_characters
      error_message = "The API's IAM policy is over IAM's ${local.managed_policy_max_characters}-character limit for a managed policy, so AWS would refuse it. Name what the new statements reach by pattern, as api_context_bucket and api_queues do, or move them into a second policy attached to the API's task role."
    }
  }
}

# An agent that escapes through its privileged Docker sidecar (locals.tf) holds its project's agent worker role, and a
# compromised API holds the API's, so every task's policy denies Exec's caller side, whatever else the role holds. An API
# run beside the module gets the deny through the api_inputs output's policy_arn. The modules grant each task only the target
# side, ssmmessages, so a person can still exec into it.
data "aws_iam_policy_document" "deny_exec" {
  statement {
    sid       = "DenyExecCaller"
    effect    = "Deny"
    actions   = ["ecs:ExecuteCommand", "ssm:StartSession", "ssm:SendCommand"]
    resources = ["*"]
  }
}

# Everything of SAL's that the agent's role may never touch, in every project. SAL names its queues, roles, policies,
# log groups, KMS aliases, task definition families, alarms, event rules, and target groups sal-...; the rest comes by
# ARN or ID from its module's outputs, so a resource Terraform replaces is covered once the same apply updates this
# deny. Resources outside the module, such as an API's, come in through protected_resource_arns. The roles include the agent's own, so it cannot remove this deny. Each service deploys its family's latest
# revision, so a revision the agent registered in a sal- family would run at the next apply. The cluster's instances
# come from the launch template's $Latest version, and EC2 checks no iam:PassRole for that, so whoever may add a
# version controls the next instance and its role. The cron modules do not output their security groups, and nothing
# listens behind them.
locals {
  sal_resource_arns = distinct(concat(
    [module.context_bucket.bucket_arn, "${module.context_bucket.bucket_arn}/*"],
    # The secrets by their sal- names, and their keys, which have no alias. Their read policies are named sal-..., which
    # the policy pattern below covers.
    [for secret in values(module.secret) : secret.kms_key_arn],
    aws_kms_key.issues_token[*].arn,
    [
      "arn:${local.partition}:secretsmanager:*:${data.aws_caller_identity.current.account_id}:secret:sal-*",
      "arn:${local.partition}:sqs:*:${data.aws_caller_identity.current.account_id}:sal-*",
      "${local.role_arn_prefix}sal-*",
      "arn:${local.partition}:logs:*:${data.aws_caller_identity.current.account_id}:log-group:sal-*",
      "arn:${local.partition}:kms:*:${data.aws_caller_identity.current.account_id}:alias/sal-*",
      "arn:${local.partition}:iam::${data.aws_caller_identity.current.account_id}:policy/sal-*",
      "arn:${local.partition}:ecs:*:${data.aws_caller_identity.current.account_id}:task-definition/sal-*",
      "arn:${local.partition}:cloudwatch:*:${data.aws_caller_identity.current.account_id}:alarm:sal-*",
      "arn:${local.partition}:events:*:${data.aws_caller_identity.current.account_id}:rule/sal-*",
      "arn:${local.partition}:elasticloadbalancing:*:${data.aws_caller_identity.current.account_id}:targetgroup/sal-*/*",
      "arn:${local.partition}:ecs:*:${data.aws_caller_identity.current.account_id}:capacity-provider/${module.ecs_cluster.ecs_cluster_capacity_provider}",
    ],
    var.protected_resource_arns,
    [
      for group in concat(
        [module.ecs_cluster.node_security_group_id],
        [for worker in values(module.ticket_worker) : worker.security_group_id],
        [for worker in values(module.agent_worker) : worker.security_group_id],
      ) : "arn:${local.partition}:ec2:*:${data.aws_caller_identity.current.account_id}:security-group/${group}"
    ],
    [
      "${local.role_arn_prefix}${module.ecs_cluster.ecs_cluster_role_name}",
      module.ecs_cluster.instance_role_arn,
      module.ecs_cluster.instance_profile_arn,
      module.ecs_cluster.autoscaling_group_arn,
      module.ecs_cluster.launch_template_arn,
    ],
    [module.ecs_cluster.ecs_cluster_arn],
    [
      for kind in ["task", "service", "container-instance", "task-set", "service-deployment", "service-revision"] :
      "${replace(module.ecs_cluster.ecs_cluster_arn, ":cluster/", ":${kind}/")}/*"
    ],
  ))
}

# What every agent role is denied, whatever the client's policies allow: an explicit deny wins over any allow. The
# agent runs a repository's code with the role's session, so it must not reach SAL's own resources, run a task in SAL's
# cluster, or reach SAL's instances. It may still register task definitions in families of its own, which a repository
# may need; one of those can run as a role of SAL's only through iam:PassRole, which is denied.
data "aws_iam_policy_document" "agent_run_deny" {
  statement {
    sid       = "SALResources"
    effect    = "Deny"
    actions   = ["*"]
    resources = local.sal_resource_arns
  }

  # RunTask and StartTask name a task definition, not a cluster, so the cluster is matched by condition.
  statement {
    sid       = "RunInSALCluster"
    effect    = "Deny"
    actions   = ["ecs:RunTask", "ecs:StartTask"]
    resources = ["*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [module.ecs_cluster.ecs_cluster_arn]
    }
  }

  # Queue keys are found by their alias/sal-... aliases.
  statement {
    sid       = "SALKeys"
    effect    = "Deny"
    actions   = ["kms:*"]
    resources = ["*"]

    condition {
      test     = "ForAnyValue:StringLike"
      variable = "kms:ResourceAliases"
      values   = ["alias/sal-*"]
    }
  }

  # The cluster's instances carry its name as their Name tag; the agent may not reach or change them, their tags
  # included, or it could remove the tag first.
  statement {
    sid       = "SALInstancesSSM"
    effect    = "Deny"
    actions   = ["ssm:StartSession", "ssm:SendCommand"]
    resources = ["arn:${local.partition}:ec2:*:${data.aws_caller_identity.current.account_id}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "ssm:resourceTag/Name"
      values   = [module.ecs_cluster.ecs_cluster_name]
    }
  }

  statement {
    sid       = "SALInstances"
    effect    = "Deny"
    actions   = ["ec2:*", "ec2-instance-connect:*"]
    resources = ["arn:${local.partition}:ec2:*:${data.aws_caller_identity.current.account_id}:instance/*"]

    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Name"
      values   = [module.ecs_cluster.ecs_cluster_name]
    }
  }
}

# Inline, so it takes none of the role's ten managed policy slots, which the client's agent_policy_arns use.
resource "aws_iam_role_policy" "agent_run_deny" {
  for_each = local.agent_run_roles

  name   = "deny-sal"
  role   = aws_iam_role.agent_run[each.key].name
  policy = data.aws_iam_policy_document.agent_run_deny.json

  lifecycle {
    # The security groups add two ARNs per project, about 130 characters.
    precondition {
      condition     = length(data.aws_iam_policy_document.agent_run_deny.minified_json) <= 10240
      error_message = "The agent role's deny-sal policy exceeds IAM's 10,240-character limit for a role's inline policies. Deny the workers' security groups by their sal- Name tag instead of by ARN."
    }
  }
}

# What the person who sets SAL up needs, and nothing else: reading and writing SAL's secrets, restarting SAL's services
# so they read new values, the deploy health check (scripts/deploy/healthcheck.sh), which starts one task of each
# worker, and checking the Bedrock models the agent runs call as a role. The client attaches it to that person. It can replace any credential SAL holds, so it is as sensitive as the
# secrets themselves.
locals {
  setup_secret_kms_key_arns = [for secret in values(module.secret) : secret.kms_key_arn]

  # Each worker's task definition family and role, which is both its task and its execution role.
  setup_workers = merge([
    for key, project in local.projects : {
      "${key}/ticket" = { family = "${project.name}-${var.environment}-worker-ticket", role_arn = module.ticket_worker[key].service_iam_role_arn }
      "${key}/agent"  = { family = "${project.name}-${var.environment}-worker-agent", role_arn = module.agent_worker[key].service_iam_role_arn }
    }
  ]...)
}

data "aws_iam_policy_document" "setup" {
  statement {
    sid       = "WhoAmI"
    effect    = "Allow"
    actions   = ["sts:GetCallerIdentity"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadWriteSecrets"
    effect    = "Allow"
    actions   = ["secretsmanager:DescribeSecret", "secretsmanager:GetSecretValue", "secretsmanager:PutSecretValue"]
    resources = [for secret in values(module.secret) : secret.secret_arn]
  }

  # Each secret has its own key: reading decrypts with it, and writing encrypts a new version with it.
  statement {
    sid       = "SecretKeys"
    effect    = "Allow"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = local.setup_secret_kms_key_arns
  }

  # ListServices names no resource, so the cluster is matched by condition.
  statement {
    sid       = "ListServices"
    effect    = "Allow"
    actions   = ["ecs:ListServices"]
    resources = ["*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [module.ecs_cluster.ecs_cluster_arn]
    }
  }

  statement {
    sid       = "Services"
    effect    = "Allow"
    actions   = ["ecs:DescribeServices", "ecs:UpdateService"]
    resources = ["${replace(module.ecs_cluster.ecs_cluster_arn, ":cluster/", ":service/")}/*"]
  }

  # The health check starts one task of each worker in SAL's cluster, follows it, and stops it if it runs too long.
  statement {
    sid       = "RunWorkerTasks"
    effect    = "Allow"
    actions   = ["ecs:RunTask"]
    resources = [for worker in values(local.setup_workers) : "arn:${local.partition}:ecs:*:${data.aws_caller_identity.current.account_id}:task-definition/${worker.family}:*"]

    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [module.ecs_cluster.ecs_cluster_arn]
    }
  }

  statement {
    sid       = "FollowTasks"
    effect    = "Allow"
    actions   = ["ecs:DescribeTasks", "ecs:StopTask"]
    resources = ["${replace(module.ecs_cluster.ecs_cluster_arn, ":cluster/", ":task/")}/*"]
  }

  # DescribeTaskDefinition supports no resource ARN. The health check reads where a worker logs from it.
  statement {
    sid       = "DescribeTaskDefinitions"
    effect    = "Allow"
    actions   = ["ecs:DescribeTaskDefinition"]
    resources = ["*"]
  }

  # salctl checks each Bedrock model that the agent runs call as the Bedrock role (bedrock.tf) with the person's own
  # credentials, since only the agent workers may assume the role: that the model or inference profile exists in the
  # Bedrock region. Reading them spends nothing.
  dynamic "statement" {
    for_each = local.bedrock_role_enabled ? [1] : []
    content {
      sid       = "CheckBedrockModels"
      effect    = "Allow"
      actions   = ["bedrock:GetInferenceProfile", "bedrock:GetFoundationModel"]
      resources = local.bedrock_resource_arns
    }
  }

  # RunTask hands the task its roles: the workers' alone, and only to ECS.
  statement {
    sid       = "PassWorkerRoles"
    effect    = "Allow"
    actions   = ["iam:PassRole"]
    resources = distinct([for worker in values(local.setup_workers) : worker.role_arn])

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_policy" "setup" {
  name        = "sal-${var.environment}-setup"
  description = "What the person who sets SAL up needs: SAL's secrets, restarting SAL's services, and the deploy health check. It can replace any credential SAL holds."
  policy      = data.aws_iam_policy_document.setup.json
}
