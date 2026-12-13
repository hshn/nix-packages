#!/usr/bin/env bash
# find-pull-request.sh BRANCH: print "#<number> (<state>)" of any pull request ever opened from
# BRANCH, or nothing. A closed one counts: closing an update pull request rejects that version.
set -euo pipefail

gh pr list --repo "$GITHUB_REPOSITORY" --head "$1" --state all --json number,state |
  jq -r 'first(.[] | "#\(.number) (\(.state | ascii_downcase))") // empty'
