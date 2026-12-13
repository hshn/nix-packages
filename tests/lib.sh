# shellcheck shell=bash
# Shared helpers for tests/*.test.sh. Sourced by tests/run.sh inside a per-test subshell.

REPO_ROOT="$(cd "$TESTS_DIR/.." && pwd)"

# A scratch copy of the repository and a fake network: the update scripts run against these.
setup_sandbox() {
  SANDBOX="$(mktemp -d)"
  REPO="$SANDBOX/repo"
  FIXTURES="$SANDBOX/fixtures"
  FAKE_LOG="$SANDBOX/requests.log"
  GITHUB_OUTPUT="$SANDBOX/github-output"
  mkdir -p "$REPO" "$FIXTURES"
  : >"$FAKE_LOG"
  : >"$GITHUB_OUTPUT"
  cp -R "$REPO_ROOT/scripts" "$REPO_ROOT/packages" "$REPO/"
  commit_baseline
  export FIXTURES FAKE_LOG GITHUB_OUTPUT
  export PATH="$TESTS_DIR/fakes:$PATH"
  unset GITHUB_TOKEN
}

teardown_sandbox() {
  if [ -n "${GNUPGHOME:-}" ]; then gpgconf --kill all >/dev/null 2>&1 || true; fi
  rm -rf "$SANDBOX"
}

# Records the sandbox repository's current state; changed_files reports changes since then.
commit_baseline() {
  if [ ! -d "$REPO/.git" ]; then git -C "$REPO" init -q; fi
  git -C "$REPO" add -A
  git -C "$REPO" -c user.name=test -c user.email=test@example.com commit -q --allow-empty -m baseline
}

changed_files() {
  git -C "$REPO" status --porcelain | awk '{ print $2 }'
}

# serve URL FILE / serve_text URL TEXT: make the fake curl answer URL with that content.
serve() {
  local target="$FIXTURES/${1#https://}"
  mkdir -p "$(dirname "$target")"
  cp "$2" "$target"
}

serve_text() {
  local target="$FIXTURES/${1#https://}"
  mkdir -p "$(dirname "$target")"
  printf '%s\n' "$2" >"$target"
}

# redirect URL TARGET_URL: the fake curl follows URL to TARGET_URL.
redirect() {
  local target="$FIXTURES/${1#https://}.redirect"
  mkdir -p "$(dirname "$target")"
  printf '%s' "$2" >"$target"
}

# write_sources NAME VERSION SYSTEM=HASH...: set a package's sources.json and commit it as the baseline.
write_sources() {
  local name="$1" version="$2" hashes='{}' pair
  shift 2
  for pair in "$@"; do
    hashes=$(jq -c --arg k "${pair%%=*}" --arg v "${pair#*=}" '. + {($k): $v}' <<<"$hashes")
  done
  jq -n --arg v "$version" --argjson h "$hashes" '{version: $v, hashes: $h}' >"$REPO/packages/$name/sources.json"
  commit_baseline
}

# run_update NAME: run the package's update script; sets UPDATE_STATUS, UPDATE_STDOUT, UPDATE_STDERR.
run_update() {
  UPDATE_STDOUT="$SANDBOX/stdout"
  UPDATE_STDERR="$SANDBOX/stderr"
  UPDATE_STATUS=0
  "$REPO/scripts/update-$1.sh" >"$UPDATE_STDOUT" 2>"$UPDATE_STDERR" || UPDATE_STATUS=$?
  echo "--- stdout"; cat "$UPDATE_STDOUT"
  echo "--- stderr"; cat "$UPDATE_STDERR"
  echo "--- outputs"; cat "$GITHUB_OUTPUT"
}

output_value() {
  sed -n "s/^$1=//p" "$GITHUB_OUTPUT" | tail -n 1
}

fail() {
  echo "assertion failed: $*" >&2
  exit 1
}

assert_eq() {
  [ "$1" = "$2" ] || fail "${3:-values differ}: expected [$1], got [$2]"
}

assert_succeeded() {
  [ "$UPDATE_STATUS" -eq 0 ] || fail "update exited with $UPDATE_STATUS"
}

assert_failed() {
  [ "$UPDATE_STATUS" -ne 0 ] || fail "update was expected to fail but exited 0"
}

assert_nothing_changed() {
  assert_eq "" "$(changed_files)" "repository files changed"
}

assert_stderr_contains() {
  grep -qF -- "$1" "$UPDATE_STDERR" || fail "stderr does not mention [$1]"
}
