#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release-metadata.sh

version="${1:-}"
valid_version "$version" || { echo "Usage: scripts/confirm-release.sh VERSION" >&2; exit 1; }
release_notes "$version" CHANGELOG.md >/dev/null
grep -Fxq "## $version - Pending" CHANGELOG.md || { echo "$version is not pending." >&2; exit 1; }
date="$(gh release view "v$version" --repo jcoulaud/aitokenusage --json isDraft,isPrerelease,publishedAt,assets \
  --jq 'select(.isDraft == false and .isPrerelease == false and any(.assets[]; .name == "AITokenUsage.dmg" and .state == "uploaded")) | .publishedAt[:10]')"
if ! [[ "$date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
  echo "No published release with a downloadable AITokenUsage.dmg for $version." >&2
  exit 1
fi
awk -v heading="## $version - " -v date="$date" '$0 == heading "Pending" {$0 = heading date} {print}' CHANGELOG.md > CHANGELOG.md.new
mv CHANGELOG.md.new CHANGELOG.md
echo "Open a pull request with the updated CHANGELOG.md."
