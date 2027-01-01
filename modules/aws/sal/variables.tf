variable "environment" {
  nullable    = false
  type        = string
  description = "The deployment's name, such as production, used in the names of its resources and secrets."
}

# Each project gets its own queues and policies, and a runtime runs its own workers and cron jobs for it. A project's
# tasks read and write only its own objects in the context bucket: every object a ticket has sits under
# jira/<TICKET-KEY>/ or github/<TICKET-KEY>/, its source (internal/contextstore), and a ticket key starts with its
# project key; the review intake keeps SAL's pull requests' sync records under pulls/<KEY>/.
variable "projects" {
  nullable = false
  type = list(object({
    # The Jira project key, such as "SAL", or for a GitHub project a key of your choice: issue 12 of WEB's repository is
    # ticket WEB-12. The scan-tickets cron job searches this project only.
    key = string

    # The GitHub repository whose issues are the project's tickets, as https://github.com/<owner>/<repo>. Setting it
    # makes this a GitHub project; any other is a Jira project. A GitHub project sets no statuses. A key keeps its
    # source and its repository for life: branches and stored tickets carry only the key, so another repository's issue
    # 12 would get the old issue's branch and plan. To move a project, give it a new key. The tasks read it from
    # GITHUB_ISSUES_REPOSITORY.
    issues_repository = optional(string)

    # The repositories the agent works on. Every agent run checks out all of them; the implement job pushes
    # sal/<ticket> branches to them and opens pull requests, so the GitHub App needs write access to each. The agent
    # worker reads them from REPOS, and the review intake reads their pull requests.
    repos = list(object({
      url         = string
      description = string
    }))

    # Override the module's ticket_types for this project. The tickets SAL creates from review findings are Tasks, or the
    # project's first type when its types leave Task out.
    ticket_types = optional(list(string))

    # The scan-tickets cron job searches only tickets created or updated in the last this many days; adding a label to
    # an old ticket brings it back in. The cron job reads it from UPDATED_WITHIN_DAYS, and the API's board leaves out
    # the unassessed and approved tickets outside it that SAL has no records of.
    updated_within_days = optional(number, 7)

    # Override any of the module's statuses for this Jira project; the ones left out keep the module's.
    statuses = optional(object({
      assess      = optional(list(string))
      approved    = optional(string)
      in_progress = optional(string)
      review      = optional(string)
    }), {})

    # Override either of the module's images for this project's tasks; the one left out keeps the module's.
    images = optional(object({
      worker  = optional(string)
      cronjob = optional(string)
    }), {})

    # Managed policies, which the client creates and owns, that say what the agent may do in AWS. With any listed, the
    # module creates the project's agent role, <name>-<environment>-agent-run, which only the project's agent worker
    # can assume, and attaches them; each implement and revise run gets that role's credentials, which the agent and
    # every command it runs can read. Grant read-only access the repositories' own commands need, such as pulling a
    # private image, and nothing that reaches SAL's own resources. Empty gives the agent no AWS access.
    agent_policy_arns = optional(list(string), [])

    # Caps on each review of a pull request by SAL's review council in this project: its total model cost in US
    # dollars, how long it may take as a Go duration, and how many of its agent runs go at once. A review at a cap
    # skips the members it has not run and still posts its comment. Each run within it has its own limits, which SAL
    # sets. The agent worker reads them from REVIEW_MAX_COST_USD, REVIEW_TIME_LIMIT, and REVIEW_PARALLEL_RUNS.
    review = optional(object({
      max_cost_usd  = optional(number, 5)
      time_limit    = optional(string, "15m")
      parallel_runs = optional(number, 4)
    }), {})
  }))
  description = "The projects SAL serves, each a Jira project, or a GitHub project when it sets issues_repository, the https://github.com/<owner>/<repo> whose issues are its tickets. Each needs its key and repositories; ticket_types and statuses default to the module's, and a GitHub project sets no statuses. A key keeps its source and its issues repository for life: give a project that moves a new key."

  # Lowercased, the key names the project's queues, policies, and tasks; Jira allows 2 to 10 characters.
  validation {
    condition     = alltrue([for project in var.projects : can(regex("^[A-Z][A-Z0-9]{1,9}$", project.key))])
    error_message = "Every project key must be 2 to 10 uppercase letters or digits, starting with a letter, such as \"SAL\"."
  }

  validation {
    condition     = length(distinct([for project in var.projects : project.key])) == length(var.projects)
    error_message = "Every project key must be unique."
  }

  # SAL names the repository from this URL, so it takes one form, without the .git a clone URL may end in.
  validation {
    condition = alltrue([
      for project in var.projects :
      can(regex("^https://github\\.com/[A-Za-z0-9_-]+/[A-Za-z0-9._-]+$", project.issues_repository)) && !endswith(project.issues_repository, ".git")
      if project.issues_repository != null
    ])
    error_message = "Every project's issues_repository must be https://github.com/<owner>/<repo>, with no .git or trailing slash, such as https://github.com/example-org/web."
  }

  # GitHub ignores the case of owner and repository names.
  validation {
    condition = (
      length(distinct([for project in var.projects : lower(project.issues_repository) if project.issues_repository != null])) ==
      length([for project in var.projects : project.key if project.issues_repository != null])
    )
    error_message = "No two projects may share an issues_repository: both would work on every issue."
  }

  validation {
    condition = alltrue([
      for project in var.projects : alltrue([for status in values(project.statuses) : status == null])
      if project.issues_repository != null
    ])
    error_message = "A project with an issues_repository must not set statuses: SAL sets a GitHub project's statuses itself. Remove statuses from the project."
  }

  validation {
    condition     = alltrue([for project in var.projects : length(project.repos) > 0])
    error_message = "Every project must name at least one repository in repos."
  }

  validation {
    condition     = alltrue(flatten([for project in var.projects : [for repo in project.repos : trimspace(repo.url) != ""]]))
    error_message = "Every repository in a project's repos needs a url."
  }

  validation {
    condition     = alltrue([for project in var.projects : project.updated_within_days >= 1 && floor(project.updated_within_days) == project.updated_within_days])
    error_message = "Every project's updated_within_days must be a whole number of days, at least 1."
  }

  validation {
    condition     = alltrue(flatten([for project in var.projects : [for arn in project.agent_policy_arns : can(regex("^arn:aws[a-z-]*:iam::([0-9]{12}|aws):policy/.+$", arn))]]))
    error_message = "Every entry in a project's agent_policy_arns must be a managed policy ARN, such as arn:aws:iam::123456789012:policy/agent-ecr-pull."
  }

  validation {
    condition     = alltrue([for project in var.projects : project.review.max_cost_usd > 0])
    error_message = "Every project's review.max_cost_usd must be greater than 0."
  }

  # The same check as revise_time_limit's.
  validation {
    condition     = alltrue([for project in var.projects : can(regex("^(([0-9]+(\\.[0-9]*)?|\\.[0-9]+)(ns|us|µs|μs|ms|s|m|h))+$", project.review.time_limit)) && can(regex("[1-9]", project.review.time_limit))])
    error_message = "Every project's review.time_limit must be an unsigned Go duration greater than zero, such as 15m."
  }

  validation {
    condition     = alltrue([for project in var.projects : project.review.parallel_runs >= 1 && floor(project.review.parallel_runs) == project.review.parallel_runs])
    error_message = "Every project's review.parallel_runs must be a whole number, at least 1."
  }

  # IAM attaches at most 10 managed policies to a role by default.
  validation {
    condition     = alltrue([for project in var.projects : length(project.agent_policy_arns) <= 10])
    error_message = "A project's agent_policy_arns may list at most 10 policies, IAM's default limit for one role."
  }
}

