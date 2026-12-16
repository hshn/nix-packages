# Tests for scripts/check-packages.sh: the required checks must not pass without checking a package.

# check_packages LISTING: run the script with a fake nix whose package listing runs LISTING.
check_packages() {
  mkdir -p "$SANDBOX/bin"
  cat >"$SANDBOX/bin/nix" <<NIX
#!/usr/bin/env bash
case "\$*" in
  *currentSystem*) printf x86_64-linux ;;
  *attrNames*) $1 ;;
  *) echo "unexpected: nix \$*" >&2; exit 1 ;;
esac
NIX
  chmod +x "$SANDBOX/bin/nix"
  UPDATE_STATUS=0
  PATH="$SANDBOX/bin:$PATH" "$REPO/scripts/check-packages.sh" || UPDATE_STATUS=$?
}

test_failure_to_list_the_packages_fails_the_check() {
  check_packages "exit 1"

  assert_failed
}

test_no_packages_for_the_system_fails_the_check() {
  check_packages "echo '[]'"

  assert_failed
}
