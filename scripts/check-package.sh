#!/usr/bin/env bash
# check-package.sh NAME: build a package for this machine and confirm it is the vendor's binary.
#
# Building runs the package's install check, which starts the program and compares the version it
# reports with sources.json. On macOS the executables must also still carry the vendor's code
# signature (passthru.darwinCodeSignature), which ties them to the vendor independently of the
# pinned hash. Executable files that cannot carry one must be listed in its unsignedExecutables.
set -euo pipefail

name="$1"
[[ "$name" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "invalid package name: $name" >&2; exit 1; }

out="$(nix build --no-link --print-out-paths -L ".#$name")"
program="$(nix eval --raw ".#$name.meta.mainProgram")"
echo "$name: $("$out/bin/$program" --version)"

if [ "$(uname -s)" = Darwin ]; then
  team="$(nix eval --raw ".#$name.passthru.darwinCodeSignature.teamIdentifier")"
  unsigned="$(nix eval --json ".#$name.passthru.darwinCodeSignature.unsignedExecutables" | jq -r '.[]')"
  checked=0
  while IFS= read -r -d '' file; do
    if ! file -b "$file" | grep -q '^Mach-O'; then
      if [ -x "$file" ] && ! grep -Fxq -- "${file#"$out"/}" <<<"$unsigned"; then
        echo "$name: ${file#"$out"/} is executable but not a signed binary" >&2
        exit 1
      fi
      continue
    fi
    codesign --verify --strict "$file"
    actual="$(codesign -dv "$file" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
    if [ "$actual" != "$team" ]; then
      echo "$name: ${file#"$out"/} is signed by team '$actual', expected $team" >&2
      exit 1
    fi
    checked=$((checked + 1))
  done < <(find "$out" -type f -print0)
  if [ "$checked" -eq 0 ]; then
    echo "$name: no Mach-O files found to check" >&2
    exit 1
  fi
  echo "$name: all $checked Mach-O files carry valid code signatures from team $team"
fi
