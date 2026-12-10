package modulepublish

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/go-github/v93/github"
)

const (
	testTag   = "aws/s3-v0.1.0"
	tagNotes  = "## Features\n\n- add lifecycle rules (#12, octocat)"
	moduleDir = "modules/aws/s3"
)

var testAuthor = Identity{Name: "publisher[bot]", Email: "1+publisher[bot]@users.noreply.github.com"}

// fixture is a hub with its origin, a module repository, and a fake GitHub API, all local.
type fixture struct {
	t       *testing.T
	root    string
	hub     string // the hub checkout Publisher runs in
	module  string // the module repository, a bare repository
	gh      *fakeGitHub
	out     bytes.Buffer
	publish *Publisher
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	// Keep the developer's git configuration out of the tests.
	t.Setenv("GIT_CONFIG_GLOBAL", os.DevNull)
	t.Setenv("GIT_CONFIG_NOSYSTEM", "1")
	t.Setenv("GIT_AUTHOR_NAME", "Hub Dev")
	t.Setenv("GIT_AUTHOR_EMAIL", "dev@example.com")
	t.Setenv("GIT_COMMITTER_NAME", "Hub Dev")
	t.Setenv("GIT_COMMITTER_EMAIL", "dev@example.com")

	f := &fixture{t: t, root: t.TempDir()}
	origin := filepath.Join(f.root, "hub.git")
	f.hub = filepath.Join(f.root, "hub")
	f.module = filepath.Join(f.root, "terraform-aws-s3.git")
	f.run("", "init", "--quiet", "--bare", "--initial-branch=main", origin)
	f.run("", "init", "--quiet", "--bare", "--initial-branch=main", f.module)
	f.run("", "init", "--quiet", "--initial-branch=main", f.hub)
	f.run(f.hub, "remote", "add", "origin", origin)

	f.write(f.hub, "LICENSE", "MIT License\n")
	f.write(f.hub, "mise.toml", "[tools]\n")
	f.write(f.hub, moduleDir+"/main.tf", "resource \"null_resource\" \"this\" {}\n")
	f.write(f.hub, moduleDir+"/README.md", "# AWS S3 module\n\nSmall wrapper.\n")
	f.write(f.hub, moduleDir+"/tests/main.tftest.hcl", "run \"plan\" {}\n")
	f.write(f.hub, moduleDir+"/examples/basic/main.tf", "module \"s3\" {}\n")
	f.write(f.hub, "modules/aws/sqs/main.tf", "# sqs\n")
	f.commit(f.hub, "add s3")
	f.run(f.hub, "push", "--quiet", "origin", "main")
	f.tag(testTag, "HEAD")

	f.gh = newFakeGitHub(t)
	f.publish = &Publisher{
		Hub:       Hub{Dir: f.hub},
		RemoteURL: func(string) string { return f.module },
		GitHub:    f.gh.client,
		Author:    testAuthor,
		Out:       &f.out,
	}
	return f
}

// run runs git in dir and returns its trimmed output, failing the test on error.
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
	path := filepath.Join(dir, name)
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		f.t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		f.t.Fatal(err)
	}
}

func (f *fixture) commit(dir, message string) {
	f.t.Helper()
	f.run(dir, "add", "--all")
	f.run(dir, "commit", "--quiet", "--allow-empty", "-m", message)
}

// tag pushes an annotated hub tag on rev, as devex sre release does.
func (f *fixture) tag(tag, rev string) {
	f.t.Helper()
	f.run(f.hub, "tag", "-a", "--cleanup=verbatim", tag, "-m", "Release "+tag+"\n\n"+tagNotes, rev)
	f.run(f.hub, "push", "--quiet", "origin", "refs/tags/"+tag)
}

// moduleRefs lists every ref of the module repository with its object.
func (f *fixture) moduleRefs() string {
	return f.run(f.module, "for-each-ref", "--format=%(objectname) %(refname)")
}

// moduleFiles lists the files on the module repository's main.
func (f *fixture) moduleFiles() []string {
	return strings.Split(f.run(f.module, "ls-tree", "-r", "--name-only", "main"), "\n")
}

