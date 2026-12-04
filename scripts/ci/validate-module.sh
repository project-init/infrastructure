#!/usr/bin/env bash
# Usage: scripts/ci/validate-module.sh <module>
#
# Initializes an OpenTofu module without a backend, validates it, and runs its tests when it has a tests/ directory.
set -eu

module=${1?module directory required}

tofu -chdir="$module" init -backend=false -input=false
tofu -chdir="$module" validate
if [ -d "$module/tests" ]; then
  tofu -chdir="$module" test
fi
