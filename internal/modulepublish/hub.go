package modulepublish

import (
	"archive/tar"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// Hub is a checkout of the hub whose origin is the hub repository.
type Hub struct {
	Dir string
}

// Check fetches main and the release tag from origin, and fails unless the tag is annotated, its commit is reachable
// from origin/main, and that commit holds the module. It returns the tagged commit.
func (h Hub) Check(ctx context.Context, rel Release) (string, error) {
	if _, err := git(ctx, h.Dir, nil, "fetch", "--quiet", "--no-tags", "--force", "origin",
		"+refs/heads/main:refs/remotes/origin/main", "+refs/tags/"+rel.Tag+":refs/tags/"+rel.Tag); err != nil {
		return "", fmt.Errorf("fetching main and %s from the hub: %w", rel.Tag, err)
	}
	kind, err := git(ctx, h.Dir, nil, "for-each-ref", "--format=%(objecttype)", "refs/tags/"+rel.Tag)
	if err != nil {
		return "", err
	}
	if kind != "tag" {
		return "", fmt.Errorf("%s is a lightweight tag; devex sre release pushes annotated tags, whose message becomes the release notes", rel.Tag)
	}
	sha, err := h.commit(ctx, "refs/tags/"+rel.Tag)
	if err != nil {
		return "", err
	}
	if _, err := git(ctx, h.Dir, nil, "merge-base", "--is-ancestor", sha, "refs/remotes/origin/main"); err != nil {
		if exitCode(err) == 1 {
			return "", fmt.Errorf("%s is on commit %s, which is not on the hub's main; only merged commits publish", rel.Tag, sha)
		}
		return "", err
	}
	if err := h.checkModule(ctx, rel.Module, sha); err != nil {
		return "", err
	}
	return sha, nil
}

// Notes returns the body of the release tag's message, below its title line. Check must have fetched the tag.
func (h Hub) Notes(ctx context.Context, rel Release) (string, error) {
	return git(ctx, h.Dir, nil, "for-each-ref", "--format=%(contents:body)", "refs/tags/"+rel.Tag)
}

// commit resolves ref to a commit SHA.
func (h Hub) commit(ctx context.Context, ref string) (string, error) {
	sha, err := git(ctx, h.Dir, nil, "rev-parse", "--verify", "--quiet", ref+"^{commit}")
	if err != nil {
		return "", fmt.Errorf("%s names no commit in the hub", ref)
	}
	return sha, nil
}

// checkModule fails unless the hub at sha holds the module's directory.
func (h Hub) checkModule(ctx context.Context, m Module, sha string) error {
	kind, err := git(ctx, h.Dir, nil, "cat-file", "-t", sha+":"+m.Dir())
	if err != nil || kind != "tree" {
		return fmt.Errorf("the hub at %s has no %s directory", sha, m.Dir())
	}
	return nil
}

// writeSnapshot replaces every file in the work tree at dir with the module's directory as the hub holds it at sha,
// the hub's LICENSE, and the module README with a note that sends contributors to the hub, then stages the result.
func (h Hub) writeSnapshot(ctx context.Context, dir string, m Module, sha string) error {
	if _, err := git(ctx, dir, nil, "rm", "-r", "-q", "--ignore-unmatch", "--", "."); err != nil {
		return fmt.Errorf("clearing the module repository's files: %w", err)
	}
	if err := h.extract(ctx, sha+":"+m.Dir(), dir); err != nil {
		return err
	}
	license, err := git(ctx, h.Dir, nil, "show", sha+":LICENSE")
	if err != nil {
		return fmt.Errorf("reading the hub's LICENSE at %s: %w", sha, err)
	}
	if err := os.WriteFile(filepath.Join(dir, "LICENSE"), []byte(license+"\n"), 0o644); err != nil {
		return err
	}
	readmePath := filepath.Join(dir, "README.md")
	readme, err := os.ReadFile(readmePath)
	if err != nil {
		return fmt.Errorf("%s has no README.md: %w", m.Dir(), err)
	}
	if err := os.WriteFile(readmePath, addHubNote(readme, m), 0o644); err != nil {
		return err
	}
	if _, err := git(ctx, dir, nil, "add", "--all"); err != nil {
		return fmt.Errorf("staging the snapshot: %w", err)
	}
	return nil
}

// extract writes the files of the hub tree treeish into dir, keeping each file's executable bit.
func (h Hub) extract(ctx context.Context, treeish, dir string) error {
	cmd := exec.CommandContext(ctx, "git", "archive", "--format=tar", treeish)
	cmd.Dir = h.Dir
	var stderr bytes.Buffer
	cmd.Stderr = &stderr
	stdout, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	if err := cmd.Start(); err != nil {
		return err
	}
	readErr := untar(stdout, dir)
	_, _ = io.Copy(io.Discard, stdout)
	if err := cmd.Wait(); err != nil {
		return fmt.Errorf("git archive %s: %w: %s", treeish, err, strings.TrimSpace(stderr.String()))
	}
	return readErr
}

func untar(r io.Reader, dir string) error {
	tr := tar.NewReader(r)
	for {
		hdr, err := tr.Next()
		if errors.Is(err, io.EOF) {
			return nil
		}
		if err != nil {
			return err
		}
		name := filepath.Clean(hdr.Name)
		if !filepath.IsLocal(name) {
			return fmt.Errorf("the module holds a path outside its directory: %s", hdr.Name)
		}
		target := filepath.Join(dir, name)
		switch hdr.Typeflag {
		case tar.TypeDir:
			if err := os.MkdirAll(target, 0o755); err != nil {
				return err
			}
		case tar.TypeReg:
			mode := os.FileMode(0o644)
			if hdr.Mode&0o111 != 0 {
				mode = 0o755
			}
			if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
				return err
			}
			b, err := io.ReadAll(tr)
			if err != nil {
				return err
			}
			if err := os.WriteFile(target, b, mode); err != nil {
				return err
			}
		case tar.TypeXGlobalHeader:
			// git archive records the commit ID here.
		default:
			return fmt.Errorf("the module holds %s, which is neither a file nor a directory; publish only plain files", hdr.Name)
		}
	}
}

// addHubNote puts a note under the README's title that sends contributors to the module's directory in the hub.
func addHubNote(readme []byte, m Module) []byte {
	note := fmt.Sprintf("> [!NOTE]\n"+
		"> This repository is published from [%[1]s/%[2]s](https://github.com/%[1]s/%[2]s/tree/main/%[3]s). Open issues\n"+
		"> and pull requests there; this repository accepts no changes.\n", Org, HubRepo, m.Dir())
	text := string(readme)
	if title, rest, ok := strings.Cut(text, "\n"); ok && strings.HasPrefix(title, "# ") {
		return []byte(title + "\n\n" + note + "\n" + strings.TrimLeft(rest, "\n"))
	}
	return []byte(note + "\n" + text)
}