// seedModule gives the module repository a main branch with commit history and the given files.
func (f *fixture) seedModule(files map[string]string, tag string) {
	f.t.Helper()
	dir := filepath.Join(f.root, "seed")
	f.run("", "clone", "--quiet", f.module, dir)
	for name, content := range files {
		f.write(dir, name, content)
	}
	f.commit(dir, "hand-made release")
	if tag != "" {
		f.run(dir, "tag", tag)
	}
	f.run(dir, "push", "--quiet", "--tags", "origin", "HEAD:refs/heads/main")
}

func (f *fixture) hubHead() string { return f.run(f.hub, "rev-parse", "HEAD") }

// fakeGitHub serves the GitHub Release endpoints Publisher calls.
type fakeGitHub struct {
	client *github.Client
	mu     sync.Mutex
	// releases holds each created release's body by tag.
	releases map[string]string
	creates  int
}

func newFakeGitHub(t *testing.T) *fakeGitHub {
	g := &fakeGitHub{releases: map[string]string{}}
	repo := "/repos/" + Org + "/terraform-aws-s3"
	mux := http.NewServeMux()
	mux.HandleFunc("GET "+repo+"/releases/tags/{tag}", func(w http.ResponseWriter, r *http.Request) {
		g.mu.Lock()
		defer g.mu.Unlock()
		if _, ok := g.releases[r.PathValue("tag")]; !ok {
			http.Error(w, `{"message": "Not Found"}`, http.StatusNotFound)
			return
		}
		_, _ = io.WriteString(w, `{"id": 1}`)
	})
	mux.HandleFunc("POST "+repo+"/releases", func(w http.ResponseWriter, r *http.Request) {
		var req github.CreateReleaseRequest
		_ = json.NewDecoder(r.Body).Decode(&req)
		g.mu.Lock()
		defer g.mu.Unlock()
		g.creates++
		g.releases[req.TagName] = req.GetBody()
		w.WriteHeader(http.StatusCreated)
		_, _ = io.WriteString(w, `{"id": 1}`)
	})
	mux.HandleFunc("GET /users/{login}", func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, `{"id": 4242, "login": "`+r.PathValue("login")+`"}`)
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	base, _ := url.Parse(srv.URL + "/")
	client, err := github.NewClient(github.WithURLs(new(base.String()), new(base.String())))
	if err != nil {
		t.Fatal(err)
	}
	g.client = client
	return g
}

func TestParseTag(t *testing.T) {
	rel, err := ParseTag("aws/rds-migration-task-v0.5.1")
	if err != nil {
		t.Fatal(err)
	}
	if rel.Dir() != "modules/aws/rds-migration-task" || rel.Repository() != "terraform-aws-rds-migration-task" || rel.VersionTag() != "v0.5.1" {
		t.Errorf("ParseTag = %+v, dir %s, repository %s, version tag %s", rel, rel.Dir(), rel.Repository(), rel.VersionTag())
	}
	for _, bad := range []string{"v0.1.0", "aws/s3-0.1.0", "aws/s3-v0.1", "aws/s3-v0.1.0-rc.1", "s3-v0.1.0", "aws/../s3-v0.1.0"} {
		if _, err := ParseTag(bad); err == nil {
			t.Errorf("ParseTag(%q) accepted a tag that is not a module release", bad)
		}
	}
}

