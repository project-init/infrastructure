package modulepublish

import (
	"context"
	"encoding/base64"
	"fmt"
	"io"
	"os"
	"strings"

	"github.com/google/go-github/v93/github"
)

// Identity is the author and committer of snapshot commits.
type Identity struct {
	Name  string
	Email string
}

// Publisher publishes hub module releases to their module repositories.
type Publisher struct {
	Hub Hub
	// RemoteURL returns the clone URL of a module repository. Nil means GitHubURL.
	RemoteURL func(repo string) string
	// Token authenticates git and GitHub calls to the module repository. DryRun ignores it.
	Token string
	// GitHub creates GitHub Releases and looks up the App's bot user. Publish needs it; DryRun does not.
	GitHub *github.Client
	// Author signs snapshot commits. When empty, Publish looks up the App's bot user.
	Author Identity
	Out    io.Writer

	// beforePush, when set, runs just before Publish pushes, so tests can move the remote.
	beforePush func(work string)
}

// GitHubURL is the HTTPS clone URL of an organization repository.
func GitHubURL(repo string) string { return "https://github.com/" + Org + "/" + repo + ".git" }

func (p *Publisher) remoteURL(repo string) string {
	if p.RemoteURL == nil {
		return GitHubURL(repo)
	}
	return p.RemoteURL(repo)
}

func (p *Publisher) printf(format string, args ...any) {
	_, _ = fmt.Fprintf(p.Out, format, args...)
}

// Publish publishes rel to its module repository. It checks the hub tag, then, unless the module repository already
// holds this release, replaces its contents with a snapshot of the module and pushes the commit and version tag in one
// atomic push. Last, it creates the version's GitHub Release unless one exists. A rerun for a published release pushes
// nothing and only finishes the GitHub Release.
func (p *Publisher) Publish(ctx context.Context, rel Release) error {
	sha, err := p.Hub.Check(ctx, rel)
	if err != nil {
		return err
	}
	notes, err := p.Hub.Notes(ctx, rel)
	if err != nil {
		return err
	}
	repo := rel.Repository()
	work, err := openWork(ctx, p.remoteURL(repo), p.Token)
	if err != nil {
		return fmt.Errorf("%s/%s: %w", Org, repo, err)
	}
	defer work.remove()

	message := snapshotMessage(rel.VersionTag(), sha)
	existing, err := work.tagMessage(ctx, rel.VersionTag())
	if err != nil {
		return fmt.Errorf("%s/%s: %w", Org, repo, err)
	}
	switch {
	case existing == "":
		if err := p.push(ctx, work, rel, sha, message); err != nil {
			return err
		}
	case firstLine(existing) == message:
		p.printf("%s/%s already holds %s from %s@%s; pushing nothing.\n", Org, repo, rel.VersionTag(), HubRepo, sha)
	default:
		return fmt.Errorf("%s/%s already has tag %s on a commit that is not this release (%q); never move a release tag, publish a new version instead",
			Org, repo, rel.VersionTag(), firstLine(existing))
	}
	return p.ensureRelease(ctx, rel, sha, notes)
}

// push commits the snapshot of rel on top of the module repository's main and pushes it with its version tag.
func (p *Publisher) push(ctx context.Context, work *workRepo, rel Release, sha, message string) error {
	repo := rel.Repository()
	if err := p.Hub.writeSnapshot(ctx, work.dir, rel.Module, sha); err != nil {
		return err
	}
	author := p.Author
	if author.Name == "" {
		var err error
		if author, err = p.botIdentity(ctx); err != nil {
			return err
		}
	}
	env := []string{
		"GIT_AUTHOR_NAME=" + author.Name, "GIT_AUTHOR_EMAIL=" + author.Email,
		"GIT_COMMITTER_NAME=" + author.Name, "GIT_COMMITTER_EMAIL=" + author.Email,
	}
	if _, err := git(ctx, work.dir, env, "commit", "--quiet", "--allow-empty", "--no-verify", "-m", message); err != nil {
		return fmt.Errorf("committing the snapshot: %w", err)
	}
	if _, err := git(ctx, work.dir, nil, "tag", rel.VersionTag()); err != nil {
		return err
	}
	if p.beforePush != nil {
		p.beforePush(work.dir)
	}
	_, err := git(ctx, work.dir, work.env, "push", "--atomic", "--porcelain", "origin",
		"HEAD:refs/heads/main", "refs/tags/"+rel.VersionTag()+":refs/tags/"+rel.VersionTag())
	if err != nil {
		if out := err.Error(); strings.Contains(out, "non-fast-forward") || strings.Contains(out, "fetch first") {
			return fmt.Errorf("%s/%s rejected the push as non-fast-forward: its main moved after this run fetched it; rerun the publish: %w", Org, repo, err)
		}
		return fmt.Errorf("pushing %s to %s/%s: %w", rel.VersionTag(), Org, repo, err)
	}
	p.printf("Pushed %s to %s/%s: %s\n", rel.VersionTag(), Org, repo, message)
	return nil
}

// botIdentity is the App's bot user, so GitHub attributes snapshot commits to the App.
func (p *Publisher) botIdentity(ctx context.Context) (Identity, error) {
	login := AppName + "[bot]"
	user, _, err := p.GitHub.Users.Get(ctx, login)
	if err != nil {
		return Identity{}, fmt.Errorf("looking up %s: %w", login, err)
	}
	return Identity{Name: login, Email: fmt.Sprintf("%d+%s@users.noreply.github.com", user.GetID(), login)}, nil
}