variable "images" {
  nullable = false
  type = object({
    worker  = string
    cronjob = string
  })
  description = "The image URLs every project's tasks run, unless a project overrides them with its images field, such as { worker = \"<registry>/software-assembly-line-worker:v1.2.3\", cronjob = \"<registry>/software-assembly-line-cronjob:v1.2.3\" }. Both workers run the worker image, each picking its flavor with WORKER_TYPE; the cron jobs run the cronjob image, each picking its job with CRON_JOB_TYPE."

  validation {
    condition     = trimspace(var.images.worker) != "" && trimspace(var.images.cronjob) != ""
    error_message = "images must name a worker and a cronjob image."
  }
}

variable "assess_max_cost_usd" {
  nullable    = false
  default     = 5
  type        = number
  description = "The model cost, in US dollars, at which the agent worker stops an assessment, in every project. The agent worker reads it from ASSESS_MAX_COST_USD."

  validation {
    condition     = var.assess_max_cost_usd > 0
    error_message = "assess_max_cost_usd must be greater than 0."
  }
}

variable "assess_time_limit" {
  nullable    = false
  default     = "20m"
  type        = string
  description = "How long an assessment may run before the agent worker stops it, as a Go duration such as 20m or 3m, in every project. The agent worker reads it from ASSESS_TIME_LIMIT."

  # An unsigned Go duration (time.ParseDuration) that is not zero. Go accepts both micro signs, U+00B5 and U+03BC.
  validation {
    condition     = can(regex("^(([0-9]+(\\.[0-9]*)?|\\.[0-9]+)(ns|us|µs|μs|ms|s|m|h))+$", var.assess_time_limit)) && can(regex("[1-9]", var.assess_time_limit))
    error_message = "assess_time_limit must be an unsigned Go duration greater than zero, such as 20m or 3m."
  }
}