func TestPublishToANewRepository(t *testing.T) {
	f := newFixture(t)
	if err := f.publish.Publish(context.Background(), mustTag(t, testTag)); err != nil {
		t.Fatal(err)
	}

	want := []string{"LICENSE", "README.md", "examples/basic/main.tf", "main.tf", "tests/main.tftest.hcl"}
	if got := f.moduleFiles(); !slices.Equal(got, want) {
		t.Errorf("module repository files = %v, want %v", got, want)
	}
	message := "release v0.1.0 from infrastructure@" + f.hubHead()
	if got := f.run(f.module, "log", "-1", "--format=%s", "v0.1.0"); got != message {
		t.Errorf("v0.1.0 commit = %q, want %q", got, message)
	}
	if main, tagged := f.run(f.module, "rev-parse", "main"), f.run(f.module, "rev-parse", "v0.1.0^{commit}"); main != tagged {
		t.Errorf("v0.1.0 is on %s, not main %s", tagged, main)
	}
	if got := f.run(f.module, "log", "-1", "--format=%an <%ae>", "main"); got != testAuthor.Name+" <"+testAuthor.Email+">" {
		t.Errorf("snapshot author = %q", got)
	}
	readme := f.run(f.module, "show", "main:README.md")
	if !strings.HasPrefix(readme, "# AWS S3 module\n\n> [!NOTE]\n") || !strings.Contains(readme, "tree/main/modules/aws/s3") {
		t.Errorf("README has no hub note under its title:\n%s", readme)
	}
	if got := f.run(f.module, "show", "main:LICENSE"); got != "MIT License" {
		t.Errorf("LICENSE = %q, want the hub's", got)
	}
	body := f.gh.releases["v0.1.0"]
	if !strings.HasPrefix(body, tagNotes+"\n\n") || !strings.Contains(body, f.hubHead()) {
		t.Errorf("release body does not carry the tag's notes and hub commit:\n%s", body)
	}
}

// A rerun for a published version pushes nothing, then creates any missing GitHub Release.
func TestRerunPushesNothing(t *testing.T) {
	f := newFixture(t)
	rel := mustTag(t, testTag)
	if err := f.publish.Publish(context.Background(), rel); err != nil {
		t.Fatal(err)
	}
	refs := f.moduleRefs()

	if err := f.publish.Publish(context.Background(), rel); err != nil {
		t.Fatal(err)
	}
	if f.gh.creates != 1 {
		t.Errorf("rerun created %d releases in all, want 1", f.gh.creates)
	}

	delete(f.gh.releases, "v0.1.0")
	if err := f.publish.Publish(context.Background(), rel); err != nil {
		t.Fatal(err)
	}
	if got := f.moduleRefs(); got != refs {
		t.Errorf("rerun changed the module repository refs:\n%s\nwant\n%s", got, refs)
	}
	if _, ok := f.gh.releases["v0.1.0"]; !ok || f.gh.creates != 2 {
		t.Errorf("rerun did not recreate the missing release (creates = %d)", f.gh.creates)
	}
	if !strings.Contains(f.out.String(), "pushing nothing") {
		t.Errorf("rerun output does not say it pushed nothing:\n%s", f.out.String())
	}
}

// A snapshot over an existing repository replaces its files, keeps its history, and fast-forwards main.
func TestPublishOverAnExistingRepository(t *testing.T) {
	f := newFixture(t)
	f.seedModule(map[string]string{
		".github/workflows/pr.yaml": "name: PR\n",
		"MIT-LICENSE":               "old\n",
		"main.tf":                   "# old\n",
		"README.md":                 "# old\n",
	}, "v0.0.9")
	before := f.run(f.module, "rev-parse", "main")

	if err := f.publish.Publish(context.Background(), mustTag(t, testTag)); err != nil {
		t.Fatal(err)
	}
	if got := f.moduleFiles(); slices.Contains(got, ".github/workflows/pr.yaml") || slices.Contains(got, "MIT-LICENSE") {
		t.Errorf("snapshot kept the repository's old files: %v", got)
	}
	if parent := f.run(f.module, "rev-parse", "main^"); parent != before {
		t.Errorf("snapshot parent = %s, want the old main %s", parent, before)
	}
	if got := f.run(f.module, "rev-parse", "v0.0.9^{commit}"); got != before {
		t.Errorf("v0.0.9 moved to %s", got)
	}
}

// A module repository tag on a commit from outside this hub release fails the job.
func TestPublishRejectsAForeignTag(t *testing.T) {
	f := newFixture(t)
	f.seedModule(map[string]string{"main.tf": "# hand-made\n"}, "v0.1.0")
	refs := f.moduleRefs()

	err := f.publish.Publish(context.Background(), mustTag(t, testTag))
	if err == nil || !strings.Contains(err.Error(), "already has tag v0.1.0") {
		t.Fatalf("Publish error = %v, want one naming the existing tag", err)
	}
	if got := f.moduleRefs(); got != refs {
		t.Errorf("a failed publish changed the module repository")
	}
	if f.gh.creates != 0 {
		t.Errorf("a failed publish created a release")
	}
}

