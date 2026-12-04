#!/usr/bin/env bash
# Usage: scripts/ci/changed-modules.sh <base> <head>
#
# Prints a JSON array of the module directories (modules/<provider>/<name>) that a change from base to head must
# validate. A change to the root toolchain (mise.toml, .config/mise/, or the PR workflow) selects every module.
set -eu

base=${1?base commit required}
head=${2?head commit required}

changed=$(git diff --name-only "$base...$head")
all=false
if printf '%s\n' "$changed" | grep -Eq '^(mise\.toml|\.config/mise/|\.github/workflows/pr\.yaml$)'; then
  all=true
fi

modules=()
for dir in modules/*/*/; do
  dir=${dir%/}
  [ -n "$(find "$dir" -maxdepth 1 -name '*.tf' -print -quit)" ] || continue
  if [ "$all" = true ] || printf '%s\n' "$changed" | grep -q "^$dir/"; then
    modules+=("$dir")
  fi
done

if [ ${#modules[@]} -eq 0 ]; then
  echo '[]'
else
  printf '%s\n' "${modules[@]}" | jq -R . | jq -sc .
fi
