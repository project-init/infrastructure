package moduleimport

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

const releaseConfig = `release:
  allowMajorVersionBump: false
  # Per-module settings.
  modules:
    aws/s3:
      baseline: 0.0.0
    aws/sqs:
      baseline: 0.0.0
`

// fixture is a hub checkout and a local module repository named terraform-aws-subdomain.
type fixture struct {
	t      *testing.T
	hub    string
	work   string // a clone of the module repository that tests commit to
	remote string // the bare module repository
	im     *Importer
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	t.Setenv("GIT_CONFIG_GLOBAL", os.DevNull)
	t.Setenv("GIT_CONFIG_NOSYSTEM", "1")
	t.Setenv("GIT_AUTHOR_NAME", "Dev")
	t.Setenv("GIT_AUTHOR_EMAIL", "dev@example.com")
	t.Setenv("GIT_COMMITTER_NAME", "Dev")
	t.Setenv("GIT_COMMITTER_EMAIL", "dev@example.com")

	root := t.TempDir()
	f := &fixture{t: t, hub: filepath.Join(root, "hub"), work: filepath.Join(root, "work"), remote: filepath.Join(root, "terraform-aws-subdomain.git")}
	f.write(f.hub, ReleaseConfig, releaseConfig)
	f.run("", "init", "--quiet", "--bare", "--initial-branch=main", f.remote)
	f.run("", "clone", "--quiet", f.remote, f.work)
	f.run(f.work, "switch", "--quiet", "-c", "main")

	f.write(f.work, "main.tf", "# main\n")
	f.write(f.work, "versions.tf", "# versions\n")
	f.write(f.work, "README.md", "# Subdomain\n\nSee the [examples](examples) and [Contribution Guide](./CONTRIBUTING.md#start).\n")
	f.write(f.work, "CONTRIBUTING.md", "# Contributing\n")
	f.write(f.work, "MIT-LICENSE", "MIT\n")
	f.write(f.work, "mise.toml", "[tools]\n")
	f.write(f.work, ".github/workflows/pr.yaml", "name: PR\n")
	f.write(f.work, "scripts/git-tag-release.sh", "#!/bin/sh\n")
	f.write(f.work, "examples/complete/main.tf", "module \"this\" {}\n")
	f.write(f.work, "examples/complete/.terraform.lock.hcl", "# lock\n")
	f.write(f.work, "tests/main.tftest.hcl", "run \"plan\" {}\n")
	f.commit("feat: first release")
	for _, tag := range []string{"v0.1.0", "v0.1.9", "v0.1.10", "v0.1.13", "latest"} {
		f.run(f.work, "tag", tag)
	}
	f.run(f.work, "push", "--quiet", "--tags", "origin", "main")

	f.im = &Importer{HubDir: f.hub, RemoteURL: func(repo string) string {
		return filepath.Join(root, repo+".git")
	}}
	return f
}

func (f *fixture) run(dir string, args ...string) string {
	f.t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = dir
	out, err := cmd.CombinedOutput()
	if err != nil {
		f.t.Fatalf("git %s: %v\n%s", strings.Join(args, " "), err, out)
	}
	return strings.TrimSpace(string(out))
}

func (f *fixture) write(dir, name, content string) {
	f.t.Helper()
	p := filepath.Join(dir, filepath.FromSlash(name))
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		f.t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		f.t.Fatal(err)
	}
}

func (f *fixture) commit(message string) {
	f.t.Helper()
	f.run(f.work, "add", "--all")
	f.run(f.work, "commit", "--quiet", "-m", message)
}

func (f *fixture) push() {
	f.t.Helper()
	f.run(f.work, "push", "--quiet", "origin", "main")
}

// hubFiles lists every file under the hub, relative to it.
func (f *fixture) hubFiles() []string {
	var files []string
	_ = filepath.WalkDir(f.hub, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			rel, _ := filepath.Rel(f.hub, p)
			files = append(files, filepath.ToSlash(rel))
		}
		return nil
	})
	return files
}

func (f *fixture) config() string {
	b, err := os.ReadFile(filepath.Join(f.hub, ReleaseConfig))
	if err != nil {
		f.t.Fatal(err)
	}
	return string(b)
}

func TestImportCopiesOnlyModuleCodeAndRecordsTheHighestRelease(t *testing.T) {
	f := newFixture(t)
	res, err := f.im.Import(context.Background(), "subdomain")
	if err != nil {
		t.Fatal(err)
	}

	want := []string{
		".sre/release.yaml",
		"modules/aws/subdomain/README.md",
		"modules/aws/subdomain/examples/complete/main.tf",
		"modules/aws/subdomain/main.tf",
		"modules/aws/subdomain/tests/main.tftest.hcl",
		"modules/aws/subdomain/versions.tf",
	}
	if got := f.hubFiles(); !slices.Equal(got, want) {
		t.Errorf("hub files = %v, want %v", got, want)
	}
	if res.Baseline != "0.1.13" {
		t.Errorf("baseline = %s, want 0.1.13, the highest release by semantic version", res.Baseline)
	}
	wantConfig := releaseConfig + "    aws/subdomain:\n      baseline: 0.1.13\n"
	if got := f.config(); got != wantConfig {
		t.Errorf("%s =\n%s\nwant\n%s", ReleaseConfig, got, wantConfig)
	}
	if len(res.Unreleased) != 0 {
		t.Errorf("unreleased = %v, want none", res.Unreleased)
	}
	if want := []string{"README.md links to CONTRIBUTING.md, which the import does not copy"}; !slices.Equal(res.Warnings, want) {
		t.Errorf("warnings = %v, want %v", res.Warnings, want)
	}
}

