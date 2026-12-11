package publisher

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"io"
	"strconv"

	"github.com/google/go-github/v93/github"
	"golang.org/x/crypto/nacl/box"
)

// hasPrivateKey reports whether the publish environment already holds the App's key. It fails when the environment
// does not exist.
func hasPrivateKey(ctx context.Context, gh *github.Client) (bool, error) {
	_, _, err := gh.Actions.GetEnvSecret(ctx, Org, Repo, Environment, PrivateKeySecret)
	switch {
	case err == nil:
		return true, nil
	case isNotFound(err):
		// GitHub answers 404 for a missing environment too; tell the two apart.
		if _, _, err := gh.Repositories.GetEnvironment(ctx, Org, Repo, Environment); err != nil {
			return false, fmt.Errorf("reading the %s environment: %w", Environment, err)
		}
		return false, nil
	default:
		return false, fmt.Errorf("reading the %s secret %s: %w", Environment, PrivateKeySecret, err)
	}
}

// storeApp stores the App's ID and client ID as the publish environment's AppIDVariable and ClientIDVariable, and
// its private key as its PrivateKeySecret.
func storeApp(ctx context.Context, gh *github.Client, id int64, clientID, privateKey string) error {
	pub, _, err := gh.Actions.GetEnvPublicKey(ctx, Org, Repo, Environment)
	if err != nil {
		return fmt.Errorf("reading the %s environment's public key: %w", Environment, err)
	}
	sealed, err := seal(pub.GetKey(), []byte(privateKey))
	if err != nil {
		return err
	}
	req := github.SecretRequest{KeyID: pub.GetKeyID(), EncryptedValue: sealed}
	if _, err := gh.Actions.CreateOrUpdateEnvSecret(ctx, Org, Repo, Environment, PrivateKeySecret, req); err != nil {
		return fmt.Errorf("storing the secret %s: %w", PrivateKeySecret, err)
	}
	if err := setEnvVariable(ctx, gh, AppIDVariable, strconv.FormatInt(id, 10)); err != nil {
		return err
	}
	return setEnvVariable(ctx, gh, ClientIDVariable, clientID)
}

// StoreClientID stores the existing App's client ID, which GitHub serves publicly, as the publish environment's
// ClientIDVariable. It backfills an App created before Create stored the client ID, and is safe to rerun.
func StoreClientID(ctx context.Context, gh *github.Client, out io.Writer) error {
	app, _, err := gh.Apps.Get(ctx, AppName)
	if err != nil {
		return fmt.Errorf("reading the App %s: %w", AppName, err)
	}
	if app.GetClientID() == "" {
		return fmt.Errorf("GitHub returned no client ID for the App %s", AppName)
	}
	if err := setEnvVariable(ctx, gh, ClientIDVariable, app.GetClientID()); err != nil {
		return err
	}
	_, _ = fmt.Fprintf(out, "Stored %s's client ID %s as the %s environment's %s.\n", AppName, app.GetClientID(), Environment,
		ClientIDVariable)
	return nil
}

// setEnvVariable creates the publish environment's variable name, or updates it when it exists, for example from an
// App deleted earlier.
func setEnvVariable(ctx context.Context, gh *github.Client, name, value string) error {
	_, err := gh.Actions.CreateEnvVariable(ctx, Org, Repo, Environment,
		github.ActionsCreateVariableRequest{Name: name, Value: value})
	if err != nil {
		_, err = gh.Actions.UpdateEnvVariable(ctx, Org, Repo, Environment, name,
			github.ActionsUpdateVariableRequest{Value: &value})
	}
	if err != nil {
		return fmt.Errorf("storing the variable %s: %w", name, err)
	}
	return nil
}

// seal encrypts value for GitHub's Actions secrets API: a libsodium sealed box to the base64 public key, base64
// encoded.
func seal(publicKey string, value []byte) (string, error) {
	raw, err := base64.StdEncoding.DecodeString(publicKey)
	if err != nil || len(raw) != 32 {
		return "", fmt.Errorf("GitHub sent a public key that is not 32 bytes of base64")
	}
	var key [32]byte
	copy(key[:], raw)
	sealed, err := box.SealAnonymous(nil, value, &key, rand.Reader)
	if err != nil {
		return "", fmt.Errorf("encrypting the secret: %w", err)
	}
	return base64.StdEncoding.EncodeToString(sealed), nil
}