// ensureRelease creates the version's GitHub Release on the module repository from the hub tag's notes, unless it
// exists.
func (p *Publisher) ensureRelease(ctx context.Context, rel Release, sha, notes string) error {
	repo, tag := rel.Repository(), rel.VersionTag()
	_, _, err := p.GitHub.Repositories.GetReleaseByTag(ctx, Org, repo, tag)
	if err == nil {
		p.printf("%s/%s already has the %s GitHub Release.\n", Org, repo, tag)
		return nil
	}
	if !isNotFound(err) {
		return fmt.Errorf("looking up the %s GitHub Release on %s/%s: %w", tag, Org, repo, err)
	}
	body := releaseBody(rel, sha, notes)
	if _, _, err := p.GitHub.Repositories.CreateRelease(ctx, Org, repo, github.CreateReleaseRequest{
		TagName: tag,
		Name:    &tag,
		Body:    &body,
	}); err != nil {
		return fmt.Errorf("creating the %s GitHub Release on %s/%s: %w", tag, Org, repo, err)
	}
	p.printf("Created the %s GitHub Release on %s/%s.\n", tag, Org, repo)
	return nil
}

// releaseBody is the hub tag's notes with a line naming the hub commit they were published from.
func releaseBody(rel Release, sha, notes string) string {
	source := fmt.Sprintf("Published from [`%s`](https://github.com/%s/%s/tree/%s/%s) in %s/%s.",
		rel.Tag, Org, HubRepo, sha, rel.Dir(), Org, HubRepo)
	if notes = strings.TrimSpace(notes); notes == "" {
		return source
	}
	return notes + "\n\n" + source
}

// DryRun builds the snapshot of module from the hub at ref on top of the public module repository's main and prints
// its diff. It reads the module repository without a token and pushes nothing.
func (p *Publisher) DryRun(ctx context.Context, m Module, ref string) error {
	sha, err := p.Hub.commit(ctx, ref)
	if err != nil {
		return err
	}
	if err := p.Hub.checkModule(ctx, m, sha); err != nil {
		return err
	}
	repo := m.Repository()
	work, err := openWork(ctx, p.remoteURL(repo), "")
	if err != nil {
		return fmt.Errorf("%s/%s: %w", Org, repo, err)
	}
	defer work.remove()
	if err := p.Hub.writeSnapshot(ctx, work.dir, m, sha); err != nil {
		return err
	}
	stat, err := git(ctx, work.dir, nil, "diff", "--cached", "--stat")
	if err != nil {
		return err
	}
	if stat == "" {
		p.printf("Dry run: %s@%s matches %s/%s main; a release would push an empty commit.\n", HubRepo, sha, Org, repo)
		return nil
	}
	diff, err := git(ctx, work.dir, nil, "diff", "--cached")
	if err != nil {
		return err
	}
	p.printf("Dry run: publishing %s from %s@%s would change %s/%s main:\n\n%s\n\n%s\n", m, HubRepo, sha, Org, repo, stat, diff)
	return nil
}

// workRepo is a scratch clone of a module repository's main.
type workRepo struct {
	dir string
	env []string // authenticates git's HTTPS calls; holds no secret on the command line
}

// openWork makes a scratch repository on branch main whose origin is url, checked out at the remote's main when it
// has one. A new, empty module repository leaves main unborn.
func openWork(ctx context.Context, url, token string) (*workRepo, error) {
	dir, err := os.MkdirTemp("", "modulepublish-")
	if err != nil {
		return nil, err
	}
	w := &workRepo{dir: dir, env: []string{"GIT_TERMINAL_PROMPT=0"}}
	if token != "" {
		header := "AUTHORIZATION: basic " + base64.StdEncoding.EncodeToString([]byte("x-access-token:"+token))
		w.env = append(w.env, "GIT_CONFIG_COUNT=1", "GIT_CONFIG_KEY_0=http.extraHeader", "GIT_CONFIG_VALUE_0="+header)
	}
	steps := [][]string{
		{"init", "--quiet", "--initial-branch=main"},
		{"remote", "add", "origin", url},
	}
	for _, args := range steps {
		if _, err := git(ctx, dir, nil, args...); err != nil {
			w.remove()
			return nil, err
		}
	}
	heads, err := git(ctx, dir, w.env, "ls-remote", "--heads", "origin", "refs/heads/main")
	if err != nil {
		w.remove()
		return nil, fmt.Errorf("reading the repository: %w", err)
	}
	if heads != "" {
		if _, err := git(ctx, dir, w.env, "fetch", "--quiet", "--no-tags", "--depth=1", "origin", "+refs/heads/main:refs/remotes/origin/main"); err != nil {
			w.remove()
			return nil, err
		}
		if _, err := git(ctx, dir, nil, "checkout", "--quiet", "-B", "main", "refs/remotes/origin/main"); err != nil {
			w.remove()
			return nil, err
		}
	}
	return w, nil
}

func (w *workRepo) remove() { _ = os.RemoveAll(w.dir) }

// tagMessage returns the message of the commit the remote's tag points at, or "" when the remote has no such tag.
func (w *workRepo) tagMessage(ctx context.Context, tag string) (string, error) {
	ref := "refs/tags/" + tag
	found, err := git(ctx, w.dir, w.env, "ls-remote", "--tags", "origin", ref)
	if err != nil {
		return "", fmt.Errorf("reading tag %s: %w", tag, err)
	}
	if found == "" {
		return "", nil
	}
	if _, err := git(ctx, w.dir, w.env, "fetch", "--quiet", "--no-tags", "--depth=1", "origin", "+"+ref+":refs/published/"+tag); err != nil {
		return "", fmt.Errorf("fetching tag %s: %w", tag, err)
	}
	return git(ctx, w.dir, nil, "log", "-1", "--format=%B", "refs/published/"+tag+"^{commit}")
}

func firstLine(s string) string {
	line, _, _ := strings.Cut(strings.TrimSpace(s), "\n")
	return line
}
