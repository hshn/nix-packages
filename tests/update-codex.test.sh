# Tests for scripts/update-codex.sh against a fake GitHub API and release downloads.

API_LATEST=https://api.github.com/repos/openai/codex/releases/latest
DOWNLOADS=https://github.com/openai/codex/releases/download
IDENTITY_PREFIX=https://github.com/openai/codex/.github/workflows/rust-release.yml@refs/tags

# publish VERSION [TAG] [PRERELEASE]: serve a release whose three packages are small generated files.
publish() {
  local version="$1" tag="${2:-rust-v$1}" prerelease="${3:-false}" target dir
  dir="$SANDBOX/release-$tag"
  mkdir -p "$dir"
  for target in aarch64-apple-darwin aarch64-unknown-linux-musl x86_64-unknown-linux-musl; do
    printf 'codex %s for %s\n' "$version" "$target" >"$dir/codex-package-$target.tar.gz"
    printf 'bundle\n' >"$dir/codex-package-$target.tar.gz.sigstore"
  done
  (cd "$dir" && shasum -a 256 codex-package-*.tar.gz >codex-package_SHA256SUMS)
  sed -e "s/@TAG@/$tag/g" -e "s/@VERSION@/$version/g" -e "s/@PRERELEASE@/$prerelease/" \
    -e "s/@DIGEST_AARCH64_DARWIN@/$(digest_of "$dir" aarch64-apple-darwin)/" \
    -e "s/@DIGEST_AARCH64_LINUX@/$(digest_of "$dir" aarch64-unknown-linux-musl)/" \
    -e "s/@DIGEST_X86_64_LINUX@/$(digest_of "$dir" x86_64-unknown-linux-musl)/" \
    "$TESTS_DIR/fixtures/codex/release.json" >"$dir/release.json"
  serve "$API_LATEST" "$dir/release.json"
  for file in "$dir"/codex-package*; do
    serve "$DOWNLOADS/$tag/$(basename "$file")" "$file"
  done
}

digest_of() {
  shasum -a 256 "$1/codex-package-$2.tar.gz" | cut -d' ' -f1
}

sri_of() {
  printf 'sha256-%s' "$(openssl dgst -sha256 -binary "$SANDBOX/release-rust-v$1/codex-package-$2.tar.gz" | base64)"
}

current_is() {
  write_sources codex "$1" "aarch64-darwin=$2" "aarch64-linux=$3" "x86_64-linux=$4"
}

OLD=sha256-ERERERERERERERERERERERERERERERERERERERERERE=

test_new_release_rewrites_version_and_hashes() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0

  run_update codex

  assert_succeeded
  assert_eq updated "$(output_value status)"
  assert_eq 0.177.4 "$(output_value old_version)"
  assert_eq 0.178.0 "$(output_value new_version)"
  assert_eq https://github.com/openai/codex/releases/tag/rust-v0.178.0 "$(output_value release_url)"
  assert_eq "packages/codex/sources.json" "$(changed_files)"
  assert_eq "$(jq -n --arg a "$(sri_of 0.178.0 aarch64-apple-darwin)" \
    --arg b "$(sri_of 0.178.0 aarch64-unknown-linux-musl)" --arg c "$(sri_of 0.178.0 x86_64-unknown-linux-musl)" \
    '{version: "0.178.0", hashes: {"aarch64-darwin": $a, "aarch64-linux": $b, "x86_64-linux": $c}}')" \
    "$(cat "$REPO/packages/codex/sources.json")"
}

test_linux_packages_must_be_signed_by_the_release_workflow() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0

  run_update codex

  for target in aarch64-unknown-linux-musl x86_64-unknown-linux-musl; do
    grep -F "cosign verify-blob" "$FAKE_LOG" | grep -F "codex-package-$target.tar.gz.sigstore" |
      grep -F -- "--certificate-identity $IDENTITY_PREFIX/rust-v0.178.0" |
      grep -qF -- "--certificate-oidc-issuer https://token.actions.githubusercontent.com" ||
      fail "codex-package-$target.tar.gz was not verified against the release workflow identity"
  done
  output_value verification | grep -qF "Sigstore" || fail "verification result does not mention Sigstore"
}

test_invalid_sigstore_signature_fails() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0
  serve_text "$DOWNLOADS/rust-v0.178.0/codex-package-x86_64-unknown-linux-musl.tar.gz.sigstore" invalid

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "Sigstore verification failed"
}

test_current_release_changes_nothing() {
  publish 0.177.4
  current_is 0.177.4 "$(sri_of 0.177.4 aarch64-apple-darwin)" \
    "$(sri_of 0.177.4 aarch64-unknown-linux-musl)" "$(sri_of 0.177.4 x86_64-unknown-linux-musl)"

  run_update codex

  assert_succeeded
  assert_eq current "$(output_value status)"
  assert_nothing_changed
}

test_changed_package_for_the_same_version_fails() {
  publish 0.177.4
  current_is 0.177.4 "$(sri_of 0.177.4 aarch64-apple-darwin)" "$OLD" "$(sri_of 0.177.4 x86_64-unknown-linux-musl)"

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "aarch64-linux"
}

test_older_latest_is_not_a_downgrade() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.176.0

  run_update codex

  assert_succeeded
  assert_eq current "$(output_value status)"
  assert_nothing_changed
  assert_stderr_contains "::warning::"
}

test_release_marked_prerelease_is_not_taken() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0 rust-v0.178.0 true

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "not a published stable release"
}

test_alpha_tag_is_not_taken() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0-alpha.1 rust-v0.178.0-alpha.1

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "not a stable release tag"
}

test_missing_package_asset_fails() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0
  jq 'del(.assets[] | select(.name == "codex-package-aarch64-apple-darwin.tar.gz"))' \
    "$SANDBOX/release-rust-v0.178.0/release.json" >"$SANDBOX/release.json"
  serve "$API_LATEST" "$SANDBOX/release.json"

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "codex-package-aarch64-apple-darwin.tar.gz"
}

test_checksum_file_disagreeing_with_the_asset_digest_fails() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0
  sed "s/^[0-9a-f]*\(  codex-package-aarch64-apple-darwin\)/$(printf '0%.0s' {1..64})\1/" \
    "$SANDBOX/release-rust-v0.178.0/codex-package_SHA256SUMS" >"$SANDBOX/sums"
  serve "$DOWNLOADS/rust-v0.178.0/codex-package_SHA256SUMS" "$SANDBOX/sums"

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "codex-package-aarch64-apple-darwin.tar.gz"
}

test_downloaded_package_not_matching_its_digest_fails() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0
  serve_text "$DOWNLOADS/rust-v0.178.0/codex-package-aarch64-unknown-linux-musl.tar.gz" "something else"

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "codex-package-aarch64-unknown-linux-musl.tar.gz"
}

test_error_page_instead_of_release_metadata_fails() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  serve_text "$API_LATEST" "<html>rate limited</html>"

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "not a published stable release"
}

test_redirect_away_from_github_fails() {
  current_is 0.177.4 "$OLD" "$OLD" "$OLD"
  publish 0.178.0
  redirect "$DOWNLOADS/rust-v0.178.0/codex-package-x86_64-unknown-linux-musl.tar.gz" \
    "https://mirror.example.com/codex-package-x86_64-unknown-linux-musl.tar.gz"
  serve "https://mirror.example.com/codex-package-x86_64-unknown-linux-musl.tar.gz" \
    "$SANDBOX/release-rust-v0.178.0/codex-package-x86_64-unknown-linux-musl.tar.gz"

  run_update codex

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "mirror.example.com"
}
