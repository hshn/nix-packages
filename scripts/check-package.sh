#!/usr/bin/env bash
# check-package.sh NAME: build a package for this machine and confirm it is the vendor's binary.
#
# Building runs the package's install check, which starts the program and compares the version it
# reports with sources.json. On macOS the executables must also still carry the vendor's code
# signature (passthru.darwinCodeSignature), which ties them to the vendor independently of the
# pinned hash.
set -euo pipefail

name="$1"
[[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "invalid package name: $name" >&2; exit 1; }

out="$(nix build --no-link --print-out-paths -L ".#$name")"
program="$(nix eval --raw ".#$name.meta.mainProgram")"
echo "$name: $("$out/bin/$program" --version)"

if [ "$(uname -s)" = Darwin ]; then
  signature="$(nix eval --json ".#$name.passthru.darwinCodeSignature")"
  team="$(jq -r '.teamIdentifier' <<<"$signature")"
  for executable in $(jq -r '.executables[]' <<<"$signature"); do
    codesign --verify --strict "$out/$executable"
    actual="$(codesign -dv "$out/$executable" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
    if [ "$actual" != "$team" ]; then
      echo "$name: $executable is signed by team $actual, expected $team" >&2
      exit 1
    fi
    echo "$name: $executable carries a valid code signature from team $team"
  done
fi
