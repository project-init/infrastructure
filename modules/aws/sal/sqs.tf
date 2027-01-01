# Each project gets one queue per worker flavor, each named after the project and the worker that consumes it. A
# worker handles only its own job types and leaves any other message for the dead-letter queue, so two flavors never
# share a queue, and a project's backlog or failures stay in its own queues. Senders (the cron jobs, the ticket worker,
# and the API) send to the queue of the worker that runs the job.
#
# The sqs module also creates a dead-letter queue (DLQ) for each: a message received and not deleted
# max_receive_count times moves there instead of retrying forever.

# Consumed by the ticket worker. The scan-tickets cron sends one reconcile-ticket job per ticket, and the API one for
# each ticket an operator acts on.
module "ticket_queue" {
  source   = "project-init/sqs/aws"
  version  = "0.1.1"
  for_each = local.projects

  name = format(local.queue_name_formats.ticket, each.value.name)
  tags = { Project = each.key }

  max_receive_count = 5

  # The scan-tickets cron queues every missing or outdated ticket on each run, whether or not
  # an earlier run's job is still waiting. Two hours bounds the queue to about eight copies of each
  # ticket at a 15-minute schedule when the worker is down. Extra copies are harmless: each syncs the
  # ticket and queues the assess or implement job its status calls for; an assess job for content
  # already assessed republishes the stored plan without running the agent, and an implement job costs
  # one more agent run, which finds the change on the branch and pushes nothing new. Agent jobs for one
  # ticket run one at a time, even with several agent tasks: a job that finds another holding the
  # ticket's lock is sent back to the agent queue for later. A job that expires loses nothing: the next
  # run queues the ticket again while it is still missing or outdated.
  message_retention_seconds = 7200

  # The worker sets its own visibility timeout on each receive (SQS_WORKER_VISIBILITY_TIMEOUT,
  # 2m by default). This queue default applies to any receive that does not, and sits above the
  # worker's per-message limit so a slow job is never redelivered while it is still running.
  visibility_timeout_seconds = 300

  # Match the worker's 20s long poll so idle receives don't spin.
  receive_wait_time_seconds = 20

  # No alarms yet: there is no alerting SNS topic to notify.
  enable_alarms = false
}

# Consumed by the agent worker, which runs assess, implement, revise-pull-request, and handoff-pull-request jobs one at
# a time. The ticket worker sends it assess and implement jobs, the review intake review-pull-request and revise-pull-request jobs, and
# the API a handoff-pull-request job for each pull request an operator takes over. The agent worker also sends to it: a
# job whose ticket another agent job holds goes back to it, delayed.
module "agent_queue" {
  source   = "project-init/sqs/aws"
  version  = "0.1.1"
  for_each = local.projects

  name = format(local.queue_name_formats.agent, each.value.name)
  tags = { Project = each.key }

  max_receive_count = 5

  # The agent worker sets each message's visibility itself, on receive and by heartbeat, from
  # SQS_WORKER_HEARTBEAT_EXTENSION (locals.tf), so a failed job comes back after that, not after this.
  # This default applies only to a receive that sets none.
  visibility_timeout_seconds = 300

  # Match the worker's 20s long poll so idle receives don't spin.
  receive_wait_time_seconds = 20

  # No alarms yet: there is no alerting SNS topic to notify.
  enable_alarms = false
}
