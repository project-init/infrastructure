#!/usr/bin/env bash
# Usage: scripts/import-module.sh <name>
#
# Imports terraform-aws-<name> into modules/aws/<name>/ and records its baseline in .sre/release.yaml.
# cmd/moduleimport holds the logic and documents it; `mise run import:module <name>` calls this script.
set -eu

cd "$(dirname "$0")/.."
exec go run ./cmd/moduleimport "$@"
