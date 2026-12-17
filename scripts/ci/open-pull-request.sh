#!/usr/bin/env bash
# Opens the pull request for one package update. Runs in the job that holds write access, so it never
# executes downloaded binaries: it only writes the validated sources.json through the GitHub
# API, which commits that single file and nothing else.
#
# Environment: GITHUB_REPOSITORY, PACKAGE, PROPOSED (path to the new sources.json),
# OLD_VERSION, NEW_VERSION, RELEASE_URL, VERIFICATION, RUN_URL; GH_TOKEN for the GitHub CLI.
set -euo pipefail

scripts="$(cd "$(dirname "$0")" && pwd)"
"$scripts/validate-sources.sh" "$PACKAGE" "$PROPOSED" "$NEW_VERSION"

branch="update/$PACKAGE-$NEW_VERSION"
path="packages/$PACKAGE/sources.json"
repo="repos/$GITHUB_REPOSITORY"

# Conventional Commits type for the size of the version step. Pull requests are squashed under their
# title, so this is also the commit on main. A major release may need changes by its users that no
# check can see, so a person merges it.
merge=automatic
case "$NEW_VERSION" in
  "${OLD_VERSION%.*}".*) type="fix($PACKAGE)" ;;
  "${OLD_VERSION%%.*}".*) type="feat($PACKAGE)" ;;
  *) type="feat($PACKAGE)!" merge=manual ;;
esac
case "$merge" in
  automatic) merging="This pull request merges itself once that passes; if it fails, it stays open." ;;
  manual) merging="This is a major release: read its release notes, then merge it yourself once that passes." ;;
esac
title="$type: update to $NEW_VERSION"

merge_when_checked() {
  [ "$merge" = automatic ] || return 0
  gh pr merge "$branch" --repo "$GITHUB_REPOSITORY" --auto --squash
}

existing="$("$scripts/find-pull-request.sh" "$branch")"
if [ -n "$existing" ]; then
  echo "::notice::$PACKAGE $NEW_VERSION already has pull request $existing; not opening another"
  # Left by a run that failed before it turned on auto-merge.
  case "$existing" in *"(open)") merge_when_checked ;; esac
  exit 0
fi

# The branch starts from main's head, not from the commit the workflow ran on: a run dispatched from
# another branch must not carry that branch's commits into the pull request.
main="$(gh api "$repo/git/ref/heads/main")"
base="$(jq -er '.object.sha' <<<"$main")"
# A branch left by an earlier run that failed before opening its pull request is reset to main.
if gh api "$repo/git/ref/heads/$branch" >/dev/null 2>&1; then
  gh api --method PATCH "$repo/git/refs/heads/$branch" -f sha="$base" -F force=true >/dev/null
else
  gh api --method POST "$repo/git/refs" -f ref="refs/heads/$branch" -f sha="$base" >/dev/null
fi
blob="$(gh api "$repo/contents/$path?ref=$branch" | jq -r '.sha')"
gh api --method PUT "$repo/contents/$path" \
  -f branch="$branch" \
  -f sha="$blob" \
  -f message="$title" \
  -f content="$(base64 <"$PROPOSED" | tr -d '\n')" >/dev/null

body="$(mktemp)"
cat >"$body" <<BODY
Updates \`$PACKAGE\` from **$OLD_VERSION** to **$NEW_VERSION**.

- Release: $RELEASE_URL
- Platforms: $(jq -r '.hashes | keys | join(", ")' "$PROPOSED")

### Verification

$VERIFICATION

Proposed by $RUN_URL

### Build and run

The \`check\` workflow on this pull request builds the package with Nix on every supported platform,
runs it and confirms it reports $NEW_VERSION; on macOS it also confirms the vendor's code signature.
$merging

Only \`$path\` changes. Merging publishes the new version from this repository; installations pick
it up when their owners update (for example \`devbox global update\`).
BODY
gh pr create --repo "$GITHUB_REPOSITORY" --base main --head "$branch" \
  --title "$title" --body-file "$body"
rm -f "$body"

merge_when_checked
