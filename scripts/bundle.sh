#!/usr/bin/env bash
# Builds "AI Token Usage.app" in .build/ from the Swift package.
# SIGN_IDENTITY picks the signing identity; without it the bundle is signed ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${1:-release}"
build=(swift build --configuration "$configuration")
if [ "$configuration" = release ]; then build+=(--arch arm64 --arch x86_64); fi
"${build[@]}" --product AITokenUsage
bin="$("${build[@]}" --show-bin-path)"

app=".build/AI Token Usage.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Logos/*.svg Resources/Logos/*.png "$app/Contents/Resources/"
cp Resources/MenuBar/*.svg Resources/MenuBar/*.png "$app/Contents/Resources/"
# Compiles the Icon Composer icon: Assets.car for macOS 26 and later,
# AppIcon.icns for older systems. actool comes with Xcode.
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon AppIcon --target-device mac \
  --output-partial-info-plist /dev/null >/dev/null
cp "$bin/AITokenUsage" "$app/Contents/MacOS/AITokenUsage"

# ditto keeps the framework's symbolic links. The app is not sandboxed, so it
# needs none of Sparkle's XPC services:
# https://sparkle-project.org/documentation/sandboxing/#removing-xpc-services
sparkle="$app/Contents/Frameworks/Sparkle.framework"
ditto "$bin/Sparkle.framework" "$sparkle"
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"

# Notarization needs the hardened runtime and a secure timestamp. An ad hoc
# signature gets neither: the hardened runtime's library validation would
# refuse to load an ad hoc signed Sparkle.
if [ -n "${SIGN_IDENTITY:-}" ]; then
  options=(--options runtime --timestamp --sign "$SIGN_IDENTITY")
else
  options=(--timestamp=none --sign -)
fi
# Inside out, as https://sparkle-project.org/documentation/sandboxing/#code-signing shows.
for code in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle" "$app"; do
  codesign --force "${options[@]}" "$code"
done
echo "$app"