variable "implement_max_cost_usd" {
  nullable    = false
  default     = 5
  type        = number
  description = "The model cost, in US dollars, at which the agent worker stops an implementation, in every project. The agent worker reads it from IMPLEMENT_MAX_COST_USD."

  validation {
    condition     = var.implement_max_cost_usd > 0
    error_message = "implement_max_cost_usd must be greater than 0."
  }
}

variable "implement_time_limit" {
  nullable    = false
  default     = "20m"
  type        = string
  description = "How long an implementation may run before the agent worker stops it, as a Go duration such as 20m or 3m, in every project. The agent worker reads it from IMPLEMENT_TIME_LIMIT."

  # An unsigned Go duration (time.ParseDuration) that is not zero. Go accepts both micro signs, U+00B5 and U+03BC.
  validation {
    condition     = can(regex("^(([0-9]+(\\.[0-9]*)?|\\.[0-9]+)(ns|us|µs|μs|ms|s|m|h))+$", var.implement_time_limit)) && can(regex("[1-9]", var.implement_time_limit))
    error_message = "implement_time_limit must be an unsigned Go duration greater than zero, such as 20m or 3m."
  }
}

variable "revise_max_cost_usd" {
  nullable    = false
  default     = 1.0
  type        = number
  description = "The model cost, in US dollars, at which the agent worker stops a revision of a pull request and hands the pull request to a person, in every project. The agent worker reads it from REVISE_MAX_COST_USD."

  validation {
    condition     = var.revise_max_cost_usd > 0
    error_message = "revise_max_cost_usd must be greater than 0."
  }
}

variable "revise_time_limit" {
  nullable    = false
  default     = "3m"
  type        = string
  description = "How long a revision of a pull request may run before the agent worker stops it and hands the pull request to a person, as a Go duration such as 3m or 1m30s, in every project. The agent worker reads it from REVISE_TIME_LIMIT."

  # An unsigned Go duration (time.ParseDuration) that is not zero. Go accepts both micro signs, U+00B5 and U+03BC.
  validation {
    condition     = can(regex("^(([0-9]+(\\.[0-9]*)?|\\.[0-9]+)(ns|us|µs|μs|ms|s|m|h))+$", var.revise_time_limit)) && can(regex("[1-9]", var.revise_time_limit))
    error_message = "revise_time_limit must be an unsigned Go duration greater than zero, such as 3m or 1m30s."
  }
}

variable "action_record_retention_days" {
  nullable    = false
  default     = 730
  type        = number
  description = "How many days the context bucket keeps the record of each action an operator asked for through the API, in every project."

  validation {
    condition     = var.action_record_retention_days > 0 && floor(var.action_record_retention_days) == var.action_record_retention_days
    error_message = "action_record_retention_days must be a whole number of days greater than 0."
  }
}

variable "run_record_retention_days" {
  nullable    = false
  default     = 730
  type        = number
  description = "How many days the context bucket keeps the record of each agent run, with its cost and tokens, in every project."

  validation {
    condition     = var.run_record_retention_days > 0 && floor(var.run_record_retention_days) == var.run_record_retention_days
    error_message = "run_record_retention_days must be a whole number of days greater than 0."
  }
}

