#!/usr/bin/env bash
# Starts a release from main: raises the version in Info.plist, moves the
# Unreleased lines of CHANGELOG.md under it, merges that through a pull request
# once CI passes, then pushes the tag that starts the Release workflow.
# See docs/RELEASING.md.
#
# usage: make release VERSION=<version>, such as 0.1.3
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "usage: make release VERSION=<version>, such as 0.1.3" >&2
  exit 1
fi
tag="v$version"
plist=Resources/Info.plist
value() { sed -n "/<key>$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$plist"; }

git fetch --quiet --tags origin main
if [ "$(git branch --show-current)" != main ] || [ "$(git rev-parse HEAD)" != "$(git rev-parse origin/main)" ]; then
  echo "Run it on main, up to date with origin: git switch main && git pull" >&2
  exit 1
fi
if [ -n "$(git status --porcelain)" ]; then
  echo "Commit or stash your changes first." >&2
  exit 1
fi
if git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null; then
  echo "$tag already exists." >&2
  exit 1
fi
current="$(value CFBundleShortVersionString)"
if [ "$version" = "$current" ] || [ "$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)" != "$version" ]; then
  echo "$version is not above the current $current." >&2
  exit 1
fi
notes="$(awk '/^## /{p = ($0 == "## Unreleased"); next} p' CHANGELOG.md | sed '/^[[:space:]]*$/d')"
if [ -z "$notes" ]; then
  echo "CHANGELOG.md has nothing under Unreleased: add what changed first." >&2
  exit 1
fi

build=$(($(value CFBundleVersion) + 1))
branch="release/$tag"
git switch --quiet --create "$branch"
sed -i.bak \
  -e "/<key>CFBundleShortVersionString<\/key>/{n;s|<string>.*</string>|<string>$version</string>|;}" \
  -e "/<key>CFBundleVersion<\/key>/{n;s|<string>.*</string>|<string>$build</string>|;}" "$plist"
rm "$plist.bak"
awk -v heading="## $version - $(date +%Y-%m-%d)" '{print} $0 == "## Unreleased" {print ""; print heading}' \
  CHANGELOG.md > CHANGELOG.md.new
mv CHANGELOG.md.new CHANGELOG.md
git commit --quiet --all --message "Release $version"
git push --quiet --set-upstream origin "$branch"
gh pr create --title "Release $version" --body "$notes"

echo "Waiting for CI to pass before merging…"
sleep 15
gh pr checks "$branch" --watch --fail-fast
gh pr merge "$branch" --squash --delete-branch
git switch --quiet main
git pull --quiet --ff-only
git branch --quiet -D "$branch" 2>/dev/null || true

if [ "$(value CFBundleShortVersionString)" != "$version" ]; then
  echo "main does not have $version after the merge. Tag it by hand once it does." >&2
  exit 1
fi
git tag "$tag"
git push --quiet origin "$tag"
echo "Pushed $tag. Approve the Release run when GitHub asks:"
echo "  https://github.com/jcoulaud/aitokenusage/actions/workflows/release.yml"
