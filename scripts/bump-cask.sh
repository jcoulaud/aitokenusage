#!/usr/bin/env bash
# Points the Homebrew cask in jcoulaud/homebrew-tap at a published release.
# See docs/RELEASING.md.
#
# usage: scripts/bump-cask.sh <version>
# TAP_URL: the tap's clone URL (default: HTTPS, with your git credentials).
set -euo pipefail

version="${1:?usage: scripts/bump-cask.sh <version>}"
tap_url="${TAP_URL:-https://github.com/jcoulaud/homebrew-tap.git}"
dmg_url="https://github.com/jcoulaud/aitokenusage/releases/download/v$version/AITokenUsage-$version.dmg"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl --fail --silent --show-error --location --output "$work/app.dmg" "$dmg_url"
sha="$(shasum -a 256 "$work/app.dmg" | cut -d' ' -f1)"

git clone --quiet --depth 1 "$tap_url" "$work/tap"
cask="$work/tap/Casks/aitokenusage.rb"
current="$(sed -n 's/^  version "\(.*\)"/\1/p' "$cask")"
if [ "$(printf '%s\n%s\n' "$current" "$version" | sort -V | tail -1)" != "$version" ]; then
  echo "The cask is at $current, newer than $version: leaving it." >&2
  exit 1
fi
sed -i.bak -e "s/^  version \".*\"/  version \"$version\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sha\"/" "$cask"
rm "$cask.bak"

if git -C "$work/tap" diff --quiet; then
  echo "The cask is already at $version."
  exit 0
fi
git -C "$work/tap" commit --quiet --all --message "aitokenusage $version"
git -C "$work/tap" push --quiet
echo "The cask now installs $version."
