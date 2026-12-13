#!/usr/bin/env bash
# find-pull-request.sh BRANCH: print "#<number> (<state>)" of any pull request ever opened from
# BRANCH of this repository, or nothing. A closed one counts: closing an update pull request
# rejects that version. Pull requests from forks are ignored: `--head` matches the branch name
# only, and anyone can open and close a fork's pull request named like an update branch.
set -euo pipefail

prs="$(gh pr list --repo "$GITHUB_REPOSITORY" --head "$1" --state all --json number,state,isCrossRepository)"
jq -r 'first(.[] | select(.isCrossRepository == false) | "#\(.number) (\(.state | ascii_downcase))") // empty' <<<"$prs"
