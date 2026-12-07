#!/usr/bin/env bash
# Builds "AI Token Usage.app" in .build/ from the Swift package.
# SIGN_IDENTITY picks the signing identity; the default "-" signs ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${1:-release}"
swift build --configuration "$configuration" --product AITokenUsage
binary="$(swift build --configuration "$configuration" --show-bin-path)/AITokenUsage"

app=".build/AI Token Usage.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/Logos/*.svg Resources/Logos/*.png "$app/Contents/Resources/"
# Compiles the Icon Composer icon: Assets.car for macOS 26 and later,
# AppIcon.icns for older systems. actool comes with Xcode.
xcrun actool Resources/AppIcon.icon --compile "$app/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon AppIcon --target-device mac \
  --output-partial-info-plist /dev/null >/dev/null
cp "$binary" "$app/Contents/MacOS/AITokenUsage"
# Notarization needs a secure timestamp; an ad hoc signature cannot have one.
if [ -n "${SIGN_IDENTITY:-}" ]; then timestamp=--timestamp; else timestamp=--timestamp=none; fi
codesign --force --options runtime "$timestamp" --sign "${SIGN_IDENTITY:--}" "$app"
echo "$app"
