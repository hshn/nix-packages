#!/usr/bin/env bash
# validate-sources.sh NAME FILE VERSION
#
# Accepts FILE as the new packages/NAME/sources.json only if it pins VERSION, has exactly the fields
# and systems of the current file, and every hash is a SHA-256 SRI string. Workflow jobs run this
# before using a sources.json that an earlier job produced.
set -euo pipefail

name="$1" file="$2" version="$3"
repo_root="$(cd "$(dirname "$0")/../.." && pwd)"

die() {
  echo "error: $*" >&2
  exit 1
}

[[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "invalid package name: $name"
current="$repo_root/packages/$name/sources.json"
[ -f "$current" ] || die "unknown package: $name"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "not a release version: $version"

jq -e --arg version "$version" --slurpfile current "$current" '
  type == "object"
  and (keys == ["hashes", "version"])
  and .version == $version
  and (.hashes | type == "object")
  and (.hashes | keys) == ($current[0].hashes | keys)
  and (.hashes | to_entries | all(.value | type == "string" and test("^sha256-[A-Za-z0-9+/]{43}=$")))
' "$file" >/dev/null || die "$file is not a valid sources.json for $name $version"
