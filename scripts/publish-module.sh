#!/usr/bin/env bash
# Usage: scripts/publish-module.sh check <tag>
#        scripts/publish-module.sh publish <tag>
#        scripts/publish-module.sh publish --dry-run <module> [<ref>]
#        scripts/publish-module.sh verify <tag> <terraform|opentofu>
#
# Publishes a hub module release, such as aws/s3-v0.1.0, to its terraform-<provider>-<name> repository.
# cmd/modulepublish holds the logic and documents each command; the publish:* mise tasks call this script.
set -eu

cd "$(dirname "$0")/.."
exec go run ./cmd/modulepublish "$@"
