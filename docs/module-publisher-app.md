# Module Publisher App

The hub publishes each module release to its `terraform-aws-<name>` repository as the GitHub App
`project-init-module-publisher`. The organization owns the App, and only the hub's `publish` environment holds its key.
The [module hub discovery](investigations/2026-11-21-terraform-module-hub/discovery.md) explains the design.

| What            | Value                                    |
| --------------- | ---------------------------------------- |
| App             | `project-init-module-publisher`          |
| App ID          | `6151685`                                |
| Installation ID | `191292963`                              |
| Key             | `publish` environment, `APP_PRIVATE_KEY` |
| App ID variable | `publish` environment, `APP_ID`          |

Terraform in `infrastructure-platform/terraform/accounts/github` reads the installation ID to manage which repositories
the App is installed on.

## Permissions

[`.github/module-publisher-app.json`](../.github/module-publisher-app.json) is the App's manifest. It requests:

- `contents: write`, to push each snapshot commit and tag, and create the GitHub Release.
- `workflows: write`, because GitHub rejects an App push that removes a workflow file without it. Only an existing
  repository's first snapshot removes workflow files, so an org owner drops this permission after the last module
  import, then updates the manifest.
- `metadata: read`, which GitHub grants every App.

The App subscribes to no events, has no active webhook, and can be installed only on `project-init`.

## The Publish Environment

`mise run github:publish-environment` makes the `publish` environment accept deployments only from the `main` branch and
from `aws/*` tags, removes any other deployment policy, and gives admins no bypass. A job from any other branch, tag, or
pull request cannot deploy to the environment, so it never sees the key. GitHub's `*` matches no `/`, so `aws/*` matches
`aws/s3-v0.1.0`. Rerun the task to reset the environment; it replaces anything set by hand.

Until the tag ruleset that lets only `@project-init/Admin` create `aws/*` tags (WI-002) exists, anyone who can push to
the hub can push an `aws/*` tag whose workflow reads the key. Meanwhile the task makes `@project-init/Admin` a required
reviewer, so a member must approve every deployment. Once the ruleset lands, drop `--reviewer-team admin` from the task
in `.config/mise/conf.d/github.toml` and rerun it.

## Creating the App

Only an owner of `project-init` can create it. GitHub has no API for creating an App, so `cmd/publisherctl` runs
GitHub's manifest flow in your browser, as SAL's `githubappctl` does. It calls GitHub as you, with `GITHUB_TOKEN` or
else `gh auth token`, which needs the `admin:org` and `repo` scopes. Sign your default browser in to GitHub as the same
account.

1. Run `mise run github:create-publisher`. It sets up the `publish` environment first, then refuses to go on when the
   App's slug is taken or the environment already holds `APP_PRIVATE_KEY`.
2. In the page it opens, click **Create GitHub App**. GitHub creates the App and redirects back to the task, which
   exchanges the one-time code for the App's ID and key, and stores them in the `publish` environment. The key stays in
   memory, sealed to the environment's public key: the task never writes it to disk or prints it. GitHub's response also
   holds a client secret and a webhook secret, which the App does not use, so the task drops them.
3. Open the install link the task prints. Choose **Only select repositories**, pick `terraform-aws-subdomain`, the first
   existing repository the hub publishes to, and click **Install**. Terraform manages the list after that.
4. Run `mise run github:check-publisher`. It checks the App's permissions against the manifest, the environment's
   policies, bypass, secret, and variable, and the installation, then prints the App and installation IDs and the
   environment's reviewers. Record both IDs in the table above.

If any step after GitHub creates the App fails, the task says so: delete the App under **Advanced** in its settings,
then run the task again.
