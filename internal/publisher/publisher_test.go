package publisher

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"slices"
	"strings"
	"testing"

	"github.com/google/go-github/v93/github"
	"golang.org/x/crypto/nacl/box"
)

// The App must request contents and workflows write, and nothing beyond the metadata read GitHub always grants.
func TestManifestFileRequestsOnlyPublishPermissions(t *testing.T) {
	m, err := LoadManifest("../../" + ManifestPath)
	if err != nil {
		t.Fatal(err)
	}
	want := "contents:write,metadata:read,workflows:write"
	if got := formatPermissions(m.DefaultPermissions); got != want {
		t.Errorf("permissions = %s, want %s", got, want)
	}
	if len(m.DefaultEvents) != 0 || m.HookAttributes.Active || m.Public {
		t.Errorf("manifest subscribes to events, has an active webhook, or is public: %+v", m)
	}
}

func TestParseManifestRejectsUnknownFields(t *testing.T) {
	if _, err := parseManifest([]byte(`{"default_permissions": {}, "callback_urls": []}`)); err == nil {
		t.Error("parseManifest accepted a field Manifest lacks")
	}
}

func TestForRun(t *testing.T) {
	m := Manifest{DefaultPermissions: map[string]string{"contents": "write"}}.ForRun("http://127.0.0.1:1/callback")
	if m.Name != AppName || m.URL != HubURL || m.HookAttributes.URL != HubURL || m.RedirectURL != "http://127.0.0.1:1/callback" {
		t.Errorf("ForRun = %+v", m)
	}
}

func TestDiffPolicies(t *testing.T) {
	have := []*github.DeploymentBranchPolicy{
		{ID: new(int64(1)), Type: new("branch"), Name: new("main")},
		{ID: new(int64(2)), Type: new("branch"), Name: new("aws/*")}, // a branch, not a tag
		{ID: new(int64(3)), Type: new("branch"), Name: new("feature/*")},
	}
	add, remove := diffPolicies(have, Policies)
	if want := []Policy{{Type: "tag", Name: "aws/*"}}; !slices.Equal(add, want) {
		t.Errorf("add = %v, want %v", add, want)
	}
	var ids []int64
	for _, p := range remove {
		ids = append(ids, p.GetID())
	}
	if want := []int64{2, 3}; !slices.Equal(ids, want) {
		t.Errorf("remove = %v, want %v", ids, want)
	}
}

func TestSealOpensWithThePrivateKey(t *testing.T) {
	pub, priv, err := box.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	sealed, err := seal(base64.StdEncoding.EncodeToString(pub[:]), []byte("-----BEGIN RSA PRIVATE KEY-----"))
	if err != nil {
		t.Fatal(err)
	}
	raw, err := base64.StdEncoding.DecodeString(sealed)
	if err != nil {
		t.Fatal(err)
	}
	opened, ok := box.OpenAnonymous(nil, raw, pub, priv)
	if !ok || string(opened) != "-----BEGIN RSA PRIVATE KEY-----" {
		t.Errorf("opened %q, ok %v", opened, ok)
	}
	if _, err := seal("c2hvcnQ=", nil); err == nil {
		t.Error("seal accepted a short public key")
	}
}

func TestFlowCallbackChecksState(t *testing.T) {
	f := &flow{state: "right", codes: make(chan string, 1)}
	for _, tc := range []struct {
		query  string
		status int
	}{
		{"state=wrong&code=abc", http.StatusBadRequest},
		{"state=right", http.StatusBadRequest},
		{"state=right&code=abc", http.StatusOK},
	} {
		rec := httptest.NewRecorder()
		f.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/callback?"+tc.query, nil))
		if rec.Code != tc.status {
			t.Errorf("%s: status %d, want %d", tc.query, rec.Code, tc.status)
		}
	}
	if code := <-f.codes; code != "abc" {
		t.Errorf("code = %q", code)
	}
}

func TestAppPermissions(t *testing.T) {
	app := &github.App{Permissions: &github.InstallationPermissions{
		Contents: new("write"), Metadata: new("read"), Workflows: new("write"),
	}}
	perms, err := appPermissions(app)
	if err != nil {
		t.Fatal(err)
	}
	if got, want := formatPermissions(perms), "contents:write,metadata:read,workflows:write"; got != want {
		t.Errorf("permissions = %s, want %s", got, want)
	}
}

// ConfigureEnvironment sets the reviewer team and custom policies, removes stray policies, and adds missing ones.
func TestConfigureEnvironment(t *testing.T) {
	var calls []string
	var envBody map[string]any
	envPath := "/repos/" + Org + "/" + Repo + "/environments/" + Environment
	mux := http.NewServeMux()
	mux.HandleFunc("GET /orgs/"+Org+"/teams/admin", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"id": 42, "slug": "admin"}`)
	})
	mux.HandleFunc("PUT "+envPath, func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewDecoder(r.Body).Decode(&envBody)
		_, _ = io.WriteString(w, `{}`)
	})
	mux.HandleFunc("GET "+envPath+"/deployment-branch-policies", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"branch_policies": [
			{"id": 1, "type": "branch", "name": "main"},
			{"id": 9, "type": "branch", "name": "dev"}]}`)
	})
	mux.HandleFunc("DELETE "+envPath+"/deployment-branch-policies/{id}", func(w http.ResponseWriter, r *http.Request) {
		calls = append(calls, "delete "+r.PathValue("id"))
		w.WriteHeader(http.StatusNoContent)
	})
	mux.HandleFunc("POST "+envPath+"/deployment-branch-policies", func(w http.ResponseWriter, r *http.Request) {
		var p Policy
		_ = json.NewDecoder(r.Body).Decode(&p)
		calls = append(calls, "add "+p.Type+" "+p.Name)
		_, _ = io.WriteString(w, `{}`)
	})
	srv := httptest.NewServer(mux)
	defer srv.Close()

	base, _ := url.Parse(srv.URL + "/")
	gh, err := github.NewClient(github.WithURLs(new(base.String()), new(base.String())))
	if err != nil {
		t.Fatal(err)
	}
	var out bytes.Buffer
	if err := ConfigureEnvironment(context.Background(), gh, "admin", &out); err != nil {
		t.Fatal(err)
	}

	if want := []string{"delete 9", "add tag aws/*"}; !slices.Equal(calls, want) {
		t.Errorf("calls = %v, want %v", calls, want)
	}
	got, _ := json.Marshal(envBody)
	want := `{"can_admins_bypass":false,"deployment_branch_policy":{"custom_branch_policies":true,"protected_branches":false},` +
		`"reviewers":[{"id":42,"type":"Team"}],"wait_timer":0}`
	if string(got) != want {
		t.Errorf("environment body = %s\nwant %s", got, want)
	}
	if !strings.Contains(out.String(), "project-init/admin must approve") {
		t.Errorf("output does not mention the reviewer team:\n%s", out.String())
	}
}

func TestFormatReviewers(t *testing.T) {
	var env github.Environment
	err := json.Unmarshal([]byte(`{"protection_rules": [
		{"type": "required_reviewers", "reviewers": [
			{"type": "Team", "reviewer": {"slug": "admin"}},
			{"type": "User", "reviewer": {"login": "octocat"}}]},
		{"type": "branch_policy"}]}`), &env)
	if err != nil {
		t.Fatal(err)
	}
	if got, want := formatReviewers(&env), "project-init/admin octocat"; got != want {
		t.Errorf("formatReviewers = %q, want %q", got, want)
	}
	if got := formatReviewers(&github.Environment{}); got != "none" {
		t.Errorf("formatReviewers with no rules = %q, want none", got)
	}
}