// A tag on a commit unreachable from the hub's main fails before anything touches the module repository.
func TestCheckRejectsAnUnmergedCommit(t *testing.T) {
	f := newFixture(t)
	f.run(f.hub, "switch", "--quiet", "-c", "feature")
	f.write(f.hub, moduleDir+"/main.tf", "# unreviewed\n")
	f.commit(f.hub, "unreviewed change")
	f.tag("aws/s3-v0.2.0", "HEAD")

	_, err := f.publish.Hub.Check(context.Background(), mustTag(t, "aws/s3-v0.2.0"))
	if err == nil || !strings.Contains(err.Error(), "not on the hub's main") {
		t.Fatalf("Check error = %v, want one saying the commit is not on main", err)
	}
	if err := f.publish.Publish(context.Background(), mustTag(t, "aws/s3-v0.2.0")); err == nil {
		t.Fatal("Publish published an unmerged commit")
	}
	if refs := f.moduleRefs(); refs != "" {
		t.Errorf("module repository has refs after a rejected publish:\n%s", refs)
	}
}

func TestCheckRejectsALightweightTag(t *testing.T) {
	f := newFixture(t)
	f.run(f.hub, "tag", "aws/s3-v0.1.1")
	f.run(f.hub, "push", "--quiet", "origin", "refs/tags/aws/s3-v0.1.1")
	_, err := f.publish.Hub.Check(context.Background(), mustTag(t, "aws/s3-v0.1.1"))
	if err == nil || !strings.Contains(err.Error(), "lightweight") {
		t.Fatalf("Check error = %v, want one about a lightweight tag", err)
	}
}

func TestCheckRejectsATagWithoutTheModule(t *testing.T) {
	f := newFixture(t)
	f.tag("aws/rds-v0.5.1", "HEAD")
	_, err := f.publish.Hub.Check(context.Background(), mustTag(t, "aws/rds-v0.5.1"))
	if err == nil || !strings.Contains(err.Error(), "no modules/aws/rds directory") {
		t.Fatalf("Check error = %v, want one naming the missing directory", err)
	}
}

// A push rejected as non-fast-forward fails and names the module repository.
func TestPublishNamesTheRepositoryOnANonFastForward(t *testing.T) {
	f := newFixture(t)
	f.seedModule(map[string]string{"main.tf": "# old\n"}, "")
	f.publish.beforePush = func(string) {
		other := filepath.Join(f.root, "other")
		f.run("", "clone", "--quiet", f.module, other)
		f.commit(other, "someone else's push")
		f.run(other, "push", "--quiet", "origin", "main")
	}

	err := f.publish.Publish(context.Background(), mustTag(t, testTag))
	if err == nil || !strings.Contains(err.Error(), "non-fast-forward") || !strings.Contains(err.Error(), "project-init/terraform-aws-s3") {
		t.Fatalf("Publish error = %v, want a non-fast-forward error naming project-init/terraform-aws-s3", err)
	}
	if got := f.run(f.module, "tag", "--list"); got != "" {
		t.Errorf("the atomic push left tags %q", got)
	}
}

func TestDryRunPrintsTheDiffAndPushesNothing(t *testing.T) {
	f := newFixture(t)
	f.seedModule(map[string]string{".github/workflows/pr.yaml": "name: PR\n", "main.tf": "# old\n"}, "v0.0.9")
	refs := f.moduleRefs()

	if err := f.publish.DryRun(context.Background(), Module{Provider: "aws", Name: "s3"}, "HEAD"); err != nil {
		t.Fatal(err)
	}
	out := f.out.String()
	for _, want := range []string{"Dry run", ".github/workflows/pr.yaml", "+> [!NOTE]", "+resource \"null_resource\""} {
		if !strings.Contains(out, want) {
			t.Errorf("dry run output lacks %q:\n%s", want, out)
		}
	}
	if got := f.moduleRefs(); got != refs {
		t.Errorf("dry run changed the module repository")
	}
}

