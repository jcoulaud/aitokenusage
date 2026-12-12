#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
dir="$(mktemp -d "${TMPDIR:-/tmp}/examples.XXXXXXXX")"
trap 'rm -rf "$dir"' EXIT
swiftc -target "$(uname -m)-apple-macosx14.0" -warnings-as-errors -package-name AITokenUsage -swift-version 6 Sources/AITokenUsageCore/*.swift scripts/check-examples.swift -o "$dir/examples"
TZ=UTC "$dir/examples" -AppleLanguages '(en)' -AppleLocale en_US
