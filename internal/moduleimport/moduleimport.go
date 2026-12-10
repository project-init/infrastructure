// Package moduleimport copies a module from its terraform-aws-<name> repository into the hub. It copies only module
// code from the repository's main, without history, records the repository's highest release as the module's baseline
// in .sre/release.yaml, and reports the changes merged since that release, which the import's first hub release ships.
// cmd/moduleimport wraps it; the module hub discovery describes the design.
package moduleimport

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

// Org owns every module repository.
const Org = "project-init"

// Provider is the provider every imported module belongs to.
const Provider = "aws"

// ReleaseConfig is the hub's devex sre release configuration, relative to the hub root.
const ReleaseConfig = ".sre/release.yaml"

var namePattern = regexp.MustCompile(`^[a-z0-9][a-z0-9-]*$`)

// Importer imports module repositories into the hub checkout at HubDir.
type Importer struct {
	HubDir string
	// RemoteURL returns the clone URL of a module repository. Nil means GitHub over HTTPS.
	RemoteURL func(repo string) string
}

// Result is what an import did.
type Result struct {
	Repository string
	Commit     string   // the module repository's main, as copied
	Baseline   string   // the highest release, such as 0.1.13
	Files      []string // the copied files, relative to the module directory
	Unreleased []string // "<sha> <subject>" for each commit since the baseline tag that touches a copied path
	Warnings   []string
}

// Import copies terraform-aws-<name> into modules/aws/<name>/ and records its baseline. It fails without changing any
// file when the module directory or its baseline already exists.
func (im *Importer) Import(ctx context.Context, name string) (*Result, error) {
	if !namePattern.MatchString(name) {
		return nil, fmt.Errorf("module name %q is not lowercase letters, digits, and hyphens, such as subdomain", name)
	}
	module := Provider + "/" + name
	dest := filepath.Join(im.HubDir, "modules", Provider, name)
	if _, err := os.Stat(dest); err == nil {
		return nil, fmt.Errorf("modules/%s already exists; the module is already imported", module)
	}
	configPath := filepath.Join(im.HubDir, ReleaseConfig)
	config, err := os.ReadFile(configPath)
	if err != nil {
		return nil, err
	}
	if _, err := addBaseline(config, module, "0.0.0"); err != nil {
		return nil, err
	}

	repo := "terraform-" + Provider + "-" + name
	clone, err := os.MkdirTemp("", "moduleimport-")
	if err != nil {
		return nil, err
	}
	defer func() { _ = os.RemoveAll(clone) }()
	if _, err := git(ctx, "", "clone", "--quiet", "--filter=blob:none", im.remoteURL(repo), clone); err != nil {
		return nil, fmt.Errorf("%s/%s does not exist or cannot be read: %w", Org, repo, err)
	}

	res := &Result{Repository: Org + "/" + repo}
	if res.Commit, err = git(ctx, clone, "rev-parse", "HEAD"); err != nil {
		return nil, fmt.Errorf("%s/%s has no main branch: %w", Org, repo, err)
	}
	tags, err := git(ctx, clone, "tag", "--list", "v*")
	if err != nil {
		return nil, err
	}
	tag, ok := highestVersion(strings.Fields(tags))
	if !ok {
		return nil, fmt.Errorf("%s/%s has no vX.Y.Z release tag to record as the baseline", Org, repo)
	}
	res.Baseline = strings.TrimPrefix(tag, "v")

	tracked, err := git(ctx, clone, "ls-tree", "-r", "--name-only", "HEAD")
	if err != nil {
		return nil, err
	}
	for _, file := range strings.Split(tracked, "\n") {
		if isModuleFile(file) {
			res.Files = append(res.Files, file)
		}
	}
	if len(res.Files) == 0 || !hasRootTF(res.Files) {
		return nil, fmt.Errorf("%s/%s main holds no .tf files at its root", Org, repo)
	}

	log, err := git(ctx, clone, append([]string{"log", "--format=%h %s", tag + "..HEAD", "--"}, modulePathspecs...)...)
	if err != nil {
		return nil, err
	}
	if log != "" {
		res.Unreleased = strings.Split(log, "\n")
	}

	// Every check has passed: write the module, then the baseline.
	for _, file := range res.Files {
		b, err := os.ReadFile(filepath.Join(clone, filepath.FromSlash(file)))
		if err != nil {
			return nil, err
		}
		target := filepath.Join(dest, filepath.FromSlash(file))
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return nil, err
		}
		if err := os.WriteFile(target, b, 0o644); err != nil {
			return nil, err
		}
	}
	updated, err := addBaseline(config, module, res.Baseline)
	if err != nil {
		return nil, err
	}
	if err := os.WriteFile(configPath, updated, 0o644); err != nil {
		return nil, err
	}
	res.Warnings = brokenLinks(dest, res.Files)
	return res, nil
}

func (im *Importer) remoteURL(repo string) string {
	if im.RemoteURL == nil {
		return "https://github.com/" + Org + "/" + repo + ".git"
	}
	return im.RemoteURL(repo)
}

