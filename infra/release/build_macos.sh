#!/usr/bin/env bash
# Builds, signs, notarises and staples the CampusCore macOS app and DMG (AP-01).
# Signing keys and notarisation credentials are read only from CI secrets.
set -euo pipefail

missing=()
for name in MACOS_CERTIFICATE_P12_BASE64 MACOS_CERTIFICATE_PASSWORD \
  MACOS_KEYCHAIN_PASSWORD APPLE_ID APPLE_TEAM_ID APPLE_APP_SPECIFIC_PASSWORD; do
  if [[ -z "${!name:-}" ]]; then missing+=("$name"); fi
done
if (( ${#missing[@]} > 0 )); then
  echo "REFUSED: unsigned artefact. Missing CI signing secret(s): ${missing[*]}" >&2
  exit 2
fi

repo_root="$(cd "$(dirname "$0")/../.." && pwd)"
app_dir="$repo_root/apps/campuscore"
if [[ ! -d "$app_dir/macos/Runner.xcodeproj" ]]; then
  echo "REFUSED: macOS runner project missing at apps/campuscore/macos. Cannot build a signed macOS artefact." >&2
  exit 2
fi
dist_dir="$repo_root/dist"
version="${RELEASE_VERSION:-9.0.0}"
keychain="$RUNNER_TEMP/campuscore-signing.keychain-db"
keychain_password="$MACOS_KEYCHAIN_PASSWORD"
cert_path="$RUNNER_TEMP/campuscore-signing.p12"
cert_pem="$RUNNER_TEMP/campuscore-signing.pem"

cleanup() {
  rm -f "$cert_path" "$cert_pem" || true
  if [[ -f "$keychain" ]]; then
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

printf '%s' "$MACOS_CERTIFICATE_P12_BASE64" | base64 --decode > "$cert_path"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$cert_path" -k "$keychain" -P "$MACOS_CERTIFICATE_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$keychain_password" "$keychain" >/dev/null
existing_keychains="$(security list-keychains -d user | tr -d '"' | tr '\n' ' ')"
security list-keychains -d user -s "$keychain" $existing_keychains

identity="$(security find-identity -v -p codesigning "$keychain" | awk '/Developer ID Application/ {print $2; exit}')"
if [[ -z "$identity" ]]; then
  echo "REFUSED: unsigned artefact. No Developer ID Application identity in the CI certificate." >&2
  exit 2
fi
if ! security find-certificate -c 'Developer ID Application' -p "$keychain" > "$cert_pem"; then
  echo "REFUSED: unsigned artefact. No Developer ID Application certificate in the CI certificate." >&2
  exit 2
fi
python3 "$repo_root/infra/release/release_gate.py" --check-cert "$cert_pem"

(
  cd "$app_dir"
  flutter build macos --release
)

app_path="$(find "$app_dir/build/macos/Build/Products/Release" -maxdepth 1 -name '*.app' | head -n 1)"
if [[ -z "$app_path" || ! -d "$app_path" ]]; then
  echo "REFUSED: unsigned artefact. Flutter macOS build output was not found." >&2
  exit 2
fi

codesign --force --deep --options runtime --timestamp --sign "$identity" "$app_path"
codesign --verify --deep --strict --verbose=2 "$app_path" >&2

mkdir -p "$dist_dir"
zip_path="$dist_dir/CampusCore-$version-macos.zip"
app_name="$(basename "$app_path")"
ditto -c -k --keepParent "$app_path" "$zip_path"
xcrun notarytool submit "$zip_path" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
  --password "$APPLE_APP_SPECIFIC_PASSWORD" --wait
xcrun stapler staple "$app_path"
xcrun stapler validate "$app_path"
spctl --assess --type execute --verbose=2 "$app_path" >&2

dmg_path="$dist_dir/CampusCore-$version-macos.dmg"
rm -f "$dmg_path"
hdiutil create -volname "CampusCore" -srcfolder "$app_path" -ov -format UDZO "$dmg_path" >/dev/null
codesign --force --sign "$identity" "$dmg_path"
codesign --verify --verbose=2 "$dmg_path" >&2
xcrun notarytool submit "$dmg_path" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
  --password "$APPLE_APP_SPECIFIC_PASSWORD" --wait
xcrun stapler staple "$dmg_path"
xcrun stapler validate "$dmg_path"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg_path" >&2

cat > "$dist_dir/release-evidence-macos.json" <<JSON
{
  "platform": "macos",
  "artefact": "dist/CampusCore-$version-macos.dmg",
  "signature": "valid",
  "notarized": true,
  "stapled": true,
  "app": "$(basename "$app_path")"
}
JSON
echo "SIGNED AND NOTARISED macOS artefacts written to $dist_dir"
