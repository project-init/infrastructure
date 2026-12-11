// Package publisher sets up the project-init-module-publisher GitHub App, which publishes module releases from the hub
// to their terraform-aws-<name> repositories, and the hub's publish environment, which alone holds the App's key.
// cmd/publisherctl wraps it; see docs/module-publisher-app.md.
package publisher

import (
	"context"
	"errors"
	"net/http"

	"github.com/google/go-github/v93/github"
)

const (
	// Org owns the App and the hub.
	Org = "project-init"
	// Repo is the hub, whose publish environment holds the App's ID and key.
	Repo = "infrastructure"
	// Environment is the hub environment the publish workflow deploys to.
	Environment = "publish"
	// AppName is the App's name, and also its slug.
	AppName = "project-init-module-publisher"
	// AppIDVariable is the environment variable that holds the App's ID.
	AppIDVariable = "APP_ID"
	// ClientIDVariable is the environment variable that holds the App's client ID, which the publish workflow passes
	// to actions/create-github-app-token. A client ID is not secret.
	ClientIDVariable = "CLIENT_ID"
	// PrivateKeySecret is the environment secret that holds the App's private key.
	PrivateKeySecret = "APP_PRIVATE_KEY"
)

// HubURL is the hub's GitHub page: the App's homepage, and where GitHub sends the browser when no local redirect is
// given.
const HubURL = "https://github.com/" + Org + "/" + Repo

// Policy is one deployment policy of the publish environment: a branch or tag name pattern.
type Policy struct {
	Type string // "branch" or "tag"
	Name string // a pattern, in which * matches no /
}

// Policies are the only refs that may deploy to the publish environment, and so read its secrets. aws/* matches
// per-module release tags such as aws/s3-v0.1.0.
var Policies = []Policy{
	{Type: "branch", Name: "main"},
	{Type: "tag", Name: "aws/*"},
}

// isNotFound reports whether err is GitHub answering 404.
func isNotFound(err error) bool {
	var e *github.ErrorResponse
	return errors.As(err, &e) && e.Response != nil && e.Response.StatusCode == http.StatusNotFound
}

// allPages calls list for each page until GitHub reports no next page.
func allPages(ctx context.Context, list func(opts *github.ListOptions) (*github.Response, error)) error {
	opts := &github.ListOptions{PerPage: 100}
	for {
		resp, err := list(opts)
		if err != nil {
			return err
		}
		if resp.NextPage == 0 {
			return nil
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		opts.Page = resp.NextPage
	}
}
