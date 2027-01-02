#!/bin/zsh
# Prints the text of the release page of a version: its section in CHANGELOG.md, docs/releases/<version>.md if there is one, and who helped.
#
# Usage: Scripts/release-notes.sh <version> [<tag of the previous version>]       for example: Scripts/release-notes.sh 0.2.0
#
# It publishes nothing. With `unreleased` it shows how the next one is going. GitHub adds by itself the pictures of everyone named
# with an @, so the credit for a change, a report or an idea goes in its line of the changelog: (thanks @name).
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=${1:-}
[[ -n "$VERSION" ]] || { sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
REPO=Fedeparg/presto
TITLE=$VERSION; [[ "$VERSION" == unreleased ]] && TITLE=Unreleased

section=$(awk -v title="## [$TITLE]" 'index($0, "## ") == 1 { inside = index($0, title) == 1; next } inside' CHANGELOG.md)
[[ -n "${section//[[:space:]]/}" ]] || { echo "✗ CHANGELOG.md has no section for $TITLE, or it is empty" >&2; exit 1; }
print -r -- "$section" | sed '/./,$!d'

if [[ -f "docs/releases/$VERSION.md" ]]; then print; cat "docs/releases/$VERSION.md"; fi
[[ "$VERSION" == unreleased ]] && exit 0

# The merged pull requests, with their authors and the people who contribute for the first time. GitHub writes this part.
previous=${2:-$(gh release list -R $REPO --limit 50 --json tagName -q '.[].tagName' | grep -vE "^v${VERSION//./\\.}(-|$)" | head -1)}
[[ -n "$previous" ]] || { echo "✗ There is no previous release to compare with" >&2; exit 1; }
print
gh api "repos/$REPO/releases/generate-notes" -f tag_name="v$VERSION" -f target_commitish=main -f previous_tag_name="$previous" -q .body
