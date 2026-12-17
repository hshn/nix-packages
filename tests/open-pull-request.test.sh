# Tests for scripts/ci/open-pull-request.sh against a fake GitHub CLI.

# open_pull_request [OLD NEW]: propose updating codex from OLD to NEW.
open_pull_request() {
  local old="${1:-0.177.4}" new="${2:-0.178.0}"
  jq --arg v "$new" '.version = $v' "$REPO/packages/codex/sources.json" >"$SANDBOX/proposed.json"
  UPDATE_STATUS=0
  UPDATE_STDERR="$SANDBOX/stderr"
  GITHUB_REPOSITORY=owner/repo GITHUB_SHA=0123456789abcdef0123456789abcdef01234567 \
    PACKAGE=codex PROPOSED="$SANDBOX/proposed.json" OLD_VERSION="$old" NEW_VERSION="$new" \
    RELEASE_URL=https://github.com/openai/codex/releases/tag/rust-v0.178.0 \
    VERIFICATION="asset digests match" RUN_URL=https://github.com/owner/repo/actions/runs/1 \
    "$REPO/scripts/ci/open-pull-request.sh" >"$SANDBOX/stdout" 2>"$UPDATE_STDERR" || UPDATE_STATUS=$?
  cat "$SANDBOX/stdout" "$UPDATE_STDERR" "$FAKE_LOG"
}

calls() {
  grep -F "gh $1" "$FAKE_LOG" || true
}

test_existing_pull_request_for_the_version_is_not_duplicated() {
  mkdir -p "$FIXTURES/gh"
  echo '[{"number": 7, "state": "OPEN", "isCrossRepository": false}]' >"$FIXTURES/gh/pr-list.json"

  open_pull_request

  assert_succeeded
  assert_eq "" "$(calls "pr create")" "a second pull request was created"
  assert_eq "" "$(calls "api --method PUT")" "the branch was changed"
}

test_closed_pull_request_for_the_version_is_not_reopened() {
  mkdir -p "$FIXTURES/gh"
  echo '[{"number": 7, "state": "CLOSED", "isCrossRepository": false}]' >"$FIXTURES/gh/pr-list.json"

  open_pull_request

  assert_succeeded
  assert_eq "" "$(calls "pr create")" "a pull request was created for a rejected version"
}

test_new_version_gets_a_branch_with_only_its_sources_file() {
  open_pull_request

  assert_succeeded
  calls "api --method POST repos/owner/repo/git/refs" | grep -qF "ref=refs/heads/update/codex-0.178.0" ||
    fail "branch update/codex-0.178.0 was not created"
  assert_eq 1 "$(calls "api --method PUT" | wc -l | tr -d ' ')" "expected exactly one file write"
  calls "api --method PUT" | grep -qF "repos/owner/repo/contents/packages/codex/sources.json" ||
    fail "the write did not target packages/codex/sources.json"
}

test_pull_request_describes_the_update() {
  open_pull_request

  calls "pr create" | grep -qF -- "--head update/codex-0.178.0" || fail "pull request not opened from the update branch"
  for expected in "0.177.4" "0.178.0" "rust-v0.178.0" "aarch64-darwin" "asset digests match" "actions/runs/1"; do
    grep -qF "$expected" "$FIXTURES/gh/pr-body.md" || fail "pull request body does not mention $expected"
  done
}

test_pull_request_from_a_fork_does_not_block_the_update() {
  mkdir -p "$FIXTURES/gh"
  echo '[{"number": 7, "state": "CLOSED", "isCrossRepository": true}]' >"$FIXTURES/gh/pr-list.json"

  open_pull_request

  assert_succeeded
  calls "pr create" | grep -qF -- "--head update/codex-0.178.0" || fail "a fork's pull request blocked the update"
}

test_branch_starts_from_the_current_main_whatever_ref_ran_the_workflow() {
  open_pull_request

  calls "api --method POST repos/owner/repo/git/refs" | grep -qF "sha=1111111111111111111111111111111111111111" ||
    fail "update branch was not created from main"
}

assert_titled() {
  calls "pr create" | grep -qF -- "--title $1 --body-file" || fail "pull request is not titled [$1]"
}

test_patch_update_is_titled_as_a_fix() {
  open_pull_request 0.177.4 0.177.5

  assert_titled "fix(codex): update to 0.177.5"
}

test_minor_update_is_titled_as_a_feature() {
  open_pull_request 0.177.4 0.178.0

  assert_titled "feat(codex): update to 0.178.0"
}

test_major_update_is_titled_as_breaking() {
  open_pull_request 0.177.4 1.0.0

  assert_titled "feat(codex)!: update to 1.0.0"
}

assert_merges_itself() {
  calls "pr merge" | grep -qF -- "pr merge update/codex-$1 --repo owner/repo --auto --squash" ||
    fail "auto-merge was not enabled for $1"
}

test_patch_update_merges_itself_after_the_checks() {
  open_pull_request 0.177.4 0.177.5

  assert_succeeded
  assert_merges_itself 0.177.5
}

test_minor_update_merges_itself_after_the_checks() {
  open_pull_request 0.177.4 0.178.0

  assert_succeeded
  assert_merges_itself 0.178.0
}

test_rerun_after_failing_to_set_up_the_merge_sets_it_up() {
  mkdir -p "$FIXTURES/gh"
  echo '[{"number": 7, "state": "OPEN", "isCrossRepository": false}]' >"$FIXTURES/gh/pr-list.json"

  open_pull_request 0.177.4 0.177.5

  assert_succeeded
  assert_merges_itself 0.177.5
}

test_major_update_waits_for_a_person_to_merge() {
  open_pull_request 0.177.4 1.0.0

  assert_succeeded
  assert_eq "" "$(calls "pr merge")" "a major update was set to merge by itself"
}
