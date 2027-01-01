locals {
  # The context bucket is shared by every project and keeps the name it had before SAL served more than one project.
  service_name = "software-assembly-line"

  # Each project by its key, with the module's defaults filled in. Its queues, policies, and tasks are named after
  # name, such as sal-sal. The worker and cron modules name each IAM role "<name>-<task>-execution-task-role", at most
  # 64 characters; with a key of at most 10 characters, sal-<key>-scan-tickets-execution-task-role is 47.
  projects = {
    for project in var.projects : project.key => {
      name = format(local.project_name_format, lower(project.key))

      # Where the project's tickets come from: jira or github, which is also their prefix in the context bucket.
      source            = project.issues_repository == null ? "jira" : "github"
      issues_repository = project.issues_repository

      repos        = project.repos
      ticket_types = project.ticket_types != null ? project.ticket_types : var.ticket_types

      updated_within_days = project.updated_within_days

      # Read for Jira projects alone: SAL sets a GitHub project's statuses itself.
      assess_statuses    = project.statuses.assess != null ? project.statuses.assess : var.statuses.assess
      approved_status    = coalesce(project.statuses.approved, var.statuses.approved)
      in_progress_status = coalesce(project.statuses.in_progress, var.statuses.in_progress)
      review_status      = coalesce(project.statuses.review, var.statuses.review)

      images = {
        worker  = coalesce(project.images.worker, var.images.worker)
        cronjob = coalesce(project.images.cronjob, var.images.cronjob)
      }

      agent_policy_arns = project.agent_policy_arns

      review = project.review
    }
  }

  # The API reads each kind from a variable of its own (api_env).
  jira_projects   = { for key, project in local.projects : key => project if project.source == "jira" }
  github_projects = { for key, project in local.projects : key => project if project.source == "github" }

  # Whether any project is GitHub's. The issues token's secret (secret.tf), the cron job that writes it (cron.tf), and
  # the API's access to it (iam.tf) exist only then.
  github_enabled = length(local.github_projects) > 0

  # The account's partition, such as aws, and the start of every role ARN in the account, for the ARNs built here.
  partition = split(":", data.aws_caller_identity.current.arn)[1]

  # A project's name is project_name_format with its key in lowercase, and project_name_pattern matches every
  # project's. The queues are named from it with queue_name_formats (sqs.tf); the sqs module names a queue's dead-letter
  # queue <name>-dlq and its KMS key's alias alias/<name>-sqs. The API's policy, which spans projects, names every
  # project's queues and keys by these patterns, so it does not grow with each project (iam.tf).
  project_name_format  = "sal-%s"
  project_name_pattern = format(local.project_name_format, "*")
  queue_name_formats = {
    ticket = "%s-ticket-${var.environment}"
    agent  = "%s-agent-${var.environment}"
  }
  queue_name_patterns = [for name_format in values(local.queue_name_formats) : format(name_format, local.project_name_pattern)]
  role_arn_prefix     = "arn:${local.partition}:iam::${data.aws_caller_identity.current.account_id}:role/"

  # The projects whose agent gets an AWS role (iam.tf), by key, with the role's name and ARN. The ARN is built from the
  # name, not read from the role, so the agent worker's environment does not depend on a role whose trust names the
  # agent worker's own role.
  agent_run_roles = {
    for key, project in local.projects : key => {
      name = "${project.name}-${var.environment}-agent-run"
      arn  = "${local.role_arn_prefix}${project.name}-${var.environment}-agent-run"
    } if length(project.agent_policy_arns) > 0
  }

  # Every task works against the context bucket. Credentials are not in these maps: ECS sets them from the secrets
  # (task_secrets).
  common_env = { for variable in module.context_bucket.env_variables : variable.name => variable.value }

  # Each secret's keys (secret.tf) as ECS container secrets: one environment variable per key, named for it.
  secret_env = {
    for kind, keys in local.secret_keys : kind => [
      for key in keys : { name = key, valueFrom = "${module.secret[kind].secret_arn}:${key}::" }
    ]
  }

  # The secrets each task gets. ECS sets their keys as environment variables when the task starts, with the task's
  # role, whose policy lets it read them (iam.tf). A project's tasks get theirs by the project's source, and
  # deployment holds the tasks that are no project's. The models secret goes to the agent workers alone.
  task_secret_kinds = {
    jira = {
      ticket_worker     = ["jira", "license"]
      agent_worker      = ["jira", "license", "github-app", "models"]
      scan_tickets_cron = ["jira", "license"]
    }
    github = {
      ticket_worker     = ["github-app", "license"]
      agent_worker      = ["license", "github-app", "models"]
      scan_tickets_cron = ["github-app", "license"]
    }
    deployment = {
      review_intake_cron        = ["github-app"]
      refresh_issues_token_cron = ["github-app"]
      api                       = concat(length(local.jira_projects) > 0 ? ["jira"] : [], ["license"])
    }
  }
  # The agent worker leaves out the models secret's Bedrock keys when it calls Bedrock as a role (bedrock.tf).
  task_secrets = {
    for source, tasks in local.task_secret_kinds : source => {
      for task, kinds in tasks : task => [
        for secret in flatten([for kind in kinds : lookup(local.secret_env, kind, [])]) : secret
        if !(task == "agent_worker" && contains(local.bedrock_secret_keys, secret.name))
      ]
    }
  }

  # SQS_QUEUE_URL: the queue a worker consumes, or the one a cron job sends to.
  ticket_queue_env = {
    for key, queue in module.ticket_queue : key => { for variable in queue.env_variables : variable.name => variable.value }
  }
  agent_queue_env = {
    for key, queue in module.agent_queue : key => { for variable in queue.env_variables : variable.name => variable.value }
  }

  # GITHUB_ISSUES_REPOSITORY: the repository whose issues are a GitHub project's tickets. Its tasks get this in place of
  # the status settings, which only a Jira project's tasks get.
  issues_env = {
    for key, project in local.projects : key => {
      for repository in [project.issues_repository] : "GITHUB_ISSUES_REPOSITORY" => repository if repository != null
    }
  }

  # The worker reads its own queue from SQS_QUEUE_URL and the agent queue from AGENT_SQS_QUEUE_URL.
  # ASSESS_STATUSES and APPROVED_STATUS decide whether a synced ticket gets an assess job, an
  # implement job, or none, and IN_PROGRESS_STATUS is where the worker moves a ticket it queues an
  # implement job for, so that the next sync queues nothing for the same approval.
  ticket_worker_env = {
    for key, project in local.projects : key => merge(local.common_env, local.issues_env[key], local.ticket_queue_env[key], {
      WORKER_TYPE         = "ticket"
      PROJECT             = key
      AGENT_SQS_QUEUE_URL = module.agent_queue[key].queue_url
      }, project.source == "jira" ? {
      ASSESS_STATUSES    = join(",", project.assess_statuses)
      APPROVED_STATUS    = project.approved_status
      IN_PROGRESS_STATUS = project.in_progress_status
    } : {})
  }

  # AGENT_AWS_ROLE_ARN is the agent's AWS role, which each implement and revise run assumes for its commands; a project
  # without one sets nothing, so its agent gets no AWS credentials.
  agent_aws_env = {
    for key in keys(local.projects) : key => { for role_key, role in local.agent_run_roles : "AGENT_AWS_ROLE_ARN" => role.arn if role_key == key }
  }

  # TICKET_TYPE is the type of the tickets the agent worker creates from review findings, Task unless set. A project
  # whose types leave Task out gets its first type, or the scan would never pick those tickets up.
  created_ticket_env = {
    for key, project in local.projects : key => {
      for index, type in project.ticket_types : "TICKET_TYPE" => type if index == 0 && !contains([for name in project.ticket_types : lower(name)], "task")
    }
  }

  # APPROVED_STATUS, IN_PROGRESS_STATUS, and REVIEW_STATUS decide how an implement job moves its ticket:
  # the ticket worker claims it in progress when it queues the job, the job re-asserts that, and it moves
  # to review once its pull requests are opened; a move the workflow refuses leaves the job stuck. The
  # ready plan's comment names APPROVED_STATUS. Before a job runs, the worker checks that its ticket's
  # status still calls for the job, as the ticket worker decided when it queued it.
  agent_worker_env = {
    for key, project in local.projects : key => merge(local.common_env, local.issues_env[key], local.agent_queue_env[key], local.agent_aws_env[key], local.created_ticket_env[key], local.bedrock_env, {
      # The models each weight runs, and the weight each job runs when its ticket names none, in cleanenv's map form,
      # weight:model,... with no spaces. cleanenv splits each pair at its first colon, so a model ID may hold colons, as
      # Bedrock's do; the variables' validations keep out commas and spaces.
      AGENT_WEIGHTS         = join(",", [for weight, model in var.models : "${weight}:${model}"])
      AGENT_DEFAULT_WEIGHTS = join(",", [for job, weight in var.default_weights : "${job}:${weight}"])

      WORKER_TYPE = "agent"
      PROJECT     = key

      # A JSON array of {url, description}; every agent run checks out all of them. The commits are by the
      # GitHub App's bot user, which the worker looks up with the App's credentials from its secret.
      REPOS = jsonencode(project.repos)

      # Pi runs as this user so it cannot read the worker's memory or environment (docker/worker/Dockerfile).
      # Docker undoes that: Pi can run a privileged container on the docker sidecar's daemon and become root on
      # the instance, where it can read the worker's secrets. We accept that (README, Security).
      AGENT_USER = "sal-agent"

      # The docker sidecar's daemon (worker.tf), which Pi's Docker CLI uses. The worker removes every container,
      # network, and volume on it before and after each job.
      DOCKER_HOST = local.docker_host

      ASSESS_MAX_COST_USD    = tostring(var.assess_max_cost_usd)
      ASSESS_TIME_LIMIT      = var.assess_time_limit
      IMPLEMENT_MAX_COST_USD = tostring(var.implement_max_cost_usd)
      IMPLEMENT_TIME_LIMIT   = var.implement_time_limit
      REVISE_MAX_COST_USD    = tostring(var.revise_max_cost_usd)
      REVISE_TIME_LIMIT      = var.revise_time_limit

      # Caps on each review of a pull request in this project. Each run's own limits keep SAL's defaults.
      REVIEW_MAX_COST_USD  = tostring(project.review.max_cost_usd)
      REVIEW_TIME_LIMIT    = project.review.time_limit
      REVIEW_PARALLEL_RUNS = tostring(project.review.parallel_runs)

      # Each receive hides a message for the heartbeat extension, and the heartbeat renews it every
      # interval while its job runs, however long that is. A failed job is left for SQS to redeliver
      # without being released, so it stays hidden until its last extension ends: these bound how soon
      # it is retried, and with the queue's max_receive_count, how soon a job that keeps failing reaches
      # the dead-letter queue (about 10 minutes). gommon's 3m/6m defaults made that about 30 minutes.
      SQS_WORKER_HEARTBEAT_INTERVAL  = "1m"
      SQS_WORKER_HEARTBEAT_EXTENSION = "2m"
      }, project.source == "jira" ? {
      ASSESS_STATUSES    = join(",", project.assess_statuses)
      APPROVED_STATUS    = project.approved_status
      IN_PROGRESS_STATUS = project.in_progress_status
      REVIEW_STATUS      = project.review_status
    } : {})
  }

  # The job sends to the ticket queue, which it reads from SQS_QUEUE_URL. The scope settings pick
  # which tickets it queues: its project's, for Jira in the assess and the approved status, so approving
  # a ticket reconciles it and the ticket worker queues its implementation.
  scan_tickets_cron_env = {
    for key, project in local.projects : key => merge(local.common_env, local.issues_env[key], local.ticket_queue_env[key], {
      CRON_JOB_TYPE = "scan-tickets"
      PROJECT       = key
      TICKET_TYPES  = join(",", project.ticket_types)

      UPDATED_WITHIN_DAYS = tostring(project.updated_within_days)
      }, project.source == "jira" ? {
      STATUSES = join(",", concat(project.assess_statuses, [project.approved_status]))
    } : {})
  }

  # The name of the deployment's cron jobs: they have no project key, so it is the project prefix's sal alone.
  deployment_name = trimsuffix(format(local.project_name_format, ""), "-")

  # The review intake (cron.tf) routes each pull request to the first project, in var.projects' order, whose repos list
  # its repository, and sends to that project's agent queue; a revision of SAL's own pull request goes to its ticket's
  # project. It keeps its records under intake/ in the context bucket, and SAL's pull requests' sync records under
  # pulls/<KEY>/.
  #
  # - REVIEW_PROJECTS: JSON array, in var.projects' order, of {key, agentQueueUrl, repos: [url]}.
  # - IGNORE_COMMENTS_BEFORE and QUIET_PERIOD: when a revision may start (variables.tf).
  review_intake_cron_env = merge(local.common_env, {
    CRON_JOB_TYPE          = "review-intake"
    IGNORE_COMMENTS_BEFORE = var.ignore_comments_before
    QUIET_PERIOD           = var.quiet_period
    REVIEW_PROJECTS = jsonencode([
      for project in var.projects : {
        key           = project.key
        agentQueueUrl = module.agent_queue[project.key].queue_url
        repos         = [for repo in project.repos : repo.url]
      }
    ])
  })

  # The job that keeps the API's GitHub tokens fresh (cron.tf). It names the secret it writes, which holds no value
  # until its first run.
  refresh_issues_token_cron_env = merge(local.common_env, {
    CRON_JOB_TYPE       = "refresh-issues-token"
    ISSUES_REPOSITORIES = join(",", values(local.github_projects)[*].issues_repository)
  }, local.issues_token_env)

  # ISSUES_TOKEN_SECRET: the secret the job writes and the API reads as it runs. Empty with no GitHub project.
  issues_token_env = { for secret in aws_secretsmanager_secret.issues_token : "ISSUES_TOKEN_SECRET" => secret.name }

  # What the API reads of every project, whatever its source.
  api_projects = {
    for key, project in local.projects : key => {
      key               = key
      issueTypes        = project.ticket_types
      updatedWithinDays = project.updated_within_days

      ticketQueueUrl           = module.ticket_queue[key].queue_url
      agentQueueUrl            = module.agent_queue[key].queue_url
      ticketDeadLetterQueueUrl = module.ticket_queue[key].dlq_url
      agentDeadLetterQueueUrl  = module.agent_queue[key].dlq_url
    }
  }

  # What an API run beside the module reads from it (the api_inputs output's env), as strings. The API's own settings,
  # such as PORT, BASE_URL, and its sign-in, come from whoever runs it.
  #
  # - S3_BUCKET: the context bucket.
  # - PROJECTS: JSON array of {key, assessStatuses: [string], approvedStatus, inProgressStatus, reviewStatus,
  #   issueTypes: [string], updatedWithinDays (number), ticketQueueUrl, agentQueueUrl, ticketDeadLetterQueueUrl,
  #   agentDeadLetterQueueUrl}, for the Jira projects alone.
  # - GITHUB_PROJECTS, with a GitHub project only: the same for the GitHub projects, with issuesRepository in place of
  #   the statuses. It is a variable of its own because an API that does not know it would look its projects up in Jira.
  # - ISSUES_TOKEN_SECRET, with a GitHub project only.
  # - Not here: the Jira and license credentials, which the platform sets from the secrets (api_inputs.secrets).
  api_env = merge(local.common_env, local.issues_token_env, {
    PROJECTS = jsonencode([
      for key, project in local.jira_projects : merge(local.api_projects[key], {
        assessStatuses   = project.assess_statuses
        approvedStatus   = project.approved_status
        inProgressStatus = project.in_progress_status
        reviewStatus     = project.review_status
      })
    ])
    }, local.github_enabled ? {
    GITHUB_PROJECTS = jsonencode([
      for key, project in local.github_projects : merge(local.api_projects[key], { issuesRepository = project.issues_repository })
    ])
  } : {})
}
