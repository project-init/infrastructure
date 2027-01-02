output "secret_names" {
  value       = { for kind, secret in module.secret : kind => secret.secret_name }
  description = "SAL's secrets by kind: jira, license, github-app, and models. Each holds keys named for the environment variables ECS sets from them, all empty at first; salctl setup fills them."
}

output "setup_policy_arn" {
  value       = aws_iam_policy.setup.arn
  description = "The policy the person who sets SAL up needs: reading and writing SAL's secrets, restarting its services, running the deploy health check, and checking the Bedrock models SAL calls as a role. Attach it to that person alone: it can replace any credential SAL holds."
}

output "agent_run_role_arns" {
  value       = { for key, role in local.agent_run_roles : key => aws_iam_role.agent_run[key].arn }
  description = "Each project's agent role, by project key, for the projects that list agent_policy_arns. Name it in a resource policy, such as an ECR repository's in another account, that must let the agent in."
}

output "bedrock_role_arn" {
  value       = one(aws_iam_role.bedrock[*].arn)
  description = "The role SAL's agent runs call Amazon Bedrock as, when models names an amazon-bedrock model and bedrock.auth is role, and null otherwise. It may invoke only those models."
}

output "api_inputs" {
  value = {
    cluster_name = module.ecs_cluster.ecs_cluster_name
    cluster_arn  = module.ecs_cluster.ecs_cluster_arn
    env          = local.api_env
    secrets      = local.task_secrets.deployment.api
    policy_arn   = aws_iam_policy.api.arn
  }
  description = "What an API run beside the module needs from it, with no secret value. cluster_name and cluster_arn are SAL's ECS cluster, whose Fargate capacity an API on ECS can run on. env is the environment variables it reads from the module, by name: S3_BUCKET; PROJECTS, which lists the Jira projects alone; and, with a GitHub project only, GITHUB_PROJECTS, which lists those, and ISSUES_TOKEN_SECRET, the name of the secret the API reads its GitHub tokens from as it runs. An API too old to know GITHUB_PROJECTS ignores it and keeps serving the Jira projects; GitHub projects in the README gives the upgrade order and the rollback limits. secrets are the license key and, with a Jira project, the Jira keys, as {name, valueFrom}, each to set as the environment variable name from the Secrets Manager reference valueFrom, as ECS container secrets do or a platform that injects secrets as environment variables. policy_arn is the policy to attach to the API's role: those secrets, the GitHub tokens, the context bucket, and the queues. The API's own settings, its secret, and where it runs come from whoever runs it."
}

output "setup" {
  value = {
    version     = 4
    environment = var.environment
    account_id  = data.aws_caller_identity.current.account_id
    region      = data.aws_region.current.region
    secrets = {
      jira       = module.secret["jira"].secret_name
      license    = module.secret["license"].secret_name
      github_app = module.secret["github-app"].secret_name
      models     = module.secret["models"].secret_name
    }
    cluster          = module.ecs_cluster.ecs_cluster_name
    setup_policy_arn = aws_iam_policy.setup.arn
    models           = var.models
    # How the agent worker calls Amazon Bedrock: auth role, as role_arn, in region, or auth key, with the models
    # secret's key. role_arn is null with no role, as when models names no amazon-bedrock model.
    bedrock = {
      auth     = var.bedrock.auth
      region   = local.bedrock_region
      role_arn = one(aws_iam_role.bedrock[*].arn)
    }
    projects = [
      for key, project in local.projects : {
        key = key
        # Null for a Jira project.
        issues_repository = project.issues_repository
        services = {
          ticket_worker = "${project.name}-worker-ticket"
          agent_worker  = "${project.name}-worker-agent"
        }
        ticket_types = project.ticket_types
        # Null for a GitHub project, whose statuses SAL sets itself.
        statuses = project.source == "github" ? null : {
          assess      = project.assess_statuses
          approved    = project.approved_status
          in_progress = project.in_progress_status
          review      = project.review_status
        }
        repos = [for repo in project.repos : repo.url]
      }
    ]
  }
  description = "What salctl reads to set SAL up, and nothing else: version (4), the environment, account, and region, the names of SAL's secrets (jira, license, github_app, and models), the cluster, the setup policy's ARN, the models variable, how the agent worker calls Amazon Bedrock (bedrock: auth, region, and role_arn, null with no role), and each project's key, issues repository (issues_repository, null for a Jira project), worker service names, ticket types, statuses (null for a GitHub project), and repository URLs. It holds no secret value. salctl refuses a version it does not know, so bump version whenever this shape changes. A configuration that runs an API on SAL's cluster adds api_service, api_base_url, and secrets.api to it, which salctl's go-live and check then restart and health-check."
}
