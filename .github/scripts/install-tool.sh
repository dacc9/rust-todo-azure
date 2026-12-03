#!/usr/bin/env bash
# install-tool.sh URL SHA256 NAME
# Downloads a release binary (or .tar.gz containing NAME) and installs it only if
# its SHA-256 matches the one pinned in the workflow. A checksum file fetched from
# the same release wouldn't help: whoever can swap the binary can swap that too.
set -euo pipefail
url=$1 sha=$2 name=$3

dest="${RUNNER_TEMP:?}/bin"
mkdir -p "$dest"
tmp="$(mktemp)"

curl -sSfL --retry 3 -o "$tmp" "$url"
echo "$sha  $tmp" | sha256sum --check --quiet -

case "$url" in
  *.tar.gz) tar -xzf "$tmp" -C "$dest" "$name" ;;
  *)        install -m 0755 "$tmp" "$dest/$name" ;;
esac
rm -f "$tmp"
echo "$dest" >> "${GITHUB_PATH:?}"
