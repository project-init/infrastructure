package publisher

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/json"
	"fmt"
	"html/template"
	"io"
	"net"
	"net/http"
	"net/url"
	"os/exec"
	"runtime"
	"time"

	"github.com/google/go-github/v93/github"
)

// codeTimeout is how long Create waits for GitHub's redirect. GitHub expects the whole manifest flow to finish within an
// hour.
const codeTimeout = time.Hour

// Create registers the App in Org from manifest through GitHub's manifest flow, stores its ID, client ID, and private key in the
// publish environment, and prints the link that installs it. Before it starts the flow, it refuses when a GitHub user or
// organization holds AppName as a login, and when the environment is missing or already holds a key. The private key
// stays in memory: Create sends it, sealed, only to GitHub, and never writes it to disk or out.
func Create(ctx context.Context, gh *github.Client, manifest Manifest, out io.Writer) error {
	if err := checkLoginFree(ctx, gh, AppName); err != nil {
		return err
	}
	switch has, err := hasPrivateKey(ctx, gh); {
	case err != nil:
		return err
	case has:
		return fmt.Errorf("the %s environment already holds %s; to replace the App, delete the old App and that secret first",
			Environment, PrivateKeySecret)
	}

	state := rand.Text()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return fmt.Errorf("listening for GitHub's redirect: %w", err)
	}
	defer func() { _ = ln.Close() }()
	local := "http://" + ln.Addr().String()
	manifestJSON, err := json.Marshal(manifest.ForRun(local + "/callback"))
	if err != nil {
		return fmt.Errorf("encoding the manifest: %w", err)
	}
	f := &flow{
		action:   "https://github.com/organizations/" + Org + "/settings/apps/new?state=" + url.QueryEscape(state),
		state:    state,
		manifest: string(manifestJSON),
		codes:    make(chan string, 1),
	}
	srv := &http.Server{Handler: f, ReadHeaderTimeout: 10 * time.Second}
	go func() { _ = srv.Serve(ln) }()
	defer func() { _ = srv.Close() }()

	_, _ = fmt.Fprintf(out, "Open %s/ in a browser signed in to GitHub as an owner of %s, and create the App there.\n", local, Org)
	if err := openBrowser(local + "/"); err != nil {
		_, _ = fmt.Fprintf(out, "Could not open a browser (%v); open the link yourself.\n", err)
	}

	waitCtx, cancel := context.WithTimeout(ctx, codeTimeout)
	defer cancel()
	var code string
	select {
	case code = <-f.codes:
	case <-waitCtx.Done():
		return fmt.Errorf("waiting for GitHub to redirect back: %w", waitCtx.Err())
	}

	// GitHub created the App before it redirected back, so every failure from here on leaves an App without a stored key.
	deleteAndRetry := "delete the App under Advanced at https://github.com/organizations/" + Org + "/settings/apps/" +
		AppName + " and run this again"
	app, _, err := gh.Apps.CompleteAppManifest(ctx, code)
	if err != nil {
		return fmt.Errorf("GitHub created the App, but exchanging its code for the App's key failed: %s: %w", deleteAndRetry, err)
	}
	if err := storeApp(ctx, gh, app.GetID(), app.GetClientID(), app.GetPEM()); err != nil {
		return fmt.Errorf("GitHub created App %d, but storing it failed, and the key is gone: %s: %w",
			app.GetID(), deleteAndRetry, err)
	}

	if app.GetSlug() != AppName {
		_, _ = fmt.Fprintf(out, "Warning: GitHub gave the App the slug %q, not %q.\n", app.GetSlug(), AppName)
	}
	_, _ = fmt.Fprintf(out, "Created the GitHub App %s (ID %d) and stored its ID, client ID, and key in the %s environment of %s/%s.\n",
		app.GetSlug(), app.GetID(), Environment, Org, Repo)
	_, _ = fmt.Fprintf(out, "Install it, choosing 'Only select repositories': https://github.com/apps/%s/installations/new\n",
		app.GetSlug())
	_, _ = fmt.Fprintln(out, "Then run: mise run github:check-publisher")
	return nil
}

// checkLoginFree refuses a slug that a GitHub user or organization holds as a login. Users and organizations share one
// namespace, which GET /users/{login} covers.
func checkLoginFree(ctx context.Context, gh *github.Client, slug string) error {
	_, _, err := gh.Users.Get(ctx, slug)
	switch {
	case isNotFound(err):
		return nil
	case err == nil:
		return fmt.Errorf("a GitHub user or organization already holds the login %q, which the App's slug needs", slug)
	default:
		return fmt.Errorf("checking whether the login %q is free: %w", slug, err)
	}
}

// flow serves the manifest flow's two local pages: / posts the manifest to GitHub, and /callback takes the code GitHub
// redirects back with, when its state matches.
type flow struct {
	action   string
	state    string
	manifest string
	codes    chan string
}

var startPage = template.Must(template.New("start").Parse(`<!doctype html>
<html lang="en">
<head><meta charset="utf-8"><title>Create {{.Name}}</title></head>
<body>
<form id="manifest" method="post" action="{{.Action}}">
<input type="hidden" name="manifest" value="{{.Manifest}}">
<p>Taking you to GitHub to create {{.Name}}.</p>
<noscript><button type="submit">Continue to GitHub</button></noscript>
</form>
<script>document.getElementById("manifest").submit()</script>
</body>
</html>
`))

func (f *flow) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Path {
	case "/":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_ = startPage.Execute(w, struct{ Name, Action, Manifest string }{AppName, f.action, f.manifest})
	case "/callback":
		q := r.URL.Query()
		if subtle.ConstantTimeCompare([]byte(q.Get("state")), []byte(f.state)) != 1 {
			http.Error(w, "This redirect does not belong to this run. Start again from the terminal.", http.StatusBadRequest)
			return
		}
		code := q.Get("code")
		if code == "" {
			http.Error(w, "GitHub sent no code. Start again from the terminal.", http.StatusBadRequest)
			return
		}
		select {
		case f.codes <- code:
		default: // A code is already waiting; Create uses only the first.
		}
		_, _ = io.WriteString(w, "GitHub created the App. Return to the terminal.\n")
	default:
		http.NotFound(w, r)
	}
}

// openBrowser opens url in the default browser on macOS and Linux. Create also prints the URL, so a failure only gets
// a note.
func openBrowser(url string) error {
	var opener string
	switch runtime.GOOS {
	case "darwin":
		opener = "open"
	case "linux":
		opener = "xdg-open"
	default:
		return fmt.Errorf("no browser opener for %s", runtime.GOOS)
	}
	return exec.Command(opener, url).Start()
}
