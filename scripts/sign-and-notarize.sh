#!/bin/bash
# Signs an app with Developer ID, has Apple notarize it, and staples the ticket so it opens offline.
# Runs on GitHub's build machine. Needs these repository secrets in the environment:
#   DEVELOPER_ID_P12           Developer ID Application certificate and key (.p12), base64
#   DEVELOPER_ID_P12_PASSWORD  The password set when exporting it
#   ASC_KEY_P8                 Contents of an App Store Connect API key (.p8)
#   ASC_KEY_ID, ASC_ISSUER_ID  Shown next to that key in App Store Connect
set -euo pipefail
APP="$1"
ENTITLEMENTS="$2"

for name in DEVELOPER_ID_P12 DEVELOPER_ID_P12_PASSWORD ASC_KEY_P8 ASC_KEY_ID ASC_ISSUER_ID; do
    [[ -n "${!name:-}" ]] || { echo "::error::The $name secret is missing."; exit 1; }
done

WORK="$(mktemp -d)"
KEYCHAIN="$WORK/signing.keychain-db"
trap 'security delete-keychain "$KEYCHAIN" 2>/dev/null || true; rm -rf "$WORK"' EXIT
umask 077

KEYCHAIN_PASSWORD="$(uuidgen)"
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security set-keychain-settings -lut 3600 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
printf '%s' "$DEVELOPER_ID_P12" | base64 -D > "$WORK/certificate.p12"
security import "$WORK/certificate.p12" -k "$KEYCHAIN" -P "$DEVELOPER_ID_P12_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
security list-keychains -d user -s "$KEYCHAIN" login.keychain-db

IDENTITY="$(security find-identity -v -p codesigning "$KEYCHAIN" | awk '/Developer ID Application/ {print $2; exit}')"
[[ -n "$IDENTITY" ]] || { echo "::error::The certificate isn't a valid Developer ID Application certificate."; exit 1; }
codesign --force --options runtime --timestamp --entitlements "$ENTITLEMENTS" --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

printf '%s\n' "$ASC_KEY_P8" > "$WORK/key.p8"
AUTH=(--key "$WORK/key.p8" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
ditto -c -k --keepParent "$APP" "$WORK/upload.zip"
xcrun notarytool submit "$WORK/upload.zip" "${AUTH[@]}" --wait --timeout 15m --output-format json > "$WORK/result.json"
cat "$WORK/result.json"
if [[ "$(plutil -extract status raw "$WORK/result.json")" != Accepted ]]; then
    xcrun notarytool log "$(plutil -extract id raw "$WORK/result.json")" "${AUTH[@]}" || true
    echo "::error::Apple didn't accept the app. The reasons are in the log above."
    exit 1
fi
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose=2 "$APP"
