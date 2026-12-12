#!/usr/bin/env bash
# Copies the release secrets from this Mac into the "release" environment of
# the GitHub repository. Run it in Terminal on the Mac that holds the Developer
# ID certificate, after a certificate or password changes. See docs/RELEASING.md.
#
# Sets DEVELOPER_ID_P12 and DEVELOPER_ID_P12_PASSWORD from the keychain
# (macOS may ask to allow the export), APPLE_ID and APPLE_APP_PASSWORD from the
# 1Password item OP_ITEM, and SPARKLE_PRIVATE_KEY from the login keychain.
# Nothing is written outside a temporary folder that is removed at the end.
set -euo pipefail
cd "$(dirname "$0")/.."

repo=jcoulaud/aitokenusage
identity="Developer ID Application: Julien Coulaud (46DR2RY722)"
op_item="${OP_ITEM:-op://Personal/Apple notarytool - AI Token Usage}"
secret() { gh secret set "$1" --env release --repo "$repo"; }
openssl=/usr/bin/openssl

# Read everything before setting anything, so a refused prompt sets nothing.
apple_id="$(op read "$op_item/username")"
apple_password="$(op read "$op_item/password")"
if [ -z "$apple_id" ] || [ -z "$apple_password" ]; then
  echo "1Password returned no Apple ID or password from $op_item." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Exports only the Developer ID identity: `security export -t identities`
# takes every identity, and fails whole on one that cannot be exported.
P12_PASSWORD="$($openssl rand -hex 24)"
export P12_PASSWORD
swift - "$identity" > "$work/export.p12" <<'SWIFT'
import CryptoKit
import Foundation
import Security

let name = CommandLine.arguments[1]
let query: [CFString: Any] = [
    kSecClass: kSecClassIdentity, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true,
]
var found: CFTypeRef?
guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
    let identities = found as? [SecIdentity]
else { fatalError("No signing identities in the keychain.") }
// The same certificate can sit in two keychains; a renewed one is a second certificate.
var matches: [Data: SecIdentity] = [:]
for identity in identities {
    var certificate: SecCertificate?
    guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate,
        SecCertificateCopySubjectSummary(certificate) as String? == name
    else { continue }
    matches[Data(Insecure.SHA1.hash(data: SecCertificateCopyData(certificate) as Data))] = identity
}
guard matches.count == 1, let identity = matches.values.first else {
    fatalError("Found \(matches.count) certificates for \(name): delete the expired ones in Keychain Access.")
}
let password = ProcessInfo.processInfo.environment["P12_PASSWORD"] ?? ""
var parameters = SecItemImportExportKeyParameters()
parameters.passphrase = Unmanaged.passUnretained(password as CFString)
var exported: CFData?
let status = SecItemExport(identity, .formatPKCS12, [], &parameters, &exported)
guard status == errSecSuccess, let exported else { fatalError("The export failed (\(status)).") }
FileHandle.standardOutput.write(exported as Data)
SWIFT
# Repacked with LibreSSL, whose .p12 files the keychain on the runner can import.
$openssl pkcs12 -in "$work/export.p12" -passin env:P12_PASSWORD -nodes -out "$work/developer-id.pem"
$openssl pkcs12 -export -in "$work/developer-id.pem" -passout env:P12_PASSWORD -out "$work/developer-id.p12"

swift package resolve >/dev/null
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x "$work/sparkle.key" >/dev/null

base64 -i "$work/developer-id.p12" | secret DEVELOPER_ID_P12
printf '%s' "$P12_PASSWORD" | secret DEVELOPER_ID_P12_PASSWORD
printf '%s' "$apple_id" | secret APPLE_ID
printf '%s' "$apple_password" | secret APPLE_APP_PASSWORD
secret SPARKLE_PRIVATE_KEY < "$work/sparkle.key"

echo "The release environment of $repo has its secrets."