// modulePathspecs select the paths isModuleFile copies, for git log.
var modulePathspecs = []string{":(glob)*.tf", ":(glob)examples/**", ":(glob)tests/**", "README.md"}

// isModuleFile reports whether the import copies a module repository path: a root .tf file, README.md, or a file
// under examples/ or tests/, other than a lock file.
func isModuleFile(p string) bool {
	if path.Base(p) == ".terraform.lock.hcl" {
		return false
	}
	switch {
	case p == "README.md":
		return true
	case !strings.Contains(p, "/"):
		return strings.HasSuffix(p, ".tf")
	default:
		return strings.HasPrefix(p, "examples/") || strings.HasPrefix(p, "tests/")
	}
}

func hasRootTF(files []string) bool {
	for _, f := range files {
		if !strings.Contains(f, "/") && strings.HasSuffix(f, ".tf") {
			return true
		}
	}
	return false
}

var versionTag = regexp.MustCompile(`^v([0-9]+)\.([0-9]+)\.([0-9]+)$`)

// highestVersion returns the highest vX.Y.Z tag by semantic version, ignoring any other tag.
func highestVersion(tags []string) (string, bool) {
	var best string
	var bestParts [3]int
	for _, tag := range tags {
		m := versionTag.FindStringSubmatch(tag)
		if m == nil {
			continue
		}
		var parts [3]int
		for i := range parts {
			parts[i], _ = strconv.Atoi(m[i+1])
		}
		if best == "" || compareParts(parts, bestParts) > 0 {
			best, bestParts = tag, parts
		}
	}
	return best, best != ""
}

func compareParts(a, b [3]int) int {
	for i := range a {
		if a[i] != b[i] {
			return a[i] - b[i]
		}
	}
	return 0
}

// addBaseline adds module with baseline version under release.modules in the release configuration, in sorted order,
// keeping every other line as written. It fails when the module already has an entry.
func addBaseline(config []byte, module, version string) ([]byte, error) {
	lines := strings.SplitAfter(string(config), "\n")
	start := -1
	for i, line := range lines {
		if strings.TrimRight(line, "\r\n") == "  modules:" {
			start = i
			break
		}
	}
	if start < 0 {
		return nil, fmt.Errorf("%s has no release.modules section", ReleaseConfig)
	}
	insert := -1
	end := len(lines)
	for i := start + 1; i < len(lines); i++ {
		line := strings.TrimRight(lines[i], "\r\n")
		if strings.TrimSpace(line) == "" {
			continue
		}
		if !strings.HasPrefix(line, "    ") {
			end = i
			break
		}
		if key, ok := strings.CutSuffix(line, ":"); ok && strings.HasPrefix(key, "    ") && !strings.HasPrefix(key, "     ") {
			key = strings.TrimSpace(key)
			if key == module {
				return nil, fmt.Errorf("%s already records a baseline for %s; the module is already imported", ReleaseConfig, module)
			}
			if insert < 0 && key > module {
				insert = i
			}
		}
	}
	if insert < 0 {
		// After the section's last non-blank line.
		insert = end
		for insert > start+1 && strings.TrimSpace(lines[insert-1]) == "" {
			insert--
		}
	}
	if insert == len(lines) && insert > 0 && !strings.HasSuffix(lines[insert-1], "\n") {
		lines[insert-1] += "\n"
	}
	entry := fmt.Sprintf("    %s:\n      baseline: %s\n", module, version)
	out := strings.Join(lines[:insert], "") + entry + strings.Join(lines[insert:], "")
	return []byte(out), nil
}

var markdownLink = regexp.MustCompile(`\]\(([^)\s]+)\)`)

// brokenLinks warns about README links to repository files the import did not copy.
func brokenLinks(dest string, files []string) []string {
	readme, err := os.ReadFile(filepath.Join(dest, "README.md"))
	if err != nil {
		return []string{"the module has no README.md; add one before the import PR"}
	}
	var warnings []string
	seen := map[string]bool{}
	for _, m := range markdownLink.FindAllStringSubmatch(string(readme), -1) {
		target, _, _ := strings.Cut(m[1], "#")
		if target == "" || strings.Contains(target, "://") || strings.HasPrefix(target, "/") || strings.HasPrefix(target, "mailto:") {
			continue
		}
		target = path.Clean(target)
		if seen[target] {
			continue
		}
		seen[target] = true
		if _, err := os.Stat(filepath.Join(dest, filepath.FromSlash(target))); err != nil {
			warnings = append(warnings, fmt.Sprintf("README.md links to %s, which the import does not copy", target))
		}
	}
	return warnings
}

// git runs git in dir and returns its trimmed standard output. Its error carries git's standard error.
func git(ctx context.Context, dir string, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, "git", args...)
	cmd.Dir = dir
	cmd.Env = append(os.Environ(), "GIT_TERMINAL_PROMPT=0")
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return "", fmt.Errorf("git %s: %w: %s", args[0], err, strings.TrimSpace(stderr.String()))
	}
	return strings.TrimSpace(stdout.String()), nil
}
