#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release-metadata.sh

dir="$(mktemp -d "${TMPDIR:-/tmp}/release-fixtures.XXXXXXXX")"
trap 'rm -rf "$dir"' EXIT
reject() {
  if "$@" >/dev/null 2>&1; then
    echo "Unexpected success: $*" >&2
    exit 1
  fi
}

cat > "$dir/Info.plist" <<'PLIST'
<key>CFBundleVersion</key>
<string>42</string>
<key>CFBundleShortVersionString</key>
<string>1.9.9</string>
PLIST
[ "$(plist_value CFBundleVersion < "$dir/Info.plist")" = 42 ]
check_version 1.10.0 "$(plist_value CFBundleShortVersionString < "$dir/Info.plist")"
reject check_version 1.2.3 1.2.3
reject check_version 1.2.3 1.2.10
for version in v1.2.3 1.02.3 1.2 1.2.3-beta 1x2x3; do
  reject valid_version "$version"
done

cat > "$dir/log" <<'LOG'
## Unreleased

- A change with `code`
  and a continuation.
- Another change.

## 1.2.30 - 2026-01-02

- Older notes.

## 1.2.3 - 2026-01-01

- Oldest notes.
LOG
prepare_changelog 1.3.0 "$dir/log" > "$dir/pending"
grep -Fxq '## 1.3.0 - Pending' "$dir/pending"
release_notes Unreleased "$dir/log" > "$dir/want"
release_notes 1.3.0 "$dir/pending" > "$dir/got"
diff -u "$dir/want" "$dir/got"
grep -Fxq '  and a continuation.' "$dir/got"
[ "$(release_notes 1.2.3 "$dir/log" | sed '/^$/d')" = '- Oldest notes.' ]
reject release_notes Unreleased "$dir/pending"
reject release_notes 1.2.4 "$dir/log"
sed '/^## Unreleased$/a\
- Another pending change.
' "$dir/pending" > "$dir/next"
reject prepare_changelog 1.3.0 "$dir/next"
prepare_changelog 1.4.0 "$dir/next" > "$dir/replacement"
grep -Fxq '## 1.3.0 - Pending' "$dir/replacement"
grep -Fxq '## 1.4.0 - Pending' "$dir/replacement"
[ "$(release_notes 1.4.0 "$dir/replacement" | sed '/^$/d')" = '- Another pending change.' ]
cat "$dir/log" "$dir/log" > "$dir/duplicate"
reject release_notes 1.2.3 "$dir/duplicate"

printf '%s\n' '<sparkle:version>10</sparkle:version>' '<sparkle:version>9</sparkle:version>' > "$dir/feed"
check_build 11 "$dir/feed"
reject check_build 10 "$dir/feed"
reject check_build 9 "$dir/feed"
reject check_build 11 /dev/null

mkdir -p "$dir/scripts"
cp scripts/{confirm-release,release-metadata}.sh "$dir/scripts/"
cp "$dir/pending" "$dir/CHANGELOG.md"
cat > "$dir/gh" <<'STUB'
#!/usr/bin/env bash
set -eu
[ "$3" = v1.3.0 ]
printf '%s\n' "$RELEASE" | jq -r "${!#}"
STUB
chmod +x "$dir/gh"
export PATH="$dir:$PATH"
export RELEASE='{"isDraft":true,"isPrerelease":false,"publishedAt":"2026-03-01T04:05:06Z","assets":[{"name":"AITokenUsage.dmg","state":"uploaded"}]}'
reject "$dir/scripts/confirm-release.sh" 1.3.0
export RELEASE="${RELEASE/true/false}"
reject env RELEASE="${RELEASE/uploaded/new}" "$dir/scripts/confirm-release.sh" 1.3.0
diff -u "$dir/pending" "$dir/CHANGELOG.md"
"$dir/scripts/confirm-release.sh" 1.3.0 >/dev/null
sed 's/ - Pending$/ - 2026-03-01/' "$dir/pending" > "$dir/dated"
diff -u "$dir/dated" "$dir/CHANGELOG.md"
reject "$dir/scripts/confirm-release.sh" 1.3.0
echo "Release fixtures passed."
