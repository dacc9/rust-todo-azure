#!/usr/bin/env bash
# Every CVE in .trivyignore must have a comment directly above it saying why it's
# accepted. Otherwise ignoring a finding is one silent line in a PR.
set -euo pipefail
file="${1:-.trivyignore}"
[ -f "$file" ] || exit 0

awk '
  /^[[:space:]]*$/ { prev = ""; next }            # blank line resets the context
  /^[[:space:]]*#/ { prev = "comment"; next }
  {
    if (prev != "comment") { printf "%s:%d: \"%s\" has no justification comment above it\n", FILENAME, NR, $0; bad = 1 }
    prev = "entry"
  }
  END { exit bad }
' "$file"
