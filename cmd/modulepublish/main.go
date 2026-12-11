// Command modulepublish publishes hub module releases to their terraform-<provider>-<name> repositories. Run it from
// the hub's root through scripts/publish-module.sh and its mise tasks; .github/workflows/publish-module.yaml and
// verify-module.yaml run it on every module tag.
//
//	modulepublish check <tag>
//	modulepublish publish <tag>
//	modulepublish publish --dry-run <module> [<ref>]
//	modulepublish verify <tag> <registry>
//
// check fails unless the hub tag, such as aws/s3-v0.1.0, can publish, and prints its module, repository, and version
// as key=value lines for $GITHUB_OUTPUT. It needs no token.
//
// publish snapshots the tagged module to its repository and creates the GitHub Release. It needs PUBLISH_TOKEN, an App
// installation token for that repository. With --dry-run it takes a module, such as aws/s3, and a hub ref, default
// HEAD, reads the public module repository without a token, and prints the snapshot's diff without pushing.
//
// verify polls one registry, terraform or opentofu, until it lists the tag's version, and fails at the registry's
// deadline.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"time"

	"github.com/google/go-github/v93/github"

	"github.com/project-init/infrastructure/internal/modulepublish"
)

const usage = `usage:
  modulepublish check <tag>
  modulepublish publish <tag>
  modulepublish publish --dry-run <module> [<ref>]
  modulepublish verify <tag> <registry>`

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if err := run(ctx, os.Args[1:], os.Stdout); err != nil {
		fmt.Fprintln(os.Stderr, "modulepublish:", err)
		stop()
		os.Exit(1)
	}
}

func run(ctx context.Context, args []string, out io.Writer) error {
	if len(args) == 0 {
		return errors.New(usage)
	}
	fs := flag.NewFlagSet(args[0], flag.ContinueOnError)
	dryRun := fs.Bool("dry-run", false, "print the snapshot diff for a module and hub ref without pushing")
	if err := fs.Parse(args[1:]); err != nil {
		return err
	}
	rest := fs.Args()
	hub := modulepublish.Hub{Dir: "."}

	switch {
	case args[0] == "check" && len(rest) == 1 && !*dryRun:
		rel, err := modulepublish.ParseTag(rest[0])
		if err != nil {
			return err
		}
		if _, err := hub.Check(ctx, rel); err != nil {
			return err
		}
		_, err = fmt.Fprintf(out, "module=%s\nrepository=%s\nversion=%s\n", rel.Module, rel.Repository(), rel.VersionTag())
		return err

	case args[0] == "publish" && *dryRun && (len(rest) == 1 || len(rest) == 2):
		m, err := modulepublish.ParseModule(rest[0])
		if err != nil {
			return err
		}
		ref := "HEAD"
		if len(rest) == 2 {
			ref = rest[1]
		}
		p := &modulepublish.Publisher{Hub: hub, Out: out}
		return p.DryRun(ctx, m, ref)

	case args[0] == "publish" && len(rest) == 1:
		rel, err := modulepublish.ParseTag(rest[0])
		if err != nil {
			return err
		}
		token := os.Getenv("PUBLISH_TOKEN")
		if token == "" {
			return errors.New("set PUBLISH_TOKEN to an App installation token for the module repository, or pass --dry-run")
		}
		gh, err := github.NewClient(github.WithAuthToken(token))
		if err != nil {
			return err
		}
		p := &modulepublish.Publisher{Hub: hub, Token: token, GitHub: gh, Out: out}
		return p.Publish(ctx, rel)

	case args[0] == "verify" && len(rest) == 2 && !*dryRun:
		rel, err := modulepublish.ParseTag(rest[0])
		if err != nil {
			return err
		}
		reg, ok := modulepublish.Registries[rest[1]]
		if !ok {
			return fmt.Errorf("unknown registry %q; want one of %s", rest[1], strings.Join(modulepublish.RegistryNames(), ", "))
		}
		return modulepublish.Verify(ctx, &http.Client{Timeout: 30 * time.Second}, reg, rel, out)

	default:
		return fmt.Errorf("unexpected arguments %q; %s", args, usage)
	}
}
