#!/usr/bin/env bash
# Release jobs only. Sign nested Sparkle code before sealing the outer bundle.
set -euo pipefail
: "${MACOS_CERTIFICATE_BASE64:?Missing Developer ID Application PKCS12}"
: "${MACOS_CERTIFICATE_PASSWORD:?Missing PKCS12 password}"
: "${APPLE_API_KEY_BASE64:?Missing App Store Connect private key}"
: "${APPLE_API_KEY_ID:?Missing key ID}"
: "${APPLE_API_ISSUER_ID:?Missing issuer ID}"
app="$RUNNER_TEMP/witty/Witty.app"
work=$(mktemp -d "$RUNNER_TEMP/sign.XXXXXX")
keychain="$work/signing.keychain-db"
cleanup() {
  security delete-keychain "$keychain" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT
umask 077
password=$(openssl rand -hex 32)
printf '%s' "$MACOS_CERTIFICATE_BASE64" | base64 -D > "$work/cert.p12"
printf '%s' "$APPLE_API_KEY_BASE64" | base64 -D > "$work/key.p8"
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/cert.p12" -P "$MACOS_CERTIFICATE_PASSWORD" -k "$keychain" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
identity=$(security find-identity -v -p codesigning "$keychain" | awk '/"Developer ID Application:/ {print $2}')
[[ "$identity" =~ ^[A-F0-9]{40}$ ]] || { echo 'Expected one valid Developer ID Application identity' >&2; exit 1; }
sign() {
  codesign --force --options runtime --timestamp --keychain "$keychain" --sign "$identity" "$@"
}
framework="$app/Contents/Frameworks/Sparkle.framework"
version="$framework/Versions/Current"
for helper in "$version"/XPCServices/*.xpc "$version/Autoupdate" "$version/Updater.app"; do
  sign --preserve-metadata=entitlements "$helper"
done
sign "$framework"
sign --entitlements build_assets/macos/WittyReleaseLocal.entitlements "$app"
codesign --verify --deep --strict "$app"
ditto -c -k --keepParent "$app" "$work/Witty.zip"
xcrun notarytool submit "$work/Witty.zip" --key "$work/key.p8" \
  --key-id "$APPLE_API_KEY_ID" --issuer "$APPLE_API_ISSUER_ID" --wait --timeout 30m
xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --deep --strict "$app"
spctl --assess --type execute --verbose "$app"
