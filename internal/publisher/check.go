package publisher

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"slices"
	"strconv"
	"strings"

	"github.com/google/go-github/v93/github"
)

// Check compares the App and the publish environment with what the hub expects: the App's permissions and events
// match manifest exactly, the environment deploys only from Policies and holds the App's ID, client ID, and key, no repository
// secret shadows the key, and the App is installed on Org for selected repositories. It prints a line per check, then
// the App and installation IDs and the installation's repositories, and the environment's required reviewers. It
// fails when any check fails.
func Check(ctx context.Context, gh *github.Client, manifest Manifest, out io.Writer) error {
	c := &checker{out: out}

	app, _, err := gh.Apps.Get(ctx, AppName)
	if err != nil {
		return fmt.Errorf("reading the App %s: %w", AppName, err)
	}
	perms, err := appPermissions(app)
	if err != nil {
		return err
	}
	c.equal("App permissions", formatPermissions(manifest.DefaultPermissions), formatPermissions(perms))
	c.equal("App events", strings.Join(manifest.DefaultEvents, ","), strings.Join(app.Events, ","))

	env, _, err := gh.Repositories.GetEnvironment(ctx, Org, Repo, Environment)
	if err != nil {
		return fmt.Errorf("reading the %s environment: %w", Environment, err)
	}
	policy := env.GetDeploymentBranchPolicy()
	c.equal("Environment deploys from custom policies only", "true",
		strconv.FormatBool(policy != nil && policy.GetCustomBranchPolicies() && !policy.GetProtectedBranches()))
	c.equal("Environment admins cannot bypass it", "false", strconv.FormatBool(env.GetCanAdminsBypass()))
	have, err := listPolicies(ctx, gh)
	if err != nil {
		return err
	}
	add, remove := diffPolicies(have, Policies)
	c.equal("Environment deployment policies", "0 missing, 0 extra",
		fmt.Sprintf("%d missing, %d extra", len(add), len(remove)))

	for _, v := range []struct{ name, want string }{
		{AppIDVariable, strconv.FormatInt(app.GetID(), 10)},
		{ClientIDVariable, app.GetClientID()},
	} {
		variable, _, err := gh.Actions.GetEnvVariable(ctx, Org, Repo, Environment, v.name)
		if err != nil && !isNotFound(err) {
			return fmt.Errorf("reading the variable %s: %w", v.name, err)
		}
		c.equal("Environment variable "+v.name, v.want, variable.GetValue())
	}
	hasKey, err := hasPrivateKey(ctx, gh)
	if err != nil {
		return err
	}
	c.equal("Environment secret "+PrivateKeySecret, "true", strconv.FormatBool(hasKey))
	_, _, err = gh.Actions.GetRepoSecret(ctx, Org, Repo, PrivateKeySecret)
	if err != nil && !isNotFound(err) {
		return fmt.Errorf("reading the repository secret %s: %w", PrivateKeySecret, err)
	}
	c.equal("No repository secret "+PrivateKeySecret, "true", strconv.FormatBool(err != nil))

	installation, err := findInstallation(ctx, gh, app.GetID())
	if err != nil {
		return err
	}
	if installation == nil {
		c.equal("App installed on "+Org, "true", "false")
	} else {
		c.equal("Installation repository selection", "selected", installation.GetRepositorySelection())
	}

	_, _ = fmt.Fprintln(out)
	_, _ = fmt.Fprintf(out, "App ID:          %d\n", app.GetID())
	_, _ = fmt.Fprintf(out, "Client ID:       %s\n", app.GetClientID())
	if installation != nil {
		repos, err := installationRepos(ctx, gh, installation.GetID())
		if err != nil {
			return err
		}
		_, _ = fmt.Fprintf(out, "Installation ID: %d\n", installation.GetID())
		_, _ = fmt.Fprintf(out, "Repositories:    %s\n", strings.Join(repos, " "))
	}
	_, _ = fmt.Fprintf(out, "Reviewers:       %s\n", formatReviewers(env))

	if c.failed {
		return errors.New("the App or the publish environment does not match what the hub expects")
	}
	return nil
}

type checker struct {
	out    io.Writer
	failed bool
}

func (c *checker) equal(what, want, got string) {
	if want == got {
		_, _ = fmt.Fprintf(c.out, "ok    %s\n", what)
		return
	}
	c.failed = true
	_, _ = fmt.Fprintf(c.out, "FAIL  %s: want %q, got %q\n", what, want, got)
}

// appPermissions returns the App's permissions that are set, as the manifest names them. InstallationPermissions
// carries GitHub's names in its JSON tags and omits unset ones, so a JSON round trip gives the map.
func appPermissions(app *github.App) (map[string]string, error) {
	perms := map[string]string{}
	b, err := json.Marshal(app.GetPermissions())
	if err == nil {
		err = json.Unmarshal(b, &perms)
	}
	if err != nil {
		return nil, fmt.Errorf("reading the App's permissions: %w", err)
	}
	return perms, nil
}

// formatPermissions renders permissions as sorted name:level pairs, so two sets compare as strings.
func formatPermissions(perms map[string]string) string {
	pairs := make([]string, 0, len(perms))
	for _, name := range slices.Sorted(maps.Keys(perms)) {
		pairs = append(pairs, name+":"+perms[name])
	}
	return strings.Join(pairs, ",")
}

func formatReviewers(env *github.Environment) string {
	var names []string
	for _, rule := range env.ProtectionRules {
		for _, r := range rule.Reviewers {
			// go-github decodes each reviewer by its type.
			switch v := r.Reviewer.(type) {
			case *github.Team:
				names = append(names, Org+"/"+v.GetSlug())
			case *github.User:
				names = append(names, v.GetLogin())
			}
		}
	}
	if len(names) == 0 {
		return "none"
	}
	return strings.Join(names, " ")
}

func findInstallation(ctx context.Context, gh *github.Client, appID int64) (*github.Installation, error) {
	var found *github.Installation
	err := allPages(ctx, func(opts *github.ListOptions) (*github.Response, error) {
		page, resp, err := gh.Organizations.ListInstallations(ctx, Org, opts)
		if err == nil {
			for _, i := range page.Installations {
				if i.GetAppID() == appID {
					found = i
				}
			}
		}
		return resp, err
	})
	if err != nil {
		return nil, fmt.Errorf("listing %s's App installations: %w", Org, err)
	}
	return found, nil
}

func installationRepos(ctx context.Context, gh *github.Client, id int64) ([]string, error) {
	var names []string
	err := allPages(ctx, func(opts *github.ListOptions) (*github.Response, error) {
		page, resp, err := gh.Apps.ListUserRepos(ctx, id, opts)
		if err == nil {
			for _, r := range page.Repositories {
				names = append(names, r.GetName())
			}
		}
		return resp, err
	})
	if err != nil {
		return nil, fmt.Errorf("listing installation %d's repositories: %w", id, err)
	}
	slices.Sort(names)
	return names, nil
}
