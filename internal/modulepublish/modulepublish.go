// Package modulepublish publishes hub module releases. Each hub tag such as aws/s3-v0.1.0 becomes one snapshot commit
// and tag v0.1.0 on terraform-aws-s3, plus a GitHub Release built from the hub tag's message. cmd/modulepublish wraps
// it, .github/workflows/publish-module.yaml runs it, and the module hub discovery describes the design.
package modulepublish

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"regexp"
	"strings"

	"github.com/google/go-github/v93/github"

	"github.com/project-init/infrastructure/internal/publisher"
)

// Org owns the hub and every module repository.
const Org = publisher.Org

// AppName is the publisher App, whose bot user authors snapshot commits.
const AppName = publisher.AppName

// HubRepo is the hub's repository name, which snapshot commit messages name.
const HubRepo = publisher.Repo

// tagPattern matches a hub module tag: <provider>/<name>-vX.Y.Z.
var tagPattern = regexp.MustCompile(`^([a-z0-9]+)/([a-z0-9][a-z0-9-]*)-v([0-9]+\.[0-9]+\.[0-9]+)$`)

// modulePattern matches a module path: <provider>/<name>.
var modulePattern = regexp.MustCompile(`^([a-z0-9]+)/([a-z0-9][a-z0-9-]*)$`)

// Module is one hub module, such as aws/s3.
type Module struct {
	Provider string // aws
	Name     string // s3
}

// ParseModule parses <provider>/<name>.
func ParseModule(s string) (Module, error) {
	m := modulePattern.FindStringSubmatch(s)
	if m == nil {
		return Module{}, fmt.Errorf("module %q is not <provider>/<name>, such as aws/s3", s)
	}
	return Module{Provider: m[1], Name: m[2]}, nil
}

// String is the module's path under modules/, such as aws/s3.
func (m Module) String() string { return m.Provider + "/" + m.Name }

// Dir is the module's directory in the hub.
func (m Module) Dir() string { return "modules/" + m.String() }

// Repository is the name of the repository the module publishes to, such as terraform-aws-s3.
func (m Module) Repository() string { return "terraform-" + m.Provider + "-" + m.Name }

// Release is one hub module tag, such as aws/s3-v0.1.0.
type Release struct {
	Module
	Tag     string // aws/s3-v0.1.0
	Version string // 0.1.0
}

// ParseTag parses a hub module tag, <provider>/<name>-vX.Y.Z.
func ParseTag(tag string) (Release, error) {
	m := tagPattern.FindStringSubmatch(tag)
	if m == nil {
		return Release{}, fmt.Errorf("tag %q is not a module release tag <provider>/<name>-vX.Y.Z, such as aws/s3-v0.1.0", tag)
	}
	return Release{Module: Module{Provider: m[1], Name: m[2]}, Tag: tag, Version: m[3]}, nil
}

// VersionTag is the tag the release gets on its module repository, such as v0.1.0.
func (r Release) VersionTag() string { return "v" + r.Version }

// snapshotMessage is the module repository commit for a release of the hub at sha. A rerun recognizes its own commit
// by this message.
func snapshotMessage(versionTag, sha string) string {
	return fmt.Sprintf("release %s from %s@%s", versionTag, HubRepo, sha)
}

// git runs git in dir with env added to the process environment, and returns its standard output without trailing
// newlines. Its error names the subcommand and carries git's output, never the full command line, which can hold a URL.
func git(ctx context.Context, dir string, env []string, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, "git", args...)
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), env...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		detail := strings.TrimSpace(stderr.String() + "\n" + stdout.String())
		return "", &gitError{subcommand: args[0], err: err, output: detail}
	}
	return strings.TrimRight(stdout.String(), "\r\n"), nil
}

type gitError struct {
	subcommand string
	err        error
	output     string
}

func (e *gitError) Error() string {
	if e.output == "" {
		return fmt.Sprintf("git %s: %v", e.subcommand, e.err)
	}
	return fmt.Sprintf("git %s: %v\n%s", e.subcommand, e.err, e.output)
}

func (e *gitError) Unwrap() error { return e.err }

// exitCode returns git's exit code, or -1 when err is not an exit.
func exitCode(err error) int {
	var exit *exec.ExitError
	if errors.As(err, &exit) {
		return exit.ExitCode()
	}
	return -1
}

// isNotFound reports whether err is GitHub answering 404.
func isNotFound(err error) bool {
	var e *github.ErrorResponse
	return errors.As(err, &e) && e.Response != nil && e.Response.StatusCode == http.StatusNotFound
}
