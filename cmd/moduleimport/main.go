// Command moduleimport imports a module from its terraform-aws-<name> repository into the hub. Run it from the hub's
// root through scripts/import-module.sh and `mise run import:module <name>`.
//
//	moduleimport <name>
//
// It copies the root .tf files, examples/, tests/, and README.md from the repository's main into modules/aws/<name>/
// without history, records the version of its highest vX.Y.Z tag as the module's baseline in .sre/release.yaml, and
// prints the commits since that tag that touch those files, for the import PR title to name. It fails without changing
// any file when the module is already imported, and when the repository does not exist.
package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/signal"

	"github.com/project-init/infrastructure/internal/moduleimport"
)

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if err := run(ctx, os.Args[1:], os.Stdout); err != nil {
		fmt.Fprintln(os.Stderr, "moduleimport:", err)
		stop()
		os.Exit(1)
	}
}

func run(ctx context.Context, args []string, out io.Writer) error {
	if len(args) != 1 {
		return errors.New("usage: moduleimport <name>, such as moduleimport subdomain")
	}
	im := &moduleimport.Importer{HubDir: "."}
	res, err := im.Import(ctx, args[0])
	if err != nil {
		return err
	}
	module := moduleimport.Provider + "/" + args[0]
	p := func(format string, a ...any) { _, _ = fmt.Fprintf(out, format, a...) }

	p("Imported %s main (%.12s) into modules/%s: %d files.\n", res.Repository, res.Commit, module, len(res.Files))
	p("Recorded baseline %s for %s in %s.\n\n", res.Baseline, module, moduleimport.ReleaseConfig)
	if len(res.Unreleased) == 0 {
		p("No unreleased changes since v%s.\n", res.Baseline)
	} else {
		p("Unreleased changes since v%s, which the import's patch release ships; name them in the import PR title:\n", res.Baseline)
		for _, c := range res.Unreleased {
			p("  %s\n", c)
		}
	}
	if len(res.Warnings) > 0 {
		p("\nFix before opening the import PR:\n")
		for _, w := range res.Warnings {
			p("  %s\n", w)
		}
	}
	p("\nNext: run `mise docs` and `mise format`, then `mise run test:module modules/%s`.\n", module)
	return nil
}
