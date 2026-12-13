# Tests for scripts/update-claude-code.sh against a fake downloads.claude.ai.

RELEASES=https://downloads.claude.ai/claude-code-releases
HEX_A=1111111111111111111111111111111111111111111111111111111111111111
HEX_B=2222222222222222222222222222222222222222222222222222222222222222
HEX_C=3333333333333333333333333333333333333333333333333333333333333333
HEX_D=4444444444444444444444444444444444444444444444444444444444444444
SRI_A=sha256-ERERERERERERERERERERERERERERERERERERERERERE=
SRI_B=sha256-IiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiIiI=
SRI_C=sha256-MzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzMzM=
SRI_D=sha256-REREREREREREREREREREREREREREREREREREREREREQ=

# Replaces Anthropic's key with a throwaway signing key, pinned the same way the real one is.
use_test_signing_key() {
  export GNUPGHOME="$SANDBOX/gnupg"
  mkdir -m 700 -p "$GNUPGHOME"
  gpg --batch --quiet --passphrase '' --quick-gen-key 'Test Release Signing <test@example.com>' ed25519 sign never 2>/dev/null
  TEST_FPR="$(gpg --batch --with-colons --list-keys | awk -F: '$1 == "fpr" { print $10; exit }')"
  gpg --batch --armor --export "$TEST_FPR" >"$REPO/packages/claude-code/signing-key.asc"
  pin_fingerprint "$TEST_FPR"
}

pin_fingerprint() {
  sed -i.bak "s/^SIGNING_KEY_FINGERPRINT=.*/SIGNING_KEY_FINGERPRINT=$1/" "$REPO/scripts/update-claude-code.sh"
  rm -f "$REPO/scripts/update-claude-code.sh.bak"
  commit_baseline
}

# publish VERSION DARWIN_ARM64 LINUX_ARM64 LINUX_X64: serve a signed manifest for VERSION as latest.
publish() {
  local manifest="$SANDBOX/manifest-$1.json"
  sed -e "s/@VERSION@/$1/" -e "s/@DARWIN_ARM64@/$2/" -e "s/@LINUX_ARM64@/$3/" -e "s/@LINUX_X64@/$4/" \
    "$TESTS_DIR/fixtures/claude-code/manifest.json" >"$manifest"
  gpg --batch --quiet --detach-sign --output "$manifest.sig" "$manifest"
  serve "$RELEASES/$1/manifest.json" "$manifest"
  serve "$RELEASES/$1/manifest.json.sig" "$manifest.sig"
  serve_text "$RELEASES/latest" "$1"
}

current_is() {
  write_sources claude-code "$1" "aarch64-darwin=$2" "aarch64-linux=$3" "x86_64-linux=$4"
}

test_new_release_rewrites_version_and_hashes() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "$HEX_C" "$HEX_D"

  run_update claude-code

  assert_succeeded
  assert_eq updated "$(output_value status)"
  assert_eq 2.1.346 "$(output_value old_version)"
  assert_eq 2.1.347 "$(output_value new_version)"
  assert_eq "packages/claude-code/sources.json" "$(changed_files)"
  assert_eq "$(jq -n --arg b "$SRI_B" --arg c "$SRI_C" --arg d "$SRI_D" \
    '{version: "2.1.347", hashes: {"aarch64-darwin": $b, "aarch64-linux": $c, "x86_64-linux": $d}}')" \
    "$(cat "$REPO/packages/claude-code/sources.json")"
}

test_reports_signature_verification_for_the_pull_request() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "$HEX_C" "$HEX_D"

  run_update claude-code

  output_value verification | grep -qF "$TEST_FPR" || fail "verification does not name the signing key"
}

test_current_release_changes_nothing() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_B" "$SRI_C" "$SRI_D"
  publish 2.1.346 "$HEX_B" "$HEX_C" "$HEX_D"

  run_update claude-code

  assert_succeeded
  assert_eq current "$(output_value status)"
  assert_nothing_changed
}

test_older_latest_is_not_a_downgrade() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.300 "$HEX_B" "$HEX_C" "$HEX_D"

  run_update claude-code

  assert_succeeded
  assert_eq current "$(output_value status)"
  assert_nothing_changed
  assert_stderr_contains "::warning::"
}

test_changed_checksum_for_the_same_version_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_B" "$SRI_C" "$SRI_D"
  publish 2.1.346 "$HEX_B" "$HEX_A" "$HEX_D"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "aarch64-linux"
}

test_tampered_manifest_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "$HEX_C" "$HEX_D"
  sed "s/$HEX_D/$HEX_A/" "$SANDBOX/manifest-2.1.347.json" >"$SANDBOX/tampered.json"
  serve "$RELEASES/2.1.347/manifest.json" "$SANDBOX/tampered.json"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "signature is not valid"
}

test_key_file_not_matching_the_pinned_fingerprint_fails() {
  use_test_signing_key
  pin_fingerprint 31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "$HEX_C" "$HEX_D"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "was not signed by the key with fingerprint"
}

test_missing_signature_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "$HEX_C" "$HEX_D"
  rm "$FIXTURES/downloads.claude.ai/claude-code-releases/2.1.347/manifest.json.sig"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "manifest.json.sig"
}

test_missing_platform_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  sed '/"linux-arm64":/d' "$TESTS_DIR/fixtures/claude-code/manifest.json" >"$SANDBOX/template.json"
  sed -e "s/@VERSION@/2.1.347/" -e "s/@DARWIN_ARM64@/$HEX_B/" -e "s/@LINUX_X64@/$HEX_D/" "$SANDBOX/template.json" >"$SANDBOX/m.json"
  gpg --batch --quiet --detach-sign --output "$SANDBOX/m.json.sig" "$SANDBOX/m.json"
  serve "$RELEASES/2.1.347/manifest.json" "$SANDBOX/m.json"
  serve "$RELEASES/2.1.347/manifest.json.sig" "$SANDBOX/m.json.sig"
  serve_text "$RELEASES/latest" 2.1.347

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "linux-arm64"
}

test_manifest_for_another_version_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "$HEX_C" "$HEX_D"
  # An old, validly signed manifest served under the new version's path.
  publish 2.1.345 "$HEX_B" "$HEX_C" "$HEX_D"
  serve "$RELEASES/2.1.347/manifest.json" "$SANDBOX/manifest-2.1.345.json"
  serve "$RELEASES/2.1.347/manifest.json.sig" "$SANDBOX/manifest-2.1.345.json.sig"
  serve_text "$RELEASES/latest" 2.1.347

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "for another version"
}

test_error_page_instead_of_a_version_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  serve_text "$RELEASES/latest" "<html><body>Service Unavailable</body></html>"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "not a release version"
}

test_prerelease_version_is_not_taken() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.2.0-beta.1 "$HEX_B" "$HEX_C" "$HEX_D"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "not a release version"
}

test_unreachable_release_server_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "download failed"
}

test_redirect_away_from_the_release_server_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "$HEX_C" "$HEX_D"
  redirect "$RELEASES/2.1.347/manifest.json" "https://downloads.example.com/manifest.json"
  serve "https://downloads.example.com/manifest.json" "$SANDBOX/manifest-2.1.347.json"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "downloads.example.com"
}

test_malformed_checksum_fails() {
  use_test_signing_key
  current_is 2.1.346 "$SRI_A" "$SRI_A" "$SRI_A"
  publish 2.1.347 "$HEX_B" "not-a-sha256-digest" "$HEX_D"

  run_update claude-code

  assert_failed
  assert_nothing_changed
  assert_stderr_contains "not a SHA-256 digest"
}