func TestDryRunAgainstANewRepository(t *testing.T) {
	f := newFixture(t)
	if err := f.publish.DryRun(context.Background(), Module{Provider: "aws", Name: "s3"}, "main"); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(f.out.String(), "5 files changed") {
		t.Errorf("dry run against an empty repository does not add every file:\n%s", f.out.String())
	}
	if refs := f.moduleRefs(); refs != "" {
		t.Errorf("dry run created refs:\n%s", refs)
	}
}

func TestBotIdentity(t *testing.T) {
	f := newFixture(t)
	got, err := f.publish.botIdentity(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	want := Identity{Name: AppName + "[bot]", Email: "4242+" + AppName + "[bot]@users.noreply.github.com"}
	if got != want {
		t.Errorf("botIdentity = %+v, want %+v", got, want)
	}
}

func TestAddHubNote(t *testing.T) {
	m := Module{Provider: "aws", Name: "s3"}
	got := string(addHubNote([]byte("# Title\n\nBody.\n"), m))
	want := "# Title\n\n> [!NOTE]\n> This repository is published from [project-init/infrastructure](https://github.com/project-init/infrastructure/tree/main/modules/aws/s3). Open issues\n> and pull requests there; this repository accepts no changes.\n\nBody.\n"
	if got != want {
		t.Errorf("addHubNote =\n%s\nwant\n%s", got, want)
	}
	if got := string(addHubNote([]byte("No title.\n"), m)); !strings.HasPrefix(got, "> [!NOTE]") || !strings.HasSuffix(got, "\nNo title.\n") {
		t.Errorf("addHubNote without a title =\n%s", got)
	}
}

func TestVerify(t *testing.T) {
	var mu sync.Mutex
	calls := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/modules/project-init/s3/aws/versions" {
			http.NotFound(w, r)
			return
		}
		mu.Lock()
		calls++
		n := calls
		mu.Unlock()
		switch n {
		case 1:
			http.NotFound(w, r) // the registry knows no version yet
		case 2:
			http.Error(w, "busy", http.StatusBadGateway)
		case 3:
			_, _ = io.WriteString(w, `{"modules": [{"versions": [{"version": "0.0.9"}]}]}`)
		default:
			_, _ = io.WriteString(w, `{"modules": [{"versions": [{"version": "0.0.9"}, {"version": "0.1.0"}]}]}`)
		}
	}))
	defer srv.Close()
	rel := mustTag(t, testTag)

	var out bytes.Buffer
	reg := Registry{Name: "Test Registry", BaseURL: srv.URL, Timeout: 5 * time.Second, Interval: time.Millisecond}
	if err := Verify(context.Background(), srv.Client(), reg, rel, &out); err != nil {
		t.Fatalf("Verify = %v\n%s", err, out.String())
	}
	if calls != 4 {
		t.Errorf("Verify checked %d times, want 4", calls)
	}

	reg.BaseURL = srv.URL + "/missing"
	reg.Timeout = 20 * time.Millisecond
	err := Verify(context.Background(), srv.Client(), reg, rel, &out)
	if err == nil || !strings.Contains(err.Error(), "does not list project-init/s3/aws 0.1.0") {
		t.Errorf("Verify against a registry that never lists the version = %v", err)
	}
}

func TestRegistriesMatchTheDeadlines(t *testing.T) {
	if Registries["terraform"].Timeout != 10*time.Minute || Registries["opentofu"].Timeout != 90*time.Minute {
		t.Errorf("registry deadlines = %v", Registries)
	}
	if got := RegistryNames(); !slices.Equal(got, []string{"opentofu", "terraform"}) {
		t.Errorf("RegistryNames = %v", got)
	}
}

func mustTag(t *testing.T, tag string) Release {
	t.Helper()
	rel, err := ParseTag(tag)
	if err != nil {
		t.Fatal(err)
	}
	return rel
}
