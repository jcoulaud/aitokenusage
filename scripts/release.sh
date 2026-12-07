#!/usr/bin/env bash
# Builds a Developer ID signed, notarized and stapled DMG of the release
# bundle, and the Sparkle appcast that offers it, in .build/release-assets/.
# It publishes nothing: it prints the command that does.
#
# SIGN_IDENTITY: the "Developer ID Application: …" identity.
# NOTARY_PROFILE: the notarytool keychain profile (default "aitokenusage").
set -euo pipefail
cd "$(dirname "$0")/.."

: "${SIGN_IDENTITY:?Set SIGN_IDENTITY to your \"Developer ID Application: …\" identity.}"
profile="${NOTARY_PROFILE:-aitokenusage}"
repo="https://github.com/jcoulaud/aitokenusage"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" Resources/Info.plist 2>/dev/null; }

plist SUPublicEDKey >/dev/null || {
  echo "Resources/Info.plist has no SUPublicEDKey. See \"Releasing\" in README.md." >&2
  exit 1
}
if [ -n "$(git status --porcelain --untracked-files=all)" ]; then
  echo "Commit your changes first: the release tags the commit it was built from." >&2
  exit 1
fi
commit="$(git rev-parse HEAD)"
version="$(plist CFBundleShortVersionString)"
tag="v$version"
if git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null; then
  echo "$tag already exists. Raise CFBundleShortVersionString and CFBundleVersion first." >&2
  exit 1
fi

scripts/bundle.sh release
app=".build/AI Token Usage.app"

assets=.build/release-assets
staging=.build/dmg
rm -rf "$assets" "$staging"
mkdir -p "$assets" "$staging"
dmg="$assets/AITokenUsage-$version.dmg"
ditto "$app" "$staging/$(basename "$app")"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "AI Token Usage" -srcfolder "$staging" -format UDZO -ov "$dmg" >/dev/null
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"

# https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
xcrun notarytool submit "$dmg" --keychain-profile "$profile" --wait
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"

# Keeps the earlier releases in the appcast. generate_appcast signs the DMG
# with the EdDSA key in the login keychain.
curl --fail --silent --location --output "$assets/appcast.xml" "$repo/releases/latest/download/appcast.xml" ||
  echo "No published appcast yet: starting a new one."
.build/artifacts/sparkle/Sparkle/bin/generate_appcast \
  --download-url-prefix "$repo/releases/download/$tag/" --link "$repo" "$assets"
# Without the key that matches SUPublicEDKey, generate_appcast only warns and
# leaves the update unsigned, which every installed copy would refuse.
grep "$(basename "$dmg")" "$assets/appcast.xml" | grep -q 'sparkle:edSignature=' || {
  echo "The appcast has no EdDSA signature for $(basename "$dmg"). Is the key that matches SUPublicEDKey in this Mac's login keychain?" >&2
  exit 1
}

if [ "$(git rev-parse HEAD)" != "$commit" ] || [ -n "$(git status --porcelain --untracked-files=all)" ]; then
  echo "The checkout changed during the release. Run it again." >&2
  exit 1
fi

echo
echo "Ready in $assets. To publish $tag:"
echo "  gh release create $tag $dmg $assets/appcast.xml --target $commit --title \"$version\" --generate-notes"
