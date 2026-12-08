#!/usr/bin/env bash
# Fails if a pattern from .secrets-patterns shows up in the tree.
# The pattern list itself is gitignored, so this script is safe to commit.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
patterns="$root/.secrets-patterns"

if [[ ! -f "$patterns" ]]; then
  echo "check-secrets: no .secrets-patterns, nothing local to check"
  exit 0
fi

status=0
while IFS= read -r pattern || [[ -n "$pattern" ]]; do
  [[ -z "$pattern" || "$pattern" == \#* ]] && continue
  if matches=$(grep -rInE --binary-files=without-match \
      --exclude-dir=.git \
      --exclude-dir=build \
      --exclude-dir=.dart_tool \
      --exclude-dir=.gradle \
      --exclude-dir=node_modules \
      --exclude=.env.local \
      --exclude=.env \
      --exclude=.secrets-patterns \
      -e "$pattern" "$root"); then
    echo "check-secrets: leaked pattern /$pattern/" >&2
    echo "$matches" >&2
    status=1
  fi
done < "$patterns"

if [[ $status -eq 0 ]]; then
  echo "check-secrets: clean"
fi
exit $status
