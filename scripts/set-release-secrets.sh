#!/usr/bin/env bash
# Copies the release secrets from this Mac into the "release" environment of
# the GitHub repository. Run it in Terminal on the Mac that holds the Developer
# ID certificate, after a certificate or password changes. See docs/RELEASING.md.
#
# Sets DEVELOPER_ID_P12 and DEVELOPER_ID_P12_PASSWORD from the login keychain
# (macOS asks to allow the export), APPLE_ID and APPLE_APP_PASSWORD from the
# 1Password item OP_ITEM, and SPARKLE_PRIVATE_KEY from the login keychain.
# Nothing is written outside a temporary folder that is removed at the end.
set -euo pipefail
cd "$(dirname "$0")/.."

repo=jcoulaud/aitokenusage
identity="Developer ID Application: Julien Coulaud (46DR2RY722)"
op_item="${OP_ITEM:-op://Personal/Apple notarytool - AI Token Usage}"
secret() { gh secret set "$1" --env release --repo "$repo"; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The keychain exports every identity at once; keep only the Developer ID one.
export P12_PASSWORD="$(openssl rand -hex 24)"
security export -k login.keychain-db -t identities -f pkcs12 -P "$P12_PASSWORD" -o "$work/all.p12"
openssl pkcs12 -in "$work/all.p12" -passin env:P12_PASSWORD -nodes -out "$work/all.pem" 2>/dev/null
python3 - "$work/all.pem" "$identity" > "$work/developer-id.pem" <<'PY'
import re, sys
text, identity = open(sys.argv[1]).read(), sys.argv[2]
blocks = re.findall(r"Bag Attributes.*?-----END [A-Z ]+-----\n", text, re.S)
key_id = lambda b: re.search(r"localKeyID: ([0-9A-F ]+)", b).group(1)
cert = next(b for b in blocks if "CERTIFICATE" in b and identity in b)
key = next(b for b in blocks if "PRIVATE KEY" in b and key_id(b) == key_id(cert))
print(key + cert, end="")
PY
openssl pkcs12 -export -in "$work/developer-id.pem" -passout env:P12_PASSWORD -out "$work/developer-id.p12"
base64 -i "$work/developer-id.p12" | secret DEVELOPER_ID_P12
printf '%s' "$P12_PASSWORD" | secret DEVELOPER_ID_P12_PASSWORD

op read "$op_item/username" | secret APPLE_ID
op read "$op_item/password" | secret APPLE_APP_PASSWORD

swift package resolve >/dev/null
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x "$work/sparkle.key" >/dev/null
secret SPARKLE_PRIVATE_KEY < "$work/sparkle.key"

echo "The release environment of $repo has its secrets."
