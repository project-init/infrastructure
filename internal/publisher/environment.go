package publisher

import (
	"context"
	"fmt"
	"io"

	"github.com/google/go-github/v93/github"
)

// ConfigureEnvironment creates the publish environment, or resets it, so that only Policies may deploy to it, and
// removes any other deployment policy. With reviewerTeam set, a member of that team in Org must approve every
// deployment; without it, the environment requires no approval. It is safe to rerun, and it replaces any wait timer or
// reviewers set by hand.
func ConfigureEnvironment(ctx context.Context, gh *github.Client, reviewerTeam string, out io.Writer) error {
	settings := &github.CreateUpdateEnvironment{
		Reviewers: []*github.EnvReviewers{},
		// Admins get no bypass: the deployment policies and reviewers hold for everyone.
		CanAdminsBypass: new(false),
		DeploymentBranchPolicy: &github.BranchPolicy{
			ProtectedBranches:    new(false),
			CustomBranchPolicies: new(true),
		},
	}
	if reviewerTeam != "" {
		team, _, err := gh.Teams.GetTeamBySlug(ctx, Org, reviewerTeam)
		if err != nil {
			return fmt.Errorf("looking up the team %s/%s: %w", Org, reviewerTeam, err)
		}
		settings.Reviewers = append(settings.Reviewers, &github.EnvReviewers{Type: new("Team"), ID: team.ID})
	}
	if _, _, err := gh.Repositories.CreateUpdateEnvironment(ctx, Org, Repo, Environment, settings); err != nil {
		return fmt.Errorf("configuring the %s environment: %w", Environment, err)
	}

	have, err := listPolicies(ctx, gh)
	if err != nil {
		return err
	}
	add, remove := diffPolicies(have, Policies)
	for _, p := range remove {
		_, _ = fmt.Fprintf(out, "Removing the %s policy %s\n", p.GetType(), p.GetName())
		if _, err := gh.Repositories.DeleteDeploymentBranchPolicy(ctx, Org, Repo, Environment, p.GetID()); err != nil {
			return fmt.Errorf("removing the %s policy %s: %w", p.GetType(), p.GetName(), err)
		}
	}
	for _, p := range add {
		_, _ = fmt.Fprintf(out, "Adding the %s policy %s\n", p.Type, p.Name)
		req := github.CreateDeploymentBranchPolicyRequest{Name: p.Name, Type: new(p.Type)}
		if _, _, err := gh.Repositories.CreateDeploymentBranchPolicy(ctx, Org, Repo, Environment, req); err != nil {
			return fmt.Errorf("adding the %s policy %s: %w", p.Type, p.Name, err)
		}
	}

	_, _ = fmt.Fprintf(out, "The %s environment accepts deployments only from:\n", Environment)
	for _, p := range Policies {
		_, _ = fmt.Fprintf(out, "  %s %s\n", p.Type, p.Name)
	}
	if reviewerTeam != "" {
		_, _ = fmt.Fprintf(out, "and a member of %s/%s must approve each one.\n", Org, reviewerTeam)
	}
	return nil
}

func listPolicies(ctx context.Context, gh *github.Client) ([]*github.DeploymentBranchPolicy, error) {
	var all []*github.DeploymentBranchPolicy
	err := allPages(ctx, func(opts *github.ListOptions) (*github.Response, error) {
		page, resp, err := gh.Repositories.ListDeploymentBranchPolicies(ctx, Org, Repo, Environment, opts)
		if err == nil {
			all = append(all, page.BranchPolicies...)
		}
		return resp, err
	})
	if err != nil {
		return nil, fmt.Errorf("listing the %s environment's deployment policies: %w", Environment, err)
	}
	return all, nil
}

// diffPolicies returns the wanted policies missing from have, and the policies in have that are not wanted.
func diffPolicies(have []*github.DeploymentBranchPolicy, want []Policy) (add []Policy, remove []*github.DeploymentBranchPolicy) {
	present := map[Policy]bool{}
	for _, p := range have {
		present[Policy{Type: p.GetType(), Name: p.GetName()}] = true
	}
	wanted := map[Policy]bool{}
	for _, p := range want {
		wanted[p] = true
		if !present[p] {
			add = append(add, p)
		}
	}
	for _, p := range have {
		if !wanted[Policy{Type: p.GetType(), Name: p.GetName()}] {
			remove = append(remove, p)
		}
	}
	return add, remove
}
