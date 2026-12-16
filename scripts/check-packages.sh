#!/usr/bin/env bash
# check-packages.sh: run check-package.sh for every package the flake has for this machine's system.
set -euo pipefail

system="$(nix eval --impure --raw --expr builtins.currentSystem)"
# Assigned first: a command that fails in the `for` line itself would be ignored and check nothing.
names="$(nix eval --json ".#packages.$system" --apply builtins.attrNames | jq -r '.[]')"
[ -n "$names" ] || { echo "no packages to check for $system" >&2; exit 1; }
for name in $names; do
  "$(dirname "$0")/check-package.sh" "$name"
done