variable "intake_record_retention_days" {
  nullable    = false
  default     = 90
  type        = number
  description = "How many days the context bucket keeps a record of the review intake's that has not changed: what it queued for one pull request, or its last pass."

  validation {
    condition     = var.intake_record_retention_days > 0 && floor(var.intake_record_retention_days) == var.intake_record_retention_days
    error_message = "intake_record_retention_days must be a whole number of days greater than 0."
  }
}

variable "review_record_retention_days" {
  nullable    = false
  default     = 730
  type        = number
  description = "How many days the context bucket keeps the record of each pull request review, with its findings and cost, in every project."

  validation {
    condition     = var.review_record_retention_days > 0 && floor(var.review_record_retention_days) == var.review_record_retention_days
    error_message = "review_record_retention_days must be a whole number of days greater than 0."
  }
}

variable "quiet_period" {
  nullable    = false
  default     = "3m"
  type        = string
  description = "How long the review intake waits after a pull request's last comment or review that mentions SAL before it queues a revision, as a Go duration such as 3m, in every project. The intake reads it from QUIET_PERIOD."

  # The same check as revise_time_limit's.
  validation {
    condition     = can(regex("^(([0-9]+(\\.[0-9]*)?|\\.[0-9]+)(ns|us|µs|μs|ms|s|m|h))+$", var.quiet_period)) && can(regex("[1-9]", var.quiet_period))
    error_message = "quiet_period must be an unsigned Go duration greater than zero, such as 3m or 1m30s."
  }
}

variable "ignore_comments_before" {
  nullable    = false
  type        = string
  description = "An RFC 3339 timestamp, such as 2026-12-01T00:00:00Z. In every project, the review intake ignores comments and reviews on SAL's pull requests made before it when it decides on revisions. The intake reads it from IGNORE_COMMENTS_BEFORE."

  # formatdate accepts only an RFC 3339 timestamp.
  validation {
    condition     = can(formatdate("YYYY", var.ignore_comments_before))
    error_message = "ignore_comments_before must be an RFC 3339 timestamp, such as 2026-12-01T00:00:00Z."
  }
}

variable "ticket_types" {
  nullable    = false
  default     = ["Bug", "Task"]
  type        = list(string)
  description = "The issue type names the scan-tickets cron job searches for, in the assess and approved statuses, for every project that sets none of its own. A GitHub issue with no type is always in scope. Tickets labeled sal-ignore or sal-stuck are always left out."
}

# SAL assesses tickets in the assess statuses. Moving a ticket to the approved status approves implementing its plan.
# SAL moves it to the in-progress status while it implements the plan, then to the review status once its pull requests
# are opened. Tickets in any other status get no job. A project may override any of them.
#
# - assess: the scan-tickets cron job searches these and approved; the ticket worker queues no job for a ticket in any
#   other status.
# - approved: the ticket worker queues an implement job for an approved ticket's ready plan, and never assesses it.
# - in_progress: the agent worker moves a ticket here from approved when an implement job starts. A person moves a
#   ticket a job got stuck on back to approved before removing sal-stuck.
# - review: the agent worker moves a ticket here once it opened the ticket's pull requests, if the ticket is still
#   approved or in progress. SAL does no more with tickets in it.
#
# No two may share a status: the workers tell from a ticket's status alone which job it needs, and refuse to start
# otherwise. Jira matches status names ignoring case, and so do the workers.
variable "statuses" {
  nullable = false
  default  = {}
  type = object({
    assess      = optional(list(string), ["Backlog", "Prioritized"])
    approved    = optional(string, "Ready")
    in_progress = optional(string, "In Progress")
    review      = optional(string, "Ready for Review")
  })
  description = "The Jira statuses that drive SAL, for every Jira project that does not override them. GitHub projects do not use them."

  validation {
    condition = (
      length([for status in var.statuses.assess : status if trimspace(status) != ""]) > 0 &&
      alltrue([for status in [var.statuses.approved, var.statuses.in_progress, var.statuses.review] : trimspace(status) != ""])
    )
    error_message = "statuses must name at least one assess status, and an approved, in_progress, and review status."
  }

  validation {
    condition = (
      length(distinct([
        for status in concat(var.statuses.assess, [var.statuses.approved, var.statuses.in_progress, var.statuses.review]) :
        lower(trimspace(status))
      ])) == length(var.statuses.assess) + 3
    )
    error_message = "No two of statuses' assess, approved, in_progress, and review may share a status."
  }
}

