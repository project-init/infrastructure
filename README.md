# Infrastructure

Repository meant to act as a mono repo for all of the infrastructure modules in use or maintained by Project vNext. The
usage of the modules will be via the Terraform and Tofu registries, which require a single repo to be associated to
them, but this repository can be thought of as the hub for all modules, and the single repositories will just be the
output of this hub for usage in the registries. This allows us to have a single place to update/maintain modules so that
we aren't having to upgrade everything individually, but can instead do it simultaneously where wanted, allowing for
individual updates where necessary.

## Module documentation

Modules live under `modules/<provider>/<module>/`. Place usage examples in each module's `examples/` directory and link
to them from its README.

Keep handwritten explanations outside these markers:

```markdown
<!-- BEGIN_TF_DOCS -->
<!-- END_TF_DOCS -->
```

The content between the markers is generated from the module's Terraform definitions. Update variable and output
descriptions in the `.tf` files.

After changing a module, run from the repository root:

```sh
mise format
mise docs
```

`mise docs` updates every module README using the shared `.terraform-docs.yml` configuration. Modules added under the
same directory layout are included automatically. Module READMEs hide the requirements, providers, and modules sections,
so a dependency bump never rewrites them. `modules/README.md` lists those versions in one table. Only the weekly
dependency update regenerates it (`mise run docs:hub-table`), so it can trail a merged bump by up to a week.

Commit the generated documentation alongside your changes. Pull request CI runs formatting and documentation generation
and commits anything you missed to the pull request branch as `chore: automated linting`. A maintainer must approve the
CI run that commit starts. Pull requests from forks get no commit; their CI fails on unformatted files instead.

## Adding a module

A new module needs its output repository before its first release, and the repository must exist before the publish
workflow can push to it.

1. **Create the module repository** in `infrastructure-platform`, under `terraform/accounts/github`:
   - Add a row to `csv/repos.csv` named `terraform-aws-<name>`, with a one-line description, `public`, and
     `hub_published` set to `true`.
   - Add `csv/repos/terraform-aws-<name>.csv` holding only the header `team,permission`.
   - Plan and apply. The apply creates the empty repository, points its description at the hub, turns off its issues,
     installs the `project-init-module-publisher` App on it, and adds the rulesets that let only the App push.
2. **Add the module** under `modules/aws/<name>/`, following the module rules in [AGENTS.md](AGENTS.md): only `.tf`
   files, `examples/`, `tests/`, and a README with the `BEGIN_TF_DOCS` and `END_TF_DOCS` markers; `required_version` and
   `required_providers` in `versions.tf`; no `provider` blocks; nothing referenced outside the module's directory.
   Examples source the module as `project-init/<name>/aws` with the version line commented out. Tests use mock
   providers, so they need no AWS credentials.
3. **Record a baseline** of `0.0.0` under `release.modules` in `.sre/release.yaml`:

   ```yaml
   aws/<name>:
     baseline: 0.0.0
   ```

4. Run `mise format`, `mise docs`, and `mise run test:module modules/aws/<name>`, then open a pull request with a
   conventional-commit title.
5. After it merges, release `0.1.0` with `mise run release --module=aws/<name> --bump minor` (see
   [Releasing a module](#releasing-a-module)).
6. [Register the repository](#registering-a-new-module-repository) on the registries. The first verify run fails until
   you do.

## Releasing a module

Every module releases on its own, as a hub tag `aws/<name>-vX.Y.Z` that the publish workflow turns into tag `vX.Y.Z` on
`terraform-aws-<name>`. Only members of `@project-init/Admin` can push those tags, and a published tag never moves.

**Versions come from commit titles.** Only commits that touch `modules/aws/<name>/` count toward that module's release.
A squash-merged `feat` title suggests a minor bump and anything else a patch. With `allowMajorVersionBump: false`, a
breaking change suggests a minor bump too. The commit titles since the module's last tag become its release notes.

From an up-to-date `main`:

```sh
mise run release --module=aws/<name>               # one module, with its suggested bump
mise run release --module=aws/<name> --bump patch  # one module, with a bump you choose
mise run release --module                          # pick modules with changes at a prompt
mise run release --changed                         # every module with changes, each with its suggested bump
mise run release --module=aws/<name> --dry-run     # show the version and notes without tagging
```

Each tag starts **Publish module**, which `devex sre release` waits on. It pushes one snapshot commit and the version
tag to the module repository and creates the GitHub Release from the tag's notes; see
[docs/module-publisher-app.md](docs/module-publisher-app.md#publishing) for each step. It then starts **Verify module**,
which fails unless each registry lists the version in time.

To see what a release would push before tagging, run `mise run publish:dry-run aws/<name> main`. To publish a tag again,
for example after a failed or cancelled run, run **Publish module** from `main` with the hub tag; a rerun pushes nothing
that is already published. Never move or delete a tag; fix a bad release with a new patch release.

## Registering a new module repository

Each new module repository needs a one-time submission to each registry. Existing modules are already registered and
need nothing.

### OpenTofu Registry

1. Open the **Submit new Module** issue form at <https://github.com/opentofu/registry/issues/new/choose>. Submit it
   through the form in the browser: the registry's automation reads the form's fields, so an issue made with `gh` or the
   API fails.
2. Enter `project-init/terraform-aws-<name>` as the module repository and submit.
3. A bot validates the repository, opens a pull request on `opentofu/registry`, and locks the issue. A registry
   maintainer merges that pull request; for `s3` and `sqs` that took about 12 hours.
4. After the merge, the registry lists the repository's tags on its next scan, which runs every 15 minutes. Check with:

   ```sh
   curl -s https://registry.opentofu.org/v1/modules/project-init/<name>/aws/versions | jq '.modules[].versions'
   ```

5. Run **Verify module** from `main` with the hub tag to record that the release reached the registry.

### Terraform Registry

Not yet written: the Terraform Registry was down when the first modules were registered. A backlog ticket adds the
registration and resync steps here.

## Recovering a version a registry missed

**Verify module** fails when a registry has not listed a version in time: 10 minutes for the Terraform Registry, 90 for
the OpenTofu Registry. The module repository already holds the tag, so consumers can use it as soon as the registry
catches up.

- **OpenTofu Registry:** it finds new tags only on its scans, every 15 minutes. Check the version with the `curl` above,
  and once it is listed, rerun **Verify module** from `main` with the hub tag. If it is still missing after an hour,
  open an issue on <https://github.com/opentofu/registry> that names the module and version.
- **Terraform Registry:** the resync steps come with its registration guide above.

Never retag or delete a tag to force a registry to notice it. A missed version needs only the registry to catch up.
