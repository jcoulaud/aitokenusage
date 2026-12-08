#!/usr/bin/env bash
# Builds the release bundle and a DMG of it, each Developer ID signed,
# notarized and stapled, and the Sparkle appcast that offers the DMG, in
# .build/release-assets/. See docs/RELEASING.md.
#
# SIGN_IDENTITY: the "Developer ID Application: …" identity.
# NOTARY_PROFILE: the notarytool keychain profile (default "aitokenusage").
# NOTARY_KEYCHAIN: the keychain holding that profile (default: the login keychain).
# SPARKLE_KEY_FILE: the EdDSA private key file (default: the key in the keychain).
# PUBLISH=1: create the GitHub release; otherwise print the command that does.
# The release notes are the version's section of CHANGELOG.md.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your \"Developer ID Application: …\" identity.}"
notary=(--keychain-profile "${NOTARY_PROFILE:-aitokenusage}")
[ -n "${NOTARY_KEYCHAIN:-}" ] && notary+=(--keychain "$NOTARY_KEYCHAIN")
repo="https://github.com/jcoulaud/aitokenusage"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" Resources/Info.plist 2>/dev/null; }

tools=.build/artifacts/sparkle/Sparkle/bin
public_key="$(plist SUPublicEDKey || true)"
if [ -z "$public_key" ]; then
  echo "Resources/Info.plist has no SUPublicEDKey. See docs/RELEASING.md." >&2
  exit 1
fi
if [ -n "$(git status --porcelain --untracked-files=all)" ]; then
  echo "Commit your changes first: the release tags the commit it was built from." >&2
  exit 1
fi
commit="$(git rev-parse HEAD)"
version="$(plist CFBundleShortVersionString)"
tag="v$version"
if [ "${PUBLISH:-}" = 1 ]; then
  if gh release view "$tag" --repo jcoulaud/aitokenusage >/dev/null 2>&1; then
    echo "$tag is already released. Raise the version first: make release VERSION=<version>." >&2
    exit 1
  fi
fi
# make release pushes the tag before the workflow runs; it must be this commit.
check_tag() {
  local tagged
  tagged="$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}" | tail -1 | cut -f1)"
  if [ -n "$tagged" ] && [ "$tagged" != "$commit" ]; then
    echo "$tag points at another commit than $commit." >&2
    exit 1
  fi
}
[ "${PUBLISH:-}" != 1 ] || check_tag
notes=.build/release-notes.md
mkdir -p .build
awk -v heading="## $version" 'index($0, "## ") == 1 {p = ($0 == heading || index($0, heading " ") == 1); next} p' \
  CHANGELOG.md > "$notes"
if ! grep -q '[^[:space:]]' "$notes"; then
  echo "CHANGELOG.md has no notes under ## $version." >&2
  exit 1
fi

assets=.build/release-assets
staging=.build/dmg
rm -rf "$assets" "$staging"
mkdir -p "$assets" "$staging"
# Keeps the earlier releases in the appcast. Only a 404 means a first release:
# any other failure would drop the earlier ones.
# Sparkle offers an update only for a higher CFBundleVersion, and an older
# version must never become the latest release.
build="$(plist CFBundleVersion)"
status="$(curl --silent --show-error --location --output "$assets/appcast.download" \
  --write-out '%{http_code}' "$repo/releases/latest/download/appcast.xml")"
case "$status" in
  200)
    mv "$assets/appcast.download" "$assets/appcast.xml"
    published="$(sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' "$assets/appcast.xml" | sort -n | tail -1)"
    if [ "${PUBLISH:-}" = 1 ] && [ -n "$published" ] && [ "$build" -le "$published" ]; then
      echo "CFBundleVersion $build is not above the published $published. Raise it first." >&2
      exit 1
    fi
    ;;
  404) rm -f "$assets/appcast.download" && echo "No published appcast yet: starting a new one." ;;
  *) echo "Could not download the published appcast (HTTP $status)." >&2 && exit 1 ;;
esac

scripts/bundle.sh release
app=".build/AI Token Usage.app"
dmg="$assets/AITokenUsage-$version.dmg"
# https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
# The app gets its own ticket, so it opens offline once copied out of the DMG.
ditto -c -k --keepParent "$app" "$staging.zip"
xcrun notarytool submit "$staging.zip" "${notary[@]}" --wait
rm "$staging.zip"
xcrun stapler staple "$app"
ditto "$app" "$staging/$(basename "$app")"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "AI Token Usage" -srcfolder "$staging" -format UDZO -ov "$dmg" >/dev/null
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"

xcrun notarytool submit "$dmg" "${notary[@]}" --wait
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"

# The Sparkle tools exist once the package is resolved. generate_appcast signs
# the DMG with SPARKLE_KEY_FILE, or the key in the keychain, and refuses a key
# that does not match SUPublicEDKey: installed copies would reject the update.
appcast_key=()
[ -n "${SPARKLE_KEY_FILE:-}" ] && appcast_key=(--ed-key-file "$SPARKLE_KEY_FILE")
# Shown in the update prompt: Sparkle embeds a notes file named like the DMG.
cp "$notes" "${dmg%.dmg}.md"
"$tools/generate_appcast" ${appcast_key[@]+"${appcast_key[@]}"} --embed-release-notes \
  --download-url-prefix "$repo/releases/download/$tag/" --link "$repo" "$assets"
# Without a usable key, generate_appcast only warns and leaves the update unsigned.
# Checks the entry of this build, since an earlier one may share the DMG name.
signed="//*[local-name()='item'][*[local-name()='version']='$build']/*[local-name()='enclosure']/@*[local-name()='edSignature']"
xmllint --xpath "$signed" "$assets/appcast.xml" >/dev/null 2>&1 || {
  echo "The appcast has no EdDSA signature for build $build: check the Sparkle key against SUPublicEDKey." >&2
  exit 1
}
# The website links to releases/latest/download/AITokenUsage.dmg. Kept out of
# $assets, so the appcast lists only the versioned DMG.
latest=.build/AITokenUsage.dmg
cp "$dmg" "$latest"

if [ "$(git rev-parse HEAD)" != "$commit" ] || [ -n "$(git status --porcelain --untracked-files=all)" ]; then
  echo "The checkout changed during the release. Run it again." >&2
  exit 1
fi

publish=(gh release create "$tag" "$dmg" "$latest" "$assets/appcast.xml" --target "$commit" --title "$version" --notes-file "$notes")
if [ "${PUBLISH:-}" = 1 ]; then
  check_tag
  "${publish[@]}"
else
  echo
  echo "Ready in $assets. To publish $tag:"
  echo "  ${publish[*]}"
fi