// Changes merged since the last release that touch module files are reported; changes to other files are not.
func TestImportReportsUnreleasedModuleChanges(t *testing.T) {
	f := newFixture(t)
	f.write(f.work, "main.tf", "# bumped\n")
	f.commit("chore(deps): bump cloudposse/dynamic-subnets/aws from 3.0.1 to 3.1.1")
	f.write(f.work, ".github/workflows/pr.yaml", "name: PR 2\n")
	f.commit("chore(deps): bump actions/checkout")
	f.write(f.work, "examples/complete/main.tf", "# example\n")
	f.commit("docs: improve the example")
	f.push()

	res, err := f.im.Import(context.Background(), "subdomain")
	if err != nil {
		t.Fatal(err)
	}
	var subjects []string
	for _, c := range res.Unreleased {
		_, subject, _ := strings.Cut(c, " ")
		subjects = append(subjects, subject)
	}
	want := []string{"docs: improve the example", "chore(deps): bump cloudposse/dynamic-subnets/aws from 3.0.1 to 3.1.1"}
	if !slices.Equal(subjects, want) {
		t.Errorf("unreleased = %v, want %v", subjects, want)
	}
	if got, _ := os.ReadFile(filepath.Join(f.hub, "modules/aws/subdomain/main.tf")); string(got) != "# bumped\n" {
		t.Errorf("import copied %q, not main's main.tf", got)
	}
}

func TestRerunFailsWithoutChangingFiles(t *testing.T) {
	f := newFixture(t)
	if _, err := f.im.Import(context.Background(), "subdomain"); err != nil {
		t.Fatal(err)
	}
	files, config := f.hubFiles(), f.config()
	if _, err := f.im.Import(context.Background(), "subdomain"); err == nil || !strings.Contains(err.Error(), "already imported") {
		t.Fatalf("rerun error = %v, want one saying the module is already imported", err)
	}

	// The baseline alone also blocks a rerun, so a half-reverted import never records two baselines.
	if err := os.RemoveAll(filepath.Join(f.hub, "modules")); err != nil {
		t.Fatal(err)
	}
	if _, err := f.im.Import(context.Background(), "subdomain"); err == nil || !strings.Contains(err.Error(), "already records a baseline") {
		t.Fatalf("rerun with only the baseline error = %v", err)
	}
	if got := f.config(); got != config {
		t.Errorf("rerun changed %s", ReleaseConfig)
	}
	if got := f.hubFiles(); !slices.Equal(got, []string{".sre/release.yaml"}) {
		t.Errorf("rerun wrote files: %v (before: %v)", got, files)
	}
}

func TestMissingRepositoryFailsAndNamesIt(t *testing.T) {
	f := newFixture(t)
	_, err := f.im.Import(context.Background(), "nope")
	if err == nil || !strings.Contains(err.Error(), "project-init/terraform-aws-nope does not exist") {
		t.Fatalf("Import error = %v, want one naming project-init/terraform-aws-nope", err)
	}
	if got := f.hubFiles(); !slices.Equal(got, []string{".sre/release.yaml"}) {
		t.Errorf("a failed import wrote files: %v", got)
	}
}

func TestImportRejectsABadName(t *testing.T) {
	f := newFixture(t)
	for _, name := range []string{"", "../s3", "Sub", "aws/subdomain"} {
		if _, err := f.im.Import(context.Background(), name); err == nil {
			t.Errorf("Import(%q) accepted a bad name", name)
		}
	}
}

func TestHighestVersion(t *testing.T) {
	got, ok := highestVersion([]string{"v0.1.9", "v0.2.0-rc.1", "v0.1.13", "v1.0", "v0.1.10", "latest"})
	if !ok || got != "v0.1.13" {
		t.Errorf("highestVersion = %s, %v; want v0.1.13", got, ok)
	}
	if _, ok := highestVersion([]string{"latest"}); ok {
		t.Error("highestVersion found a release among no vX.Y.Z tags")
	}
}

func TestAddBaselineKeepsOrderAndComments(t *testing.T) {
	got, err := addBaseline([]byte(releaseConfig), "aws/rds", "0.5.0")
	if err != nil {
		t.Fatal(err)
	}
	want := strings.Replace(releaseConfig, "    aws/s3:\n", "    aws/rds:\n      baseline: 0.5.0\n    aws/s3:\n", 1)
	if string(got) != want {
		t.Errorf("addBaseline =\n%s\nwant\n%s", got, want)
	}

	trailing := releaseConfig + "\nother:\n  key: value\n"
	got, err = addBaseline([]byte(trailing), "aws/vpn", "0.1.2")
	if err != nil {
		t.Fatal(err)
	}
	want = releaseConfig + "    aws/vpn:\n      baseline: 0.1.2\n\nother:\n  key: value\n"
	if string(got) != want {
		t.Errorf("addBaseline before a later section =\n%s\nwant\n%s", got, want)
	}

	if _, err := addBaseline([]byte("release:\n  allowMajorVersionBump: false\n"), "aws/vpn", "0.1.2"); err == nil {
		t.Error("addBaseline accepted a configuration with no modules section")
	}
}
