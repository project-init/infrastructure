package modulepublish

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"sort"
	"strings"
	"time"
)

// Registry is a module registry that serves the module registry protocol's version list.
type Registry struct {
	Name    string
	BaseURL string
	// Timeout is how long after the verify run starts the registry has to list the version.
	Timeout time.Duration
	// Interval is the wait between checks.
	Interval time.Duration
}

// Registries are the registries every release must reach, by the name the verify workflow passes. The Terraform
// Registry lists a tag within seconds, or minutes at worst; the OpenTofu Registry scans for tags every 15 minutes and
// took up to 50 minutes in the discovery's sample.
var Registries = map[string]Registry{
	"terraform": {Name: "Terraform Registry", BaseURL: "https://registry.terraform.io", Timeout: 10 * time.Minute, Interval: 30 * time.Second},
	"opentofu":  {Name: "OpenTofu Registry", BaseURL: "https://registry.opentofu.org", Timeout: 90 * time.Minute, Interval: time.Minute},
}

// RegistryNames lists the keys of Registries, sorted.
func RegistryNames() []string {
	names := make([]string, 0, len(Registries))
	for name := range Registries {
		names = append(names, name)
	}
	sort.Strings(names)
	return names
}

// Verify polls reg until it lists rel's version, and fails once reg.Timeout passes without it. A failed request counts
// as not listed yet.
func Verify(ctx context.Context, client *http.Client, reg Registry, rel Release, out io.Writer) error {
	url := fmt.Sprintf("%s/v1/modules/%s/%s/%s/versions", strings.TrimSuffix(reg.BaseURL, "/"), Org, rel.Name, rel.Provider)
	address := fmt.Sprintf("%s/%s/%s %s", Org, rel.Name, rel.Provider, rel.Version)
	deadline := time.Now().Add(reg.Timeout)
	for {
		listed, err := listsVersion(ctx, client, url, rel.Version)
		switch {
		case err != nil:
			_, _ = fmt.Fprintf(out, "%s: %v\n", reg.Name, err)
		case listed:
			_, _ = fmt.Fprintf(out, "The %s lists %s.\n", reg.Name, address)
			return nil
		default:
			_, _ = fmt.Fprintf(out, "The %s does not list %s yet.\n", reg.Name, address)
		}
		remaining := time.Until(deadline)
		if remaining <= 0 {
			return fmt.Errorf("the %s does not list %s %s after the verify run started; see the hub README for recovering a missed version",
				reg.Name, address, reg.Timeout)
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(min(reg.Interval, remaining)):
		}
	}
}

// listsVersion reports whether the version list at url holds version. A 404 means the registry knows no version of
// the module yet.
func listsVersion(ctx context.Context, client *http.Client, url, version string) (bool, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return false, err
	}
	resp, err := client.Do(req)
	if err != nil {
		return false, err
	}
	defer func() { _ = resp.Body.Close() }()
	switch resp.StatusCode {
	case http.StatusOK:
	case http.StatusNotFound:
		return false, nil
	default:
		return false, fmt.Errorf("GET %s: %s", url, resp.Status)
	}
	var body struct {
		Modules []struct {
			Versions []struct {
				Version string `json:"version"`
			} `json:"versions"`
		} `json:"modules"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil {
		return false, fmt.Errorf("GET %s: %w", url, err)
	}
	for _, m := range body.Modules {
		for _, v := range m.Versions {
			if v.Version == version {
				return true, nil
			}
		}
	}
	return false, nil
}
