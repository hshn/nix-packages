#!/usr/bin/env bash
# Moves packages/claude-code/sources.json to Anthropic's `latest` native release.
#
# Trust: the release manifest must carry a valid detached GPG signature from Anthropic's release key
# (packages/claude-code/signing-key.asc, fingerprint pinned below, as published at
# https://code.claude.com/docs/en/setup#binary-integrity-and-code-signing). The pinned hashes are the
# manifest's checksums, so every binary Nix downloads is covered by that signature.

# shellcheck disable=SC2034 # read by fetch in lib/common.sh
ALLOWED_HOSTS=(downloads.claude.ai)
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

NAME=claude-code
RELEASES=https://downloads.claude.ai/claude-code-releases
SIGNING_KEY_FINGERPRINT=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
# Nix system -> platform key in the release manifest; mirrors packages/claude-code/package.nix.
PLATFORMS=(aarch64-darwin:darwin-arm64 aarch64-linux:linux-arm64 x86_64-linux:linux-x64)

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

verify_manifest_signature() {
  local status
  gpg --batch --quiet --dearmor <"$REPO_ROOT/packages/$NAME/signing-key.asc" >"$work/keyring.gpg" ||
    die "cannot read the release signing key"
  status="$(gpgv --status-fd 1 --keyring "$work/keyring.gpg" "$work/manifest.json.sig" "$work/manifest.json" 2>/dev/null)" ||
    die "manifest.json signature is not valid for the pinned release key"
  # VALIDSIG ends with the fingerprint of the primary key that made the signature.
  grep -Eq "^\[GNUPG:\] VALIDSIG .* ${SIGNING_KEY_FINGERPRINT}\$" <<<"$status" ||
    die "manifest.json was not signed by the key with fingerprint $SIGNING_KEY_FINGERPRINT"
}

# Sets HASHES to {"<nix system>": "sha256-..."} from the verified manifest. Results go through a
# global because errexit does not apply inside $(...), where a failed check would be ignored.
collect_published_hashes() {
  local entry system key binary checksum sri
  HASHES='{}'
  for entry in "${PLATFORMS[@]}"; do
    system="${entry%%:*}"
    key="${entry#*:}"
    binary="$(jq -r --arg k "$key" '.platforms[$k].binary // empty' "$work/manifest.json")"
    checksum="$(jq -r --arg k "$key" '.platforms[$k].checksum // empty' "$work/manifest.json")"
    [ "$binary" = claude ] || die "manifest.json has no claude binary for $key"
    sri="$(hex_to_sri "$checksum")"
    HASHES="$(jq -c --arg s "$system" --arg h "$sri" '. + {($s): $h}' <<<"$HASHES")"
  done
}

current="$(current_version "$NAME")"

fetch "$RELEASES/latest" "$work/latest"
latest="$(tr -d '[:space:]' <"$work/latest")"
require_release_version "$latest"

comparison="$(version_cmp "$latest" "$current")"
if [ "$comparison" = lt ]; then
  warn "$NAME: the latest channel points at $latest, older than the pinned $current; keeping $current"
  emit status current
  exit 0
fi

fetch "$RELEASES/$latest/manifest.json" "$work/manifest.json"
fetch "$RELEASES/$latest/manifest.json.sig" "$work/manifest.json.sig"
verify_manifest_signature
[ "$(jq -r '.version' "$work/manifest.json")" = "$latest" ] ||
  die "signed manifest.json is for another version than $latest"
collect_published_hashes

if [ "$comparison" = eq ]; then
  require_unchanged_hashes "$NAME" "$current" "$HASHES"
  emit status current
  exit 0
fi

write_sources "$NAME" "$latest" "$HASHES"
emit status updated
emit old_version "$current"
emit new_version "$latest"
emit release_url "https://github.com/anthropics/claude-code/blob/main/CHANGELOG.md"
emit verification "manifest.json GPG signature verified with Anthropic's release key $SIGNING_KEY_FINGERPRINT; pinned hashes are the manifest checksums"
