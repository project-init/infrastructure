package publisher

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
)

// ManifestPath is the App's manifest, relative to the hub's root.
const ManifestPath = ".github/module-publisher-app.json"

// Manifest is a GitHub App manifest, with the fields GitHub documents at
// https://docs.github.com/en/apps/sharing-github-apps/registering-a-github-app-from-a-manifest that the App uses.
type Manifest struct {
	Name               string            `json:"name"`
	URL                string            `json:"url"`
	Description        string            `json:"description,omitempty"`
	RedirectURL        string            `json:"redirect_url"`
	Public             bool              `json:"public"`
	DefaultPermissions map[string]string `json:"default_permissions"`
	DefaultEvents      []string          `json:"default_events"`
	HookAttributes     HookAttributes    `json:"hook_attributes"`
}

// HookAttributes configures the App's webhook.
type HookAttributes struct {
	URL    string `json:"url"`
	Active bool   `json:"active"`
}

// LoadManifest reads the manifest file at path. A field the file holds that Manifest lacks is an error, so no setting
// in the file is silently dropped.
func LoadManifest(path string) (Manifest, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return Manifest{}, fmt.Errorf("reading the manifest: %w", err)
	}
	return parseManifest(b)
}

func parseManifest(b []byte) (Manifest, error) {
	var m Manifest
	dec := json.NewDecoder(bytes.NewReader(b))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&m); err != nil {
		return Manifest{}, fmt.Errorf("parsing the manifest: %w", err)
	}
	return m, nil
}

// ForRun fills in what the file leaves to the run: the App's name, its homepage (the hub), and the local redirect GitHub
// sends the code to. GitHub requires a webhook URL even for an inactive webhook, so the homepage stands in for it.
func (m Manifest) ForRun(redirectURL string) Manifest {
	m.Name = AppName
	m.URL = HubURL
	m.RedirectURL = redirectURL
	m.HookAttributes.URL = HubURL
	return m
}
