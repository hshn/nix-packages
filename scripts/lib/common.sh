# shellcheck shell=bash
# Shared helpers for scripts/update-*.sh. Source after setting ALLOWED_HOSTS.
#
# An update script exits 0 when the package is updated or already current, and non-zero when
# anything is off; sources.json is written only after every check has passed.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RELEASE_VERSION_PATTERN='^[0-9]+\.[0-9]+\.[0-9]+$'
SHA256_HEX_PATTERN='^[0-9a-f]{64}$'

die() {
  echo "error: $*" >&2
  exit 1
}

warn() {
  echo "::warning::$*" >&2
}

# emit KEY VALUE: hand a result to the workflow (GITHUB_OUTPUT), or print it when run by hand.
emit() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"
  else
    printf '%s=%s\n' "$1" "$2"
  fi
}

host_of() {
  [[ "$1" =~ ^https://([A-Za-z0-9.-]+)(/|$) ]] || return 1
  printf '%s\n' "${BASH_REMATCH[1]}"
}

require_allowed_url() {
  local host allowed
  host="$(host_of "$1")" || die "refusing non-https URL: $1"
  for allowed in "${ALLOWED_HOSTS[@]}"; do
    [ "$host" = "$allowed" ] && return 0
  done
  die "refusing URL outside the official distribution hosts ($host): $1"
}

# fetch URL OUT: download over https from an allowed host; the final URL after redirects is checked too.
fetch() {
  local url="$1" out="$2" effective
  local -a auth=()
  require_allowed_url "$url"
  # The token raises GitHub's API rate limit; curl drops it on redirects to other hosts.
  if [[ "$url" == https://api.github.com/* && -n "${GITHUB_TOKEN:-}" ]]; then
    auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  fi
  effective="$(curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL --retry 3 --max-redirs 5 \
    ${auth[@]+"${auth[@]}"} -o "$out" -w '%{url_effective}' "$url")" || die "download failed: $url"
  require_allowed_url "$effective"
}

require_release_version() {
  [[ "$1" =~ $RELEASE_VERSION_PATTERN ]] || die "not a release version (X.Y.Z): $1"
}

# version_cmp A B: prints lt, eq or gt.
version_cmp() {
  local a="$1" b="$2" i
  local -a pa pb
  require_release_version "$a"
  require_release_version "$b"
  IFS=. read -r -a pa <<<"$a"
  IFS=. read -r -a pb <<<"$b"
  for i in 0 1 2; do
    if ((10#${pa[i]} < 10#${pb[i]})); then echo lt; return; fi
    if ((10#${pa[i]} > 10#${pb[i]})); then echo gt; return; fi
  done
  echo eq
}

sha256_file() {
  if command -v sha256sum >/dev/null; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# hex_to_sri HEX: the same SHA-256 digest in the SRI form Nix uses.
hex_to_sri() {
  [[ "$1" =~ $SHA256_HEX_PATTERN ]] || die "not a SHA-256 digest: $1"
  printf 'sha256-%s\n' "$(printf "$(sed 's/../\\x&/g' <<<"$1")" | base64)"
}

sources_file() {
  printf '%s/packages/%s/sources.json\n' "$REPO_ROOT" "$1"
}

current_version() {
  local version
  version="$(jq -er '.version' "$(sources_file "$1")")" || die "cannot read the version of $1"
  require_release_version "$version"
  printf '%s\n' "$version"
}

current_hash() {
  jq -er --arg system "$2" '.hashes[$system]' "$(sources_file "$1")"
}

# write_sources NAME VERSION HASHES_JSON: replace sources.json in one step.
write_sources() {
  local file tmp
  file="$(sources_file "$1")"
  tmp="$(mktemp "$file.XXXXXX")"
  jq -n --arg version "$2" --argjson hashes "$3" \
    '{version: $version, hashes: ($hashes | to_entries | sort_by(.key) | from_entries)}' >"$tmp"
  mv "$tmp" "$file"
}

# require_unchanged_hashes NAME VERSION HASHES_JSON: when upstream still serves the version we pin,
# its files must be the ones we pinned; a silent change is treated as an incident, never accepted.
require_unchanged_hashes() {
  local name="$1" hashes="$3" system pinned published
  for system in $(jq -r 'keys[]' <<<"$hashes"); do
    pinned="$(current_hash "$name" "$system")" || die "$name has no pinned hash for $system"
    published="$(jq -r --arg s "$system" '.[$s]' <<<"$hashes")"
    [ "$pinned" = "$published" ] ||
      die "$name $2 for $system changed upstream without a new version: pinned $pinned, published $published"
  done
}
