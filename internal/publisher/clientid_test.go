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
	"strings"
	"sync"
	"testing"

	"github.com/google/go-github/v93/github"
	"golang.org/x/crypto/nacl/box"
)

const testClientID = "Iv23testclientid"

// fakeGitHub serves the endpoints storeApp, StoreClientID, and Check call, and keeps the publish environment's
// variables and secrets.
type fakeGitHub struct {
	mu        sync.Mutex
	variables map[string]string
	secrets   map[string]bool
	calls     []string
}

func newFakeGitHub(t *testing.T) (*fakeGitHub, *github.Client) {
	t.Helper()
	f := &fakeGitHub{variables: map[string]string{}, secrets: map[string]bool{}}
	pub, _, err := box.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	env := "/repos/" + Org + "/" + Repo + "/environments/" + Environment
	mux := http.NewServeMux()
	mux.HandleFunc("GET /apps/"+AppName, func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"id": 6151685, "slug": "`+AppName+`", "client_id": "`+testClientID+`",
			"permissions": {"contents": "write", "metadata": "read"}, "events": []}`)
	})
	mux.HandleFunc("GET "+env, func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"can_admins_bypass": false,
			"deployment_branch_policy": {"protected_branches": false, "custom_branch_policies": true}}`)
	})
	mux.HandleFunc("GET "+env+"/deployment-branch-policies", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"branch_policies": [
			{"id": 1, "type": "branch", "name": "main"}, {"id": 2, "type": "tag", "name": "aws/*"}]}`)
	})
	mux.HandleFunc("GET "+env+"/secrets/public-key", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"key_id": "k1", "key": "`+base64.StdEncoding.EncodeToString(pub[:])+`"}`)
	})
	mux.HandleFunc("PUT "+env+"/secrets/{name}", func(w http.ResponseWriter, r *http.Request) {
		f.record("put secret " + r.PathValue("name"))
		f.secrets[r.PathValue("name")] = true
		w.WriteHeader(http.StatusCreated)
	})
	mux.HandleFunc("GET "+env+"/secrets/{name}", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		if !f.secrets[r.PathValue("name")] {
			http.Error(w, `{"message": "Not Found"}`, http.StatusNotFound)
			return
		}
		_, _ = io.WriteString(w, `{"name": "`+r.PathValue("name")+`"}`)
	})
	mux.HandleFunc("GET /repos/"+Org+"/"+Repo+"/actions/secrets/{name}", func(w http.ResponseWriter, _ *http.Request) {
		http.Error(w, `{"message": "Not Found"}`, http.StatusNotFound)
	})
	mux.HandleFunc("POST "+env+"/variables", func(w http.ResponseWriter, r *http.Request) {
		var v struct{ Name, Value string }
		_ = json.NewDecoder(r.Body).Decode(&v)
		f.mu.Lock()
		defer f.mu.Unlock()
		f.calls = append(f.calls, "create variable "+v.Name)
		if _, ok := f.variables[v.Name]; ok {
			http.Error(w, `{"message": "Already exists"}`, http.StatusConflict)
			return
		}
		f.variables[v.Name] = v.Value
		w.WriteHeader(http.StatusCreated)
	})
	mux.HandleFunc("PATCH "+env+"/variables/{name}", func(w http.ResponseWriter, r *http.Request) {
		var v struct{ Value string }
		_ = json.NewDecoder(r.Body).Decode(&v)
		f.mu.Lock()
		defer f.mu.Unlock()
		f.calls = append(f.calls, "update variable "+r.PathValue("name"))
		f.variables[r.PathValue("name")] = v.Value
		w.WriteHeader(http.StatusNoContent)
	})
	mux.HandleFunc("GET "+env+"/variables/{name}", func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		value, ok := f.variables[r.PathValue("name")]
		if !ok {
			http.Error(w, `{"message": "Not Found"}`, http.StatusNotFound)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]string{"name": r.PathValue("name"), "value": value})
	})
	mux.HandleFunc("GET /orgs/"+Org+"/installations", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"total_count": 1, "installations": [
			{"id": 191292963, "app_id": 6151685, "repository_selection": "selected"}]}`)
	})
	mux.HandleFunc("GET /user/installations/{id}/repositories", func(w http.ResponseWriter, _ *http.Request) {
		_, _ = io.WriteString(w, `{"total_count": 1, "repositories": [{"name": "terraform-aws-s3"}]}`)
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	base, _ := url.Parse(srv.URL + "/")
	gh, err := github.NewClient(github.WithURLs(new(base.String()), new(base.String())))
	if err != nil {
		t.Fatal(err)
	}
	return f, gh
}

func (f *fakeGitHub) record(call string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.calls = append(f.calls, call)
}

// storeApp stores the ID, client ID, and key, and replaces variables left by an App deleted earlier.
func TestStoreAppStoresTheIDClientIDAndKey(t *testing.T) {
	f, gh := newFakeGitHub(t)
	f.variables[ClientIDVariable] = "Iv23oldapp"

	if err := storeApp(context.Background(), gh, 6151685, testClientID, "-----BEGIN RSA PRIVATE KEY-----"); err != nil {
		t.Fatal(err)
	}
	if got := f.variables[AppIDVariable]; got != "6151685" {
		t.Errorf("%s = %q, want 6151685", AppIDVariable, got)
	}
	if got := f.variables[ClientIDVariable]; got != testClientID {
		t.Errorf("%s = %q, want %q", ClientIDVariable, got, testClientID)
	}
	if !f.secrets[PrivateKeySecret] {
		t.Errorf("storeApp did not store %s", PrivateKeySecret)
	}
	if want := "update variable " + ClientIDVariable; !strings.Contains(strings.Join(f.calls, ","), want) {
		t.Errorf("calls = %v, want one to %s", f.calls, want)
	}
}

func TestStoreClientIDBackfillsTheVariable(t *testing.T) {
	f, gh := newFakeGitHub(t)
	var out bytes.Buffer
	if err := StoreClientID(context.Background(), gh, &out); err != nil {
		t.Fatal(err)
	}
	if got := f.variables[ClientIDVariable]; got != testClientID {
		t.Errorf("%s = %q, want %q", ClientIDVariable, got, testClientID)
	}
	// A rerun updates the variable in place.
	if err := StoreClientID(context.Background(), gh, &out); err != nil {
		t.Fatal(err)
	}
	if got := f.variables[ClientIDVariable]; got != testClientID {
		t.Errorf("after a rerun %s = %q, want %q", ClientIDVariable, got, testClientID)
	}
}

// Check fails when CLIENT_ID is missing or holds another App's client ID.
func TestCheckComparesTheClientID(t *testing.T) {
	manifest, err := LoadManifest("../../" + ManifestPath)
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		name     string
		clientID string // "" leaves the variable unset
		wantOK   bool
	}{
		{"matches", testClientID, true},
		{"missing", "", false},
		{"wrong", "Iv23oldapp", false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f, gh := newFakeGitHub(t)
			f.variables[AppIDVariable] = "6151685"
			f.secrets[PrivateKeySecret] = true
			if tc.clientID != "" {
				f.variables[ClientIDVariable] = tc.clientID
			}
			var out bytes.Buffer
			err := Check(context.Background(), gh, manifest, &out)
			if gotOK := err == nil; gotOK != tc.wantOK {
				t.Fatalf("Check error = %v, want ok = %v\n%s", err, tc.wantOK, out.String())
			}
			line := "ok    Environment variable " + ClientIDVariable
			if !tc.wantOK {
				line = "FAIL  Environment variable " + ClientIDVariable
			}
			if !strings.Contains(out.String(), line) {
				t.Errorf("output lacks %q:\n%s", line, out.String())
			}
			if !strings.Contains(out.String(), "Client ID:       "+testClientID) {
				t.Errorf("output does not print the App's client ID:\n%s", out.String())
			}
		})
	}
}
