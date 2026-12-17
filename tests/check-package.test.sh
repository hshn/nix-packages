# Tests for the macOS code signature check in scripts/check-package.sh, against fake macOS tools.

# fake NAME: install a command that reads its script from stdin.
fake() {
  mkdir -p "$SANDBOX/bin"
  { echo '#!/usr/bin/env bash'; cat; } >"$SANDBOX/bin/$1"
  chmod +x "$SANDBOX/bin/$1"
}

# executable PATH CONTENT: put an executable file into the built package.
executable() {
  mkdir -p "$(dirname "$SANDBOX/out/$1")"
  printf '%s\n' "$2" >"$SANDBOX/out/$1"
  chmod +x "$SANDBOX/out/$1"
}

# check_package ALLOWED_JSON: check package "tool", whose vendor is team TEAM. Files containing
# "Mach-O" count as binaries, signed by the team named in their "signed-by:" line; "tampered" ones
# no longer match their signature.
check_package() {
  fake uname <<<'echo Darwin'
  fake file <<<'if grep -q Mach-O "$2"; then echo "Mach-O 64-bit executable arm64"; else echo "ASCII text"; fi'
  fake codesign <<'FAKE'
case "$1" in
  --verify) ! grep -q tampered "$3" ;;
  *) sed -n 's/^# signed-by:/TeamIdentifier=/p' "$2" >&2 ;;
esac
FAKE
  fake nix <<FAKE
case "\$*" in
  build*) echo "$SANDBOX/out" ;;
  *mainProgram*) printf tool ;;
  *teamIdentifier*) printf TEAM ;;
  *unsignedExecutables*) echo '$1' ;;
  *) echo "unexpected: nix \$*" >&2; exit 1 ;;
esac
FAKE
  UPDATE_STATUS=0
  UPDATE_STDERR="$SANDBOX/stderr"
  PATH="$SANDBOX/bin:$PATH" "$REPO/scripts/check-package.sh" tool 2>"$UPDATE_STDERR" || UPDATE_STATUS=$?
  cat "$UPDATE_STDERR"
}

signed_binary() {
  printf '#!/usr/bin/env bash\n# Mach-O\n# signed-by:%s\necho tool 1.0.0' "$1"
}

test_package_signed_by_the_vendor_passes() {
  executable bin/tool "$(signed_binary TEAM)"

  check_package '[]'

  assert_succeeded
}

test_binary_signed_by_another_team_fails() {
  executable bin/tool "$(signed_binary OTHER)"

  check_package '[]'

  assert_failed
  assert_stderr_contains "signed by team 'OTHER', expected TEAM"
}

test_binary_changed_after_signing_fails() {
  executable bin/tool "$(signed_binary TEAM)"$'\n# tampered'

  check_package '[]'

  assert_failed
}

test_package_without_any_signed_binary_fails() {
  executable bin/tool $'#!/usr/bin/env bash\necho tool 1.0.0'

  check_package '["bin/tool"]'

  assert_failed
  assert_stderr_contains "no Mach-O files found"
}

test_script_in_place_of_the_program_fails() {
  executable bin/tool $'#!/usr/bin/env bash\necho tool 1.0.0'
  executable libexec/helper "$(signed_binary TEAM)"

  check_package '[]'

  assert_failed
  assert_stderr_contains "bin/tool is executable but not a signed binary"
}

test_listed_unsigned_executable_passes() {
  executable bin/tool $'#!/usr/bin/env bash\necho tool 1.0.0'
  executable bin/.tool-wrapped "$(signed_binary TEAM)"

  check_package '["bin/tool"]'

  assert_succeeded
}
