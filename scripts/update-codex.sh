#!/usr/bin/env bash
# Moves packages/codex/sources.json to the latest stable openai/codex GitHub release.
#
# Trust: each package's SHA-256 must agree between the GitHub asset digest and the release's
# codex-package_SHA256SUMS. Both come from the same release, so the Linux packages are additionally
# checked against their Sigstore signature, which binds them to openai/codex's release workflow for
# that tag. The macOS packages have no Sigstore signature; CI checks their Apple code signature
# (OpenAI's Developer ID) after building.

# shellcheck disable=SC2034 # read by fetch in lib/common.sh
ALLOWED_HOSTS=(api.github.com github.com release-assets.githubusercontent.com objects.githubusercontent.com)
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

NAME=codex
API_LATEST=https://api.github.com/repos/openai/codex/releases/latest
DOWNLOADS=https://github.com/openai/codex/releases/download
SIGNING_IDENTITY_PREFIX=https://github.com/openai/codex/.github/workflows/rust-release.yml@refs/tags
SIGNING_ISSUER=https://token.actions.githubusercontent.com
# Nix system -> release target; mirrors packages/codex/package.nix.
TARGETS=(aarch64-darwin:aarch64-apple-darwin aarch64-linux:aarch64-unknown-linux-musl x86_64-linux:x86_64-unknown-linux-musl)

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Sets LATEST. Results go through globals because errexit does not apply inside $(...), where a
# failed check would be ignored.
read_latest_release() {
  local tag
  fetch "$API_LATEST" "$work/release.json"
  jq -e '.draft == false and .prerelease == false' "$work/release.json" >/dev/null ||
    die "the latest openai/codex release is not a published stable release"
  tag="$(jq -r '.tag_name' "$work/release.json")"
  [[ "$tag" =~ ^rust-v([0-9]+\.[0-9]+\.[0-9]+)$ ]] || die "not a stable release tag: $tag"
  LATEST="${BASH_REMATCH[1]}"
}

# Prints the hex digest of ASSET that GitHub reports and SHA256SUMS confirms.
agreed_digest() {
  local asset="$1" digest listed
  digest="$(jq -r --arg n "$asset" '.assets[] | select(.name == $n) | .digest' "$work/release.json")"
  [[ "$digest" =~ ^sha256:([0-9a-f]{64})$ ]] || die "release has no SHA-256 digest for $asset"
  digest="${BASH_REMATCH[1]}"
  listed="$(awk -v n="$asset" '$2 == n { print $1 }' "$work/SHA256SUMS")"
  [ "$listed" = "$digest" ] || die "codex-package_SHA256SUMS disagrees with the asset digest of $asset"
  printf '%s\n' "$digest"
}

verify_sigstore() {
  local asset="$1" digest="$2" tag="$3"
  fetch "$DOWNLOADS/$tag/$asset" "$work/$asset"
  fetch "$DOWNLOADS/$tag/$asset.sigstore" "$work/$asset.sigstore"
  [ "$(sha256_file "$work/$asset")" = "$digest" ] || die "downloaded $asset does not match its digest"
  cosign verify-blob --bundle "$work/$asset.sigstore" \
    --certificate-identity "$SIGNING_IDENTITY_PREFIX/$tag" \
    --certificate-oidc-issuer "$SIGNING_ISSUER" \
    "$work/$asset" >&2 || die "Sigstore verification failed for $asset"
}

# Sets HASHES to {"<nix system>": "sha256-..."}; with "sigstore" as $2, Linux packages are verified too.
collect_published_hashes() {
  local mode="$2" tag="rust-v$1" entry system asset digest sri
  HASHES='{}'
  fetch "$DOWNLOADS/$tag/codex-package_SHA256SUMS" "$work/SHA256SUMS"
  for entry in "${TARGETS[@]}"; do
    system="${entry%%:*}"
    asset="codex-package-${entry#*:}.tar.gz"
    digest="$(agreed_digest "$asset")"
    if [ "$mode" = sigstore ] && [[ "$system" == *-linux ]]; then
      verify_sigstore "$asset" "$digest" "$tag"
    fi
    sri="$(hex_to_sri "$digest")"
    HASHES="$(jq -c --arg s "$system" --arg h "$sri" '. + {($s): $h}' <<<"$HASHES")"
  done
}

current="$(current_version "$NAME")"
read_latest_release
latest="$LATEST"
comparison="$(version_cmp "$latest" "$current")"

case "$comparison" in
  lt)
    warn "$NAME: the latest release is $latest, older than the pinned $current; keeping $current"
    emit status current
    ;;
  eq)
    collect_published_hashes "$latest" digests-only
    require_unchanged_hashes "$NAME" "$current" "$HASHES"
    emit status current
    ;;
  gt)
    collect_published_hashes "$latest" sigstore
    write_sources "$NAME" "$latest" "$HASHES"
    emit status updated
    emit old_version "$current"
    emit new_version "$latest"
    emit release_url "https://github.com/openai/codex/releases/tag/rust-v$latest"
    emit verification "asset digests match codex-package_SHA256SUMS; Linux packages verified with Sigstore (signer $SIGNING_IDENTITY_PREFIX/rust-v$latest); macOS code signature is checked by the check workflow"
    ;;
esac