variable "vpc_id" {
  nullable    = false
  type        = string
  description = "The VPC SAL's ECS cluster and tasks run in."

  validation {
    condition     = startswith(var.vpc_id, "vpc-")
    error_message = "vpc_id must be a VPC ID, such as vpc-0123456789abcdef0."
  }
}

variable "private_subnet_ids" {
  nullable    = false
  type        = list(string)
  description = "The private subnets, in vpc_id, that SAL's ECS cluster instances and tasks run in. They need a route out to Jira, GitHub, and the model providers."

  validation {
    condition     = length(var.private_subnet_ids) > 0 && alltrue([for id in var.private_subnet_ids : startswith(id, "subnet-")])
    error_message = "private_subnet_ids must name at least one subnet ID, such as subnet-0123456789abcdef0."
  }
}

# The cluster's instance count is not set here: it follows the agent workers' counts (ecs.tf).
variable "cluster" {
  nullable = false
  default  = {}
  type = object({
    instance_type           = optional(string, "m7g.large")
    container_insights_mode = optional(string, "disabled")
    root_volume_size        = optional(number, 50)
  })
  description = "SAL's ECS cluster. The images are linux/arm64, so instance_type must be a Graviton type. The default, m7g.large (2 vCPU, 8 GiB), holds one agent worker task and the compose stacks its Docker sidecar runs; an instance type with less CPU or memory needs a smaller agent worker cpu or memory in overrides. root_volume_size is each instance's root volume in GB, at least 30; it holds the images and containers the agent runs."
}

# How often the cron jobs run, for every project. A project's overrides still win, field by field.
variable "schedules" {
  nullable = false
  default  = {}
  type = object({
    # The ticket queue keeps messages for 2 hours (sqs.tf), so a rate must be at most 120 minutes.
    scan_tickets  = optional(string, "rate(15 minutes)")
    review_intake = optional(string, "rate(1 minute)")
  })
  description = "The EventBridge schedule expressions of the scan-tickets cron job, for every project, and of the deployment's review intake, such as { scan_tickets = \"rate(30 minutes)\" }. scan_tickets must be a cron() expression or a rate of at most 120 minutes, since the ticket queue keeps messages 2 hours. A project's overrides schedule_expression wins for its own cron jobs."

  # try() guards the regex, as HCL evaluates both sides of ||. A rate that does not parse fails.
  validation {
    condition = (
      startswith(var.schedules.scan_tickets, "cron(") ||
      try(
        tonumber(regex("^rate\\(([0-9]+) (minutes?|hours?|days?)\\)$", var.schedules.scan_tickets)[0]) *
        (startswith(regex("^rate\\(([0-9]+) (minutes?|hours?|days?)\\)$", var.schedules.scan_tickets)[1], "minute") ? 1 :
        startswith(regex("^rate\\(([0-9]+) (minutes?|hours?|days?)\\)$", var.schedules.scan_tickets)[1], "hour") ? 60 : 1440) <= 120,
        false
      )
    )
    error_message = "schedules.scan_tickets must be a cron() expression or a rate of at most 120 minutes, such as rate(15 minutes): the ticket queue keeps messages 2 hours."
  }
}

# Every project runs with the sizing and schedule in ecs.tf's defaults unless it overrides them here. Only the fields
# set change.
variable "overrides" {
  nullable = false
  default  = {}
  type = map(object({
    ticket_worker = optional(object({
      cpu           = optional(number)
      memory        = optional(number)
      desired_count = optional(number)
      min_capacity  = optional(number)
      max_capacity  = optional(number)
      idle_minutes  = optional(number)
    }))
    agent_worker = optional(object({
      cpu           = optional(number)
      memory        = optional(number)
      desired_count = optional(number)
      min_capacity  = optional(number)
      max_capacity  = optional(number)
      idle_minutes  = optional(number)
    }))
    scan_tickets_cron = optional(object({
      schedule_expression = optional(string)
      schedule_enabled    = optional(bool)
      cpu                 = optional(number)
      memory              = optional(number)
    }))
  }))
  description = "Sizing and schedule overrides by project key, such as { SAL = { agent_worker = { max_capacity = 2 } } }."

  validation {
    condition     = alltrue([for key in keys(var.overrides) : contains([for project in var.projects : project.key], key)])
    error_message = "Every key in overrides must be a project key in projects."
  }
}

