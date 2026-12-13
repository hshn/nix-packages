#!/usr/bin/env bash
# Runs every test_* function in tests/*.test.sh, each in its own subshell and scratch directory.
# Usage: tests/run.sh [file-pattern]
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
export TESTS_DIR
pattern="${1:-*}"
passed=0
failed=0

for file in "$TESTS_DIR"/$pattern.test.sh; do
  tests=$(bash -c 'source "$1"; declare -F' _ "$file" | awk '$3 ~ /^test_/ { print $3 }')
  for name in $tests; do
    log="$(mktemp)"
    # Not inside `if`: bash ignores errexit in a subshell that is part of a condition.
    (
      set -euo pipefail
      source "$TESTS_DIR/lib.sh"
      # shellcheck disable=SC1090 # every tests/*.test.sh in turn
      source "$file"
      setup_sandbox
      trap teardown_sandbox EXIT
      "$name"
    ) >"$log" 2>&1
    status=$?
    if [ "$status" -eq 0 ]; then
      passed=$((passed + 1))
      echo "ok   $(basename "$file" .test.sh)::$name"
    else
      failed=$((failed + 1))
      echo "FAIL $(basename "$file" .test.sh)::$name"
      sed 's/^/     | /' "$log"
    fi
    rm -f "$log"
  done
done

echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
