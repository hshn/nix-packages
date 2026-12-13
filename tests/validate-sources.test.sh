# Tests for scripts/ci/validate-sources.sh, which guards the sources.json handed between workflow jobs.

GOOD_HASH=sha256-ERERERERERERERERERERERERERERERERERERERERERE=

proposal() {
  jq -n --arg v "${1:-9.9.9}" --arg h "$GOOD_HASH" \
    '{version: $v, hashes: {"aarch64-darwin": $h, "aarch64-linux": $h, "x86_64-linux": $h}}' >"$SANDBOX/proposed.json"
}

validate() {
  UPDATE_STATUS=0
  "$REPO/scripts/ci/validate-sources.sh" "$@" >"$SANDBOX/stdout" 2>"$SANDBOX/stderr" || UPDATE_STATUS=$?
  UPDATE_STDERR="$SANDBOX/stderr"
  cat "$SANDBOX/stderr"
}

test_accepts_a_well_formed_proposal() {
  proposal 9.9.9
  validate codex "$SANDBOX/proposed.json" 9.9.9
  assert_succeeded
}

test_rejects_an_unexpected_version() {
  proposal 9.9.9
  validate codex "$SANDBOX/proposed.json" 9.9.8
  assert_failed
}

test_rejects_a_prerelease_version() {
  proposal 9.9.9-rc.1
  validate codex "$SANDBOX/proposed.json" 9.9.9-rc.1
  assert_failed
}

test_rejects_extra_fields() {
  proposal 9.9.9
  jq '. + {url: "https://example.com/codex.tar.gz"}' "$SANDBOX/proposed.json" >"$SANDBOX/extra.json"
  validate codex "$SANDBOX/extra.json" 9.9.9
  assert_failed
}

test_rejects_a_malformed_hash() {
  proposal 9.9.9
  jq '.hashes["aarch64-linux"] = "sha256-$(touch /tmp/pwned)"' "$SANDBOX/proposed.json" >"$SANDBOX/bad.json"
  validate codex "$SANDBOX/bad.json" 9.9.9
  assert_failed
}

test_rejects_a_missing_system() {
  proposal 9.9.9
  jq 'del(.hashes["x86_64-linux"])' "$SANDBOX/proposed.json" >"$SANDBOX/missing.json"
  validate codex "$SANDBOX/missing.json" 9.9.9
  assert_failed
}

test_rejects_an_added_system() {
  proposal 9.9.9
  jq --arg h "$GOOD_HASH" '.hashes["riscv64-linux"] = $h' "$SANDBOX/proposed.json" >"$SANDBOX/added.json"
  validate codex "$SANDBOX/added.json" 9.9.9
  assert_failed
}

test_rejects_a_package_name_outside_packages() {
  proposal 9.9.9
  validate ../packages/codex "$SANDBOX/proposed.json" 9.9.9
  assert_failed
}
