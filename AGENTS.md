# AGENTS

This repository is the hub for Project Init's public OpenTofu modules. We change, test, and release modules here, and
each release publishes to the module's own `terraform-aws-<name>` repository, which the Terraform and OpenTofu
registries serve. The [module hub discovery](docs/investigations/2026-11-21-terraform-module-hub/discovery.md)
(INIT-1020) holds the design, and epic [INIT-1159](https://project-init.atlassian.net/browse/INIT-1159) tracks the work.

## Where the hub is going

The hub is mid-migration, so check that a piece exists before relying on it.

- **Today:** the hub holds `s3` and `sqs`. Consumers that pin them through `git::` sources use the repo-wide `v0.0.x`
  tags, which stay but are no longer cut.
- **Releases:** `mise run release --module=aws/<name>` tags `aws/<name>-vX.Y.Z` per module, starting from the module's
  baseline in `.sre/release.yaml` until it has a tag. Repo-wide releases are off (`repoWide: false`), so
  `devex sre release` needs `--module` or `--changed`.
- **Publishing:** each module tag runs `publish-module.yaml`, which pushes a snapshot of the module to
  `terraform-aws-<name>` through a GitHub App. `verify-module.yaml` then checks that both registries list the version.
  [docs/module-publisher-app.md](docs/module-publisher-app.md) describes both and how to republish.
- **Imports:** the remaining public modules move here one PR at a time, each with `mise run import:module <name>`, which
  copies the module from `terraform-aws-<name>`'s `main`, records its baseline, and prints unreleased changes for the PR
  title. Until a module is imported, change it in its own `terraform-aws-<name>` repository, not here.

## Modules

- Keep a module at `modules/<provider>/<name>/` with only module code: `.tf` files, `examples/`, `tests/`, and a README.
  CI, Dependabot, licensing, the toolchain, and templates live once at the repository root, so add no per-module
  workflows, `mise.toml`, or license.
- Commit no `.terraform.lock.hcl`. OpenTofu reads a lock file only in a root module, and every module here is a child
  module.
- Define no `provider` blocks. Declare `required_version` and `required_providers` in `versions.tf`, as `s3` and `sqs`
  do.
- Reference nothing outside the module's own directory: no `../` module sources, and no `file()` or template paths
  beyond it. Each module publishes alone. Source another hub module by its registry address and a pinned version, as
  `terraform-aws-vpn` uses `project-init/secret/aws`.
- In `examples/` and README usage, source the module by its registry address with the version line commented out, as
  Cloud Posse does, so no example names a version that goes stale:

  ```hcl
  module "subdomain" {
    source = "project-init/subdomain/aws"
    # Project Init recommends pinning every module to a specific version
    # version = "vX.X.X"
    ...
  }
  ```

  A module that uses another hub module still pins that module's version in its own `.tf` files.

- Keep account IDs and anything tied to Project Init's account model out. These modules are public; modules that need
  the account model stay private in `infrastructure-platform`.
- Consumers pin exact versions. Mark a change to a variable, an output, or a resource address as breaking, and give
  consumers `moved` blocks so their plans stay clean.

## Commits and releases

- Write a conventional-commit PR title. Squash commit titles set the version bump and release notes: `feat` suggests a
  minor bump, anything else a patch. With `allowMajorVersionBump: false`, a breaking change also suggests a minor bump.
- Only a commit that touches a module's directory releases that module, and a root-only change, such as an OpenTofu
  bump, releases nothing.
- Never create, move, or delete a release tag by hand, and never push to a `terraform-aws-<name>` repository the hub
  publishes; its contents come only from hub releases. Fix a bad release with a new patch release.

## Workflows and scripts

- Keep a `run:` step to two lines of shell, as `pr.yaml`'s "Check for uncommitted changes" step does. Move anything
  longer into a script under `scripts/` and call its mise task, as in `run: mise run <task> "$MODULE"`. Anyone can then
  run the same check locally, and reviewers read shell in a shell file. Move an existing step over two lines out when
  you change it.
- Keep workflow control in the workflow, whatever its length; it reads best next to the jobs it controls. Workflow
  control reads only Actions state, such as `needs.*`, `steps.*.outputs`, and `github.*`, and decides pass, fail, or
  what runs next, as when combining `needs.<job>.result` values into one result. Logic that inspects the repository or
  runs tools is a check, even when it ends by writing `$GITHUB_OUTPUT`, so the two-line limit applies to it. A quick
  test: if running it on a laptop would mean something, it is a check.
- Leave the shell inline in a reusable workflow that other repositories call, such as `reusable-update-deps.yaml`. It
  runs in the caller's checkout, where this repository's scripts do not exist.
- Write tooling that needs more than a few lines of shell, such as calling the GitHub API, in Go: a command under
  `cmd/<name>/` and its logic and tests under `internal/<name>/`, as `cmd/publisherctl` does. `mise run test:go` vets
  and tests it.
- Run every script under `scripts/` through a mise task in `.config/mise/conf.d/`. Workflows and people call the task,
  never the script.
- Start each script with `#!/usr/bin/env bash`, a usage comment, and `set -eu`.
- Pass workflow context to a step through `env:` and the task's arguments. Never interpolate `${{ }}` into a command.
- Once `pr.yaml` has a single result job for the `main` ruleset to require (INIT-1162), make a new PR check a dependency
  of that job rather than a required check of its own.

## Tooling

- Use mise for the toolchain and for tasks, and prefer `mise run <task>` to calling a tool directly. Tasks listed in
  `depends` run in parallel, so put steps that must run in order in the task's `run`.
- Use OpenTofu, pinned once in `mise.toml`, not Terraform.
- Test a module with `mise run test:module modules/aws/<name>`. Tests use mock providers, so they need no AWS
  credentials; keep it that way.
- Edit variable and output descriptions in the `.tf` files, and keep handwritten README text outside the `BEGIN_TF_DOCS`
  and `END_TF_DOCS` markers. Run `mise format` and `mise docs` before pushing; the README says how PR CI handles what
  you miss.

## Planning

- Plan multi-PR work as a discovery bundle under `docs/investigations/<YYYY-MM-DD>-<slug>/` with `devex discovery`, and
  publish it to Jira project INIT. Give each work item the one repository it changes.
