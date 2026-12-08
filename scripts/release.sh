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
if [ "${PUBLISH:-}" = 1 ] && { git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null || git ls-remote --exit-code --tags origin "refs/tags/$tag" >/dev/null; }; then
  echo "$tag already exists. Raise CFBundleShortVersionString and CFBundleVersion first." >&2
  exit 1
fi
# Sparkle offers an update only for a higher CFBundleVersion, and an older
# version must never become the latest release.
build="$(plist CFBundleVersion)"
published="$(curl --silent --location "$repo/releases/latest/download/appcast.xml" |
  sed -n 's/.*<sparkle:version>\([0-9]*\)<.*/\1/p' | sort -n | tail -1)"
if [ "${PUBLISH:-}" = 1 ] && [ -n "$published" ] && [ "$build" -le "$published" ]; then
  echo "CFBundleVersion $build is not above the published $published. Raise it first." >&2
  exit 1
fi

scripts/bundle.sh release
# The Sparkle tools exist once the package is resolved. Installed copies refuse
# an update signed with any key but SUPublicEDKey.
if [ -n "${SPARKLE_KEY_FILE:-}" ]; then
  appcast_key=(--ed-key-file "$SPARKLE_KEY_FILE")
  key_public="$(swift scripts/sparkle-public-key.swift "$SPARKLE_KEY_FILE")"
else
  appcast_key=()
  key_public="$("$tools/generate_keys" -p 2>/dev/null)"
fi
if [ "$key_public" != "$public_key" ]; then
  echo "The Sparkle signing key does not match SUPublicEDKey." >&2
  exit 1
fi
app=".build/AI Token Usage.app"

assets=.build/release-assets
staging=.build/dmg
rm -rf "$assets" "$staging"
mkdir -p "$assets" "$staging"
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

# Keeps the earlier releases in the appcast. generate_appcast signs the DMG
# with the EdDSA key.
# Only a 404 means a first release: any other failure would drop the earlier ones.
status="$(curl --silent --show-error --location --output "$assets/appcast.download" \
  --write-out '%{http_code}' "$repo/releases/latest/download/appcast.xml")"
case "$status" in
  200) mv "$assets/appcast.download" "$assets/appcast.xml" ;;
  404) rm -f "$assets/appcast.download" && echo "No published appcast yet: starting a new one." ;;
  *) echo "Could not download the published appcast (HTTP $status)." >&2 && exit 1 ;;
esac
"$tools/generate_appcast" ${appcast_key[@]+"${appcast_key[@]}"} \
  --download-url-prefix "$repo/releases/download/$tag/" --link "$repo" "$assets"
# Without a key, generate_appcast only warns and leaves the update unsigned.
grep -F "$(basename "$dmg")" "$assets/appcast.xml" | grep -q 'sparkle:edSignature=' || {
  echo "The appcast has no EdDSA signature for $(basename "$dmg")." >&2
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

publish=(gh release create "$tag" "$dmg" "$latest" "$assets/appcast.xml" --target "$commit" --title "$version" --generate-notes)
if [ "${PUBLISH:-}" = 1 ]; then
  "${publish[@]}"
else
  echo
  echo "Ready in $assets. To publish $tag:"
  echo "  ${publish[*]}"
fi