variable "models" {
  nullable = false
  default = {
    light  = "anthropic/claude-haiku-5-5"
    medium = "anthropic/claude-sonnet-5-5"
    heavy  = "anthropic/claude-sonnet-5-5"
  }
  type        = map(string)
  description = "The model each weight runs, as provider/model, in every project: the weights light, medium, and heavy, any two of which may name the same model. A ticket's label picks one, or default_weights for a ticket that names none. Each model's provider needs its key in the models secret, except amazon-bedrock's when bedrock.auth is role. Providers: anthropic, openai, google, xai, deepseek, openrouter, and amazon-bedrock, whose model is Bedrock's model or inference profile ID, such as amazon-bedrock/us.anthropic.claude-sonnet-5-5. The agent worker reads it from AGENT_WEIGHTS."

  # The agent worker requires these three weights and knows no other (internal/agent/model.go).
  validation {
    condition     = toset(keys(var.models)) == toset(["light", "medium", "heavy"])
    error_message = "models must name exactly the weights light, medium, and heavy. Two may name the same model."
  }

  # AGENT_WEIGHTS is weight:model,... with no spaces. cleanenv splits each pair at its first colon, so a model ID may
  # hold colons, as Bedrock's do.
  validation {
    condition     = alltrue([for model in values(var.models) : can(regex("^[^,\\s/]+/[^,\\s]+$", model))])
    error_message = "Each model in models must be provider/model with no comma or space, such as anthropic/claude-sonnet-5-5."
  }
}

variable "bedrock" {
  nullable = false
  default  = {}
  type = object({
    auth   = optional(string, "role")
    region = optional(string)
  })
  description = "How the agent worker calls Amazon Bedrock, when models names an amazon-bedrock model. auth role, the default, has the module create the role sal-<environment>-bedrock, which may invoke only those models, and every agent run assumes it, so its credentials last the run and no key is stored. auth key uses AWS_BEARER_TOKEN_BEDROCK and BEDROCK_REGION from the models secret instead. region is where a role calls Bedrock, the deployment's region by default; an inference profile must exist there. The agent worker reads them from AGENT_BEDROCK_ROLE_ARN and BEDROCK_REGION."

  validation {
    condition     = contains(["role", "key"], var.bedrock.auth)
    error_message = "bedrock.auth must be role or key."
  }
}

variable "default_weights" {
  nullable = false
  default = {
    assess    = "medium"
    implement = "medium"
    revise    = "light"
  }
  type        = map(string)
  description = "The weight each job runs when its ticket names none, by job: assess, implement, and revise, each a weight in models, in every project. The agent worker reads it from AGENT_DEFAULT_WEIGHTS."

  validation {
    condition     = toset(keys(var.default_weights)) == toset(["assess", "implement", "revise"])
    error_message = "default_weights must name exactly the jobs assess, implement, and revise."
  }

  validation {
    condition     = alltrue([for weight in values(var.default_weights) : contains(keys(var.models), weight)])
    error_message = "Each default_weights weight must be a weight in models; these are not: ${join(", ", [for job, weight in var.default_weights : "${job} = ${weight}" if !contains(keys(var.models), weight)])}."
  }
}

# Resources outside this module that the agent must not reach either, such as those of an API run beside it: its
# listener rule, its security group, and its secret's KMS key. Each is added to the deny on every agent role (iam.tf).
# Names starting with sal- in the account are covered already.
variable "protected_resource_arns" {
  nullable    = false
  default     = []
  type        = list(string)
  description = "ARNs of resources outside this module that every agent role is denied, such as an API's listener rule, security group, and secret KMS key. Resources named sal-... are denied already."

  validation {
    condition     = alltrue([for arn in var.protected_resource_arns : startswith(arn, "arn:")])
    error_message = "Every entry in protected_resource_arns must be an ARN."
  }
}
