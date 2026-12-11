# Module Publisher App

The hub publishes each module release to its `terraform-aws-<name>` repository as the GitHub App
`project-init-module-publisher`. The organization owns the App, and only the hub's `publish` environment holds its key.
The [module hub discovery](investigations/2026-11-21-terraform-module-hub/discovery.md) explains the design.

| What               | Value                                    |
| ------------------ | ---------------------------------------- |
| App                | `project-init-module-publisher`          |
| App ID             | `6151685`                                |
| Client ID          | `Iv23liOTfZmj70yGmcM0`                   |
| Installation ID    | `191292963`                              |
| Key                | `publish` environment, `APP_PRIVATE_KEY` |
| Client ID variable | `publish` environment, `CLIENT_ID`       |
| App ID variable    | `publish` environment, `APP_ID`          |

The publish workflow mints its token from `CLIENT_ID` and the key. A client ID isn't secret, so it is a variable; the
key is the only secret. No workflow reads `APP_ID`, but `check-publisher` compares it with the App, so it stays.

Terraform in `infrastructure-platform/terraform/accounts/github` reads the installation ID to manage which repositories
the App is installed on.

## Permissions

[`.github/module-publisher-app.json`](../.github/module-publisher-app.json) is the App's manifest. It requests:

- `contents: write`, to push each snapshot commit and tag, and create the GitHub Release.
- `metadata: read`, which GitHub grants every App.

It requests no `workflows` permission, so GitHub rejects any App push that adds, changes, or removes a file under
`.github/workflows/`, and a module can never publish a workflow. The App held `workflows: write` until 2026-12-11, while
each existing repository's first snapshot removed its old workflow files; every module has been imported since.

The App subscribes to no events, has no active webhook, and can be installed only on `project-init`.

## The Publish Environment

`mise run github:publish-environment` makes the `publish` environment accept deployments only from the `main` branch and
from `aws/*` tags, removes any other deployment policy, and gives admins no bypass. A job from any other branch, tag, or
pull request cannot deploy to the environment, so it never sees the key. GitHub's `*` matches no `/`, so `aws/*` matches
`aws/s3-v0.1.0`. Rerun the task to reset the environment; it replaces anything set by hand.

Only `@project-init/Admin` may create `aws/*` tags, through a hub tag ruleset that Terraform manages in
`infrastructure-platform`, so the environment requires no reviewer: an admin's tag publishes without a second click.

## Creating the App

Only an owner of `project-init` can create it. GitHub has no API for creating an App, so `cmd/publisherctl` runs
GitHub's manifest flow in your browser, as SAL's `githubappctl` does. It calls GitHub as you, with `GITHUB_TOKEN` or
else `gh auth token`, which needs the `admin:org` and `repo` scopes. Sign your default browser in to GitHub as the same
account.

1. Run `mise run github:create-publisher`. It sets up the `publish` environment first, then refuses to go on when the
   App's slug is taken or the environment already holds `APP_PRIVATE_KEY`.
2. In the page it opens, click **Create GitHub App**. GitHub creates the App and redirects back to the task, which
   exchanges the one-time code for the App's ID, client ID, and key, and stores them in the `publish` environment. The
   key stays in memory, sealed to the environment's public key: the task never writes it to disk or prints it. GitHub's
   response also holds a client secret and a webhook secret, which the App does not use, so the task drops them.
3. Open the install link the task prints. Choose **Only select repositories**, pick `terraform-aws-subdomain`, the first
   existing repository the hub publishes to, and click **Install**. Terraform manages the list after that.
4. Run `mise run github:check-publisher`. It checks the App's permissions against the manifest, the environment's
   policies, bypass, secret, and variables, and the installation, then prints the App ID, client ID, and installation
   ID, and the environment's reviewers. Record all three in the table above.

If any step after GitHub creates the App fails, the task says so: delete the App under **Advanced** in its settings,
then run the task again.

An App created before the task stored its client ID has no `CLIENT_ID` variable, and `check-publisher` fails on it. Run
`mise run github:store-client-id` once to read the App's public client ID and store it; rerunning it is harmless.

## Publishing

`.github/workflows/publish-module.yaml` runs on every `aws/*-v*` tag that `devex sre release` pushes, one run per tag.
Its `check` job runs `mise run publish:check <tag>` outside the `publish` environment and fails unless the tag is
annotated, its commit is on `main`, and that commit holds the module. Only then does the `publish` job, in the `publish`
environment, mint an App token scoped to the one module repository and run `mise run publish:module <tag>`, which:

1. Clones the module repository's `main`, or starts it when the repository is empty.
2. Skips to step 5 when the repository's `vX.Y.Z` tag already sits on the snapshot commit for this hub commit, and fails
   when the tag sits on any other commit.
3. Replaces the repository's files with the module directory, the hub's `LICENSE`, and the README with a note that sends
   contributors to the hub.
4. Commits `release vX.Y.Z from infrastructure@<sha>` as the App's bot user and pushes the commit and the tag in one
   `git push --atomic`. It never force-pushes; a non-fast-forward rejection fails the run and names the repository.
5. Creates the `vX.Y.Z` GitHub Release from the hub tag's message, unless it exists.

The job holds a concurrency group per module, so two releases of one module never push at once. Its last step dispatches
`.github/workflows/verify-module.yaml`, which fails unless the Terraform Registry lists the version within 10 minutes
and the OpenTofu Registry within 90. The publish run ends first, so `devex sre release` reports its result.

To republish a tag, for example after GitHub cancels a pending run because a third queued for the same module, run
**Publish module** from `main` with the tag. To check the registries again, run **Verify module** the same way.

To see what a release would push, without a token or a push, run:

```sh
mise run publish:dry-run aws/s3        # the module at HEAD
mise run publish:dry-run aws/s3 main   # or at any hub ref
```
