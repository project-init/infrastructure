// Command publisherctl sets up the hub's module publisher: the project-init-module-publisher GitHub App and the publish
// environment that holds its key. Run it from the hub's root; see docs/module-publisher-app.md.
//
//	publisherctl environment [--reviewer-team <slug>]
//	publisherctl create [--manifest .github/module-publisher-app.json]
//	publisherctl check [--manifest .github/module-publisher-app.json]
//	publisherctl store-client-id
//
// It calls GitHub as you, with GITHUB_TOKEN, or else the token `gh auth token` prints. It exits non-zero on a usage
// error, when any step fails, and when check finds a mismatch.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"strings"

	"github.com/google/go-github/v93/github"

	"github.com/project-init/infrastructure/internal/publisher"
)

const usage = `usage:
  publisherctl environment [--reviewer-team <slug>]
  publisherctl create [--manifest <path>]
  publisherctl check [--manifest <path>]
  publisherctl store-client-id`

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if err := run(ctx, os.Args[1:], os.Stdout); err != nil {
		fmt.Fprintln(os.Stderr, "publisherctl:", err)
		stop()
		os.Exit(1)
	}
}

func run(ctx context.Context, args []string, out io.Writer) error {
	if len(args) == 0 {
		return errors.New(usage)
	}
	fs := flag.NewFlagSet(args[0], flag.ContinueOnError)
	reviewerTeam := fs.String("reviewer-team", "", "slug of a team in project-init that must approve each deployment")
	manifestPath := fs.String("manifest", publisher.ManifestPath, "the App's manifest")
	if err := fs.Parse(args[1:]); err != nil {
		return err
	}
	if fs.NArg() > 0 {
		return fmt.Errorf("unexpected arguments %q; %s", fs.Args(), usage)
	}

	switch args[0] {
	case "environment":
		gh, err := client()
		if err != nil {
			return err
		}
		return publisher.ConfigureEnvironment(ctx, gh, *reviewerTeam, out)
	case "store-client-id":
		gh, err := client()
		if err != nil {
			return err
		}
		return publisher.StoreClientID(ctx, gh, out)
	case "create", "check":
		manifest, err := publisher.LoadManifest(*manifestPath)
		if err != nil {
			return err
		}
		gh, err := client()
		if err != nil {
			return err
		}
		if args[0] == "create" {
			return publisher.Create(ctx, gh, manifest, out)
		}
		return publisher.Check(ctx, gh, manifest, out)
	default:
		return fmt.Errorf("unknown command %q; %s", args[0], usage)
	}
}

// client returns a GitHub client authenticated as the person running the command.
func client() (*github.Client, error) {
	token := os.Getenv("GITHUB_TOKEN")
	if token == "" {
		b, err := exec.Command("gh", "auth", "token").Output()
		if err != nil {
			return nil, errors.New("set GITHUB_TOKEN, or sign in with `gh auth login`")
		}
		token = strings.TrimSpace(string(b))
	}
	return github.NewClient(github.WithAuthToken(token))
}
