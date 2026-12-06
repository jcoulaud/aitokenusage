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
cp "$binary" "$app/Contents/MacOS/AITokenUsage"
codesign --force --options runtime --timestamp=none --sign "${SIGN_IDENTITY:--}" "$app"
echo "$app"
