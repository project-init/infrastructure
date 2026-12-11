package publisher

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"fmt"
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

// storeApp stores the App's ID as the publish environment's AppIDVariable, and its private key as its
// PrivateKeySecret.
func storeApp(ctx context.Context, gh *github.Client, id int64, privateKey string) error {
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

	value := strconv.FormatInt(id, 10)
	_, err = gh.Actions.CreateEnvVariable(ctx, Org, Repo, Environment,
		github.ActionsCreateVariableRequest{Name: AppIDVariable, Value: value})
	if err != nil {
		// The variable may survive from an App deleted earlier; replace it.
		_, err = gh.Actions.UpdateEnvVariable(ctx, Org, Repo, Environment, AppIDVariable,
			github.ActionsUpdateVariableRequest{Value: &value})
	}
	if err != nil {
		return fmt.Errorf("storing the variable %s: %w", AppIDVariable, err)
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
